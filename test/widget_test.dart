import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_companion/screens/home_screen.dart';
import 'package:meeting_companion/services/audio_recorder_service.dart';
import 'package:meeting_companion/services/llm_service.dart';
import 'package:meeting_companion/services/stt_service.dart';

void main() {
  testWidgets('Full mock flow reaches COMPLETED and shows Markdown MoM',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          audioRecorder: MockAudioRecorderService(),
          sttProvider: MockSttProvider(delay: Duration.zero),
          llmProvider: MockLlmProvider(delay: Duration.zero),
        ),
      ),
    );

    expect(find.text('Record'), findsOneWidget);

    await tester.tap(find.text('Record'));
    await tester.pump();
    expect(find.text('RECORDING'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);

    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();

    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Export .md'), findsOneWidget);
    expect(find.text('New Recording'), findsOneWidget);
    expect(find.textContaining('# Minutes of Meeting'), findsOneWidget);
    expect(find.textContaining('Unassigned'), findsOneWidget);
    expect(find.textContaining('TBD'), findsOneWidget);
  });

  testWidgets('Error state recovers cleanly on Retry', (tester) async {
    final stt = MockSttProvider(shouldFail: true, delay: Duration.zero);
    final llm = MockLlmProvider(delay: Duration.zero);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          audioRecorder: MockAudioRecorderService(),
          sttProvider: stt,
          llmProvider: llm,
        ),
      ),
    );

    await tester.tap(find.text('Record'));
    await tester.pump();
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('Mock STT error'), findsOneWidget);

    stt.shouldFail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.textContaining('# Minutes of Meeting'), findsOneWidget);
  });
}
