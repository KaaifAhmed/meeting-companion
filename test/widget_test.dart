import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_companion/screens/home_screen.dart';
import 'package:meeting_companion/services/audio_recorder_service.dart';
import 'package:meeting_companion/services/llm_service.dart';
import 'package:meeting_companion/services/stt_service.dart';

void main() {
  testWidgets('Full mock flow reaches COMPLETED and shows structured MoM cards',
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

    expect(find.text('Start Recording'), findsOneWidget);

    await tester.tap(find.text('Start Recording'));
    await tester.pump();
    expect(find.text('Stop & Generate'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);

    await tester.tap(find.text('Stop & Generate'));
    await tester.pumpAndSettle();

    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('Decisions'), findsOneWidget);
    expect(find.text('Action Items'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Export .md'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Unassigned'), findsOneWidget);
    expect(find.text('TBD'), findsOneWidget);
  });

  testWidgets('Error state recovers cleanly on Retry Step', (tester) async {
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

    await tester.tap(find.text('Start Recording'));
    await tester.pump();
    await tester.tap(find.text('Stop & Generate'));
    await tester.pumpAndSettle();

    expect(find.text('Transcription failed'), findsOneWidget);
    expect(find.text('Retry Step'), findsOneWidget);
    expect(find.textContaining('Mock STT error'), findsOneWidget);

    stt.shouldFail = false;
    await tester.tap(find.text('Retry Step'));
    await tester.pumpAndSettle();

    expect(find.text('Summary'), findsOneWidget);
  });
}
