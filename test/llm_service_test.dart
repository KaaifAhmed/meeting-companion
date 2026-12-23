import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_companion/services/llm_service.dart';

void main() {
  group('ApiLlmProvider', () {
    test('parses fenced JSON response and applies defaults', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.toString(), 'https://api.example.com/v1/chat/completions');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['temperature'], 0.0);
        expect(body['model'], 'test-model');

        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '```json\n'
                      '{"summary":"Sprint sync","decisions":["Use Sentry"],'
                      '"action_items":[{"task":"Cleanup logs"}]}\n'
                      '```',
                },
              },
            ],
          }),
          200,
        );
      });

      final provider = ApiLlmProvider(
        apiKey: 'test-key',
        baseUrl: 'https://api.example.com/v1',
        model: 'test-model',
        client: client,
      );

      final result = await provider.generateMom('Speaker 1: Use Sentry.');
      expect(result.summary, 'Sprint sync');
      expect(result.decisions, ['Use Sentry']);
      expect(result.actionItems.single.task, 'Cleanup logs');
      expect(result.actionItems.single.owner, 'Unassigned');
      expect(result.actionItems.single.due, 'TBD');
    });

    test('throws LlmException on missing apiKey', () async {
      final provider = ApiLlmProvider(apiKey: '');
      expect(
        () => provider.generateMom('hello'),
        throwsA(isA<LlmException>()),
      );
    });

    test('throws LlmException with statusCode on 401 and 429', () async {
      final client401 = MockClient((_) async => http.Response('unauthorized', 401));
      final p401 = ApiLlmProvider(apiKey: 'bad', client: client401);
      expect(
        () => p401.generateMom('hello'),
        throwsA(isA<LlmException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      final client429 = MockClient((_) async => http.Response('rate limit', 429));
      final p429 = ApiLlmProvider(apiKey: 'key', client: client429);
      expect(
        () => p429.generateMom('hello'),
        throwsA(isA<LlmException>().having((e) => e.statusCode, 'statusCode', 429)),
      );
    });

    test('throws LlmException on malformed JSON content', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'choices': [
              {'message': {'content': 'not json at all'}},
            ],
          }),
          200,
        );
      });

      final provider = ApiLlmProvider(apiKey: 'key', client: client);
      expect(
        () => provider.generateMom('hello'),
        throwsA(isA<LlmException>()),
      );
    });
  });
}
