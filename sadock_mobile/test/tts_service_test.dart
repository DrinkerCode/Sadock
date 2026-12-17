import 'package:flutter_test/flutter_test.dart';

import 'package:sadock_mobile/services/tts_service.dart';

void main() {
  test('normalizes websocket server origins for TTS audio URLs', () {
    expect(
      SadockTtsService.normalizeOrigin('ws://127.0.0.1:8765/ws'),
      'http://127.0.0.1:8765',
    );
    expect(
      SadockTtsService.normalizeOrigin('ws://192.168.1.8:8765/ws'),
      'http://192.168.1.8:8765',
    );
  });
}
