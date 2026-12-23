import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../models/utterance.dart';
import 'local_stt_adapter.dart';
import 'speaker_clusterer.dart';

/// On-device Stage 1 STT + diarization adapter backed by `sherpa_onnx`,
/// executed entirely inside a **dedicated background Isolate** so
/// `OfflineRecognizer.decode()` never blocks the Flutter UI thread or triggers
/// Android ANR dialogs.
class SherpaOnnxSttAdapter implements LocalSttAdapter {
  static const int vadWindowSize = 512;

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _responsePort;
  StreamSubscription<dynamic>? _responseSub;

  int _nextRequestId = 0;
  final Map<int, Completer<dynamic>> _pending = {};
  bool _isInitialized = false;

  @override
  bool get isInitialized => _isInitialized;

  @override
  Future<void> init(SttModelConfig config) async {
    await dispose();

    final responsePort = ReceivePort();
    _responsePort = responsePort;

    final readyCompleter = Completer<SendPort>();
    _responseSub = responsePort.listen((dynamic message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }

      if (message is Map<String, dynamic>) {
        final id = message['id'] as int?;
        if (id == null) return;
        final completer = _pending.remove(id);
        if (completer == null) return;

        final error = message['error'] as String?;
        if (error != null) {
          completer.completeError(StateError(error));
        } else {
          completer.complete(message['result']);
        }
      }
    });

    _isolate = await Isolate.spawn<SendPort>(
      _sttWorkerEntryPoint,
      responsePort.sendPort,
      debugName: 'SherpaOnnxSttWorker',
    );

    _workerPort = await readyCompleter.future;

    await _sendRequest('init', {
      'vadModelPath': config.vadModelPath,
      'whisperEncoderPath': config.whisperEncoderPath,
      'whisperDecoderPath': config.whisperDecoderPath,
      'whisperTokensPath': config.whisperTokensPath,
      'speakerModelPath': config.speakerModelPath,
      'language': config.language,
      'task': config.task,
      'sampleRate': config.sampleRate,
      'vadThreshold': config.vadThreshold,
      'minSilenceDuration': config.minSilenceDuration,
      'minSpeechDuration': config.minSpeechDuration,
      'speakerSimilarityThreshold': config.speakerSimilarityThreshold,
      'numThreads': config.numThreads,
    });

    _isInitialized = true;
  }

  @override
  Future<Utterance?> pushAudioFrame(Float32List pcm16k) async {
    if (!_isInitialized || _workerPort == null) {
      throw StateError(
        'SherpaOnnxSttAdapter.pushAudioFrame called before init().',
      );
    }
    if (pcm16k.isEmpty) return null;

    final transferable = TransferableTypedData.fromList([pcm16k]);
    final result = await _sendRequest('push', {'samples': transferable});
    if (result is Map<String, dynamic>) {
      return Utterance(
        speaker: result['speaker'] as String,
        text: result['text'] as String,
      );
    }
    return null;
  }

  @override
  Future<List<Utterance>> flush() async {
    if (!_isInitialized || _workerPort == null) {
      return const [];
    }

    final result = await _sendRequest('flush', const <String, dynamic>{});
    if (result is List) {
      return result
          .whereType<Map<String, dynamic>>()
          .map(
            (m) => Utterance(
              speaker: m['speaker'] as String,
              text: m['text'] as String,
            ),
          )
          .toList(growable: false);
    }
    return const [];
  }

  @override
  Future<void> dispose() async {
    _isInitialized = false;

    if (_workerPort != null) {
      try {
        await _sendRequest('dispose', const <String, dynamic>{});
      } catch (_) {
        // Ignore errors while tearing down worker.
      }
    }

    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('STT adapter disposed.'));
      }
    }
    _pending.clear();

    await _responseSub?.cancel();
    _responseSub = null;
    _responsePort?.close();
    _responsePort = null;

    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
  }

  Future<dynamic> _sendRequest(String cmd, Map<String, dynamic> payload) {
    final workerPort = _workerPort;
    if (workerPort == null) {
      return Future.error(StateError('STT worker isolate is not running.'));
    }
    final id = _nextRequestId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    workerPort.send({'id': id, 'cmd': cmd, ...payload});
    return completer.future;
  }
}

