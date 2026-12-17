import "dart:async";
import "dart:math" as math;

import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "../../core/device/device_profile.dart";
import "../../core/theme/sadock_theme.dart";
import "../collections/collections_screen.dart";
import "../../services/background_service.dart";
import "../../services/event_log.dart";
import "../../services/system_notification_service.dart";
import "../../services/tts_service.dart";
import "../../services/websocket_service.dart";
import "../../services/voice_service.dart";
import "../../widgets/dynamic_island.dart";
import "../../widgets/holo_backdrop.dart";
import "../../widgets/voice_state.dart";
import "../../widgets/waveform_bars.dart";

/// 萨多克首页：动态岛、AI 核心、系统胶囊与本地引擎控制台。
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.enableNetwork = true,
    this.enableVoice = true,
  });

  final bool enableNetwork;
  final bool enableVoice;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  late final SadockEngine _engine;
  late final SadockVoiceService _voiceService;
  late final SadockTtsService _ttsService;
  late final SystemIslandService _island;
  StreamSubscription<Map<String, dynamic>>? _engineSub;

  DeviceProfile _device = DeviceProfile.fallback;
  FloatingBallState _voiceState = FloatingBallState.idle;
  String _recognizedText = "";
  String _voiceError = "";
  Timer? _voiceTimer;
  Timer? _vadTimer;
  Timer? _endpointTimer;
  Timer? _graceCloseTimer;
  int _voiceSession = 0;
  bool _voiceWasListening = false;
  bool _heardSpeech = false;
  bool _streamingVoice = false;
  bool _voiceTransitioning = false;
  String? _audioSessionId;

  late final AnimationController _backdropController;
  late final AnimationController _orbitController;
  late final AnimationController _voiceController;
  late final AnimationController _rippleController;
  late final Animation<double> _orbitAnim;

  @override
  void initState() {
    super.initState();
    _voiceService = SadockVoiceService();
    _voiceService.addListener(_handleVoiceServiceChange);
    _engine = SadockEngine(networkEnabled: widget.enableNetwork);
    _ttsService = SadockTtsService(serverOrigin: _engine.serverUrl);
    _ttsService.addListener(_handleTtsServiceChange);
    _island = SystemIslandService(onAction: _handleIslandAction);
    unawaited(_island.initialize());
    if (widget.enableNetwork) {
      _engine.connect();
    }
    _engineSub = _engine.messages.listen(_onEngineMessage);
    _loadDeviceProfile();
    if (widget.enableNetwork) {
      unawaited(startSadockBackgroundService());
    }

    _backdropController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat();
    _orbitController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
    _orbitAnim = Tween<double>(
      begin: 0,
      end: 2 * math.pi,
    ).animate(CurvedAnimation(parent: _orbitController, curve: Curves.linear));
    _voiceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void dispose() {
    _voiceTimer?.cancel();
    _vadTimer?.cancel();
    _endpointTimer?.cancel();
    _graceCloseTimer?.cancel();
    _engineSub?.cancel();
    _engine.dispose();
    _voiceService.removeListener(_handleVoiceServiceChange);
    _voiceService.dispose();
    _ttsService.removeListener(_handleTtsServiceChange);
    _ttsService.dispose();
    unawaited(_island.cancel());
    _backdropController.dispose();
    _orbitController.dispose();
    _voiceController.dispose();
    _rippleController.dispose();
    super.dispose();
  }

  Future<void> _loadDeviceProfile() async {
    final profile = await DeviceProfile.load();
    if (!mounted) {
      return;
    }
    setState(() => _device = profile);
  }

  void _onEngineMessage(Map<String, dynamic> message) {
    final messageType = message["type"] as String? ?? "unknown";
    if (messageType == "assistant") {
      final reply = message["reply"] as String? ?? "";
      if (reply.trim().isEmpty) {
        SadockEventLog.instance.log(
          "home",
          "收到空 AI 回复，跳过播报",
          data: {"source": message["source"]},
        );
        _voiceError = "AI 暂时没有回复，请再试一次";
        return;
      }
      SadockEventLog.instance.log(
        "home",
        "收到 AI 回复",
        data: {"reply": message["reply"], "source": message["source"]},
      );
      _enterSpeaking(message);
    } else if (messageType == "asr_result") {
      final corrected = message["corrected"] as String? ?? "";
      final asrError = (message["error"] as String? ?? "").trim();
      SadockEventLog.instance.log(
        "home",
        "收到语音识别结果",
        data: {
          "raw": message["raw"],
          "corrected": corrected,
          "engine": message["engine"],
          "confidence": message["confidence"],
          "error": asrError,
          "lowConfidence": message["low_confidence"],
        },
      );
      _graceCloseTimer?.cancel();
      if (corrected.trim().isNotEmpty) {
        _recognizedText = corrected.trim();
        _voiceError = "";
        if (_voiceState != FloatingBallState.speaking) {
          _voiceState = FloatingBallState.speaking;
          _engine.sendState("speaking");
        }
      } else if (asrError.isNotEmpty) {
        _recognizedText = "";
        _voiceError = _friendlyAsrError(asrError);
      } else if (_heardSpeech || _voiceService.soundActive) {
        _recognizedText = "";
        _voiceError = "已检测到声音，但未能转为文字";
      }
    } else if (messageType == "tts") {
      final text = message["text"] as String? ?? "";
      final audioUrl = message["audio_url"] as String?;
      final segments = message["segments"];
      SadockEventLog.instance.log(
        "home",
        "收到 TTS 音频",
        data: {
          "text": text,
          "audioUrl": audioUrl,
          "engine": message["engine"],
          "error": message["error"],
        },
      );
      if (text.trim().isNotEmpty || audioUrl?.trim().isNotEmpty == true) {
        _enterSpeaking({
          "reply": text,
          "tts": {"audio_url": audioUrl},
          "tts_segments": segments,
        });
      }
    } else if (messageType == "reminder" || messageType == "proactive") {
      final text = message["text"] as String? ?? "";
      if (text.trim().isNotEmpty) {
        _showSystemNotice(text, title: message["title"] as String? ?? "萨多克提醒");
      }
    } else if (messageType == "vad_event") {
      final event = message["event"] as String? ?? "";
      SadockEventLog.instance.log(
        "home",
        "VAD 事件",
        data: {"event": event, "level": message["level"]},
      );
      if (_voiceState == FloatingBallState.listening) {
        if (event == "speech_start" || event == "voice_start") {
          _heardSpeech = true;
          _endpointTimer?.cancel();
          _endpointTimer = null;
        } else if ((event == "speech_end" || event == "voice_end") &&
            _heardSpeech) {
          _endpointTimer?.cancel();
          _endpointTimer = Timer(
            const Duration(milliseconds: 1200),
            () => _requestEndVoiceSession(),
          );
        }
      }
    }
    if (mounted) {
      setState(() {});
    }
    _syncIslandStatus();
  }

  String _friendlyAsrError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains("snapshot") ||
        lower.contains("connecttimeout") ||
        lower.contains("internet") ||
        lower.contains("connection")) {
      return "已检测到声音，但本地 ASR 模型未就绪，无法转写";
    }
    if (lower.contains("permission") || lower.contains("denied")) {
      return "麦克风权限未开启，无法转写";
    }
    return "语音转写失败：$raw";
  }

  void _handleTtsServiceChange() {
    if (mounted &&
        _voiceState == FloatingBallState.speaking &&
        !_ttsService.speaking) {
      _voiceTimer?.cancel();
      setState(() => _voiceState = FloatingBallState.idle);
      _engine.sendState("idle");
    }
    if (mounted) {
      setState(() {});
    }
    _syncIslandStatus();
  }

  void _enterSpeaking(Map<String, dynamic> message) {
    _voiceTimer?.cancel();
    if (!mounted) {
      return;
    }
    final reply = message["reply"] as String? ?? "";
    final tts = message["tts"] is Map<String, dynamic>
        ? message["tts"] as Map<String, dynamic>
        : null;
    final audioUrl = tts?["audio_url"] as String?;
    SadockEventLog.instance.log(
      "home",
      "进入说话状态",
      data: {"reply": reply, "audioUrl": audioUrl},
    );
    setState(() => _voiceState = FloatingBallState.speaking);
    _engine.sendState("speaking");
    final segments = message["tts_segments"];
    unawaited(
      _ttsService.play(
        text: reply,
        audioUrl: audioUrl,
        segments: segments is List
            ? segments.whereType<Map<String, dynamic>>().toList()
            : null,
      ),
    );
    _voiceTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted) {
        return;
      }
      setState(() => _voiceState = FloatingBallState.idle);
      _engine.sendState("idle");
    });
    _syncIslandStatus();
  }

  void _showSystemNotice(String text, {String title = "萨多克提醒"}) {
    if (!mounted) {
      return;
    }
    unawaited(_island.showAlert(title, text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: SadockTheme.textPrimary),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: SadockTheme.bgCard,
        ),
      );
  }

  void _handleIslandAction(String action) {
    if (action == "toggle") {
      _toggleVoice();
    } else if (action == "open" || action == "settings") {
      _openControlPanel();
    }
  }

  void _syncIslandStatus() {
    final String status;
    final String detail;
    switch (_voiceState) {
      case FloatingBallState.listening:
        status = "SADOCK 聆听中";
        detail = _recognizedText.trim().isEmpty
            ? "麦克风已开启"
            : _recognizedText.trim();
      case FloatingBallState.speaking:
        status = "SADOCK 说话中";
        detail = _ttsService.currentText.trim().isEmpty
            ? "正在播放回复"
            : _ttsService.currentText.trim();
      case FloatingBallState.idle:
        status = _engine.state == SadockConnectionState.connected
            ? "SADOCK 在线"
            : "SADOCK 待命";
        detail = _engine.state == SadockConnectionState.connected
            ? "本地引擎已连接"
            : "点击对话开始";
    }
    unawaited(_island.updateStatus(status, detail));
  }

  void _toggleVoice() {
    SadockEventLog.instance.log(
      "home",
      "点击语音按钮",
      data: {
        "state": _voiceState.name,
        "voiceSession": _voiceSession,
      },
    );
    _voiceTimer?.cancel();
    _vadTimer?.cancel();
    _endpointTimer?.cancel();
    _graceCloseTimer?.cancel();
    _rippleController.forward(from: 0);
    HapticFeedback.selectionClick();
    unawaited(_ttsService.stop());

    if (_voiceState != FloatingBallState.idle) {
      _requestEndVoiceSession();
      return;
    }

    if (_voiceTransitioning) {
      return;
    }

    final session = ++_voiceSession;
    _voiceWasListening = false;
    _heardSpeech = false;
    _streamingVoice = false;
    _audioSessionId = null;
    _endpointTimer?.cancel();
    _endpointTimer = null;
    setState(() {
      _voiceState = FloatingBallState.listening;
      _recognizedText = "";
      _voiceError = "";
    });
    _engine.sendState("listening");

    if (!widget.enableVoice) {
      _simulateVoiceCycle();
      return;
    }

    _syncIslandStatus();
    _startVoiceListening(session);
  }

  Future<void> _startVoiceListening(int session) async {
    _voiceTransitioning = false;
    SadockEventLog.instance.log(
      "home",
      "开始初始化语音服务",
      data: {"session": session},
    );
    final ok = await _voiceService.initialize();
    if (!mounted || session != _voiceSession) {
      return;
    }
    if (!ok) {
      SadockEventLog.instance.log(
        "home",
        "语音服务初始化失败",
        data: {"session": session, "error": _voiceService.lastError},
      );
      setState(() {
        _voiceState = FloatingBallState.idle;
        _voiceError = _voiceService.lastError.isEmpty
            ? "麦克风不可用"
            : _voiceService.lastError;
      });
      _engine.sendState("idle");
      _syncIslandStatus();
      return;
    }
    SadockEventLog.instance.log(
      "home",
      "语音服务初始化成功",
      data: {"session": session, "streamMode": _voiceService.streaming},
    );

    final started = await _voiceService.start(
      onPartial: (text) {
        if (!mounted || session != _voiceSession) {
          return;
        }
        setState(() => _recognizedText = text);
      },
      onResult: (text) {
        if (!mounted || session != _voiceSession) {
          return;
        }
        _handleVoiceResult(text);
      },
      onAudioChunk: (bytes) {
        if (!mounted || session != _voiceSession) {
          return;
        }
        _streamingVoice = true;
        final sessionId = _audioSessionId ??= _engine.sendAudioStart();
        _engine.sendAudioChunk(sessionId, bytes);
      },
      listenFor: const Duration(seconds: 45),
      pauseFor: const Duration(seconds: 12),
    );
    SadockEventLog.instance.log(
      "home",
      "语音服务启动结果",
      data: {
        "session": session,
        "started": started,
        "streaming": _voiceService.streaming,
        "listening": _voiceService.listening,
        "error": _voiceService.lastError,
      },
    );
    if (!mounted || session != _voiceSession) {
      return;
    }
    if (!started) {
      setState(() {
        _voiceState = FloatingBallState.idle;
        _voiceError = _voiceService.lastError.isEmpty
            ? "语音识别启动失败"
            : _voiceService.lastError;
      });
      _engine.sendState("idle");
      _syncIslandStatus();
      return;
    }
    _voiceWasListening = true;
    if (_voiceService.streaming) {
      _streamingVoice = true;
      _audioSessionId ??= _engine.sendAudioStart();
    }
    _vadTimer?.cancel();
    _vadTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || _voiceState != FloatingBallState.listening) {
        _vadTimer?.cancel();
        return;
      }
      _engine.sendPart("vad", {
        "level": _voiceService.inputLevel,
        "listening": _voiceService.listening,
        "text": _recognizedText,
      });
    });
    _voiceTimer = Timer(const Duration(seconds: 47), _handleVoiceTimeout);
    _syncIslandStatus();
  }

  void _handleVoiceServiceChange() {
    if (!mounted) {
      return;
    }
    final listening = _voiceService.listening;
    final changed = listening != _voiceWasListening;
    if (changed) {
      SadockEventLog.instance.log(
        "home",
        "语音服务状态变化",
        data: {
          "listening": listening,
          "streaming": _voiceService.streaming,
          "error": _voiceService.lastError,
          "partialText": _voiceService.partialText,
        },
      );
    }
    final fallbackEnding =
        !_streamingVoice && _voiceState == FloatingBallState.listening;
    if (fallbackEnding && !_voiceTransitioning) {
      if (listening) {
        _voiceWasListening = true;
      } else if (_voiceWasListening || _voiceService.lastError.isNotEmpty) {
        // SAPI 会先上报 notListening，再投递最后一条识别结果。
        // 留一个短暂窗口，避免结果还没到就把会话结束。
        _graceCloseTimer?.cancel();
        _graceCloseTimer = Timer(
          const Duration(milliseconds: 700),
          _requestEndVoiceSession,
        );
        return;
      }
    }
    final streamError =
        _streamingVoice &&
        _voiceState == FloatingBallState.listening &&
        !_voiceTransitioning &&
        !listening &&
        _voiceService.lastError.isNotEmpty;
    if (streamError) {
      _requestEndVoiceSession();
      return;
    }
    setState(() {});
    _syncIslandStatus();
  }

  void _handleVoiceResult(String text) {
    if (!mounted) {
      return;
    }
    SadockEventLog.instance.log(
      "home",
      "收到语音识别文本",
      data: {"text": text, "streamingVoice": _streamingVoice},
    );
    _voiceTimer?.cancel();
    _vadTimer?.cancel();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _recognizedText = "";
        _voiceState = FloatingBallState.idle;
        _voiceError = "已检测到声音，但未能转为文字";
      });
      _engine.sendState("idle");
      _syncIslandStatus();
      return;
    }
    setState(() {
      _recognizedText = trimmed;
      _voiceState = FloatingBallState.speaking;
      _voiceError = "";
    });
    _engine.sendState("speaking");
    if (trimmed.isNotEmpty && !_streamingVoice) {
      _engine.sendVoiceText(trimmed);
    }
    _syncIslandStatus();
  }

  void _handleVoiceTimeout() {
    if (!mounted || _voiceState != FloatingBallState.listening) {
      return;
    }
    SadockEventLog.instance.log(
      "home",
      "语音会话超时",
      data: {"session": _voiceSession},
    );
    _requestEndVoiceSession();
  }

  void _requestEndVoiceSession() {
    if (!mounted || _voiceTransitioning) {
      return;
    }
    _voiceTimer?.cancel();
    _vadTimer?.cancel();
    _endpointTimer?.cancel();
    _graceCloseTimer?.cancel();

    if (_voiceState == FloatingBallState.speaking) {
      unawaited(_ttsService.stop());
      setState(() {
        _voiceState = FloatingBallState.idle;
        _voiceError = "";
      });
      _engine.sendState("idle");
      _syncIslandStatus();
      return;
    }
    if (_voiceState != FloatingBallState.listening) {
      return;
    }
    final closingSession = _voiceSession;
    final transcript = _recognizedText.trim();
    final streamMode = _streamingVoice;
    final audioSessionId = _audioSessionId;
    final error = _voiceService.lastError;
    final existingError = _voiceError;
    final heardSpeech = _heardSpeech || _voiceService.soundActive;
    SadockEventLog.instance.log(
      "home",
      "请求结束语音会话",
      data: {
        "session": _voiceSession,
        "transcript": transcript,
        "streamMode": streamMode,
        "error": error,
        "heardSpeech": heardSpeech,
        "audioSessionId": audioSessionId,
      },
    );
    _voiceTransitioning = true;
    setState(() {
      _voiceState = FloatingBallState.idle;
      _recognizedText = transcript.isNotEmpty ? transcript : "";
      if (streamMode) {
        _voiceError = "";
      } else {
        _voiceError = transcript.isNotEmpty
            ? ""
            : error.isNotEmpty
            ? error
            : existingError.isNotEmpty
            ? existingError
            : heardSpeech
            ? "已检测到声音，但未能转为文字"
            : "没有听到声音，请靠近麦克风重试";
      }
      _streamingVoice = false;
      _audioSessionId = null;
      _heardSpeech = false;
    });
    _engine.sendState("idle");
    _syncIslandStatus();
    unawaited(
      _closeVoiceSession(
        closingSession: closingSession,
        streamMode: streamMode,
        audioSessionId: audioSessionId,
        transcript: transcript,
      ),
    );
  }

  Future<void> _closeVoiceSession({
    required int closingSession,
    required bool streamMode,
    required String? audioSessionId,
    required String transcript,
  }) async {
    _voiceTransitioning = true;
    SadockEventLog.instance.log(
      "home",
      "正在关闭语音会话",
      data: {
        "session": closingSession,
        "streamMode": streamMode,
        "transcript": transcript,
        "audioSessionId": audioSessionId,
      },
    );
    try {
      if (streamMode && audioSessionId != null) {
        _audioSessionId = audioSessionId;
        _streamingVoice = true;
      }
      if (streamMode) {
        _voiceService.flushAudioChunk();
      }
      await _voiceService.cancel();
      if (!mounted || closingSession != _voiceSession) {
        return;
      }
      if (streamMode && audioSessionId != null) {
        _engine.sendAudioEnd(audioSessionId);
      } else if (transcript.isNotEmpty) {
        _engine.sendVoiceText(transcript);
      }
      SadockEventLog.instance.log(
        "home",
        "语音会话已关闭",
        data: {
          "session": closingSession,
          "streamMode": streamMode,
          "sentAudioEnd": streamMode && audioSessionId != null,
          "sentVoiceText": !streamMode && transcript.isNotEmpty,
        },
      );
      _syncIslandStatus();
    } finally {
      _audioSessionId = null;
      _streamingVoice = false;
      _voiceTransitioning = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _simulateVoiceCycle() {
    _vadTimer?.cancel();
    _syncIslandStatus();
    _voiceTimer = Timer(const Duration(milliseconds: 2600), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _voiceState = FloatingBallState.speaking;
        _recognizedText = "模拟语音输入";
      });
      _engine.sendState("speaking");
      _syncIslandStatus();
      _voiceTimer = Timer(const Duration(milliseconds: 3400), () {
        if (!mounted) {
          return;
        }
        setState(() {
          _voiceState = FloatingBallState.idle;
          _recognizedText = "";
        });
        _engine.sendState("idle");
        _syncIslandStatus();
      });
    });
  }

  void _sendChat(String text) {
    SadockEventLog.instance.log(
      "home",
      "发送文本消息",
      data: {"text": text},
    );
    _engine.sendChat(text);
    setState(() {});
  }

  void _openCollections(int tab) {
    _rippleController.forward(from: 0);
    HapticFeedback.lightImpact();
    if (!mounted) {
      return;
    }
    SadockEventLog.instance.log(
      "home",
      "打开档案界面",
      data: {"tab": tab},
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SadockCollectionsScreen(
          engine: _engine,
          initialTab: tab,
        ),
      ),
    );
  }

  Future<void> _openControlPanel() async {
    await HapticFeedback.selectionClick();
    if (!mounted) {
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      isScrollControlled: true,
      builder: (context) => _ControlSheet(
        engine: _engine,
        device: _device,
        onClose: () => Navigator.of(context).pop(),
      ),
    );
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 6) {
      return "夜深了";
    }
    if (hour < 12) {
      return "早上好";
    }
    if (hour < 18) {
      return "下午好";
    }
    return "晚上好";
  }

  Color get _voiceColor {
    switch (_voiceState) {
      case FloatingBallState.listening:
        return SadockTheme.listening;
      case FloatingBallState.speaking:
      case FloatingBallState.idle:
        return SadockTheme.arcReactor;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _backdropController,
            builder: (context, _) =>
                HoloBackdrop(progress: _backdropController.value),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DynamicIsland(
                    connectionState: _engine.state,
                    voiceState: _voiceState,
                    recentMessages: _engine.recentMessages,
                    onSend: _sendChat,
                    partsCount: _engine.parts.length,
                    recognizedText: _recognizedText,
                    voiceError: _voiceError,
                  ),
                  const SizedBox(height: 14),
                  _buildGreeting(),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: 280,
                          height: 280,
                          child: _buildAICore(),
                        ),
                      ),
                    ),
                  ),
                  _buildPlaybackStrip(),
                  const SizedBox(height: 12),
                  _buildQuickActions(),
                  const SizedBox(height: 10),
                  _buildStatusStrip(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGreeting() {
    final cloudMode = _device.isOnePlusFamily ? "悬浮云" : "灵动岛";
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _greeting,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 2),
              Text("我能为你做些什么？", style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: SadockTheme.bgOverlay,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: SadockTheme.thinking.withValues(alpha: 0.35),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.devices_rounded,
                size: 13,
                color: SadockTheme.thinking,
              ),
              const SizedBox(width: 6),
              Text(
                cloudMode,
                style: const TextStyle(
                  color: SadockTheme.textSecondary,
                  fontSize: 11,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAICore() {
    return GestureDetector(
      onTap: _toggleVoice,
      behavior: HitTestBehavior.opaque,
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _orbitController,
          _voiceController,
          _rippleController,
        ]),
        builder: (context, child) {
          final orbit = _orbitAnim.value;
          final wave = _voiceController.value;
          final ripple = Curves.easeOut.transform(_rippleController.value);
          final color = _voiceColor;
          final coreSize = _voiceState == FloatingBallState.idle
              ? 112.0
              : 132.0;

          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              ...List.generate(3, (index) {
                final delay = index * 2.09;
                final angle = orbit + delay;
                return Transform.rotate(
                  angle: angle,
                  child: Container(
                    width: 150 + index * 34,
                    height: 150 + index * 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.withValues(alpha: 0.08 + index * 0.045),
                        width: 0.6,
                      ),
                    ),
                  ),
                );
              }),
              if (_voiceState == FloatingBallState.listening) ...[
                _buildExpandingRing(wave, 1.35, SadockTheme.listening),
                _buildExpandingRing(
                  (wave + 0.5) % 1.0,
                  1.15,
                  SadockTheme.thinking,
                ),
              ],
              if (_voiceState == FloatingBallState.speaking) ...[
                _buildExpandingRing(wave, 1.2, SadockTheme.arcReactor),
                _buildExpandingRing(
                  (wave + 0.4) % 1.0,
                  1.0,
                  SadockTheme.thinking,
                ),
              ],
              if (ripple > 0)
                Opacity(
                  opacity: 0.55 * (1 - ripple),
                  child: Container(
                    width: 120 + 120 * ripple,
                    height: 120 + 120 * ripple,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.withValues(alpha: 0.9),
                        width: 1.6,
                      ),
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOut,
                width: coreSize,
                height: coreSize,
                decoration: _buildCoreDecoration(color),
                child: Center(child: _buildCoreInner(wave, color)),
              ),
            ],
          );
        },
      ),
    );
  }

  BoxDecoration _buildCoreDecoration(Color color) {
    return BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      border: Border.all(color: color.withValues(alpha: 0.9), width: 1),
      boxShadow: [
        BoxShadow(
          color: color.withValues(alpha: 0.20),
          blurRadius: 26,
          spreadRadius: 2,
        ),
        BoxShadow(
          color: SadockTheme.thinking.withValues(alpha: 0.10),
          blurRadius: 44,
          spreadRadius: 4,
        ),
      ],
    );
  }

  Widget _buildCoreInner(double wave, Color color) {
    switch (_voiceState) {
      case FloatingBallState.idle:
        return Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: SadockTheme.onAccent,
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: 0.9), blurRadius: 18),
            ],
          ),
        );
      case FloatingBallState.listening:
        return _ListeningOrbit(progress: wave, color: color);
      case FloatingBallState.speaking:
        return WaveformBars(
          progress: wave,
          color: SadockTheme.onAccent,
          bars: 7,
          barWidth: 5,
          maxHeight: 46,
          minHeight: 12,
        );
    }
  }

  Widget _buildExpandingRing(double progress, double scale, Color color) {
    final t = Curves.easeOut.transform(progress);
    final size = 100 + 130 * t * scale;
    return Opacity(
      opacity: (1 - t) * 0.45,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.9), width: 1.4),
        ),
      ),
    );
  }

  Widget _buildPlaybackStrip() {
    final hasError = _voiceError.trim().isNotEmpty;
    final active = _voiceState != FloatingBallState.idle || hasError;
    final color = hasError ? SadockTheme.warning : _voiceColor;

    return AnimatedBuilder(
      animation: _voiceController,
      builder: (context, child) {
        final wave = _voiceController.value;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: active
              ? BoxDecoration(
                  color: SadockTheme.bgOverlay,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: color.withValues(alpha: 0.45),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.12),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ],
                )
              : SadockTheme.glassCard(radius: 14, blur: 8),
          child: Row(
            children: [
              Icon(
                hasError
                    ? Icons.warning_amber_rounded
                    : active
                    ? (_voiceState == FloatingBallState.listening
                          ? Icons.mic
                          : Icons.graphic_eq)
                    : Icons.blur_circular,
                color: hasError
                    ? SadockTheme.warning
                    : active
                    ? color
                    : SadockTheme.textDisabled,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: hasError
                    ? Text(
                        _voiceError,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: SadockTheme.warning,
                          fontSize: 12,
                          letterSpacing: 0,
                        ),
                      )
                    : active && _recognizedText.trim().isNotEmpty
                    ? Text(
                        _recognizedText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: SadockTheme.textPrimary,
                          fontSize: 13,
                          letterSpacing: 0,
                        ),
                      )
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: WaveformBars(
                          progress: wave,
                          color: active ? color : SadockTheme.textDisabled,
                          inputLevel: _voiceState == FloatingBallState.listening
                              ? _voiceService.inputLevel
                              : null,
                          bars: 16,
                          barWidth: 3,
                          maxHeight: 26,
                          minHeight: 5,
                        ),
                      ),
              ),
              if (active && !hasError) ...[
                const SizedBox(width: 10),
                Icon(
                  _voiceState == FloatingBallState.listening
                      ? Icons.hearing
                      : Icons.volume_up,
                  color: SadockTheme.textSecondary,
                  size: 18,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickActions() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _ActionButton(
          key: const Key("voiceAction"),
          icon: _voiceState == FloatingBallState.idle
              ? Icons.mic
              : Icons.stop_rounded,
          label: "对话",
          color: _voiceState == FloatingBallState.idle
              ? SadockTheme.listening
              : SadockTheme.error,
          active: _voiceState != FloatingBallState.idle,
          onTap: _toggleVoice,
        ),
        _ActionButton(
          icon: Icons.auto_awesome,
          label: "记忆",
          color: SadockTheme.thinking,
          onTap: () => _openCollections(0),
        ),
        _ActionButton(
          icon: Icons.checklist,
          label: "任务",
          color: SadockTheme.arcReactor,
          onTap: () => _openCollections(1),
        ),
        _ActionButton(
          icon: Icons.tune_rounded,
          label: "控制台",
          color: SadockTheme.warning,
          onTap: _openControlPanel,
        ),
      ],
    );
  }

  Widget _buildStatusStrip() {
    return AnimatedBuilder(
      animation: _engine,
      builder: (context, child) {
        final connected = _engine.state == SadockConnectionState.connected;
        final color = connected
            ? SadockTheme.arcReactor
            : _engine.state == SadockConnectionState.connecting
            ? SadockTheme.thinking
            : SadockTheme.warning;
        final label = connected
            ? "本地网关在线 · ${_engine.parts.length} Parts"
            : _engine.state == SadockConnectionState.connecting
            ? "正在连接本地网关"
            : "本地网关离线";

        return Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: SadockTheme.glassCard(radius: 10, blur: 6),
          child: Row(
            children: [
              Icon(
                connected ? Icons.hub_outlined : Icons.cloud_off_outlined,
                size: 14,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: SadockTheme.textSecondary,
                    fontSize: 11,
                    letterSpacing: 0,
                  ),
                ),
              ),
              Text(
                _engine.serverUrl.replaceFirst("ws://", ""),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: SadockTheme.textDisabled,
                  fontSize: 10,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ListeningOrbit extends StatelessWidget {
  const _ListeningOrbit({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 92,
      height: 92,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (var index = 0; index < 3; index++)
            Transform.rotate(
              angle: progress * 2 * math.pi + index * 2 * math.pi / 3,
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.8),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: SadockTheme.onAccent,
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.9), blurRadius: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatefulWidget {
  const _ActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool active;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rippleController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void dispose() {
    _rippleController.dispose();
    super.dispose();
  }

  void _handleTap() {
    _rippleController.forward(from: 0);
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedBuilder(
        animation: _rippleController,
        builder: (context, child) {
          final t = Curves.easeOut.transform(_rippleController.value);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 62,
                height: 62,
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    if (_rippleController.value > 0)
                      Opacity(
                        opacity: (1 - t) * 0.7,
                        child: Container(
                          width: 44 + 56 * t,
                          height: 44 + 56 * t,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: widget.color.withValues(alpha: 0.9),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    AnimatedScale(
                      scale: _pressed ? 0.94 : 1,
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOut,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: 50,
                        height: 50,
                        decoration: widget.active
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(15),
                                color: widget.color,
                                border: Border.all(
                                  color: widget.color.withValues(alpha: 0.9),
                                  width: 1.2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: widget.color.withValues(alpha: 0.18),
                                    blurRadius: 10,
                                    spreadRadius: 0,
                                  ),
                                ],
                              )
                            : SadockTheme.glassCard(radius: 15, blur: 10),
                        child: Icon(
                          widget.icon,
                          color: widget.active
                              ? SadockTheme.onAccent
                              : widget.color,
                          size: 22,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Text(
                widget.label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: widget.active
                      ? widget.color
                      : SadockTheme.textSecondary,
                  letterSpacing: 0,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ControlSheet extends StatefulWidget {
  const _ControlSheet({
    required this.engine,
    required this.device,
    required this.onClose,
  });

  final SadockEngine engine;
  final DeviceProfile device;
  final VoidCallback onClose;

  @override
  State<_ControlSheet> createState() => _ControlSheetState();
}

class _ControlSheetState extends State<_ControlSheet> {
  Map<String, String> _preferences = {};
  Map<String, dynamic> _voiceSettings = {};
  List<Map<String, dynamic>> _addresses = [];
  StreamSubscription<Map<String, dynamic>>? _engineSub;
  final TextEditingController _addressLabel = TextEditingController();
  final TextEditingController _addressDetail = TextEditingController();
  String _statusNote = "";
  bool _loading = true;
  double _vadThreshold = 0.08;
  double _endpointMs = 1200;

  SadockEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngineChanged);
    _engineSub = engine.messages.listen(_onEngineMessage);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    engine.removeListener(_onEngineChanged);
    _engineSub?.cancel();
    _addressLabel.dispose();
    _addressDetail.dispose();
    super.dispose();
  }

  void _onEngineChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onEngineMessage(Map<String, dynamic> message) {
    if (!mounted || message["type"] != "part_result") {
      return;
    }
    final name = message["name"];
    if (name == "voice") {
      SadockEventLog.instance.log(
        "home",
        "控制面板收到语音设置",
        data: message,
      );
    }
    if (name == "preferences") {
      final preferences = message["preferences"];
      if (preferences is Map<String, dynamic>) {
        setState(() {
          _preferences = preferences.map(
            (key, value) => MapEntry(key, value.toString()),
          );
          _syncDraftValues();
          _loading = false;
          _statusNote = "";
        });
      }
    } else if (name == "takeout") {
      final addresses = message["addresses"];
      if (addresses is List) {
        setState(() {
          _addresses = addresses.whereType<Map<String, dynamic>>().toList();
        });
      }
      if (message["created"] != null ||
          message["updated"] != null ||
          message["deleted"] != null) {
        _refresh();
      }
    } else if (name == "voice") {
      setState(() {
        _voiceSettings = Map<String, dynamic>.from(message);
      });
    }
  }

  void _syncDraftValues() {
    _vadThreshold =
        double.tryParse(_preferences["vad_threshold"] ?? "") ?? 0.08;
    _endpointMs =
        double.tryParse(_preferences["vad_endpoint_ms"] ?? "") ?? 1200;
  }

  void _refresh() {
    engine.sendPart("preferences", {"action": "get"});
    engine.sendPart("takeout", {"action": "address_list"});
    engine.sendPart("voice", {"action": "settings"});
  }

  bool _boolPreference(String key, {bool fallback = true}) {
    final value = _preferences[key] ?? "";
    if (value.isEmpty) {
      return fallback;
    }
    return value == "1" ||
        value.toLowerCase() == "true" ||
        value.toLowerCase() == "yes";
  }

  void _setPreference(String key, Object value) {
    setState(() => _preferences[key] = value.toString());
    engine.sendPart("preferences", {"action": "set", key: value});
  }

  void _reloadRuntime() {
    setState(() => _statusNote = "正在重载 Parts...");
    engine.sendReload();
    Future<void>.delayed(const Duration(milliseconds: 250), _refresh);
  }

  void _createAddress() {
    final label = _addressLabel.text.trim();
    final detail = _addressDetail.text.trim();
    if (label.isEmpty || detail.isEmpty) {
      setState(() => _statusNote = "请填写地址名称和详细地址");
      return;
    }
    setState(() => _statusNote = "地址已提交，等待本地引擎保存...");
    engine.sendPart("takeout", {
      "action": "address_create",
      "label": label,
      "detail": detail,
      "is_default": _addresses.isEmpty,
    });
    _addressLabel.clear();
    _addressDetail.clear();
  }

  void _setDefaultAddress(Map<String, dynamic> address) {
    final id = address["id"];
    if (id == null) {
      return;
    }
    engine.sendPart("takeout", {
      "action": "address_set_default",
      "address_id": id,
    });
  }

  void _deleteAddress(Map<String, dynamic> address) {
    final id = address["id"];
    if (id == null) {
      return;
    }
    engine.sendPart("takeout", {"action": "address_delete", "address_id": id});
  }

  @override
  Widget build(BuildContext context) {
    final connected = engine.state == SadockConnectionState.connected;
    final color = connected ? SadockTheme.arcReactor : SadockTheme.warning;
    final stateLabel = connected
        ? "本地引擎在线"
        : engine.state == SadockConnectionState.connecting
        ? "正在连接"
        : "本地引擎离线";

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Container(
          margin: const EdgeInsets.all(12),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          decoration: BoxDecoration(
            color: SadockTheme.bgCard,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: SadockTheme.arcReactor.withValues(alpha: 0.25),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0x1A3A3128),
                blurRadius: 18,
                spreadRadius: 0,
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _SheetStatusDot(color: color),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        stateLabel,
                        style: const TextStyle(
                          color: SadockTheme.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: widget.onClose,
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: SadockTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  engine.serverUrl.replaceFirst("ws://", ""),
                  style: const TextStyle(
                    color: SadockTheme.textDisabled,
                    fontSize: 11,
                    letterSpacing: 0,
                  ),
                ),
                if (widget.device.isOnePlusFamily) ...[
                  const SizedBox(height: 8),
                  Text(
                    "OnePlus 悬浮云模式",
                    style: const TextStyle(
                      color: SadockTheme.listening,
                      fontSize: 11,
                      letterSpacing: 0,
                    ),
                  ),
                ],
                if (_statusNote.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _statusNote,
                    style: const TextStyle(
                      color: SadockTheme.thinking,
                      fontSize: 11,
                      letterSpacing: 0,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _SheetSection(
                  title: "Parts",
                  child: _loading
                      ? const Text(
                          "等待 Parts 注册",
                          style: TextStyle(
                            color: SadockTheme.textDisabled,
                            fontSize: 12,
                          ),
                        )
                      : Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: engine.parts
                              .map(
                                (part) => Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: SadockTheme.arcReactor.withValues(
                                      alpha: 0.10,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: SadockTheme.arcReactor.withValues(
                                        alpha: 0.25,
                                      ),
                                      width: 0.6,
                                    ),
                                  ),
                                  child: Text(
                                    part["name"] as String? ?? "part",
                                    style: const TextStyle(
                                      color: SadockTheme.arcReactor,
                                      fontSize: 11,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _SheetAction(
                      icon: Icons.network_ping_rounded,
                      label: "Ping",
                      color: SadockTheme.arcReactor,
                      onTap: () => engine.send({"type": "ping"}),
                    ),
                    _SheetAction(
                      icon: Icons.refresh_rounded,
                      label: "重连",
                      color: SadockTheme.thinking,
                      onTap: () {
                        engine.disconnect();
                        engine.connect();
                      },
                    ),
                    _SheetAction(
                      icon: Icons.cloud_done_outlined,
                      label: "状态",
                      color: SadockTheme.listening,
                      onTap: () => engine.sendState("idle"),
                    ),
                    _SheetAction(
                      icon: Icons.autorenew_rounded,
                      label: "重载",
                      color: SadockTheme.warning,
                      onTap: _reloadRuntime,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _SheetSection(
                  title: "Preferences",
                  child: Column(
                    children: [
                      _SheetSwitch(
                        icon: Icons.notifications_active_outlined,
                        label: "主动提醒",
                        value: _boolPreference("proactive_enabled"),
                        onChanged: (value) => _setPreference(
                          "proactive_enabled",
                          value ? "1" : "0",
                        ),
                      ),
                      _SheetSwitch(
                        icon: Icons.cloud_upload_outlined,
                        label: "云端 ASR 识别",
                        value: _boolPreference("cloud_asr", fallback: false),
                        onChanged: (value) =>
                            _setPreference("cloud_asr", value ? "1" : "0"),
                      ),
                      _SheetSwitch(
                        icon: Icons.verified_user_outlined,
                        label: "高风险操作确认",
                        value: _boolPreference("confirmation_high_risk"),
                        onChanged: (value) => _setPreference(
                          "confirmation_high_risk",
                          value ? "1" : "0",
                        ),
                      ),
                      _SheetSwitch(
                        icon: Icons.privacy_tip_outlined,
                        label: "隐私模式",
                        value: _boolPreference("privacy_mode"),
                        onChanged: (value) =>
                            _setPreference("privacy_mode", value ? "1" : "0"),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SheetSection(
                  title: "Voice",
                  child: Column(
                    children: [
                      _SheetDropdown<String>(
                        icon: Icons.record_voice_over_outlined,
                        label: "ASR",
                        value:
                            _voiceSettings["engine"] as String? ??
                            "faster-whisper",
                        items: const ["faster-whisper", "system"],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _statusNote = "ASR 引擎：$value";
                            });
                          }
                        },
                      ),
                      _SheetDropdown<String>(
                        icon: Icons.graphic_eq_rounded,
                        label: "TTS 音色",
                        value:
                            _preferences["tts_voice"] ?? "zh-CN-XiaoyiNeural",
                        items: const [
                          "zh-CN-XiaoyiNeural",
                          "zh-CN-XiaoxiaoNeural",
                          "zh-CN-YunxiNeural",
                          "zh-CN-YunjianNeural",
                          "zh-CN-YunyangNeural",
                          "zh-CN-YunyeNeural",
                          "zh-CN-liaoning-XiaobeiNeural",
                          "zh-HK-HiuGaaiNeural",
                          "zh-TW-HsiaoChenNeural",
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            _setPreference("tts_voice", value);
                          }
                        },
                      ),
                      _SheetDropdown<String>(
                        icon: Icons.speed_rounded,
                        label: "语速",
                        value: _preferences["tts_rate"] ?? "+0%",
                        items: const ["-50%", "-25%", "+0%", "+25%", "+50%"],
                        onChanged: (value) {
                          if (value != null) {
                            _setPreference("tts_rate", value);
                          }
                        },
                      ),
                      _SheetDropdown<String>(
                        icon: Icons.volume_up_rounded,
                        label: "音量",
                        value: _preferences["tts_volume"] ?? "+0%",
                        items: const ["+0%", "+20%", "+40%", "+60%"],
                        onChanged: (value) {
                          if (value != null) {
                            _setPreference("tts_volume", value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SheetSection(
                  title: "VAD",
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.hearing_rounded,
                            size: 16,
                            color: SadockTheme.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              "灵敏度",
                              style: TextStyle(
                                color: SadockTheme.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Text(
                            _vadThreshold.toStringAsFixed(2),
                            style: const TextStyle(
                              color: SadockTheme.textPrimary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        min: 0.02,
                        max: 0.30,
                        divisions: 28,
                        value: _vadThreshold.clamp(0.02, 0.30).toDouble(),
                        activeColor: SadockTheme.listening,
                        inactiveColor: SadockTheme.bgOverlay,
                        onChanged: (value) {
                          setState(() => _vadThreshold = value);
                        },
                        onChangeEnd: (value) => _setPreference(
                          "vad_threshold",
                          value.toStringAsFixed(2),
                        ),
                      ),
                      Row(
                        children: [
                          const Icon(
                            Icons.timer_outlined,
                            size: 16,
                            color: SadockTheme.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              "端点等待",
                              style: TextStyle(
                                color: SadockTheme.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          Text(
                            "${_endpointMs.round()} ms",
                            style: const TextStyle(
                              color: SadockTheme.textPrimary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        min: 400,
                        max: 3000,
                        divisions: 13,
                        value: _endpointMs.clamp(400, 3000).toDouble(),
                        activeColor: SadockTheme.thinking,
                        inactiveColor: SadockTheme.bgOverlay,
                        onChanged: (value) {
                          setState(() => _endpointMs = value);
                        },
                        onChangeEnd: (value) => _setPreference(
                          "vad_endpoint_ms",
                          value.round().toString(),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SheetSection(
                  title: "外卖地址",
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_addresses.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: Text(
                            "暂无地址，先添加一个",
                            style: TextStyle(
                              color: SadockTheme.textDisabled,
                              fontSize: 12,
                            ),
                          ),
                        )
                      else
                        ..._addresses.map((address) {
                          final isDefault =
                              address["is_default"] == true ||
                              address["is_default"] == 1;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                            decoration: BoxDecoration(
                              color: SadockTheme.bgOverlay.withValues(
                                alpha: 0.6,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isDefault
                                    ? SadockTheme.listening.withValues(
                                        alpha: 0.4,
                                      )
                                    : SadockTheme.arcReactor.withValues(
                                        alpha: 0.16,
                                      ),
                                width: 0.7,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isDefault
                                      ? Icons.home_rounded
                                      : Icons.place_outlined,
                                  size: 18,
                                  color: isDefault
                                      ? SadockTheme.listening
                                      : SadockTheme.textSecondary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        address["label"] as String? ?? "",
                                        style: const TextStyle(
                                          color: SadockTheme.textPrimary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      Text(
                                        address["detail"] as String? ?? "",
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: SadockTheme.textSecondary,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: isDefault ? "默认地址" : "设为默认",
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  icon: Icon(
                                    isDefault
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    color: isDefault
                                        ? SadockTheme.listening
                                        : SadockTheme.textDisabled,
                                  ),
                                  onPressed: isDefault
                                      ? null
                                      : () => _setDefaultAddress(address),
                                ),
                                IconButton(
                                  tooltip: "删除地址",
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 18,
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: SadockTheme.warning,
                                  ),
                                  onPressed: () => _deleteAddress(address),
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _addressLabel,
                        style: const TextStyle(
                          color: SadockTheme.textPrimary,
                          fontSize: 13,
                        ),
                        decoration: const InputDecoration(
                          labelText: "地址名称",
                          labelStyle: TextStyle(
                            color: SadockTheme.textSecondary,
                            fontSize: 12,
                          ),
                          filled: true,
                          fillColor: SadockTheme.bgOverlay,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            borderSide: BorderSide(
                              color: SadockTheme.arcReactor,
                              width: 0.6,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            borderSide: BorderSide(
                              color: SadockTheme.arcReactor,
                              width: 0.6,
                            ),
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _addressDetail,
                        style: const TextStyle(
                          color: SadockTheme.textPrimary,
                          fontSize: 13,
                        ),
                        decoration: const InputDecoration(
                          labelText: "详细地址",
                          labelStyle: TextStyle(
                            color: SadockTheme.textSecondary,
                            fontSize: 12,
                          ),
                          filled: true,
                          fillColor: SadockTheme.bgOverlay,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            borderSide: BorderSide(
                              color: SadockTheme.arcReactor,
                              width: 0.6,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(10)),
                            borderSide: BorderSide(
                              color: SadockTheme.arcReactor,
                              width: 0.6,
                            ),
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _createAddress,
                          icon: const Icon(
                            Icons.add_location_alt_outlined,
                            size: 16,
                          ),
                          label: const Text("新建地址"),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: SadockTheme.arcReactor,
                            side: BorderSide(
                              color: SadockTheme.arcReactor.withValues(
                                alpha: 0.4,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetSection extends StatelessWidget {
  const _SheetSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            color: SadockTheme.arcReactor,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _SheetSwitch extends StatelessWidget {
  const _SheetSwitch({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: SadockTheme.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: SadockTheme.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: SadockTheme.onAccent,
            activeTrackColor: SadockTheme.arcReactor,
            inactiveThumbColor: SadockTheme.textDisabled,
            inactiveTrackColor: SadockTheme.bgOverlay,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _SheetDropdown<T> extends StatelessWidget {
  const _SheetDropdown({
    required this.icon,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final T? value;
  final List<T> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: SadockTheme.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: SadockTheme.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              dropdownColor: SadockTheme.bgCard,
              iconEnabledColor: SadockTheme.arcReactor,
              style: const TextStyle(
                color: SadockTheme.textPrimary,
                fontSize: 11,
              ),
              items: items
                  .map(
                    (item) => DropdownMenuItem<T>(
                      value: item,
                      child: Text(item.toString()),
                    ),
                  )
                  .toList(),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetStatusDot extends StatelessWidget {
  const _SheetStatusDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.6),
            blurRadius: 8,
            spreadRadius: 1,
          ),
        ],
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 104,
        height: 42,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.3), width: 0.8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
