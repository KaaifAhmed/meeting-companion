import 'dart:io';

import 'method_channel_llm_adapter.dart';

typedef DownloadProgressCallback = void Function(int receivedBytes, int totalBytes);

/// Handles the one-time on-device download of the `.litertlm` model bundle.
///
/// Once downloaded into app-private storage (`files/models/`), the user can
/// turn off Wi-Fi and run the entire app strictly offline.
class ModelDownloadService {
  static const String defaultModelFileName = 'qwen2.5-0.5b-instruct.litertlm';

  /// Default Hugging Face resolve URL for the Qwen2.5-0.5B-Instruct LiteRT
  /// model. Users can override this in the UI before downloading.
  static const String defaultModelUrl =
      'https://huggingface.co/litert-community/Qwen2.5-0.5B-Instruct/resolve/main/$defaultModelFileName';

  final MethodChannelLlmAdapter _adapter;
  final String fileName;

  ModelDownloadService({
    required MethodChannelLlmAdapter adapter,
    this.fileName = defaultModelFileName,
  }) : _adapter = adapter;

  /// Resolves the full local path where the model bundle lives.
  Future<String> getModelPath() async {
    final dir = await _adapter.getModelDir();
    return '$dir${Platform.pathSeparator}$fileName';
  }

  /// Returns `true` if a non-empty local model file already exists.
  Future<bool> isModelDownloaded() async {
    final path = await getModelPath();
    final file = File(path);
    return file.existsSync() && file.lengthSync() > 0;
  }

  /// Downloads the model from [url] into app-private storage with streaming
  /// progress callbacks. Writes to a `.part` file first and renames atomically
  /// upon completion so partial downloads are never treated as valid.
  Future<String> downloadModel({
    required String url,
    required DownloadProgressCallback onProgress,
  }) async {
    final targetPath = await getModelPath();
    final partPath = '$targetPath.part';
    final partFile = File(partPath);
    if (partFile.existsSync()) {
      await partFile.delete();
    }

    final client = HttpClient();
    IOSink? sink;

    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Download failed with HTTP ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }

      final totalBytes = response.contentLength;
      var receivedBytes = 0;

      sink = partFile.openWrite();
      await for (final chunk in response) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        onProgress(receivedBytes, totalBytes);
      }

      await sink.flush();
      await sink.close();
      sink = null;

      await partFile.rename(targetPath);
      return targetPath;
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
}
