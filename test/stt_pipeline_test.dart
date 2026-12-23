import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_companion/core/stt/audio_capture_service.dart';
import 'package:meeting_companion/core/stt/speaker_clusterer.dart';

void main() {
  group('AudioCaptureService.pcm16BytesToFloat32', () {
    test('normalizes 16-bit little-endian PCM to [-1.0, 1.0]', () {
      final data = ByteData(6)
        ..setInt16(0, 0, Endian.little)
        ..setInt16(2, 16384, Endian.little)
        ..setInt16(4, -32768, Endian.little);

      final floats = AudioCaptureService.pcm16BytesToFloat32(
        data.buffer.asUint8List(),
      );

      expect(floats, hasLength(3));
      expect(floats[0], closeTo(0.0, 1e-6));
      expect(floats[1], closeTo(0.5, 1e-6));
      expect(floats[2], closeTo(-1.0, 1e-6));
    });
  });

  group('SpeakerClusterer', () {
    test('groups similar embeddings and separates distinct speakers', () {
      final clusterer = SpeakerClusterer(similarityThreshold: 0.7);

      final s1a = clusterer.assignSpeaker(Float32List.fromList([1, 0, 0]));
      final s2a = clusterer.assignSpeaker(Float32List.fromList([0, 1, 0]));
      final s1b = clusterer.assignSpeaker(Float32List.fromList([0.95, 0.1, 0]));
      final s2b = clusterer.assignSpeaker(Float32List.fromList([0.1, 0.95, 0]));

      expect(s1a, 'Speaker 1');
      expect(s2a, 'Speaker 2');
      expect(s1b, 'Speaker 1');
      expect(s2b, 'Speaker 2');
      expect(clusterer.speakerCount, 2);

      clusterer.reset();
      expect(clusterer.speakerCount, 0);
    });
  });
}
