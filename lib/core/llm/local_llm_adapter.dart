/// Configuration for loading an on-device LiteRT-LM model bundle.
class LlmModelConfig {
  final String modelPath;
  final int maxNumTokens;
  final double temperature;

  const LlmModelConfig({
    required this.modelPath,
    this.maxNumTokens = 2048,
    this.temperature = 0.0,
  });
}

/// Abstract, swappable adapter for strictly on-device LLM inference.
///
/// Implementations must never make network calls or fall back to cloud APIs.
abstract class LocalLlmAdapter {
  /// Whether a native model instance is currently loaded in memory.
  bool get isLoaded;

  /// Loads the configured `.litertlm` model into native memory.
  Future<void> loadModel({
    required String modelPath,
    required int maxNumTokens,
    double temperature = 0.0,
  });

  /// Runs deterministic text generation using a serialized single-call lock.
  Future<String> generate(String prompt);

  /// Unloads the model and releases all native runtime memory.
  Future<void> unloadModel();
}
