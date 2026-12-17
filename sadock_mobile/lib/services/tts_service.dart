import "dart:async";

import "package:audioplayers/audioplayers.dart";
import "package:flutter/foundation.dart";

import "event_log.dart";

/// Plays Sadock TTS audio served by the local gateway.
///
/// The service accepts either a fully-qualified URL or a server-relative path
/// such as `/audio/tts/tts_123.mp3`. Playback is interruptible so the user can
/// start speaking while Sadock is still talking.
class SadockTtsService extends ChangeNotifier {
  SadockTtsService({String? serverOrigin})
    : _serverOrigin = normalizeOrigin(serverOrigin),
      _player = AudioPlayer() {
    _completeSub = _player.onPlayerComplete.listen((_) => _handleComplete());
  }

  final AudioPlayer _player;
  late final StreamSubscription<void> _completeSub;

  String _serverOrigin;
  bool _speaking = false;
  String _currentText = "";
  String _error = "";
  final List<Map<String, dynamic>> _segmentQueue = [];
  int _segmentIndex = 0;
  bool _segmentMode = false;

  bool get speaking => _speaking;
  String get currentText => _currentText;
  String get error => _error;
  String get serverOrigin => _serverOrigin;

  static String normalizeOrigin(String? origin) {
    final value = origin?.trim() ?? "";
    if (value.isNotEmpty) {
      final uri = Uri.tryParse(value);
      if (uri != null && uri.hasScheme) {
        return uri
            .replace(scheme: "http", path: "", query: null, fragment: null)
            .toString()
            .replaceAll(RegExp(r"/+$"), "");
      }
      return value
          .replaceFirst(RegExp("^wss?://"), "http://")
          .replaceAll(RegExp(r"/+$"), "");
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return "http://10.0.2.2:8765";
    }
    return "http://127.0.0.1:8765";
  }

  void setServerOrigin(String origin) {
    final normalized = normalizeOrigin(origin);
    if (normalized == _serverOrigin) {
      return;
    }
    _serverOrigin = normalized;
    notifyListeners();
  }

  Future<void> play({
    required String text,
    String? audioUrl,
    List<Map<String, dynamic>>? segments,
  }) async {
    SadockEventLog.instance.log(
      "tts",
      "开始播放 TTS",
      data: {
        "text": text,
        "audioUrl": audioUrl,
        "segmentCount": segments?.length ?? 0,
      },
    );
    await _player.stop();
    final trimmed = text.trim();
    _currentText = trimmed;
    if (trimmed.isEmpty) {
      _speaking = false;
      _error = "";
      SadockEventLog.instance.log("tts", "TTS 文本为空，跳过播放");
      notifyListeners();
      return;
    }

    _segmentQueue
      ..clear()
      ..addAll(segments ?? const []);
    _segmentIndex = 0;
    _segmentMode = _segmentQueue.isNotEmpty;

    if (_segmentMode) {
      _currentText = _segmentQueue.first["text"] as String? ?? trimmed;
      if (_playSegment(_segmentIndex)) {
        return;
      }
      _segmentMode = false;
      _segmentQueue.clear();
    }

    final url = _resolveAudioUrl(audioUrl);
    if (url == null) {
      _speaking = false;
      _error = "TTS audio unavailable";
      SadockEventLog.instance.log(
        "tts",
        "TTS 音频地址为空",
        data: {"audioUrl": audioUrl},
      );
      notifyListeners();
      return;
    }

    _speaking = true;
    _error = "";
    notifyListeners();
    try {
      await _player.play(UrlSource(url));
      SadockEventLog.instance.log(
        "tts",
        "TTS 播放已开始",
        data: {"audioUrl": url},
      );
    } catch (error) {
      _speaking = false;
      _error = "TTS playback failed";
      SadockEventLog.instance.log(
        "tts",
        "TTS 播放失败",
        data: {"audioUrl": url, "error": error.toString()},
      );
      notifyListeners();
    }
  }

  bool _playSegment(int index) {
    if (index < 0 || index >= _segmentQueue.length) {
      return false;
    }
    final segment = _segmentQueue[index];
    final url = _resolveAudioUrl(segment["audio_url"] as String?);
    if (url == null) {
      return false;
    }
    _currentText = segment["text"] as String? ?? _currentText;
    _speaking = true;
    _error = "";
    notifyListeners();
    unawaited(_player.play(UrlSource(url)));
    SadockEventLog.instance.log(
      "tts",
      "TTS 分段播放开始",
      data: {"index": index, "audioUrl": url},
    );
    return true;
  }

  Future<void> stop() async {
    SadockEventLog.instance.log("tts", "停止 TTS 播放");
    try {
      await _player.stop();
    } catch (_) {
      // Ignore stop failures; the player will settle on the next play.
    }
    final changed = _speaking || _error.isNotEmpty;
    _speaking = false;
    _error = "";
    if (changed) {
      notifyListeners();
    }
  }

  String? _resolveAudioUrl(String? audioUrl) {
    final value = audioUrl?.trim() ?? "";
    if (value.isEmpty) {
      return null;
    }
    if (value.startsWith("http://") || value.startsWith("https://")) {
      return value;
    }
    if (value.startsWith("/")) {
      return "$_serverOrigin$value";
    }
    return value;
  }

  void _handleComplete() {
    if (!_speaking) {
      return;
    }
    SadockEventLog.instance.log("tts", "TTS 播放完成");
    if (_segmentMode) {
      _segmentIndex++;
      if (_playSegment(_segmentIndex)) {
        return;
      }
      _segmentMode = false;
      _segmentQueue.clear();
    }
    _speaking = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _completeSub.cancel();
    _player.dispose();
    super.dispose();
  }
}
