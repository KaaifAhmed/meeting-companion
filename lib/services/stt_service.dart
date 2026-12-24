import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

abstract class SttProvider {
  Future<String> transcribe(File audioFile);
}

class SttException implements Exception {
  final String message;
  final int? statusCode;

  const SttException(this.message, {this.statusCode});

  @override
  String toString() =>
      statusCode != null ? 'SttException ($statusCode): $message' : 'SttException: $message';
}

/// Provider-agnostic audio transcription adapter configured for OpenRouter.
/// Automatically splits large PCM `.wav` files into manageable chunks (default 30s)
/// and joins the transcripts before returning.
class ApiSttProvider implements SttProvider {
  final String apiKey;
  final String baseUrl;
  final String model;
  final String? language;
  final Duration timeout;
  final Duration chunkDuration;
  final http.Client _client;

  ApiSttProvider({
    required this.apiKey,
    this.baseUrl = 'https://api.groq.com/openai/v1/audio/transcriptions',
    this.model = 'whisper-large-v3-turbo',
    this.language,
    this.timeout = const Duration(seconds: 120),
    this.chunkDuration = const Duration(seconds: 30),
    http.Client? client,
  }) : _client = client ?? http.Client();

  @override
  Future<String> transcribe(File audioFile) async {
    if (apiKey.trim().isEmpty) {
      throw const SttException(
        'Missing STT_API_KEY. Pass --dart-define=STT_API_KEY=your_key when running.',
      );
    }
    if (!await audioFile.exists()) {
      throw SttException('Audio file not found: ${audioFile.path}');
    }

    final chunks = await _splitWavIfNeeded(audioFile, chunkDuration);
    if (chunks == null) {
      return _transcribeSingle(audioFile);
    }

    final transcripts = <String>[];
    try {
      for (final chunk in chunks) {
        final text = await _transcribeSingle(chunk);
        if (text.isNotEmpty) {
          transcripts.add(text);
        }
      }
    } finally {
      for (final chunk in chunks) {
        if (await chunk.exists()) {
          await chunk.delete();
        }
      }
    }

    final combined = transcripts.join(' ').trim();
    if (combined.isEmpty) {
      throw const SttException('STT returned an empty transcript.');
    }
    return combined;
  }

  Future<String> _transcribeSingle(File audioFile) async {
    final uri = Uri.parse(baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl);

    http.Response response;
    try {
      final request = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer $apiKey'
        ..fields['model'] = model;

      if (language != null && language!.trim().isNotEmpty) {
        request.fields['language'] = language!.trim();
      }

      request.files.add(
        await http.MultipartFile.fromPath('file', audioFile.path),
      );

      final streamed = await _client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw const SttException('STT request timed out. Please retry.');
    } on SocketException {
      throw const SttException('Network error. Check your internet connection.');
    } catch (e) {
      throw SttException('Unexpected network error: $e');
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw SttException(
        'Authentication failed. Check your STT_API_KEY.',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode == 429) {
      throw const SttException(
        'Rate limit reached (429). Please wait and retry.',
        statusCode: 429,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SttException(
        'STT API error: ${response.body}',
        statusCode: response.statusCode,
      );
    }

    String transcript;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['text'] != null) {
        transcript = decoded['text'].toString().trim();
      } else {
        throw const SttException('STT response JSON did not contain a "text" field.');
      }
    } on SttException {
      rethrow;
    } on FormatException {
      transcript = response.body.trim();
    }

    if (transcript.isEmpty) {
      throw const SttException('STT returned an empty transcript.');
    }

    return transcript;
  }

  /// Splits a PCM `.wav` file into temporary chunk files of [duration] each.
  /// Returns `null` if the file is not a valid PCM WAV or already fits in one chunk.
  Future<List<File>?> _splitWavIfNeeded(File file, Duration duration) async {
    if (!file.path.toLowerCase().endsWith('.wav')) return null;

    final bytes = await file.readAsBytes();
    if (bytes.length < 44) return null;

    final header = ByteData.sublistView(bytes);
    // Check "RIFF" and "WAVE"
    if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE') {
      return null;
    }

    int offset = 12;
    int? audioFormat;
    int? numChannels;
    int? sampleRate;
    int? byteRate;
    int? blockAlign;
    int? bitsPerSample;
    int? dataOffset;
    int? dataSize;

    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = header.getUint32(offset + 4, Endian.little);
      final chunkDataStart = offset + 8;

      if (chunkId == 'fmt ' && chunkDataStart + 16 <= bytes.length) {
        audioFormat = header.getUint16(chunkDataStart, Endian.little);
        numChannels = header.getUint16(chunkDataStart + 2, Endian.little);
        sampleRate = header.getUint32(chunkDataStart + 4, Endian.little);
        byteRate = header.getUint32(chunkDataStart + 8, Endian.little);
        blockAlign = header.getUint16(chunkDataStart + 12, Endian.little);
        bitsPerSample = header.getUint16(chunkDataStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = chunkDataStart;
        dataSize = chunkSize;
        break;
      }

      // Chunks are word-aligned (padded to even byte count).
      offset = chunkDataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
    }

