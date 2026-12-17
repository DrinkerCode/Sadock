import "dart:async";
import "dart:math" as math;
import "dart:typed_data";

import "package:flutter/foundation.dart";
import "package:record/record.dart";
import "package:speech_to_text/speech_recognition_error.dart";
import "package:speech_to_text/speech_to_text.dart" as stt;

import "event_log.dart";

/// Real microphone service with two modes.
///
/// Primary mode streams PCM16 audio to the local gateway over WebSocket so
/// faster-whisper can transcribe it. If streaming is unavailable, the service
/// falls back to the platform speech recognizer.
class SadockVoiceService extends ChangeNotifier {
  SadockVoiceService();

  final stt.SpeechToText _speech = stt.SpeechToText();
  final BytesBuilder _audioBuffer = BytesBuilder();

  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _streamSub;
  Timer? _soundTimer;
  Timer? _amplitudeTimer;
  ValueChanged<Uint8List>? _audioChunkCallback;
  Completer<void>? _firstChunkCompleter;

  bool _initialized = false;
  bool _useStreamMode = false;
  bool _listening = false;
  bool _streaming = false;
  bool _micDenied = false;
  bool _soundActive = false;
  int _chunkCount = 0;
  int _chunkBytesSinceLog = 0;
  String _partialText = "";
  String _lastText = "";
  String _lastError = "";
  String _localeId = "";
  double _soundLevel = 0;
  double _pulseLevel = 0;
  double _pulsePhase = 0;

  static bool get isSupportedOnPlatform {
    if (kIsWeb) {
      return true;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return true;
      default:
        return false;
    }
  }

  bool get initialized => _initialized;
  bool get listening => _listening;
  bool get streaming => _streaming;
  bool get micDenied => _micDenied;
  bool get soundActive => _soundActive;
  String get partialText => _partialText;
  String get lastText => _lastText;
  String get lastError => _lastError;
  String get localeId => _localeId;
  double get soundLevel => _soundLevel;

  /// Unified microphone level used by waveform animations.
  double get inputLevel {
    final raw = _normalizedSoundLevel;
    return (raw + _pulseLevel * 0.24).clamp(0.0, 1.0).toDouble();
  }

  double get _normalizedSoundLevel {
    if (_useStreamMode) {
      if (_soundLevel >= -1) {
        return 1;
      }
      if (_soundLevel <= -45) {
        return 0;
      }
      return ((_soundLevel + 45) / 45).clamp(0.0, 1.0).toDouble();
    }
    if (_soundLevel <= 0) {
      return 0;
    }
    if (_soundLevel > 1) {
      return ((_soundLevel + 45) / 45).clamp(0.0, 1.0).toDouble();
    }
    return _soundLevel.clamp(0.0, 1.0).toDouble();
  }

