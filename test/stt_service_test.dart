import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_companion/services/stt_service.dart';

void main() {
  late File tempAudio;

  setUp(() async {
    tempAudio = File(
      '${Directory.systemTemp.path}/stt_test_${DateTime.now().microsecondsSinceEpoch}.m4a',
    );
    await tempAudio.writeAsBytes([1, 2, 3, 4]);
  });

  tearDown(() async {
    if (await tempAudio.exists()) {
      await tempAudio.delete();
    }
  });

  group('ApiSttProvider', () {
    test('sends multipart request and returns parsed transcript text', () async {
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://api.example.com/v1/audio/transcriptions',
        );
        expect(request.headers['Authorization'], 'Bearer test-key');

        return http.Response(
          jsonEncode({'text': '  Assalam-o-Alaikum, let us start.  '}),
          200,
        );
      });

      final provider = ApiSttProvider(
        apiKey: 'test-key',
        baseUrl: 'https://api.example.com/v1',
        model: 'whisper-large-v3',
        client: client,
      );

      final result = await provider.transcribe(tempAudio);
      expect(result, 'Assalam-o-Alaikum, let us start.');
    });

    test('throws SttException on missing apiKey', () async {
      final provider = ApiSttProvider(apiKey: '');
      expect(
        () => provider.transcribe(tempAudio),
        throwsA(isA<SttException>()),
      );
    });

    test('throws SttException with statusCode on 401 and 429', () async {
      final client401 = MockClient((_) async => http.Response('unauthorized', 401));
      final p401 = ApiSttProvider(apiKey: 'bad', client: client401);
      expect(
        () => p401.transcribe(tempAudio),
        throwsA(isA<SttException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      final client429 = MockClient((_) async => http.Response('rate limit', 429));
      final p429 = ApiSttProvider(apiKey: 'key', client: client429);
      expect(
        () => p429.transcribe(tempAudio),
        throwsA(isA<SttException>().having((e) => e.statusCode, 'statusCode', 429)),
      );
    });

    test('throws SttException on empty transcript', () async {
      final client = MockClient((_) async {
        return http.Response(jsonEncode({'text': '   '}), 200);
      });

      final provider = ApiSttProvider(apiKey: 'key', client: client);
      expect(
        () => provider.transcribe(tempAudio),
        throwsA(isA<SttException>()),
      );
    });

    test('splits long PCM wav into chunks and combines transcripts', () async {
      // 16kHz mono 16-bit PCM = 32000 bytes/sec; build a 3-second WAV.
      const sampleRate = 16000;
      const numChannels = 1;
      const bitsPerSample = 16;
      const blockAlign = numChannels * (bitsPerSample ~/ 8);
      const byteRate = sampleRate * blockAlign;
      const dataSize = byteRate * 3;

      final wavFile = File(
        '${Directory.systemTemp.path}/stt_chunk_test_${DateTime.now().microsecondsSinceEpoch}.wav',
      );
      final header = ByteData(44);
      final hBytes = header.buffer.asUint8List();
      hBytes.setRange(0, 4, 'RIFF'.codeUnits);
      header.setUint32(4, 36 + dataSize, Endian.little);
      hBytes.setRange(8, 12, 'WAVE'.codeUnits);
      hBytes.setRange(12, 16, 'fmt '.codeUnits);
      header.setUint32(16, 16, Endian.little);
      header.setUint16(20, 1, Endian.little);
      header.setUint16(22, numChannels, Endian.little);
      header.setUint32(24, sampleRate, Endian.little);
      header.setUint32(28, byteRate, Endian.little);
      header.setUint16(32, blockAlign, Endian.little);
      header.setUint16(34, bitsPerSample, Endian.little);
      hBytes.setRange(36, 40, 'data'.codeUnits);
      header.setUint32(40, dataSize, Endian.little);

      final builder = BytesBuilder()
        ..add(hBytes)
        ..add(Uint8List(dataSize));
      await wavFile.writeAsBytes(builder.takeBytes());

      try {
        int callCount = 0;
        final client = MockClient((request) async {
          callCount++;
          return http.Response(jsonEncode({'text': 'Part $callCount'}), 200);
        });

        final provider = ApiSttProvider(
          apiKey: 'key',
          baseUrl: 'https://openrouter.ai/api/v1',
          chunkDuration: const Duration(seconds: 1),
          client: client,
        );

        final result = await provider.transcribe(wavFile);
        expect(callCount, 3);
        expect(result, 'Part 1 Part 2 Part 3');
      } finally {
        if (await wavFile.exists()) {
          await wavFile.delete();
        }
      }
    });
  });
}
