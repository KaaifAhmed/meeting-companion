import 'dart:math' as math;
import 'dart:typed_data';

/// Lightweight online speaker clustering using cosine similarity over L2-normalized
/// speaker embeddings produced by `sherpa_onnx`.
class SpeakerClusterer {
  final double similarityThreshold;
  final List<Float32List> _centroids = [];
  final List<int> _counts = [];

  SpeakerClusterer({this.similarityThreshold = 0.55});

  /// Assigns a consistent speaker label (`'Speaker 1'`, `'Speaker 2'`, ...) for
  /// the given [embedding] and updates its cluster centroid incrementally.
  String assignSpeaker(Float32List embedding) {
    if (embedding.isEmpty) return 'Speaker 1';

    final normalized = _normalize(embedding);
    var bestIndex = -1;
    var bestScore = -1.0;

    for (var i = 0; i < _centroids.length; i++) {
      final score = _dot(normalized, _centroids[i]);
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }

    if (bestIndex != -1 && bestScore >= similarityThreshold) {
      _updateCentroid(bestIndex, normalized);
      return 'Speaker ${bestIndex + 1}';
    }

    _centroids.add(normalized);
    _counts.add(1);
    return 'Speaker ${_centroids.length}';
  }

  /// Clears all stored speaker clusters (e.g., on session reset/dispose).
  void reset() {
    _centroids.clear();
    _counts.clear();
  }

  int get speakerCount => _centroids.length;

  Float32List _normalize(Float32List v) {
    var sumSq = 0.0;
    for (var i = 0; i < v.length; i++) {
      sumSq += v[i] * v[i];
    }
    final norm = math.sqrt(sumSq);
    if (norm == 0.0) return Float32List.fromList(v);

    final out = Float32List(v.length);
    for (var i = 0; i < v.length; i++) {
      out[i] = v[i] / norm;
    }
    return out;
  }

  double _dot(Float32List a, Float32List b) {
    final len = math.min(a.length, b.length);
    var sum = 0.0;
    for (var i = 0; i < len; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  void _updateCentroid(int index, Float32List sample) {
    final count = _counts[index];
    final centroid = _centroids[index];
    final updated = Float32List(centroid.length);
    for (var i = 0; i < centroid.length; i++) {
      updated[i] = (centroid[i] * count + sample[i]) / (count + 1);
    }
    _centroids[index] = _normalize(updated);
    _counts[index] = count + 1;
  }
}
