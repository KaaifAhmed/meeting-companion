import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_companion/core/llm/local_llm_adapter.dart';
import 'package:meeting_companion/core/llm/method_channel_llm_adapter.dart';
import 'package:meeting_companion/core/models/mom_report.dart';
import 'package:meeting_companion/core/models/utterance.dart';
import 'package:meeting_companion/core/mom/mom_json_validator.dart';
import 'package:meeting_companion/core/mom/mom_pipeline.dart';
import 'package:meeting_companion/core/mom/mom_prompt_builder.dart';
import 'package:meeting_companion/core/mom/transcript_chunker.dart';

import '../test-utterance.dart' as fixtures;

class FakeLocalLlmAdapter implements LocalLlmAdapter {
  bool _loaded = false;
  final List<String> receivedPrompts = [];
  final String Function(String prompt, int callIndex) responder;
  int _callCount = 0;

  FakeLocalLlmAdapter({required this.responder});

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> loadModel({
    required String modelPath,
    required int maxNumTokens,
    double temperature = 0.0,
  }) async {
    _loaded = true;
  }

  @override
  Future<String> generate(String prompt) async {
    if (!_loaded) {
      throw StateError('Model not loaded');
    }
    receivedPrompts.add(prompt);
    return responder(prompt, _callCount++);
  }

  @override
  Future<void> unloadModel() async {
    _loaded = false;
  }
}

List<Utterance> _convertFixtures(List<fixtures.Utterance> items) {
  return items
      .map((u) => Utterance(speaker: u.speaker, text: u.text))
      .toList(growable: false);
}

