import 'dart:async';
import 'dart:typed_data';

import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

/// Streams mono, 16 kHz, 16-bit PCM microphone audio and converts each chunk
/// into a normalized `Float32List` (`[-1.0, 1.0]`).
class AudioCaptureService {
  static const int sampleRate = 16000;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _subscription;
  bool _isRecording = false;

  bool get isRecording => _isRecording;

  /// Requests microphone permission if needed.
  Future<bool> ensurePermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  /// Starts streaming normalized 16 kHz mono PCM frames to [onSamples].
  Future<void> start({
    required void Function(Float32List samples) onSamples,
    void Function(Object error)? onError,
  }) async {
    if (_isRecording) return;

    final granted = await ensurePermission();
    if (!granted) {
      throw StateError('Microphone permission denied.');
    }

    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
      ),
    );

    _isRecording = true;
    _subscription = stream.listen(
      (bytes) {
        final samples = pcm16BytesToFloat32(bytes);
        if (samples.isNotEmpty) {
          onSamples(samples);
        }
      },
      onError: (Object error) {
        onError?.call(error);
      },
      cancelOnError: false,
    );
  }

  /// Stops the microphone stream and releases the active subscription.
  Future<void> stop() async {
    if (!_isRecording) return;
    _isRecording = false;
    await _subscription?.cancel();
    _subscription = null;
    await _recorder.stop();
  }

  /// Disposes the underlying [AudioRecorder].
  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
  }

  /// Converts little-endian 16-bit signed PCM bytes into `Float32List` in `[-1.0, 1.0]`.
  static Float32List pcm16BytesToFloat32(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    if (sampleCount == 0) return Float32List(0);

    final data = ByteData.sublistView(bytes);
    final out = Float32List(sampleCount);
    for (var i = 0; i < sampleCount; i++) {
      final sample = data.getInt16(i * 2, Endian.little);
      out[i] = sample / 32768.0;
    }
    return out;
  }
}
