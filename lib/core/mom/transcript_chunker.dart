import '../models/utterance.dart';

/// Splits a transcript into a single pass when under the cutoff, or into
/// multiple utterance-aligned chunks when over the cutoff.
class TranscriptChunker {
  /// Default character cutoff (~1,000–1,200 tokens for mixed Urdu/English),
  /// leaving headroom for prompt instructions and JSON output within a 2K–4K
  /// context window on mobile.
  static const int defaultMaxCharsPerChunk = 4000;

  final int maxCharsPerChunk;

  const TranscriptChunker({
    this.maxCharsPerChunk = defaultMaxCharsPerChunk,
  }) : assert(maxCharsPerChunk > 0, 'maxCharsPerChunk must be positive');

  /// Returns `[utterances]` unchanged when its formatted length fits within
  /// [maxCharsPerChunk]. Otherwise splits along utterance boundaries.
  List<List<Utterance>> chunk(List<Utterance> utterances) {
    if (utterances.isEmpty) return const [];

    final chunks = <List<Utterance>>[];
    var currentChunk = <Utterance>[];
    var currentLength = 0;

    for (final utterance in utterances) {
      final lineLength = utterance.toString().length + 1; // +1 for newline

      if (currentChunk.isNotEmpty && currentLength + lineLength > maxCharsPerChunk) {
        chunks.add(currentChunk);
        currentChunk = <Utterance>[];
        currentLength = 0;
      }

      currentChunk.add(utterance);
      currentLength += lineLength;
    }

    if (currentChunk.isNotEmpty) {
      chunks.add(currentChunk);
    }

    return chunks;
  }

  /// Splits [utterances] into [chunkCount] balanced, utterance-aligned chunks
  /// (clamped to `[1, utterances.length]`).
  List<List<Utterance>> chunkInto(List<Utterance> utterances, int chunkCount) {
    if (utterances.isEmpty) return const [];
    final clamped = chunkCount.clamp(1, utterances.length);
    if (clamped == 1) return [utterances];

    final chunks = <List<Utterance>>[];
    final baseSize = utterances.length ~/ clamped;
    final remainder = utterances.length % clamped;
    var start = 0;

    for (var i = 0; i < clamped; i++) {
      final size = baseSize + (i < remainder ? 1 : 0);
      chunks.add(utterances.sublist(start, start + size));
      start += size;
    }

    return chunks;
  }
}
