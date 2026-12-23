import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'core/llm/method_channel_llm_adapter.dart';
import 'core/models/utterance.dart';
import 'core/stt/audio_capture_service.dart';
import 'core/stt/local_stt_adapter.dart';
import 'core/stt/sherpa_onnx_stt_adapter.dart';
import 'core/stt/stt_model_download_service.dart';
import 'core/stt/wav_asset_loader.dart';

/// Minimal Phase 2 debug harness for testing on-device Stage 1 STT
/// (`sherpa_onnx`: Silero VAD + Whisper-small INT8 + speaker diarization).
class Phase2SttScreen extends StatefulWidget {
  const Phase2SttScreen({super.key});

  @override
  State<Phase2SttScreen> createState() => _Phase2SttScreenState();
}

class _Phase2SttScreenState extends State<Phase2SttScreen> {
  final LocalSttAdapter _stt = SherpaOnnxSttAdapter();
  final AudioCaptureService _audio = AudioCaptureService();
  final MethodChannelLlmAdapter _pathHelper = MethodChannelLlmAdapter();
  late final SttModelDownloadService _downloader =
      SttModelDownloadService(pathHelper: _pathHelper);

  final List<Utterance> _transcript = [];
  String _status = 'Checking local STT models...';
  String _language = 'ur';
  String _task = 'translate';
  bool _isBusy = false;
  bool _isRecording = false;
  bool _modelsReady = false;
  bool _isDownloading = false;
  String _downloadLabel = '';
  double? _downloadProgress;
  String? _sttDir;

  @override
  void initState() {
    super.initState();
    _resolveDir();
  }

  @override
  void dispose() {
    _audio.dispose();
    _stt.dispose();
    super.dispose();
  }

