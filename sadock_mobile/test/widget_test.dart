import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sadock_mobile/main.dart';

void main() {
  testWidgets('home screen voice controls switch through states', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const SadockApp(enableNetwork: false, enableVoice: false),
    );

    expect(find.text('对话'), findsOneWidget);

    await tester.tap(find.byKey(const Key('voiceAction')));
    await tester.pump();

    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
    expect(find.byIcon(Icons.hearing), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 3000));
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
    expect(find.byIcon(Icons.volume_up), findsOneWidget);
  });

  testWidgets('home opens collections screen with memory task reminder tabs', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const SadockApp(enableNetwork: false, enableVoice: false),
    );

    await tester.tap(find.text('记忆'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('萨多克档案'), findsOneWidget);
    expect(find.text('记忆'), findsOneWidget);
    expect(find.text('任务'), findsOneWidget);
    expect(find.text('提醒'), findsOneWidget);
    expect(find.text('本地网关未连接'), findsOneWidget);
  });
}
