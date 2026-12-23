import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/audio_recorder_service.dart';
import 'services/llm_service.dart';
import 'services/stt_service.dart';

const String _kLlmApiKey = String.fromEnvironment('LLM_API_KEY');
const String _kLlmBaseUrl = String.fromEnvironment(
  'LLM_BASE_URL',
  defaultValue: 'https://api.openai.com/v1',
);
const String _kLlmModel = String.fromEnvironment(
  'LLM_MODEL',
  defaultValue: 'gpt-4o-mini',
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
        audioRecorder: RealAudioRecorderService(),
        sttProvider: MockSttProvider(),
        llmProvider: ApiLlmProvider(
          apiKey: _kLlmApiKey,
          baseUrl: _kLlmBaseUrl,
          model: _kLlmModel,
        ),
      ),
    );
  }
}
