import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

abstract class AudioRecorderService {
  Future<void> startRecording();
  Future<File> stopRecording();
  Future<void> dispose();
}

class RealAudioRecorderService implements AudioRecorderService {
  final AudioRecorder _recorder = AudioRecorder();
  String? _currentPath;

  @override
  Future<void> startRecording() async {
    final hasPermission = await _recorder.hasPermission();
    if (!hasPermission) {
      throw StateError(
        'Microphone permission denied. Please grant RECORD_AUDIO permission.',
      );
    }

    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/meeting_${DateTime.now().millisecondsSinceEpoch}.m4a';
    _currentPath = path;

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
      ),
      path: path,
    );
  }

  @override
  Future<File> stopRecording() async {
    final path = await _recorder.stop() ?? _currentPath;
    _currentPath = null;

    if (path == null || path.isEmpty) {
      throw StateError('Recording stopped but no output file was produced.');
    }

    return File(path);
  }

  @override
  Future<void> dispose() async {
    await _recorder.dispose();
  }
}

class FixtureAudioRecorderService implements AudioRecorderService {
  final String assetPath;

  FixtureAudioRecorderService({
    this.assetPath = 'test/fixtures/undercut.wav',
  });

  @override
  Future<void> startRecording() async {}

  @override
  Future<File> stopRecording() async {
    final bytes = await rootBundle.load(assetPath);
    final dir = await getTemporaryDirectory();
    final fileName = assetPath.split('/').last;
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes.buffer.asUint8List());
    return file;
  }

  @override
  Future<void> dispose() async {}
}

class MockAudioRecorderService implements AudioRecorderService {
  bool _isRecording = false;

  @override
  Future<void> startRecording() async {
    _isRecording = true;
  }

  @override
  Future<File> stopRecording() async {
    if (!_isRecording) {
      throw StateError('No active recording to stop.');
    }
    _isRecording = false;
    return File('${Directory.systemTemp.path}/mock_meeting.m4a');
  }

  @override
  Future<void> dispose() async {
    _isRecording = false;
  }
}
