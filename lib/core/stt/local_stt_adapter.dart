import 'dart:typed_data';

import '../models/utterance.dart';

/// Configuration for initializing the on-device Stage 1 STT pipeline
/// (`sherpa_onnx`: Silero VAD + Whisper-small INT8 + speaker embedding).
class SttModelConfig {
  final String vadModelPath;
  final String whisperEncoderPath;
  final String whisperDecoderPath;
  final String whisperTokensPath;

  /// Optional speaker embedding ONNX model path for diarization (`Speaker N`).
  /// When null or empty, utterances are tagged as `'Speaker 1'`.
  final String? speakerModelPath;

  /// Language hint for Whisper (`'ur'` for Urdu, `'en'` for English, or `''`
  /// for auto-detect). Defaults to `'ur'` for mixed Urdu + English meetings.
  final String language;

  /// Whisper task: `'translate'` outputs all-English text from Urdu audio;
  /// `'transcribe'` keeps the spoken language script.
  final String task;

  /// Sample rate expected by Silero VAD & Whisper (16 kHz).
  final int sampleRate;

  /// VAD probability threshold (0.0–1.0).
  final double vadThreshold;

  /// Minimum silence duration (seconds) before finalizing an utterance.
  final double minSilenceDuration;

  /// Minimum speech duration (seconds) to avoid tiny noise bursts.
  final double minSpeechDuration;

  /// Cosine similarity threshold for grouping speaker embeddings.
  final double speakerSimilarityThreshold;

  /// Number of CPU threads for ONNX inference.
  final int numThreads;

  const SttModelConfig({
    required this.vadModelPath,
    required this.whisperEncoderPath,
    required this.whisperDecoderPath,
    required this.whisperTokensPath,
    this.speakerModelPath,
    this.language = 'ur',
    this.task = 'translate',
    this.sampleRate = 16000,
    this.vadThreshold = 0.4,
    this.minSilenceDuration = 0.35,
    this.minSpeechDuration = 0.25,
    this.speakerSimilarityThreshold = 0.55,
    this.numThreads = 2,
  });
}

/// Abstract, swappable adapter for strictly on-device Stage 1 STT + diarization.
///
/// Strict mutual exclusion: [dispose] must release all native ONNX memory
/// before Stage 2 (`LocalLlmAdapter`) loads.
abstract class LocalSttAdapter {
  /// Whether native STT engines are currently initialized in memory.
  bool get isInitialized;

  /// Initializes VAD, Whisper ASR, and optional speaker embedding extractor.
  Future<void> init(SttModelConfig config);

  /// Feeds a frame of mono 16 kHz normalized PCM (`[-1.0, 1.0]`).
  ///
  /// Internally slices into 512-sample windows for Silero VAD and returns an
  /// [Utterance] whenever a complete speech segment finishes.
  Future<Utterance?> pushAudioFrame(Float32List pcm16k);

  /// Calls `vad.flush()` before draining any remaining speech segments and
  /// returns all finalized utterances spoken right before stop.
  Future<List<Utterance>> flush();

  /// Frees all native ONNX resources immediately.
  Future<void> dispose();
}