void main() {
  final underCutoff = _convertFixtures(fixtures.kUnderCutoffTranscript);
  final overCutoff = _convertFixtures(fixtures.kOverCutoffTranscript);

  group('TranscriptChunker', () {
    test('keeps under-cutoff bilingual transcript in a single pass', () {
      const chunker = TranscriptChunker(maxCharsPerChunk: 5000);
      final chunks = chunker.chunk(underCutoff);
      expect(chunks, hasLength(1));
      expect(chunks.first, hasLength(underCutoff.length));
    });

    test('splits over-cutoff bilingual transcript on utterance boundaries', () {
      const chunker = TranscriptChunker(maxCharsPerChunk: 2000);
      final chunks = chunker.chunk(overCutoff);
      expect(chunks.length, greaterThan(1));

      final flattened = chunks.expand((c) => c).toList();
      expect(flattened, equals(overCutoff));
    });
  });

  group('MomPromptBuilder', () {
    test('includes bilingual grounding rules and default fallbacks', () {
      const builder = MomPromptBuilder();
      final prompt = builder.buildPrompt(underCutoff.take(3).toList());

      expect(prompt, contains('Unassigned'));
      expect(prompt, contains('TBD'));
      expect(prompt, contains('Roman Urdu'));
      expect(prompt, contains('Speaker 1:'));
      expect(prompt, isNot(contains('NOTE: This is chunk')));
    });

    test('adds chunk context note when totalChunks > 1', () {
      const builder = MomPromptBuilder();
      final prompt = builder.buildPrompt(
        underCutoff.take(2).toList(),
        chunkIndex: 1,
        totalChunks: 3,
      );

      expect(prompt, contains('chunk 2 of 3'));
    });
  });

  group('MomJsonValidator', () {
    const validator = MomJsonValidator();

    test('parses fenced JSON and normalizes missing owners/dates', () {
      final raw = '''
```json
${jsonEncode({
        'summary': 'Sprint sync covered iOS promo code bug and dark mode delay.',
        'decisions': ['Skip Redis retry queue; log failed webhooks to Sentry.'],
        'action_items': [
          {
            'task': 'Run staging DB cleanup script',
            'owner': 'Unnamed',
            'due': null,
          },
          {
            'task': 'Change invoice PDF font to Inter',
            'owner': 'Usman',
            'due': 'not confirmed',
          },
        ],
      })}
```
''';

      final result = validator.parseAndValidate(raw);
      expect(result.isValidJson, isTrue);
      expect(result.report.decisions, hasLength(1));
      expect(result.report.actionItems, hasLength(2));
      expect(result.report.actionItems[0].owner, ActionItem.defaultOwner);
      expect(result.report.actionItems[0].due, ActionItem.defaultDue);
      expect(result.report.actionItems[1].owner, 'Usman');
      expect(result.report.actionItems[1].due, ActionItem.defaultDue);
    });

    test('falls back gracefully on malformed JSON', () {
      final result = validator.parseAndValidate('not valid json {broken');
      expect(result.isValidJson, isFalse);
      expect(result.warnings, isNotEmpty);
      expect(result.report.summary, contains('not valid json'));
    });

    test('merges and deduplicates chunk reports', () {
      const reportA = MomReport(
        summary: 'Covered mobile crashes.',
        decisions: ['Hybrid SMS routing (+92 via VeevoTech, international via Twilio).'],
        actionItems: [
          ActionItem(task: 'Fix Android 11 PDF OOM crash', owner: 'Hamza', due: 'Thursday'),
        ],
      );
      const reportB = MomReport(
        summary: 'Covered AWS RDS costs.',
        decisions: [
          'hybrid sms routing (+92 via veevotech, international via twilio).',
          'Keep production RDS snapshot retention at 30 days.',
        ],
        actionItems: [
          ActionItem(task: 'Fix Android 11 PDF OOM crash', owner: 'Hamza', due: 'Thursday'),
          ActionItem(task: 'Delete staging read-replica', owner: 'Unassigned', due: 'Today'),
        ],
      );

      final merged = validator.merge([reportA, reportB]);
      expect(merged.summary, 'Covered mobile crashes. Covered AWS RDS costs.');
      expect(merged.decisions, hasLength(2));
      expect(merged.actionItems, hasLength(2));
    });
  });

  group('MomPipeline', () {
    test('runs single-pass for under-cutoff transcript', () async {
      final adapter = FakeLocalLlmAdapter(
        responder: (_, _) => jsonEncode({
          'summary': 'Sprint sync covered bug fixes and dark mode timeline.',
          'decisions': ['Push dark mode to next Wednesday.'],
          'action_items': [
            {
              'task': 'Review iOS promo code PR',
              'owner': 'Saad',
              'due': 'Tomorrow 11 AM',
            },
          ],
        }),
      );
      await adapter.loadModel(modelPath: 'dummy.litertlm', maxNumTokens: 2048);

      final pipeline = MomPipeline(
        llmAdapter: adapter,
        chunker: const TranscriptChunker(maxCharsPerChunk: 5000),
      );

      final result = await pipeline.generateMom(underCutoff);
      expect(result.chunkCount, 1);
      expect(result.allChunksValidJson, isTrue);
      expect(adapter.receivedPrompts, hasLength(1));
      expect(result.report.toMarkdown(), contains('# Minutes of Meeting'));
      expect(result.report.toMarkdown(), contains('Saad'));
    });

    test('chunks and merges over-cutoff transcript', () async {
      final adapter = FakeLocalLlmAdapter(
        responder: (_, idx) => jsonEncode({
          'summary': 'Chunk ${idx + 1} summary.',
          'decisions': ['Decision from chunk ${idx + 1}.'],
          'action_items': [
            {
              'task': 'Task from chunk ${idx + 1}',
              'owner': '',
              'due': '',
            },
          ],
        }),
      );
      await adapter.loadModel(modelPath: 'dummy.litertlm', maxNumTokens: 2048);

      final pipeline = MomPipeline(
        llmAdapter: adapter,
        chunker: const TranscriptChunker(maxCharsPerChunk: 2000),
      );

      final result = await pipeline.generateMom(overCutoff);
      expect(result.chunkCount, greaterThan(1));
      expect(result.allChunksValidJson, isTrue);
      expect(result.report.decisions, hasLength(result.chunkCount));
      expect(result.report.actionItems.first.owner, 'Unassigned');
      expect(result.report.actionItems.first.due, 'TBD');
    });
  });

  group('MethodChannelLlmAdapter', () {
    const channel = MethodChannel(MethodChannelLlmAdapter.channelName);

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('throws StateError if generate is called before loadModel', () {
      final adapter = MethodChannelLlmAdapter();
      expect(() => adapter.generate('hello'), throwsStateError);
    });

    test('invokes loadModel, generate, and unloadModel in order', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        if (call.method == 'generate') {
          return '{"summary":"ok","decisions":[],"action_items":[]}';
        }
        return null;
      });

      final adapter = MethodChannelLlmAdapter();
      await adapter.loadModel(modelPath: '/models/qwen.litertlm', maxNumTokens: 2048);
      expect(adapter.isLoaded, isTrue);

      final output = await adapter.generate('test prompt');
      expect(output, contains('"summary":"ok"'));

      await adapter.unloadModel();
      expect(adapter.isLoaded, isFalse);
      expect(calls, equals(['loadModel', 'generate', 'unloadModel']));
    });
  });
}
