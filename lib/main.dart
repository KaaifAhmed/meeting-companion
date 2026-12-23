import 'package:flutter/material.dart';

import 'core/llm/method_channel_llm_adapter.dart';
import 'core/llm/model_download_service.dart';
import 'core/models/utterance.dart';
import 'core/mom/mom_pipeline.dart';
import 'phase2_stt_screen.dart';
import 'test-utterance.dart' as fixtures;

void main() {
  runApp(const MeetingCompanionApp());
}

class MeetingCompanionApp extends StatelessWidget {
  const MeetingCompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI Meeting Companion — Phase 2',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: const Phase2SttScreen(),
    );
  }
}

class Phase1HarnessScreen extends StatefulWidget {
  const Phase1HarnessScreen({super.key});

  @override
  State<Phase1HarnessScreen> createState() => _Phase1HarnessScreenState();
}

class _Phase1HarnessScreenState extends State<Phase1HarnessScreen> {
  final MethodChannelLlmAdapter _adapter = MethodChannelLlmAdapter();
  late final ModelDownloadService _downloader =
      ModelDownloadService(adapter: _adapter);
  late final MomPipeline _pipeline = MomPipeline(llmAdapter: _adapter);
  final TextEditingController _urlController =
      TextEditingController(text: ModelDownloadService.defaultModelUrl);

  bool _checkingModel = true;
  bool _modelDownloaded = false;
  String? _modelPath;

  bool _isDownloading = false;
  int _receivedBytes = 0;
  int _totalBytes = -1;

  bool _isBusy = false;
  String _status = 'Checking local model...';
  String _output = '';

  String _selectedFixture = 'Under Cutoff';
  int? _selectedChunkCount; // null = Auto (default cutoff)

  static const List<int?> _chunkOptions = [null, 1, 2, 3, 4, 5, 6, 8];

  late final List<Utterance> _underCutoff = fixtures.kUnderCutoffTranscript
      .map((u) => Utterance(speaker: u.speaker, text: u.text))
      .toList(growable: false);

  late final List<Utterance> _overCutoff = fixtures.kOverCutoffTranscript
      .map((u) => Utterance(speaker: u.speaker, text: u.text))
      .toList(growable: false);

