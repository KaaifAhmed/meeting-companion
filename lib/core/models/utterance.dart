/// A single speaker-attributed utterance produced by Stage 1 (STT + Diarization).
class Utterance {
  final String speaker;
  final String text;

  const Utterance({
    required this.speaker,
    required this.text,
  });

  factory Utterance.fromJson(Map<String, dynamic> json) {
    return Utterance(
      speaker: (json['speaker'] as String?)?.trim().isNotEmpty == true
          ? (json['speaker'] as String).trim()
          : 'Unknown Speaker',
      text: (json['text'] as String?)?.trim() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'speaker': speaker,
        'text': text,
      };

  @override
  String toString() => '$speaker: $text';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Utterance &&
          runtimeType == other.runtimeType &&
          speaker == other.speaker &&
          text == other.text;

  @override
  int get hashCode => Object.hash(speaker, text);
}
