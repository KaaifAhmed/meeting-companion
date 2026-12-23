import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/mom_models.dart';

abstract class LlmProvider {
  Future<MeetingMinutes> generateMom(String transcript);
}

class LlmException implements Exception {
  final String message;
  final int? statusCode;

  const LlmException(this.message, {this.statusCode});

  @override
  String toString() =>
      statusCode != null ? 'LlmException ($statusCode): $message' : 'LlmException: $message';
}

/// Provider-agnostic OpenAI-compatible Chat Completions adapter.
/// Works with OpenAI, Groq, Gemini OpenAI-compat, OpenRouter, Ollama, etc.
class ApiLlmProvider implements LlmProvider {
  final String apiKey;
  final String baseUrl;
  final String model;
  final Duration timeout;
  final http.Client _client;

  ApiLlmProvider({
    required this.apiKey,
    required this.baseUrl,
    required this.model,
    // this.baseUrl = 'https://api.openai.com/v1',
    // this.model = 'gpt-4o-mini',
    this.timeout = const Duration(seconds: 120),
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const String _systemPrompt = '''
You are an expert meeting minutes assistant. You will receive a meeting transcript that may mix Urdu (Roman or script) and English.
Extract the final Minutes of Meeting in ONE single pass and return ONLY valid JSON matching this exact schema (no markdown fences, no extra text):
{
  "summary": "concise factual overview of the meeting",
  "decisions": ["explicit final decision agreed upon (if a decision was reversed, keep only the final one)"],
  "action_items": [
    {
      "task": "concrete deliverable",
      "owner": "name/speaker if stated, else \\"Unassigned\\"",
      "due": "date/timeframe if stated, else \\"TBD\\""
    }
  ]
}
Rules:
- Ground everything strictly in the transcript.
- If an owner is not explicitly stated, set "owner" to "Unassigned".
- If a deadline is not explicitly stated, set "due" to "TBD".
- Return strictly valid JSON only.
''';

  @override
  Future<MeetingMinutes> generateMom(String transcript) async {
    final trimmedTranscript = transcript.trim();
    if (trimmedTranscript.isEmpty) {
      throw const LlmException('Transcript is empty.');
    }
    if (apiKey.trim().isEmpty) {
      throw const LlmException(
        'Missing LLM_API_KEY. Pass --dart-define=LLM_API_KEY=your_key when running.',
      );
    }

    final normalizedBase =
        baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final uri = Uri.parse('$normalizedBase/chat/completions');

    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $apiKey',
            },
            body: jsonEncode({
              'model': model,
              'temperature': 0.0,
              'messages': [
                {'role': 'system', 'content': _systemPrompt},
                {'role': 'user', 'content': trimmedTranscript},
              ],
            }),
          )
          .timeout(timeout);
      
    } on TimeoutException {
      throw const LlmException('LLM request timed out. Please retry.');
    } on SocketException {
      throw const LlmException('Network error. Check your internet connection.');
    } catch (e) {
      throw LlmException('Unexpected network error: $e');
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw LlmException(
        'Authentication failed. Check your LLM_API_KEY.',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode == 429) {
      throw const LlmException(
        'Rate limit reached (429). Please wait and retry.',
        statusCode: 429,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LlmException(
        'LLM API error: ${response.body}',
        statusCode: response.statusCode,
      );
    }

    try {
      final outer = jsonDecode(response.body) as Map<String, dynamic>;
      final choices = outer['choices'] as List<dynamic>?;
      if (choices == null || choices.isEmpty) {
        throw const LlmException('LLM response contained no choices.');
      }
      final message = (choices.first as Map<String, dynamic>)['message']
          as Map<String, dynamic>?;
      final content = message?['content']?.toString();
      if (content == null || content.trim().isEmpty) {
        throw const LlmException('LLM response content was empty.');
      }

      final jsonString = _extractJsonObject(content);
      final parsed = jsonDecode(jsonString) as Map<String, dynamic>;
      return MeetingMinutes.fromJson(parsed);
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Malformed JSON in LLM response: $e');
    }
  }

  /// Strips optional ```json ... ``` markdown fences around the LLM response.
  static String _extractJsonObject(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstNewline = text.indexOf('\n');
      if (firstNewline != -1) {
        text = text.substring(firstNewline + 1);
      }
      if (text.endsWith('```')) {
        text = text.substring(0, text.length - 3);
      }
      text = text.trim();
    }
    return text;
  }
}

class MockLlmProvider implements LlmProvider {
  bool shouldFail;
  final Duration delay;

  MockLlmProvider({
    this.shouldFail = false,
    this.delay = const Duration(seconds: 2),
  });

  @override
  Future<MeetingMinutes> generateMom(String transcript) async {
    await Future<void>.delayed(delay);

    if (shouldFail) {
      throw Exception('Mock LLM error: failed to generate Minutes of Meeting.');
    }

    return const MeetingMinutes(
      summary:
          'Weekly sprint sync covering the iOS promo code fix, webhook logging, '
          'staging server slowdown, dark mode launch delay, and invoice PDF font update.',
      decisions: [
        'Skip Redis retry queue for this release and log failed webhooks to Sentry.',
        'Push dark mode launch from Friday to next Wednesday.',
        'Keep the onboarding video as click-to-play instead of autoplay.',
      ],
      actionItems: [
        ActionItem(
          task: 'Review the iOS 2.4 promo code PR',
          owner: 'Saad',
          due: 'Tomorrow 11:00 AM',
        ),
        ActionItem(
          task: 'Run database log cleanup script on staging',
          owner: 'Unassigned',
          due: 'Before release',
        ),
        ActionItem(
          task: 'Inform marketing about the dark mode launch delay',
          owner: 'Bilal',
          due: 'Today',
        ),
        ActionItem(
          task: 'Update invoice PDF font from Arial to Inter',
          owner: 'Usman',
          due: 'TBD',
        ),
      ],
    );
  }
}
