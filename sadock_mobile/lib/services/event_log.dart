import "dart:async";

import "package:flutter/foundation.dart";

/// Lightweight in-memory event log shared by the mobile client.
///
/// Entries are also printed with `debugPrint` so `flutter run` shows the full
/// voice, WebSocket, and AI lifecycle in one place.
class SadockEventLog {
  SadockEventLog._();

  static final SadockEventLog instance = SadockEventLog._();

  static const int _maxEntries = 600;

  final List<Map<String, dynamic>> _entries = [];
  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get entries => _controller.stream;
  List<Map<String, dynamic>> get recent => List.unmodifiable(_entries);

  void log(
    String category,
    String message, {
    Map<String, dynamic>? data,
  }) {
    final entry = <String, dynamic>{
      "time": DateTime.now().toIso8601String(),
      "category": category,
      "message": message,
      "data": data ?? const <String, dynamic>{},
    };
    _entries.add(entry);
    if (_entries.length > _maxEntries) {
      _entries.removeAt(0);
    }
    _controller.add(entry);
    final detail = data == null || data.isEmpty
        ? ""
        : " $data";
    debugPrint("[sadock:$category] $message$detail");
  }

  void dispose() {
    _controller.close();
  }
}
