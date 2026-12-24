import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/audio_recorder_service.dart';
import 'services/llm_service.dart';
import 'services/stt_service.dart';

const String _kSttApiKey = String.fromEnvironment('STT_API_KEY');
const String _kSttBaseUrl = String.fromEnvironment(
  'STT_BASE_URL',
  defaultValue: 'https://api.groq.com/openai/v1/audio/transcriptions',
);
const String _kSttModel = String.fromEnvironment(
  'STT_MODEL',
  defaultValue: 'whisper-large-v3-turbo',
);
const String _kSttLanguage = String.fromEnvironment(
  'STT_LANGUAGE',
  // defaultValue: 'ur',
);

const String _kLlmApiKey = String.fromEnvironment('LLM_API_KEY');
const String _kLlmBaseUrl = String.fromEnvironment(
  'LLM_BASE_URL',
  defaultValue: 'https://openrouter.ai/api/v1',
);
const String _kLlmModel = String.fromEnvironment(
  'LLM_MODEL',
  defaultValue: 'openrouter/free',
);

void main() {
  runApp(const MeetingCompanionApp());
}

class MeetingCompanionApp extends StatelessWidget {
  const MeetingCompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Meeting Companion',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      home: HomeScreen(
        audioRecorder: FixtureAudioRecorderService(),
        sttProvider: ApiSttProvider(
          apiKey: _kSttApiKey,
          baseUrl: _kSttBaseUrl,
          model: _kSttModel,
          language: _kSttLanguage.isEmpty ? null : _kSttLanguage,
        ),
        llmProvider: ApiLlmProvider(
          apiKey: _kLlmApiKey,
          baseUrl: _kLlmBaseUrl,
          model: _kLlmModel,
        ),
      ),
    );
  }
}