/// Top-level entry point for the background `sherpa_onnx` worker Isolate.
void _sttWorkerEntryPoint(SendPort mainPort) {
  final workerPort = ReceivePort();
  mainPort.send(workerPort.sendPort);

  sherpa.VoiceActivityDetector? vad;
  sherpa.OfflineRecognizer? recognizer;
  sherpa.SpeakerEmbeddingExtractor? speakerExtractor;
  SpeakerClusterer? clusterer;
  int sampleRate = 16000;
  final List<double> pendingSamples = [];

  void freeNative() {
    pendingSamples.clear();
    try {
      vad?.free();
    } catch (_) {}
    vad = null;

    try {
      recognizer?.free();
    } catch (_) {}
    recognizer = null;

    try {
      speakerExtractor?.free();
    } catch (_) {}
    speakerExtractor = null;

    clusterer?.reset();
    clusterer = null;
  }

  String identifySpeaker(Float32List samples) {
    final extractor = speakerExtractor;
    final clust = clusterer;
    if (extractor == null || clust == null) return 'Speaker 1';

    final stream = extractor.createStream();
    try {
      stream.acceptWaveform(sampleRate: sampleRate, samples: samples);
      stream.inputFinished();
      if (!extractor.isReady(stream)) return 'Speaker 1';
      final embedding = extractor.compute(stream);
      return clust.assignSpeaker(embedding);
    } catch (_) {
      return 'Speaker 1';
    } finally {
      stream.free();
    }
  }

  Map<String, dynamic>? transcribeAndDiarize(Float32List samples) {
    final rec = recognizer;
    if (rec == null || samples.isEmpty) return null;

    final stream = rec.createStream();
    try {
      stream.acceptWaveform(sampleRate: sampleRate, samples: samples);
      rec.decode(stream);
      final text = rec.getResult(stream).text.trim();
      if (text.isEmpty) return null;

      final speaker = identifySpeaker(samples);
      return {'speaker': speaker, 'text': text};
    } finally {
      stream.free();
    }
  }

  workerPort.listen((dynamic message) {
    if (message is! Map<String, dynamic>) return;
    final id = message['id'] as int;
    final cmd = message['cmd'] as String;

    try {
      switch (cmd) {
        case 'init':
          freeNative();
          sherpa.initBindings();

          sampleRate = message['sampleRate'] as int;
          final vadConfig = sherpa.VadModelConfig(
            sileroVad: sherpa.SileroVadModelConfig(
              model: message['vadModelPath'] as String,
              threshold: message['vadThreshold'] as double,
              minSilenceDuration: message['minSilenceDuration'] as double,
              minSpeechDuration: message['minSpeechDuration'] as double,
              windowSize: SherpaOnnxSttAdapter.vadWindowSize,
            ),
            sampleRate: sampleRate,
            numThreads: 1,
            debug: false,
          );
          vad = sherpa.VoiceActivityDetector(
            config: vadConfig,
            bufferSizeInSeconds: 60,
          );

          final recognizerConfig = sherpa.OfflineRecognizerConfig(
            feat: sherpa.FeatureConfig(sampleRate: sampleRate),
            model: sherpa.OfflineModelConfig(
              whisper: sherpa.OfflineWhisperModelConfig(
                encoder: message['whisperEncoderPath'] as String,
                decoder: message['whisperDecoderPath'] as String,
                language: message['language'] as String,
                task: message['task'] as String,
              ),
              tokens: message['whisperTokensPath'] as String,
              numThreads: message['numThreads'] as int,
              debug: false,
            ),
            decodingMethod: 'greedy_search',
          );
          recognizer = sherpa.OfflineRecognizer(recognizerConfig);

          final speakerPath = message['speakerModelPath'] as String?;
          if (speakerPath != null &&
              speakerPath.isNotEmpty &&
              File(speakerPath).existsSync()) {
            speakerExtractor = sherpa.SpeakerEmbeddingExtractor(
              config: sherpa.SpeakerEmbeddingExtractorConfig(
                model: speakerPath,
                numThreads: 1,
                debug: false,
              ),
            );
          }

          clusterer = SpeakerClusterer(
            similarityThreshold: message['speakerSimilarityThreshold'] as double,
          );
          mainPort.send({'id': id, 'result': null});

        case 'push':
          final activeVad = vad;
          if (activeVad == null) {
            mainPort.send({'id': id, 'result': null});
            return;
          }
          final transferable = message['samples'] as TransferableTypedData;
          final pcm16k = transferable.materialize().asFloat32List();
          for (var i = 0; i < pcm16k.length; i++) {
            pendingSamples.add(pcm16k[i]);
          }

          const windowSize = SherpaOnnxSttAdapter.vadWindowSize;
          while (pendingSamples.length >= windowSize) {
            final window = Float32List(windowSize);
            for (var i = 0; i < windowSize; i++) {
              window[i] = pendingSamples[i];
            }
            pendingSamples.removeRange(0, windowSize);
            activeVad.acceptWaveform(window);
          }

          Map<String, dynamic>? output;
          if (!activeVad.isEmpty()) {
            final segment = activeVad.front();
            activeVad.pop();
            output = transcribeAndDiarize(segment.samples);
          }
          mainPort.send({'id': id, 'result': output});

        case 'flush':
          final activeVad = vad;
          if (activeVad == null) {
            mainPort.send({'id': id, 'result': const <Map<String, dynamic>>[]});
            return;
          }

          const windowSize = SherpaOnnxSttAdapter.vadWindowSize;
          if (pendingSamples.isNotEmpty) {
            final padded = Float32List(windowSize);
            for (var i = 0; i < pendingSamples.length && i < windowSize; i++) {
              padded[i] = pendingSamples[i];
            }
            pendingSamples.clear();
            activeVad.acceptWaveform(padded);
          }

          // Must call flush() BEFORE checking !vad.isEmpty().
          activeVad.flush();

          final results = <Map<String, dynamic>>[];
          while (!activeVad.isEmpty()) {
            final segment = activeVad.front();
            activeVad.pop();
            final utterance = transcribeAndDiarize(segment.samples);
            if (utterance != null) {
              results.add(utterance);
            }
          }
          mainPort.send({'id': id, 'result': results});

        case 'dispose':
          freeNative();
          mainPort.send({'id': id, 'result': null});
      }
    } catch (e) {
      mainPort.send({'id': id, 'error': e.toString()});
    }
  });
}