  Future<void> _resolveDir() async {
    try {
      final dir = await _downloader.getSttModelDir();
      final ready = await _downloader.areAllModelsDownloaded();
      if (!mounted) return;
      setState(() {
        _sttDir = dir;
        _modelsReady = ready;
        _status = ready
            ? 'STT models ready locally. Tap Init STT to begin.'
            : 'STT models missing. Tap Download STT Models once to fetch them.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Failed to resolve model directory: $e');
    }
  }

  Future<void> _downloadModels() async {
    setState(() {
      _isDownloading = true;
      _downloadProgress = null;
      _downloadLabel = 'Starting download...';
      _status = 'Downloading STT models (~376 MB)...';
    });

    try {
      await _downloader.downloadMissingModels(
        onProgress: (fileName, index, totalFiles, received, total) {
          if (!mounted) return;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          final totalMb = total > 0
              ? ' / ${(total / (1024 * 1024)).toStringAsFixed(1)} MB'
              : ' MB';
          setState(() {
            _downloadLabel = '[$index/$totalFiles] $fileName ($mb$totalMb)';
            _downloadProgress = total > 0 ? received / total : null;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _modelsReady = true;
        _downloadLabel = '';
        _status = 'All STT models downloaded! You can turn off Wi-Fi now.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _status = 'STT download failed: $e';
      });
    }
  }

  Future<void> _initStt() async {
    final dir = _sttDir;
    if (dir == null) return;

    setState(() {
      _isBusy = true;
      _status = 'Initializing Silero VAD + Whisper-small INT8...';
    });

    final sep = Platform.pathSeparator;
    final config = SttModelConfig(
      vadModelPath: '$dir${sep}silero_vad.int8.onnx',
      whisperEncoderPath: '$dir${sep}small-encoder.int8.onnx',
      whisperDecoderPath: '$dir${sep}small-decoder.int8.onnx',
      whisperTokensPath: '$dir${sep}small-tokens.txt',
      speakerModelPath: '$dir${sep}speaker_embedding.onnx',
      language: _language,
      task: _task,
    );

    final sw = Stopwatch()..start();
    try {
      await _stt.init(config);
      sw.stop();
      if (!mounted) return;
      setState(() {
        _status = 'STT initialized in ${sw.elapsedMilliseconds} ms.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'STT init failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _startRecording() async {
    if (!_stt.isInitialized || _isRecording) return;
    setState(() {
      _transcript.clear();
      _isRecording = true;
      _status = 'Recording... speak Urdu + English.';
    });

    try {
      await _audio.start(
        onSamples: (samples) async {
          if (!_stt.isInitialized) return;
          final utterance = await _stt.pushAudioFrame(samples);
          if (utterance != null && mounted) {
            setState(() => _transcript.add(utterance));
          }
        },
        onError: (error) {
          if (!mounted) return;
          setState(() => _status = 'Audio error: $error');
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _status = 'Start recording failed: $e';
      });
    }
  }

  Future<void> _stopAndFlush() async {
    if (!_isRecording) return;
    setState(() {
      _isBusy = true;
      _isRecording = false;
      _status = 'Stopping mic & flushing final utterance...';
    });

    try {
      await _audio.stop();
      final flushed = await _stt.flush();
      if (!mounted) return;
      setState(() {
        _transcript.addAll(flushed);
        _status =
            'Stopped. Captured ${_transcript.length} utterances (${flushed.length} flushed).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Flush failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _runWavAsset(String assetPath) async {
    if (!_stt.isInitialized || _isRecording || _isBusy) return;
    setState(() {
      _isBusy = true;
      _transcript.clear();
      _status = 'Loading $assetPath (resampling to 16 kHz)...';
    });

    final sw = Stopwatch()..start();
    try {
      const loader = WavAssetLoader();
      final samples = await loader.loadAsFloat32(assetPath);
      final durationSec = (samples.length / 16000.0).toStringAsFixed(1);
      if (!mounted) return;
      setState(() {
        _status = 'Transcribing $assetPath ($durationSec s)...';
      });

      const step = SherpaOnnxSttAdapter.vadWindowSize;
      for (var i = 0; i < samples.length; i += step) {
        final end = (i + step < samples.length) ? i + step : samples.length;
        final chunk = Float32List.sublistView(samples, i, end);
        final utterance = await _stt.pushAudioFrame(chunk);
        if (utterance != null && mounted) {
          setState(() => _transcript.add(utterance));
        }
        // Yield briefly to keep the UI responsive while processing long audio.
        if ((i ~/ step) % 50 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      final flushed = await _stt.flush();
      sw.stop();
      if (!mounted) return;
      setState(() {
        _transcript.addAll(flushed);
        _status =
            'Done $assetPath in ${sw.elapsedMilliseconds} ms: '
            '${_transcript.length} utterances (${flushed.length} flushed).';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'WAV transcription failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _disposeStt() async {
    setState(() {
      _isBusy = true;
      _status = 'Disposing native ONNX engines...';
    });
    try {
      await _audio.stop();
      await _stt.dispose();
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _status = 'STT disposed. Check Android Studio Profiler for RAM drop.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Dispose failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Phase 2 — Stage 1 STT')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_status, style: Theme.of(context).textTheme.bodyMedium),
            if (_sttDir != null) ...[
              const SizedBox(height: 4),
              Text('Models dir: $_sttDir',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _language,
                    decoration: const InputDecoration(
                      labelText: 'Language Hint',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ur', child: Text('Urdu (ur)')),
                      DropdownMenuItem(value: 'en', child: Text('English (en)')),
                      DropdownMenuItem(value: '', child: Text('Auto-detect')),
                    ],
                    onChanged: _isBusy || _stt.isInitialized
                        ? null
                        : (v) {
                            if (v != null) setState(() => _language = v);
                          },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _task,
                    decoration: const InputDecoration(
                      labelText: 'Whisper Task',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'translate',
                        child: Text('Translate → EN'),
                      ),
                      DropdownMenuItem(
                        value: 'transcribe',
                        child: Text('Transcribe'),
                      ),
                    ],
                    onChanged: _isBusy || _stt.isInitialized
                        ? null
                        : (v) {
                            if (v != null) setState(() => _task = v);
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_modelsReady) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Download Silero VAD + Whisper-small INT8 models once (~376 MB). '
                        'After download finishes, Stage 1 runs 100% offline.',
                      ),
                      const SizedBox(height: 8),
                      if (_isDownloading) ...[
                        LinearProgressIndicator(value: _downloadProgress),
                        const SizedBox(height: 6),
                        Text(_downloadLabel, textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                      ],
                      ElevatedButton(
                        onPressed: _isDownloading ? null : _downloadModels,
                        child: Text(_isDownloading
                            ? 'Downloading...'
                            : 'Download STT Models'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: _isBusy || !_modelsReady || _stt.isInitialized
                      ? null
                      : _initStt,
                  child: const Text('Init STT'),
                ),
                ElevatedButton(
                  onPressed:
                      _isBusy || !_stt.isInitialized || _isRecording
                          ? null
                          : _startRecording,
                  child: const Text('Start Recording'),
                ),
                ElevatedButton(
                  onPressed: _isBusy || !_isRecording ? null : _stopAndFlush,
                  child: const Text('Stop & Flush'),
                ),
                ElevatedButton(
                  onPressed: _isBusy || !_stt.isInitialized || _isRecording
                      ? null
                      : () => _runWavAsset('undercut.wav'),
                  child: const Text('Run undercut.wav'),
                ),
                ElevatedButton(
                  onPressed: _isBusy || !_stt.isInitialized || _isRecording
                      ? null
                      : () => _runWavAsset('overcut.wav'),
                  child: const Text('Run overcut.wav'),
                ),
                OutlinedButton(
                  onPressed: _isBusy || !_stt.isInitialized ? null : _disposeStt,
                  child: const Text('Dispose STT'),
                ),
              ],
            ),
            if (_isBusy || _isRecording) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: Card(
                child: _transcript.isEmpty
                    ? const Center(child: Text('No utterances captured yet.'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: _transcript.length,
                        itemBuilder: (context, index) {
                          final u = _transcript[index];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: SelectableText('${u.speaker}: ${u.text}'),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
