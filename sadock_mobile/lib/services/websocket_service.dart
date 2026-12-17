import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:web_socket_channel/web_socket_channel.dart";

import "event_log.dart";

enum SadockConnectionState { disconnected, connecting, connected }

/// 本地网关连接引擎。
///
/// 负责 WebSocket 连接、心跳、自动重连，并把服务端消息转成
/// 可供界面直接使用的状态流。
class SadockEngine extends ChangeNotifier {
  SadockEngine({String? serverUrl, this.networkEnabled = true})
    : serverUrl = serverUrl ?? _defaultServerUrl();

  static String _defaultServerUrl() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return "ws://10.0.2.2:8765/ws";
    }
    return "ws://127.0.0.1:8765/ws";
  }

  final String serverUrl;
  final bool networkEnabled;

  WebSocketChannel? _channel;
  SadockConnectionState _state = SadockConnectionState.disconnected;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  bool _manualDisconnect = false;

  final StreamController<Map<String, dynamic>> _messageController =
      StreamController<Map<String, dynamic>>.broadcast();
  final List<Map<String, dynamic>> _recentMessages = [];
  final List<Map<String, dynamic>> _parts = [];
  int _audioCounter = 0;
  int _audioChunkCount = 0;
  int _audioChunkBytes = 0;
  int _audioChunkLogBytes = 0;
  DateTime? _lastSendSkipLog;
  int _partCounter = 0;
  final Map<String, Completer<Map<String, dynamic>>> _pendingPartRequests = {};

  SadockConnectionState get state => _state;
  Stream<Map<String, dynamic>> get messages => _messageController.stream;
  List<Map<String, dynamic>> get recentMessages =>
      List.unmodifiable(_recentMessages);
  List<Map<String, dynamic>> get parts => List.unmodifiable(_parts);

  String? get lastAssistantReply {
    for (final message in _recentMessages.reversed) {
      if (message["role"] == "assistant") {
        return message["content"] as String?;
      }
    }
    return null;
  }

  Future<void> connect() async {
    if (!networkEnabled) {
      SadockEventLog.instance.log(
        "websocket",
        "网络功能已关闭，跳过连接",
        data: {"serverUrl": serverUrl},
      );
      return;
    }
    if (_state == SadockConnectionState.connected ||
        _state == SadockConnectionState.connecting) {
      return;
    }
    _manualDisconnect = false;
    _reconnectTimer?.cancel();
    _setState(SadockConnectionState.connecting);
    SadockEventLog.instance.log(
      "websocket",
      "正在连接本地网关",
      data: {"serverUrl": serverUrl},
    );

    try {
      final channel = WebSocketChannel.connect(Uri.parse(serverUrl));
      _channel = channel;
      await channel.ready;
      if (_manualDisconnect) {
        await channel.sink.close();
        return;
      }
      _setState(SadockConnectionState.connected);
      _startHeartbeat();
      SadockEventLog.instance.log(
        "websocket",
        "本地网关已连接",
        data: {"serverUrl": serverUrl},
      );
      channel.stream.listen(
        _handleRawMessage,
        onError: (Object _) => _handleDisconnect(),
        onDone: _handleDisconnect,
        cancelOnError: true,
      );
    } catch (error) {
      SadockEventLog.instance.log(
        "websocket",
        "连接本地网关失败",
        data: {"serverUrl": serverUrl, "error": error.toString()},
      );
      _handleDisconnect();
    }
  }

  void disconnect() {
    SadockEventLog.instance.log("websocket", "主动断开连接");
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    _channel?.sink.close();
    _channel = null;
    _setState(SadockConnectionState.disconnected);
  }

  void send(Map<String, dynamic> message) {
    if (!networkEnabled) {
      _logSendSkipped("network disabled");
      return;
    }
    if (_state != SadockConnectionState.connected || _channel == null) {
      _logSendSkipped("not connected: ${_state.name}");
      return;
    }
    _channel!.sink.add(jsonEncode(message));
  }

  void _logSendSkipped(String reason) {
    final now = DateTime.now();
    if (_lastSendSkipLog != null &&
        now.difference(_lastSendSkipLog!).inSeconds < 5) {
      return;
    }
    _lastSendSkipLog = now;
    SadockEventLog.instance.log(
      "websocket",
      "消息未发送",
      data: {"reason": reason},
    );
  }

  void sendChat(String text) {
    final content = text.trim();
    if (content.isEmpty) {
      return;
    }
    SadockEventLog.instance.log(
      "websocket",
      "发送文本对话",
      data: {"text": content},
    );
    _appendMessage(role: "user", content: content, source: "local");
    send({"type": "chat", "text": content, "history": _historyPayload()});
    notifyListeners();
  }

  /// Sends a recognized speech result so the server can correct it with ASR
  /// context before routing the corrected text into conversation.
  void sendVoiceText(String text, {bool autoChat = true}) {
    final content = text.trim();
    if (content.isEmpty) {
      return;
    }
    SadockEventLog.instance.log(
      "websocket",
      "发送语音文字",
      data: {"text": content, "autoChat": autoChat},
    );
    _appendMessage(role: "user", content: content, source: "voice");
    send({
      "type": "voice_text",
      "text": content,
      "auto_chat": autoChat,
      "history": _historyPayload(),
    });
    notifyListeners();
  }

  List<Map<String, String>> _historyPayload() {
    return _recentMessages
        .where(
          (message) =>
              message["role"] == "user" || message["role"] == "assistant",
        )
        .map(
          (message) => {
            "role": message["role"] as String,
            "content": message["content"] as String,
          },
        )
        .toList();
  }

  void sendState(String state) {
    SadockEventLog.instance.log(
      "websocket",
      "发送状态",
      data: {"state": state},
    );
    send({"type": "state", "state": state});
  }

  void sendPart(String name, Map<String, dynamic> payload) {
    SadockEventLog.instance.log(
      "websocket",
      "发送 Part 请求",
      data: {"name": name, "action": payload["action"]},
    );
    send({"type": "part", "name": name, "payload": payload});
  }

  Future<Map<String, dynamic>> requestPart(
    String name,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (!networkEnabled) {
      SadockEventLog.instance.log(
        "websocket",
        "Part 请求被跳过",
        data: {"name": name, "reason": "network disabled"},
      );
      return {"ok": false, "error": "network disabled", "name": name};
    }
    if (_state != SadockConnectionState.connected || _channel == null) {
      SadockEventLog.instance.log(
        "websocket",
        "Part 请求未发送",
        data: {"name": name, "reason": "not connected: ${_state.name}"},
      );
      return {"ok": false, "error": "not connected", "name": name};
    }

    final requestId =
        "part-${DateTime.now().microsecondsSinceEpoch}-${_partCounter++}";
    final completer = Completer<Map<String, dynamic>>();
    _pendingPartRequests[requestId] = completer;
    SadockEventLog.instance.log(
      "websocket",
      "请求 Part 数据",
      data: {"name": name, "action": payload["action"], "requestId": requestId},
    );
    send({
      "type": "part",
      "name": name,
      "payload": {...payload, "request_id": requestId},
    });

    Timer(timeout, () {
      final pending = _pendingPartRequests.remove(requestId);
      if (pending == null) {
        return;
      }
      SadockEventLog.instance.log(
        "websocket",
        "Part 请求超时",
        data: {"name": name, "requestId": requestId, "timeout": timeout.inSeconds},
      );
      if (!pending.isCompleted) {
        pending.complete({
          "ok": false,
          "error": "timeout",
          "name": name,
          "request_id": requestId,
        });
      }
    });

    return completer.future;
  }

  void sendReload({String? name}) {
    SadockEventLog.instance.log(
      "websocket",
      "发送重载请求",
      data: {"name": name},
    );
    final message = <String, dynamic>{"type": "reload"};
    if (name != null) {
      message["name"] = name;
    }
    send(message);
  }

  String sendAudioStart({int sampleRate = 16000}) {
    final sessionId =
        "mobile-${DateTime.now().microsecondsSinceEpoch}-${_audioCounter++}";
    _audioChunkCount = 0;
    _audioChunkBytes = 0;
    _audioChunkLogBytes = 0;
    SadockEventLog.instance.log(
      "websocket",
      "开始发送音频会话",
      data: {"sessionId": sessionId, "sampleRate": sampleRate},
    );
    send({
      "type": "audio_start",
      "session_id": sessionId,
      "sample_rate": sampleRate,
      "format": "pcm16",
    });
    return sessionId;
  }

  void sendAudioChunk(String sessionId, Uint8List bytes) {
    if (bytes.isEmpty) {
      return;
    }
    _audioChunkCount++;
    _audioChunkBytes += bytes.length;
    _audioChunkLogBytes += bytes.length;
    if (_audioChunkCount == 1) {
      SadockEventLog.instance.log(
        "websocket",
        "已发送首段音频",
        data: {"sessionId": sessionId, "bytes": bytes.length},
      );
    }
    if (_audioChunkLogBytes >= 512 * 1024) {
      SadockEventLog.instance.log(
        "websocket",
        "音频持续发送",
        data: {
          "sessionId": sessionId,
          "chunks": _audioChunkCount,
          "bytes": _audioChunkBytes,
        },
      );
      _audioChunkLogBytes = 0;
    }
    send({
      "type": "audio_chunk",
      "session_id": sessionId,
      "data": base64Encode(bytes),
    });
  }

  void sendAudioEnd(String sessionId, {bool autoChat = true}) {
    SadockEventLog.instance.log(
      "websocket",
      "结束音频会话",
      data: {
        "sessionId": sessionId,
        "chunks": _audioChunkCount,
        "bytes": _audioChunkBytes,
        "autoChat": autoChat,
      },
    );
    send({"type": "audio_end", "session_id": sessionId, "auto_chat": autoChat});
  }

  void _handleRawMessage(dynamic raw) {
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map<String, dynamic>) {
        return;
      }
      _messageController.add(decoded);
      final messageType = decoded["type"] as String? ?? "unknown";
      if (messageType == "assistant") {
        final reply = decoded["reply"] as String? ?? "";
        SadockEventLog.instance.log(
          "websocket",
          "收到 AI 回复",
          data: {"reply": reply, "source": decoded["source"]},
        );
        _appendMessage(
          role: "assistant",
          content: reply,
          source: decoded["source"] as String? ?? "server",
        );
      } else if (messageType == "asr_result") {
        final corrected = decoded["corrected"] as String? ?? "";
        SadockEventLog.instance.log(
          "websocket",
          "收到语音识别结果",
          data: {
            "raw": decoded["raw"],
            "corrected": corrected,
            "engine": decoded["engine"],
            "confidence": decoded["confidence"],
            "error": decoded["error"],
            "lowConfidence": decoded["low_confidence"],
          },
        );
        if (corrected.trim().isNotEmpty) {
          for (var index = _recentMessages.length - 1; index >= 0; index--) {
            final message = _recentMessages[index];
            if (message["role"] == "user" && message["source"] == "voice") {
              _recentMessages[index] = {
                ...message,
                "content": corrected.trim(),
              };
              break;
            }
          }
        }
      } else if (messageType == "part_result") {
        final requestId = decoded["request_id"] as String?;
        if (requestId != null) {
          final completer = _pendingPartRequests.remove(requestId);
          if (completer != null) {
            SadockEventLog.instance.log(
              "websocket",
              "收到 Part 结果",
              data: {"name": decoded["name"], "requestId": requestId},
            );
            if (!completer.isCompleted) {
              completer.complete(decoded);
            }
          }
        }
      } else if (messageType == "tts") {
        SadockEventLog.instance.log(
          "websocket",
          "收到 TTS 消息",
          data: {
            "text": decoded["text"],
            "audioUrl": decoded["audio_url"],
            "engine": decoded["engine"],
            "error": decoded["error"],
            "segmentCount": decoded["segments"] is List
                ? (decoded["segments"] as List).length
                : 0,
          },
        );
      } else if (messageType == "pong") {
        _appendSystemMessage("网关响应正常");
      } else if (messageType == "ack") {
        _appendSystemMessage("状态已同步 · ${decoded["state"] ?? "idle"}");
      } else if (messageType == "error") {
        final error = decoded["message"] ?? "未知错误";
        SadockEventLog.instance.log(
          "websocket",
          "网关返回错误",
          data: {"error": error},
        );
        _appendSystemMessage("网关：$error");
      } else if (messageType == "welcome") {
        final parts = decoded["parts"];
        if (parts is List) {
          _parts
            ..clear()
            ..addAll(parts.whereType<Map<String, dynamic>>());
        }
        SadockEventLog.instance.log(
          "websocket",
          "网关欢迎消息",
          data: {
            "app": decoded["app"],
            "version": decoded["version"],
            "parts": _parts.length,
          },
        );
        _appendSystemMessage(
          "${decoded["app"] ?? "Sadock"} v${decoded["version"] ?? "?"} 已连接",
        );
      } else if (messageType == "audio_started" ||
          messageType == "audio_chunked") {
        SadockEventLog.instance.log(
          "websocket",
          "音频流确认",
          data: {
            "type": messageType,
            "sessionId": decoded["session_id"],
            "bytes": decoded["bytes"],
          },
        );
      }
      notifyListeners();
    } catch (_) {
      // 忽略异常帧，连接本身仍然健康。
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 25),
      (_) => send({"type": "ping"}),
    );
  }

  void _handleDisconnect() {
    _heartbeatTimer?.cancel();
    _channel = null;
    if (_state != SadockConnectionState.disconnected) {
      SadockEventLog.instance.log("websocket", "本地网关连接断开");
      _appendSystemMessage("本地网关连接断开，5 秒后重试");
      _setState(SadockConnectionState.disconnected);
    }
    if (_manualDisconnect) {
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 5), connect);
  }

  void _appendMessage({
    required String role,
    required String content,
    required String source,
  }) {
    if (content.isEmpty) {
      return;
    }
    _recentMessages.add({
      "role": role,
      "content": content,
      "source": source,
      "time": DateTime.now().toIso8601String(),
    });
    if (_recentMessages.length > 40) {
      _recentMessages.removeAt(0);
    }
  }

  void _appendSystemMessage(String content) {
    _appendMessage(role: "system", content: content, source: "gateway");
  }

  void _setState(SadockConnectionState next) {
    if (_state == next) {
      return;
    }
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _manualDisconnect = true;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _channel?.sink.close();
    for (final completer in _pendingPartRequests.values) {
      if (!completer.isCompleted) {
        completer.complete({
          "ok": false,
          "error": "engine disposed",
        });
      }
    }
    _pendingPartRequests.clear();
    _messageController.close();
    super.dispose();
  }
}
