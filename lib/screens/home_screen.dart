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

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  SessionState _state = SessionState.idle;
  SessionState? _failedStep;
  String? _errorMessage;
  File? _recordedAudio;
  String? _transcript;
  MeetingMinutes? _meetingMinutes;

  Timer? _elapsedTimer;
  Duration _elapsed = Duration.zero;
  int _sessionToken = 0;
  bool _simulateError = false;

  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _pulseController.dispose();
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

  void _startTimer() {
    _elapsedTimer?.cancel();
    _elapsed = Duration.zero;
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsed += const Duration(seconds: 1);
      });
    });
  }

  void _stopTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
  }

  String _formatHms(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  String _failedStepLabel(SessionState? step) {
    switch (step) {
      case SessionState.recording:
        return 'Recording';
      case SessionState.transcribing:
        return 'Transcription';
      case SessionState.generatingMom:
        return 'MoM Generation';
      default:
        return 'Processing';
    }
  }

  Future<void> _startRecording() async {
    final token = ++_sessionToken;
    try {
      await widget.audioRecorder.startRecording();
      if (!mounted || token != _sessionToken) return;
      _startTimer();
      _pulseController.repeat(reverse: true);
      setState(() {
        _state = SessionState.recording;
        _failedStep = null;
        _errorMessage = null;
        _recordedAudio = null;
        _transcript = null;
        _meetingMinutes = null;
      });
    } catch (e) {
      if (!mounted || token != _sessionToken) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.recording;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _stopRecording() async {
    _stopTimer();
    _pulseController.stop();
    final token = _sessionToken;
    try {
      final audioFile = await widget.audioRecorder.stopRecording();
      if (!mounted || token != _sessionToken) return;
      _recordedAudio = audioFile;
      await _runTranscription(token);
    } catch (e) {
      if (!mounted || token != _sessionToken) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.recording;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _runTranscription(int token) async {
    final audioFile = _recordedAudio;
    if (audioFile == null) {
      _resetSession();
      return;
    }

    _startTimer();
    setState(() {
      _state = SessionState.transcribing;
      _errorMessage = null;
    });

    try {
      final transcript = await widget.sttProvider.transcribe(audioFile);
      if (!mounted || token != _sessionToken) return;
      _transcript = transcript;
      await _runMomGeneration(token);
    } catch (e) {
      _stopTimer();
      if (!mounted || token != _sessionToken) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.transcribing;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _runMomGeneration(int token) async {
    final transcript = _transcript;
    if (transcript == null) {
      await _runTranscription(token);
      return;
    }

    setState(() {
      _state = SessionState.generatingMom;
      _errorMessage = null;
    });

    try {
      final minutes = await widget.llmProvider.generateMom(transcript);
      _stopTimer();
      if (!mounted || token != _sessionToken) return;
      setState(() {
        _meetingMinutes = minutes;
        _state = SessionState.completed;
        _failedStep = null;
      });
    } catch (e) {
      _stopTimer();
      if (!mounted || token != _sessionToken) return;
      setState(() {
        _state = SessionState.error;
        _failedStep = SessionState.generatingMom;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _retry() async {
    final token = ++_sessionToken;
    if (_failedStep == SessionState.generatingMom && _transcript != null) {
      _startTimer();
      await _runMomGeneration(token);
    } else if (_failedStep == SessionState.transcribing &&
        _recordedAudio != null) {
      await _runTranscription(token);
    } else {
      _resetSession();
    }
  }

  void _cancelOrReset() {
    _sessionToken++;
    _stopTimer();
    _pulseController.stop();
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

  void _resetSession() => _cancelOrReset();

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
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: colorScheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        title: const Text('Meeting Companion'),
        centerTitle: false,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _buildMainCanvas(context),
              ),
            ),
            if (_hasMockProviders && _state == SessionState.idle)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SwitchListTile(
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
              ),
            _buildBottomBar(context),
          ],
        ),
      ),
    );
  }

  Widget _buildMainCanvas(BuildContext context) {
    switch (_state) {
      case SessionState.idle:
        return _buildIdleView(context);
      case SessionState.recording:
        return _buildRecordingView(context);
      case SessionState.transcribing:
      case SessionState.generatingMom:
        return _buildProcessingView(context);
      case SessionState.completed:
        return _buildCompletedView(context);
      case SessionState.error:
        return _buildErrorView(context);
    }
  }

  Widget _buildIdleView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final providerLabel = widget.sttProvider is MockSttProvider
        ? 'Mock Mode'
        : 'OpenRouter Connected';

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.5),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 36,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Ready to capture',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Record a meeting to generate Minutes',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Chip(
            avatar: Icon(
              Icons.cloud_done_outlined,
              size: 16,
              color: colorScheme.primary,
            ),
            label: Text(
              providerLabel,
              style: theme.textTheme.labelMedium,
            ),
            visualDensity: VisualDensity.compact,
            side: BorderSide.none,
            backgroundColor: colorScheme.surfaceContainerLow,
          ),
        ],
      ),
    );
  }

  Widget _buildRecordingView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, child) {
              final scale = 1.0 + (_pulseController.value * 0.14);
              final opacity = 0.25 - (_pulseController.value * 0.12);
              return SizedBox(
                width: 112,
                height: 112,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Transform.scale(
                      scale: scale,
                      child: Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colorScheme.error.withValues(alpha: opacity),
                        ),
                      ),
                    ),
                    child!,
                  ],
                ),
              );
            },
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colorScheme.errorContainer,
              ),
              child: Icon(
                Icons.mic_rounded,
                size: 36,
                color: colorScheme.error,
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            _formatHms(_elapsed),
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Listening to meeting audio...',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProcessingView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTranscribing = _state == SessionState.transcribing;

    return Center(
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Processing your meeting',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 20),
            _buildStepRow(
              context,
              label: 'Transcribing audio...',
              isActive: isTranscribing,
              isDone: !isTranscribing,
            ),
            const SizedBox(height: 16),
            _buildStepRow(
              context,
              label: 'Generating Minutes of Meeting...',
              isActive: !isTranscribing,
              isDone: false,
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Elapsed: ${_elapsed.inSeconds}s',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  'This may take a few minutes',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepRow(
    BuildContext context, {
    required String label,
    required bool isActive,
    required bool isDone,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Widget leading;
    if (isDone) {
      leading = Icon(Icons.check_circle_rounded, color: colorScheme.primary);
    } else if (isActive) {
      leading = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      );
    } else {
      leading = Icon(
        Icons.radio_button_unchecked_rounded,
        color: colorScheme.outlineVariant,
      );
    }

    return Row(
      children: [
        SizedBox(width: 24, height: 24, child: Center(child: leading)),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
              color: isActive || isDone
                  ? colorScheme.onSurface
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompletedView(BuildContext context) {
    final minutes = _meetingMinutes;
    if (minutes == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 8, bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSectionCard(
            context,
            title: 'Summary',
            icon: Icons.subject_rounded,
            child: Text(
              minutes.summary.isEmpty ? 'No summary provided.' : minutes.summary,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
            ),
          ),
          const SizedBox(height: 16),
          _buildSectionCard(
            context,
            title: 'Decisions',
            icon: Icons.gavel_rounded,
            backgroundColor:
                colorScheme.primaryContainer.withValues(alpha: 0.28),
            child: minutes.decisions.isEmpty
                ? Text(
                    'No decisions recorded.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < minutes.decisions.length; i++) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 7),
                              child: Icon(
                                Icons.circle,
                                size: 7,
                                color: colorScheme.primary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                minutes.decisions[i],
                                style: theme.textTheme.bodyMedium
                                    ?.copyWith(height: 1.45),
                              ),
                            ),
                          ],
                        ),
                        if (i < minutes.decisions.length - 1)
                          const SizedBox(height: 10),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          _buildSectionCard(
            context,
            title: 'Action Items',
            icon: Icons.task_alt_rounded,
            child: minutes.actionItems.isEmpty
                ? Text(
                    'No action items recorded.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                : Column(
                    children: [
                      for (var i = 0; i < minutes.actionItems.length; i++) ...[
                        _buildActionItemTile(context, minutes.actionItems[i]),
                        if (i < minutes.actionItems.length - 1)
                          const SizedBox(height: 10),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required String title,
    required IconData icon,
    required Widget child,
    Color? backgroundColor,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: backgroundColor ?? colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildActionItemTile(BuildContext context, ActionItem item) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.task,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _buildMetaPill(
                context,
                icon: Icons.person_outline_rounded,
                label: item.owner,
                backgroundColor:
                    colorScheme.secondaryContainer.withValues(alpha: 0.7),
                foregroundColor: colorScheme.onSecondaryContainer,
              ),
              _buildMetaPill(
                context,
                icon: Icons.calendar_today_outlined,
                label: item.due,
                backgroundColor: colorScheme.surfaceContainerHighest,
                foregroundColor: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetaPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color backgroundColor,
    required Color foregroundColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: foregroundColor),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: foregroundColor,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final stepName = _failedStepLabel(_failedStep);

    return Center(
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: colorScheme.error.withValues(alpha: 0.25),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 40,
              color: colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              '$stepName failed',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage ?? 'Something went wrong. Please retry.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        border: _state == SessionState.completed
            ? Border(
                top: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              )
            : null,
      ),
      child: _buildBottomActions(context),
    );
  }

  Widget _buildBottomActions(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    switch (_state) {
      case SessionState.idle:
        return Center(
          child: FilledButton.icon(
            onPressed: _startRecording,
            icon: const Icon(Icons.mic_rounded),
            label: const Text('Start Recording'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              shape: const StadiumBorder(),
            ),
          ),
        );

      case SessionState.recording:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.outlined(
              onPressed: _cancelOrReset,
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Discard',
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _stopRecording,
              icon: const Icon(Icons.stop_rounded),
              label: const Text('Stop & Generate'),
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                shape: const StadiumBorder(),
              ),
            ),
          ],
        );

      case SessionState.transcribing:
      case SessionState.generatingMom:
        return Center(
          child: OutlinedButton(
            onPressed: _cancelOrReset,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
              shape: const StadiumBorder(),
            ),
            child: const Text('Cancel'),
          ),
        );

      case SessionState.completed:
        return Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _copyMarkdown,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _exportMarkdown,
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: const Text('Export .md'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _resetSession,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New'),
              ),
            ),
          ],
        );

      case SessionState.error:
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton(
              onPressed: _resetSession,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                shape: const StadiumBorder(),
              ),
              child: const Text('Discard'),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.replay_rounded),
              label: const Text('Retry Step'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                shape: const StadiumBorder(),
              ),
            ),
          ],
        );
    }
  }
}