  String get _unavailableMessage {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
        return "Windows 语音识别不可用，请检查系统麦克风权限";
      case TargetPlatform.android:
        return "语音识别不可用，请检查麦克风权限和 Google 语音服务";
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return "语音识别不可用，请检查麦克风与语音识别权限";
      default:
        return "浏览器未授权麦克风或当前浏览器不支持语音识别";
    }
  }

  String get _deniedMessage {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      return "系统未允许访问麦克风，请检查 Windows 隐私设置";
    }
    return "麦克风权限被拒绝，请在系统设置中开启";
  }

  Future<bool> initialize() async {
    if (_initialized) {
      SadockEventLog.instance.log(
        "voice",
        "语音服务已初始化",
        data: {"mode": _useStreamMode ? "stream" : "speech"},
      );
      return true;
    }
    if (!isSupportedOnPlatform) {
      _lastError = "当前平台不支持语音识别";
      SadockEventLog.instance.log(
        "voice",
        "当前平台不支持语音识别",
        data: {"platform": defaultTargetPlatform.name},
      );
      notifyListeners();
      return false;
    }

    // 文档约定以服务器 faster-whisper 为主，系统 SAPI 仅作兜底。
    if (await _tryInitializeStream()) {
      _initialized = true;
      _useStreamMode = true;
      _lastError = "";
      SadockEventLog.instance.log("voice", "麦克风流式采集模式就绪");
      notifyListeners();
      return true;
    }

    return _initializeSpeechFallback();
  }

  Future<bool> _tryInitializeStream() async {
    try {
      SadockEventLog.instance.log("voice", "初始化麦克风流式采集");
      final recorder = AudioRecorder();
      final allowed = await recorder.hasPermission(request: true);
      if (!allowed) {
        _micDenied = true;
        _lastError = _deniedMessage;
        SadockEventLog.instance.log(
          "voice",
          "麦克风权限被拒绝",
          data: {"platform": defaultTargetPlatform.name},
        );
        await recorder.dispose();
        return false;
      }
      _recorder = recorder;
      return true;
    } catch (error) {
      SadockEventLog.instance.log(
        "voice",
        "麦克风流式采集初始化失败",
        data: {"error": error.toString()},
      );
      _recorder = null;
      return false;
    }
  }

  Future<bool> _initializeSpeechFallback() async {
    try {
      SadockEventLog.instance.log("voice", "初始化系统语音识别兜底");
      final ok = await _speech.initialize(
        onStatus: _handleStatus,
        onError: _handleSpeechError,
        debugLogging: false,
        options: [stt.SpeechToText.androidNoBluetooth],
      );
      if (ok) {
        _initialized = true;
        _useStreamMode = false;
        _lastError = "";
        await _resolveLocale();
        SadockEventLog.instance.log(
          "voice",
          "系统语音识别就绪",
          data: {"locale": _localeId},
        );
      } else {
        await _applyInitializeFailure();
      }
      notifyListeners();
      return ok;
    } catch (error) {
      SadockEventLog.instance.log(
        "voice",
        "系统语音识别初始化失败",
        data: {"error": error.toString()},
      );
      await _applyInitializeFailure();
      notifyListeners();
      return false;
    }
  }

  Future<void> _applyInitializeFailure() async {
    final speechError = _speech.lastError?.errorMsg.toLowerCase() ?? "";
    if (speechError.contains("permission") || speechError.contains("denied")) {
      _micDenied = true;
      _lastError = _deniedMessage;
      return;
    }
    final hasMic = await _speech.hasPermission;
    if (!hasMic) {
      _micDenied = true;
      _lastError = _deniedMessage;
      return;
    }
    _lastError = _unavailableMessage;
  }

  Future<void> _resolveLocale() async {
    try {
      final locales = await _speech.locales();
      if (locales.isEmpty) {
        return;
      }
      final uiLocale = PlatformDispatcher.instance.locale;
      final wantsChinese = uiLocale.languageCode == "zh" ||
          uiLocale.languageCode == "cmn" ||
          uiLocale.languageCode == "yue";
      final preferred = locales
          .where(
            (item) {
              final id = item.localeId.toLowerCase();
              if (wantsChinese) {
                return id.startsWith("zh-") ||
                    id.startsWith("zh_") ||
                    id.startsWith("cmn") ||
                    id.startsWith("yue");
              }
              return uiLocale.countryCode != null &&
                  id.startsWith(
                    "${uiLocale.languageCode}-${uiLocale.countryCode}".toLowerCase(),
                  );
            },
          )
          .toList();
      final match = preferred.isNotEmpty ? preferred.first : locales.first;
      _localeId = match.localeId;
    } catch (_) {
      _localeId = "";
    }
  }

  void _handleStatus(String status) {
    SadockEventLog.instance.log(
      "voice",
      "系统语音状态变化",
      data: {"status": status, "streamMode": _useStreamMode},
    );
    if (status == stt.SpeechToText.listeningStatus) {
      _listening = true;
    } else if (status == stt.SpeechToText.notListeningStatus ||
        status == stt.SpeechToText.doneStatus) {
      _listening = false;
      _markSoundInactive();
    }
    notifyListeners();
  }

  void _handleSpeechError(SpeechRecognitionError error) {
    _lastError = error.errorMsg;
    SadockEventLog.instance.log(
      "voice",
      "系统语音识别错误",
      data: {
        "error": error.errorMsg,
        "permanent": error.permanent,
        "streamMode": _useStreamMode,
      },
    );
    final lower = error.errorMsg.toLowerCase();
    if (lower.contains("permission") || lower.contains("denied")) {
      _micDenied = true;
      _lastError = _deniedMessage;
    }
    if (error.permanent) {
      _listening = false;
      _markSoundInactive();
    }
    notifyListeners();
  }

  Future<bool> start({
    required ValueChanged<String> onResult,
    ValueChanged<String>? onPartial,
    ValueChanged<Uint8List>? onAudioChunk,
    Duration listenFor = const Duration(seconds: 30),
    Duration pauseFor = const Duration(seconds: 2),
  }) async {
    if (!_initialized) {
      SadockEventLog.instance.log("voice", "启动失败：语音服务未初始化");
      return false;
    }
    _resetSession();
    _audioChunkCallback = onAudioChunk;
    SadockEventLog.instance.log(
      "voice",
      "开始语音会话",
      data: {
        "mode": _useStreamMode ? "stream" : "speech",
        "listenFor": listenFor.inSeconds,
        "pauseFor": pauseFor.inSeconds,
      },
    );

    if (_useStreamMode && _recorder != null) {
      final streamStarted = await _startStream();
      if (streamStarted) {
        _listening = true;
        SadockEventLog.instance.log("voice", "麦克风流式采集已启动");
        notifyListeners();
        return true;
      }
      SadockEventLog.instance.log(
        "voice",
        "流式采集失败，尝试系统识别兜底",
      );
      await _disposeRecorder();
      final fallbackOk = await _initializeSpeechFallback();
      if (!fallbackOk) {
        return false;
      }
    }

    final started = await _startSpeech(
      onResult: onResult,
      onPartial: onPartial,
      listenFor: listenFor,
      pauseFor: pauseFor,
    );
    SadockEventLog.instance.log(
      "voice",
      started ? "系统语音识别已启动" : "系统语音识别启动失败",
      data: {"error": started ? "" : _lastError},
    );
    return started;
  }

  Future<bool> _startStream() async {
    try {
      _firstChunkCompleter = Completer<void>();
      _chunkCount = 0;
      _chunkBytesSinceLog = 0;
      const config = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
      );
      SadockEventLog.instance.log(
        "voice",
        "打开麦克风流",
        data: {"sampleRate": 16000, "channels": 1, "encoder": "pcm16"},
      );
      final stream = await _recorder!.startStream(config);
      _streamSub = stream.listen(
        _handleStreamChunk,
        onError: (Object error) {
          SadockEventLog.instance.log(
            "voice",
            "麦克风流错误",
            data: {"error": error.toString()},
          );
          _streaming = false;
          _listening = false;
          _markSoundInactive();
          notifyListeners();
        },
        onDone: () {
          SadockEventLog.instance.log(
            "voice",
            "麦克风流已结束",
            data: {"chunks": _chunkCount},
          );
          _streaming = false;
          _markSoundInactive();
          notifyListeners();
        },
        cancelOnError: true,
      );
      _streaming = true;
      _startAmplitudeTimer();
      try {
        await _firstChunkCompleter!.future.timeout(
          const Duration(seconds: 4),
        );
      } on TimeoutException {
        if (!_firstChunkCompleter!.isCompleted) {
          _firstChunkCompleter!.complete();
        }
        SadockEventLog.instance.log(
          "voice",
          "4 秒内未收到音频数据，判定麦克风不可用",
        );
        try {
          await _recorder?.cancel();
        } catch (_) {
          // Ignore cleanup errors; the caller will dispose the recorder.
        }
        _streaming = false;
        notifyListeners();
        return false;
      }
      SadockEventLog.instance.log(
        "voice",
        "麦克风已回传音频数据",
        data: {"chunks": _chunkCount},
      );
      return true;
    } catch (error) {
      SadockEventLog.instance.log(
        "voice",
        "麦克风流式启动失败",
        data: {"error": error.toString()},
      );
      _streaming = false;
      _lastError = "麦克风流式采集不可用，已切换到系统识别";
      notifyListeners();
      return false;
    }
  }

  void _handleStreamChunk(Uint8List chunk) {
    if (chunk.isEmpty) {
      return;
    }
    _chunkCount++;
    _chunkBytesSinceLog += chunk.length;
    if (_chunkCount == 1) {
      SadockEventLog.instance.log(
        "voice",
        "收到第一帧音频",
        data: {"bytes": chunk.length},
      );
    }
    if (_chunkBytesSinceLog >= 512 * 1024) {
      SadockEventLog.instance.log(
        "voice",
        "音频持续流入",
        data: {
          "chunks": _chunkCount,
          "bytesSinceLog": _chunkBytesSinceLog,
        },
      );
      _chunkBytesSinceLog = 0;
    }
    if (!_firstChunkCompleter!.isCompleted) {
      _firstChunkCompleter!.complete();
    }
    _audioBuffer.add(chunk);
    _pulseLevel = 0.7 + math.sin(_pulsePhase) * 0.3;
    _pulsePhase += 0.18;
    if (_audioBuffer.length >= 3200) {
      _flushAudioChunk();
    }
  }

  void _flushAudioChunk() {
    final callback = _audioChunkCallback;
    if (callback == null || _audioBuffer.isEmpty) {
      return;
    }
    final bytes = _audioBuffer.takeBytes();
    if (bytes.isNotEmpty) {
      callback(bytes);
    }
  }

  void _startAmplitudeTimer() {
    _amplitudeTimer?.cancel();
    _amplitudeTimer = Timer.periodic(const Duration(milliseconds: 160), (
      _,
    ) async {
      if (!_streaming) {
        return;
      }
      try {
        final amplitude = await _recorder?.getAmplitude();
        if (amplitude == null) {
          return;
        }
        _soundLevel = amplitude.current;
        if (_soundLevel > -40) {
          _markSoundActive();
        } else if (_soundLevel < -52) {
          _markSoundInactive();
        }
        notifyListeners();
      } catch (_) {
        // Amplitude is best-effort; audio streaming continues.
      }
    });
  }

  Future<bool> _startSpeech({
    required ValueChanged<String> onResult,
    ValueChanged<String>? onPartial,
    required Duration listenFor,
    required Duration pauseFor,
  }) async {
    try {
      await _speech.listen(
      onResult: (result) {
          final text = result.recognizedWords;
          _partialText = text;
          if (result.finalResult) {
            _lastText = text;
            _listening = false;
            _markSoundInactive();
            SadockEventLog.instance.log(
              "voice",
              "系统识别最终结果",
              data: {"text": text, "confidence": result.confidence},
            );
            onResult(text);
          } else {
            SadockEventLog.instance.log(
              "voice",
              "系统识别临时结果",
              data: {"text": text, "confidence": result.confidence},
            );
            onPartial?.call(text);
          }
          notifyListeners();
        },
        onSoundLevelChange: (level) {
          _soundLevel = level;
          if (level > 0.03) {
            _markSoundActive();
          }
          notifyListeners();
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          localeId: _localeId.isEmpty ? null : _localeId,
          listenFor: listenFor,
          pauseFor: pauseFor,
        ),
      );
      final started = await _waitForListening();
      if (!started) {
        _listening = false;
        _markSoundInactive();
        if (_lastError.isEmpty) {
          _lastError = "语音识别没有启动，请重试";
        }
        SadockEventLog.instance.log(
          "voice",
          "系统语音识别未启动",
          data: {"error": _lastError},
        );
        notifyListeners();
        return false;
      }
      _listening = true;
      SadockEventLog.instance.log(
        "voice",
        "系统语音识别已启动",
        data: {"locale": _localeId},
      );
      notifyListeners();
      return true;
    } catch (error) {
      _listening = false;
      _markSoundInactive();
      if (_lastError.isEmpty) {
        _lastError = "语音识别启动失败";
      }
      SadockEventLog.instance.log(
        "voice",
        "系统语音识别启动异常",
        data: {"error": error.toString(), "lastError": _lastError},
      );
      notifyListeners();
      return false;
    }
  }

  Future<bool> _waitForListening() async {
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (DateTime.now().isBefore(deadline)) {
      if (_speech.isListening) {
        return true;
      }
      if (_speech.hasError || _lastError.isNotEmpty) {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    return false;
  }

  void _markSoundActive() {
    _soundActive = true;
    _soundTimer?.cancel();
    _soundTimer = Timer(const Duration(milliseconds: 900), () {
      _soundActive = false;
      notifyListeners();
    });
  }

  void _markSoundInactive() {
    _soundActive = false;
    _soundTimer?.cancel();
  }

  Future<String?> stop() async {
    if (_useStreamMode && _streaming) {
      _flushAudioChunk();
      SadockEventLog.instance.log(
        "voice",
        "停止语音采集",
        data: {"mode": "stream", "chunks": _chunkCount},
      );
      try {
        await _recorder?.stop();
      } catch (error) {
        SadockEventLog.instance.log(
          "voice",
          "停止录音器异常",
          data: {"error": error.toString()},
        );
        // Ignore stop failures; stream teardown still runs below.
      }
      await _stopStreamState();
      notifyListeners();
      return null;
    }

    try {
      if (_initialized && _listening) {
        await _speech.stop();
      }
      _listening = false;
      _markSoundInactive();
      final text = _lastText.isNotEmpty ? _lastText : _partialText;
      SadockEventLog.instance.log(
        "voice",
        "停止系统语音识别",
        data: {"text": text},
      );
      notifyListeners();
      return text.trim().isEmpty ? null : text.trim();
    } catch (error) {
      SadockEventLog.instance.log(
        "voice",
        "停止系统语音识别异常",
        data: {"error": error.toString()},
      );
      _listening = false;
      _markSoundInactive();
      notifyListeners();
      return null;
    }
  }

  Future<void> cancel() async {
    if (_useStreamMode && _streaming) {
      _flushAudioChunk();
      SadockEventLog.instance.log(
        "voice",
        "取消语音采集",
        data: {"mode": "stream", "chunks": _chunkCount},
      );
      try {
        await _recorder?.cancel();
      } catch (error) {
        SadockEventLog.instance.log(
          "voice",
          "取消录音器异常",
          data: {"error": error.toString()},
        );
        // Ignore cancel failures; stream teardown still runs below.
      }
      await _stopStreamState();
      notifyListeners();
      return;
    }
    try {
      if (_initialized && _listening) {
        await _speech.cancel();
      }
    } catch (error) {
      SadockEventLog.instance.log(
        "voice",
        "取消系统语音识别异常",
        data: {"error": error.toString()},
      );
      // Ignore cancel failures; the system timeout will settle the session.
    } finally {
      _listening = false;
      _markSoundInactive();
      SadockEventLog.instance.log(
        "voice",
        "语音会话已取消",
        data: {"mode": _useStreamMode ? "stream" : "speech"},
      );
      notifyListeners();
    }
  }

  Future<void> _stopStreamState() async {
    _flushAudioChunk();
    _streaming = false;
    _listening = false;
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    _markSoundInactive();
    await _streamSub?.cancel();
    _streamSub = null;
    _audioChunkCallback = null;
  }

  /// Flushes any buffered microphone bytes to the active stream callback.
  void flushAudioChunk() {
    _flushAudioChunk();
  }

  Future<void> _disposeRecorder() async {
    _audioBuffer.clear();
    _streaming = false;
    _listening = false;
    _amplitudeTimer?.cancel();
    _amplitudeTimer = null;
    await _streamSub?.cancel();
    _streamSub = null;
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      try {
        await recorder.dispose();
      } catch (_) {
        // Dispose is best-effort.
      }
    }
  }

  void _resetSession() {
    _audioBuffer.clear();
    _partialText = "";
    _lastText = "";
    _lastError = "";
    _chunkCount = 0;
    _chunkBytesSinceLog = 0;
    _firstChunkCompleter = null;
    _soundLevel = 0;
    _pulseLevel = 0;
    _soundActive = false;
    _streaming = false;
    _soundTimer?.cancel();
    _amplitudeTimer?.cancel();
    _listening = false;
  }

  @override
  void dispose() {
    _soundTimer?.cancel();
    _amplitudeTimer?.cancel();
    _audioChunkCallback = null;
    if (_useStreamMode && _recorder != null) {
      unawaited(_disposeRecorder());
    } else if (_initialized && _listening) {
      unawaited(_speech.cancel());
    }
    super.dispose();
  }
}
