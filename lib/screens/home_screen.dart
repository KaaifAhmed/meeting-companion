import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/mom_models.dart';
import '../services/audio_recorder_service.dart';
import '../services/llm_service.dart';
import '../services/stt_service.dart';

enum SessionState {
  idle,
  recording,
  transcribing,
  generatingMom,
  completed,
  error,
}

class HomeScreen extends StatefulWidget {
  final AudioRecorderService audioRecorder;
  final SttProvider sttProvider;
  final LlmProvider llmProvider;

  const HomeScreen({
    super.key,
    required this.audioRecorder,
    required this.sttProvider,
    required this.llmProvider,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  SessionState _state = SessionState.idle;
  SessionState? _failedStep;
  String? _errorMessage;
  File? _recordedAudio;
  String? _transcript;
  MeetingMinutes? _meetingMinutes;

  Timer? _elapsedTimer;
  Duration _elapsed = Duration.zero;
  bool _simulateError = false;

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    widget.audioRecorder.dispose();
    super.dispose();
  }

  void _syncMockFailureFlag(bool value) {
    final stt = widget.sttProvider;
    final llm = widget.llmProvider;
    if (stt is MockSttProvider) {
      stt.shouldFail = value;
    }
    if (llm is MockLlmProvider) {
      llm.shouldFail = value;
    }
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _startRecording() async {
    try {
      await widget.audioRecorder.startRecording();
      _elapsedTimer?.cancel();
      setState(() {
        _state = SessionState.recording;
        _failedStep = null;
        _errorMessage = null;
        _recordedAudio = null;
        _transcript = null;
        _meetingMinutes = null;
        _elapsed = Duration.zero;
      });
      _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _elapsed += const Duration(seconds: 1);
        });
      });
    } catch (e) {
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.recording;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _stopRecording() async {
    _elapsedTimer?.cancel();
    try {
      final audioFile = await widget.audioRecorder.stopRecording();
      _recordedAudio = audioFile;
      await _runTranscription();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.recording;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _runTranscription() async {
    final audioFile = _recordedAudio;
    if (audioFile == null) {
      _resetSession();
      return;
    }

    setState(() {
      _state = SessionState.transcribing;
      _errorMessage = null;
    });

    try {
      final transcript = await widget.sttProvider.transcribe(audioFile);
      if (!mounted) return;
      _transcript = transcript;
      await _runMomGeneration();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.transcribing;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _runMomGeneration() async {
    final transcript = _transcript;
    if (transcript == null) {
      await _runTranscription();
      return;
    }

    setState(() {
      _state = SessionState.generatingMom;
      _errorMessage = null;
    });

    try {
      final minutes = await widget.llmProvider.generateMom(transcript);
      if (!mounted) return;
      setState(() {
        _meetingMinutes = minutes;
        _state = SessionState.completed;
        _failedStep = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.generatingMom;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _retry() async {
    if (_failedStep == SessionState.generatingMom && _transcript != null) {
      await _runMomGeneration();
    } else if (_failedStep == SessionState.transcribing &&
        _recordedAudio != null) {
      await _runTranscription();
    } else {
      _resetSession();
    }
  }

  void _resetSession() {
    _elapsedTimer?.cancel();
    setState(() {
      _state = SessionState.idle;
      _failedStep = null;
      _errorMessage = null;
      _recordedAudio = null;
      _transcript = null;
      _meetingMinutes = null;
      _elapsed = Duration.zero;
    });
  }

  Future<void> _copyMarkdown() async {
    final markdown = _meetingMinutes?.toMarkdown();
    if (markdown == null) return;
    await Clipboard.setData(ClipboardData(text: markdown));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Minutes copied to clipboard')),
    );
  }

  Future<void> _exportMarkdown() async {
    final markdown = _meetingMinutes?.toMarkdown();
    if (markdown == null) return;
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/meeting_minutes_${DateTime.now().millisecondsSinceEpoch}.md',
      );
      await file.writeAsString(markdown);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/markdown')],
          subject: 'Minutes of Meeting',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  bool get _hasMockProviders =>
      widget.sttProvider is MockSttProvider ||
      widget.llmProvider is MockLlmProvider;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Meeting Companion'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(child: _buildStateContent()),
              if (_hasMockProviders) ...[
                const Divider(),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Simulate API Error (Mock)'),
                  value: _simulateError,
                  onChanged: (value) {
                    setState(() {
                      _simulateError = value;
                    });
                    _syncMockFailureFlag(value);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStateContent() {
    switch (_state) {
      case SessionState.idle:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Ready to record meeting'),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _startRecording,
                icon: const Icon(Icons.mic),
                label: const Text('Record'),
              ),
            ],
          ),
        );

      case SessionState.recording:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('RECORDING'),
              const SizedBox(height: 8),
              Text(
                _formatDuration(_elapsed),
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _stopRecording,
                icon: const Icon(Icons.stop),
                label: const Text('Stop'),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ),
        );

      case SessionState.transcribing:
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('TRANSCRIBING...'),
            ],
          ),
        );

      case SessionState.generatingMom:
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('GENERATING MINUTES OF MEETING...'),
            ],
          ),
        );

      case SessionState.completed:
        final markdown = _meetingMinutes?.toMarkdown() ?? '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(markdown),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _copyMarkdown,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy'),
                ),
                OutlinedButton.icon(
                  onPressed: _exportMarkdown,
                  icon: const Icon(Icons.share),
                  label: const Text('Export .md'),
                ),
                FilledButton.icon(
                  onPressed: _resetSession,
                  icon: const Icon(Icons.refresh),
                  label: const Text('New Recording'),
                ),
              ],
            ),
          ],
        );

      case SessionState.error:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 48,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                _errorMessage ?? 'Something went wrong.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _retry,
                    icon: const Icon(Icons.replay),
                    label: const Text('Retry'),
                  ),
                  OutlinedButton(
                    onPressed: _resetSession,
                    child: const Text('New Recording'),
                  ),
                ],
              ),
            ],
          ),
        );
    }
  }
}