    if (audioFormat != 1 || // PCM only
        numChannels == null ||
        sampleRate == null ||
        byteRate == null ||
        blockAlign == null ||
        bitsPerSample == null ||
        dataOffset == null ||
        dataSize == null ||
        byteRate <= 0 ||
        blockAlign <= 0) {
      return null;
    }

    final actualDataEnd = (dataOffset + dataSize).clamp(0, bytes.length);
    final actualDataSize = actualDataEnd - dataOffset;
    final rawChunkBytes = byteRate * duration.inSeconds;
    final maxChunkBytes = (rawChunkBytes ~/ blockAlign) * blockAlign;

    if (maxChunkBytes <= 0 || actualDataSize <= maxChunkBytes) {
      return null;
    }

    final dir = Directory.systemTemp;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final files = <File>[];

    int pos = 0;
    int index = 0;
    while (pos < actualDataSize) {
      final remaining = actualDataSize - pos;
      final sliceLen = remaining < maxChunkBytes ? remaining : maxChunkBytes;
      final pcmSlice = bytes.sublist(dataOffset + pos, dataOffset + pos + sliceLen);

      final wavHeader = _buildWavHeader(
        dataSize: pcmSlice.length,
        numChannels: numChannels,
        sampleRate: sampleRate,
        byteRate: byteRate,
        blockAlign: blockAlign,
        bitsPerSample: bitsPerSample,
      );

      final chunkFile = File('${dir.path}/stt_chunk_${stamp}_$index.wav');
      final builder = BytesBuilder(copy: false)
        ..add(wavHeader)
        ..add(pcmSlice);
      await chunkFile.writeAsBytes(builder.takeBytes(), flush: false);
      files.add(chunkFile);

      pos += sliceLen;
      index++;
    }

    return files;
  }

  static Uint8List _buildWavHeader({
    required int dataSize,
    required int numChannels,
    required int sampleRate,
    required int byteRate,
    required int blockAlign,
    required int bitsPerSample,
  }) {
    final header = ByteData(44);
    final bytes = header.buffer.asUint8List();

    bytes.setRange(0, 4, 'RIFF'.codeUnits);
    header.setUint32(4, 36 + dataSize, Endian.little);
    bytes.setRange(8, 12, 'WAVE'.codeUnits);
    bytes.setRange(12, 16, 'fmt '.codeUnits);
    header.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    header.setUint16(20, 1, Endian.little); // PCM audio format
    header.setUint16(22, numChannels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    bytes.setRange(36, 40, 'data'.codeUnits);
    header.setUint32(40, dataSize, Endian.little);

    return bytes;
  }
}

class MockSttProvider implements SttProvider {
  bool shouldFail;
  final Duration delay;

  MockSttProvider({
    this.shouldFail = false,
    this.delay = const Duration(seconds: 2),
  });

  @override
  Future<String> transcribe(File audioFile) async {
    await Future<void>.delayed(delay);

    if (shouldFail) {
      throw Exception('Mock STT error: failed to transcribe audio.');
    }

    return _kMockUnderCutoffTranscript;
  }
}

const String _kMockUnderCutoffTranscript = '''
Speaker 1: Assalam-o-Alaikum sab ko, okay let's start, Bilal abhi join kar raha hai shayad?
Speaker 2: Haan usne WhatsApp pe message kiya tha ke traffic mein phansa hua hai, 5 minute mein aata hai.
Speaker 1: Chalein start karte hain. Sab se pehle checkout flow ke bugs ki baat karte hain.
Speaker 3: Promo code wala bug jo tha iOS build 2.4 pe, main ne fix push kar diya hai lekin review pending hai.
Speaker 1: Okay great, Saad tum aaj shaam tak PR review kar loge?
Speaker 2: Kal subah 11 baje tak kar dunga, pakka.
Speaker 1: Is release mein Redis retry queue skip karenge, just log failed webhooks to Sentry.
Speaker 3: Staging server slow chal raha hai, database logs bhar gaye hain. Kisi ko cleanup script chalani paregi.
Speaker 1: Isko backlog mein daal ke rakhte hain, abhi unassigned hai.
Speaker 1: Let's push dark mode to next Wednesday instead. Bilal tum marketing ko aaj inform kar dena.
Speaker 3: Client ne invoice PDF ka font change karne ko bola hai — Arial ki jagah Inter.
Speaker 1: Usman tum yeh dekh lena, deadline abhi confirm nahi hai jab client brand kit bhejega tab dekhenge.
Speaker 1: Onboarding video definitely click-to-play rakho. Thanks everyone, Allah Hafiz.
''';
