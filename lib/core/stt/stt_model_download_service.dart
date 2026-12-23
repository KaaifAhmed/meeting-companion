import 'dart:io';

import '../llm/method_channel_llm_adapter.dart';

typedef SttDownloadProgressCallback = void Function(
  String fileName,
  int fileIndex,
  int totalFiles,
  int receivedBytes,
  int totalBytes,
);

/// Describes a single downloadable Stage 1 ONNX/token asset.
class SttModelAsset {
  final String fileName;
  final String url;

  const SttModelAsset({
    required this.fileName,
    required this.url,
  });
}

/// Handles the one-time download of Stage 1 STT models (`sherpa_onnx`) into
/// app-private storage (`<filesDir>/models/stt/`) so users never have to
/// sideload files manually.
class SttModelDownloadService {
  static const List<SttModelAsset> defaultAssets = [
    SttModelAsset(
      fileName: 'silero_vad.int8.onnx',
      url:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.int8.onnx',
    ),
    SttModelAsset(
      fileName: 'small-encoder.int8.onnx',
      url:
          'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-small/resolve/main/small-encoder.int8.onnx',
    ),
    SttModelAsset(
      fileName: 'small-decoder.int8.onnx',
      url:
          'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-small/resolve/main/small-decoder.int8.onnx',
    ),
    SttModelAsset(
      fileName: 'small-tokens.txt',
      url:
          'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-small/resolve/main/small-tokens.txt',
    ),
  ];

  final MethodChannelLlmAdapter _pathHelper;
  final List<SttModelAsset> assets;

  SttModelDownloadService({
    required MethodChannelLlmAdapter pathHelper,
    this.assets = defaultAssets,
  }) : _pathHelper = pathHelper;

  /// Resolves `<filesDir>/models/stt/` and ensures the directory exists.
  Future<String> getSttModelDir() async {
    final baseDir = await _pathHelper.getModelDir();
    final sttDir = Directory('$baseDir${Platform.pathSeparator}stt');
    if (!sttDir.existsSync()) {
      await sttDir.create(recursive: true);
    }
    return sttDir.path;
  }

  /// Returns the list of assets that are missing or empty locally.
  Future<List<SttModelAsset>> getMissingAssets() async {
    final dir = await getSttModelDir();
    final missing = <SttModelAsset>[];
    for (final asset in assets) {
      final file = File('$dir${Platform.pathSeparator}${asset.fileName}');
      if (!file.existsSync() || file.lengthSync() == 0) {
        missing.add(asset);
      }
    }
    return missing;
  }

  /// Returns `true` when all required STT model files are present locally.
  Future<bool> areAllModelsDownloaded() async {
    final missing = await getMissingAssets();
    return missing.isEmpty;
  }

  /// Downloads any missing STT model files into `<filesDir>/models/stt/`.
  /// Each file is streamed to a `.part` file and renamed atomically.
  Future<String> downloadMissingModels({
    required SttDownloadProgressCallback onProgress,
  }) async {
    final dir = await getSttModelDir();
    final missing = await getMissingAssets();

    for (var i = 0; i < missing.length; i++) {
      final asset = missing[i];
      final targetPath = '$dir${Platform.pathSeparator}${asset.fileName}';
      final partPath = '$targetPath.part';
      final partFile = File(partPath);
      if (partFile.existsSync()) {
        await partFile.delete();
      }

      final client = HttpClient();
      IOSink? sink;
      try {
        final request = await client.getUrl(Uri.parse(asset.url));
        final response = await request.close();

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(
            'Failed to download ${asset.fileName}: HTTP ${response.statusCode}',
            uri: Uri.parse(asset.url),
          );
        }

        final totalBytes = response.contentLength;
        var receivedBytes = 0;

        sink = partFile.openWrite();
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress(asset.fileName, i + 1, missing.length, receivedBytes, totalBytes);
        }

        await sink.flush();
        await sink.close();
        sink = null;

        await partFile.rename(targetPath);
      } catch (_) {
        await sink?.close();
        if (partFile.existsSync()) {
          await partFile.delete();
        }
        rethrow;
      } finally {
        client.close(force: true);
      }
    }

    return dir;
  }
}
