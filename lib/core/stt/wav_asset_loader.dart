import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Loads a PCM16 `.wav` Flutter asset, converts it to normalized mono
/// `Float32List` (`[-1.0, 1.0]`), and resamples to [targetSampleRate] (16 kHz)
/// using linear interpolation so it can be fed directly into `LocalSttAdapter`.
class WavAssetLoader {
  const WavAssetLoader();

  static const int defaultTargetSampleRate = 16000;

  Future<Float32List> loadAsFloat32(
    String assetPath, {
    int targetSampleRate = defaultTargetSampleRate,
  }) async {
    final byteData = await rootBundle.load(assetPath);
    return decodeWavToFloat32(
      byteData,
      targetSampleRate: targetSampleRate,
    );
  }

  /// Decodes a RIFF/WAVE PCM16 buffer into normalized mono `Float32List`
  /// resampled to [targetSampleRate].
  static Float32List decodeWavToFloat32(
    ByteData data, {
    int targetSampleRate = defaultTargetSampleRate,
  }) {
    if (data.lengthInBytes < 44) {
      throw const FormatException('WAV file is too short.');
    }

    var offset = 12; // Skip RIFF header (12 bytes)
    var numChannels = 1;
    var sampleRate = targetSampleRate;
    var bitsPerSample = 16;
    var dataOffset = -1;
    var dataLength = 0;

    while (offset + 8 <= data.lengthInBytes) {
      final chunkId = String.fromCharCodes([
        data.getUint8(offset),
        data.getUint8(offset + 1),
        data.getUint8(offset + 2),
        data.getUint8(offset + 3),
      ]);
      final chunkSize = data.getUint32(offset + 4, Endian.little);
      offset += 8;

      if (chunkId == 'fmt ' && chunkSize >= 16) {
        numChannels = data.getUint16(offset + 2, Endian.little);
        sampleRate = data.getUint32(offset + 4, Endian.little);
        bitsPerSample = data.getUint16(offset + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = offset;
        dataLength = chunkSize;
        break;
      }

      offset += chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (dataOffset == -1 || dataLength <= 0) {
      throw const FormatException('WAV data chunk not found.');
    }
    if (bitsPerSample != 16) {
      throw FormatException('Only 16-bit PCM WAV is supported (got $bitsPerSample-bit).');
    }

    final safeEnd = (dataOffset + dataLength).clamp(0, data.lengthInBytes);
    final frameSize = 2 * numChannels;
    final frameCount = (safeEnd - dataOffset) ~/ frameSize;
    final mono = Float32List(frameCount);

    for (var i = 0; i < frameCount; i++) {
      var sum = 0.0;
      for (var ch = 0; ch < numChannels; ch++) {
        final sample = data.getInt16(dataOffset + i * frameSize + ch * 2, Endian.little);
        sum += sample / 32768.0;
      }
      mono[i] = sum / numChannels;
    }

    if (sampleRate == targetSampleRate || mono.isEmpty) {
      return mono;
    }

    return _resampleLinear(mono, sampleRate, targetSampleRate);
  }

  static Float32List _resampleLinear(
    Float32List input,
    int sourceRate,
    int targetRate,
  ) {
    final ratio = sourceRate / targetRate;
    final outputLength = (input.length / ratio).floor();
    final output = Float32List(outputLength);

    for (var i = 0; i < outputLength; i++) {
      final srcIndex = i * ratio;
      final index0 = srcIndex.floor();
      final index1 = (index0 + 1 < input.length) ? index0 + 1 : index0;
      final frac = srcIndex - index0;
      output[i] = input[index0] * (1.0 - frac) + input[index1] * frac;
    }
    return output;
  }
}