  @override
  void initState() {
    super.initState();
    _checkLocalModel();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _checkLocalModel() async {
    try {
      final path = await _downloader.getModelPath();
      final exists = await _downloader.isModelDownloaded();
      if (!mounted) return;
      setState(() {
        _modelPath = path;
        _modelDownloaded = exists;
        _checkingModel = false;
        _status = exists
            ? 'Model found locally. Ready for offline use.'
            : 'Model missing. Download once over Wi-Fi to use offline.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingModel = false;
        _status = 'Error checking model: $e';
      });
    }
  }

  Future<void> _downloadModel() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _status = 'Please enter a valid model download URL.');
      return;
    }

    setState(() {
      _isDownloading = true;
      _receivedBytes = 0;
      _totalBytes = -1;
      _status = 'Downloading model...';
    });

    try {
      final path = await _downloader.downloadModel(
        url: url,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _modelPath = path;
        _modelDownloaded = true;
        _isDownloading = false;
        _status =
            'Download complete! You can turn off Wi-Fi now and use the app offline.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _status = 'Download failed: $e';
      });
    }
  }

  Future<void> _loadModel() async {
    final path = _modelPath;
    if (path == null) return;
    setState(() {
      _isBusy = true;
      _status = 'Loading LiteRT-LM model...';
    });
    final sw = Stopwatch()..start();
    try {
      await _adapter.loadModel(
        modelPath: path,
        maxNumTokens: 2048,
        temperature: 0.0,
      );
      sw.stop();
      if (!mounted) return;
      setState(() {
        _status = 'Model loaded in ${sw.elapsedMilliseconds} ms.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Load failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _runSelectedFixture() async {
    if (!_adapter.isLoaded) {
      setState(() => _status = 'Load the model first.');
      return;
    }
    final label = _selectedFixture;
    final transcript =
        label == 'Under Cutoff' ? _underCutoff : _overCutoff;
    final chunkLabel =
        _selectedChunkCount == null ? 'Auto' : '$_selectedChunkCount';

    setState(() {
      _isBusy = true;
      _status = 'Running "$label" ($chunkLabel chunks)...';
      _output = '';
    });
    final sw = Stopwatch()..start();
    try {
      final result = await _pipeline.generateMom(
        transcript,
        targetChunkCount: _selectedChunkCount,
      );
      sw.stop();
      if (!mounted) return;
      final header = [
        'Fixture: $label',
        'Chunks: ${result.chunkCount} (selected: $chunkLabel)',
        'Valid JSON: ${result.allChunksValidJson}',
        'Elapsed: ${sw.elapsedMilliseconds} ms',
        if (result.warnings.isNotEmpty) 'Warnings: ${result.warnings.join('; ')}',
      ].join('\n');

      setState(() {
        _status = 'Completed "$label" in ${sw.elapsedMilliseconds} ms.';
        _output = '$header\n\n${result.report.toMarkdown()}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Generation failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _unloadModel() async {
    setState(() {
      _isBusy = true;
      _status = 'Unloading model...';
    });
    try {
      await _adapter.unloadModel();
      if (!mounted) return;
      setState(() => _status = 'Model unloaded. Native memory released.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Unload failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  String _formatBytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Meeting Companion — Phase 1'),
      ),
      body: _checkingModel
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(16),
              child: ListView(
                children: [
                  Text(
                    _status,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  if (!_modelDownloaded) _buildDownloadCard() else _buildHarness(),
                ],
              ),
            ),
    );
  }

  Widget _buildDownloadCard() {
    final progress = _totalBytes > 0 ? _receivedBytes / _totalBytes : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Offline AI Model Required',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Download the Qwen2.5-0.5B-Instruct (.litertlm) model once. '
              'After download finishes, you can turn off Wi-Fi and use the app fully offline.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlController,
              enabled: !_isDownloading,
              decoration: const InputDecoration(
                labelText: 'Model URL',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            if (_isDownloading) ...[
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text(
                _totalBytes > 0
                    ? '${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)}'
                    : _formatBytes(_receivedBytes),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
            ],
            ElevatedButton(
              onPressed: _isDownloading ? null : _downloadModel,
              child: Text(_isDownloading ? 'Downloading...' : 'Download Model'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHarness() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_modelPath != null)
          Text(
            'Model: $_modelPath',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _selectedFixture,
                decoration: const InputDecoration(
                  labelText: 'Fixture',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 'Under Cutoff', child: Text('Under Cutoff')),
                  DropdownMenuItem(value: 'Over Cutoff', child: Text('Over Cutoff')),
                ],
                onChanged: _isBusy
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _selectedFixture = value);
                        }
                      },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int?>(
                initialValue: _selectedChunkCount,
                decoration: const InputDecoration(
                  labelText: 'Chunks',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: _chunkOptions
                    .map(
                      (count) => DropdownMenuItem<int?>(
                        value: count,
                        child: Text(count == null ? 'Auto' : '$count'),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _isBusy
                    ? null
                    : (value) => setState(() => _selectedChunkCount = value),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton(
              onPressed: _isBusy || _adapter.isLoaded ? null : _loadModel,
              child: const Text('Load Model'),
            ),
            ElevatedButton(
              onPressed: _isBusy || !_adapter.isLoaded ? null : _runSelectedFixture,
              child: const Text('Run Benchmark'),
            ),
            OutlinedButton(
              onPressed: _isBusy || !_adapter.isLoaded ? null : _unloadModel,
              child: const Text('Unload Model'),
            ),
          ],
        ),
        if (_isBusy) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
        ],
        if (_output.isNotEmpty) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(_output),
            ),
          ),
        ],
      ],
    );
  }
}
