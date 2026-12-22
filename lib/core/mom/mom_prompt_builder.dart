import '../models/utterance.dart';

/// Builds grounded, deterministic extraction prompts for Stage 2 MoM generation.
class MomPromptBuilder {
  const MomPromptBuilder();

  /// Joins utterances into a speaker-tagged plain text transcript.
  String formatTranscript(List<Utterance> utterances) {
    return utterances.map((u) => u.toString()).join('\n');
  }

  /// Builds a strict JSON-only prompt suitable for small on-device models
  /// (e.g., Qwen2.5-0.5B-Instruct) handling bilingual Urdu + English meetings.
  String buildPrompt(
    List<Utterance> utterances, {
    int? chunkIndex,
    int? totalChunks,
  }) {
    final transcript = formatTranscript(utterances);
    final chunkNote = (chunkIndex != null && totalChunks != null && totalChunks > 1)
        ? '\nNOTE: This is chunk ${chunkIndex + 1} of $totalChunks of a longer meeting. '
            'Extract only facts present in this chunk.\n'
        : '';

    return '''
You are a precise Minutes of Meeting (MoM) extractor.
The transcript is a meeting spoken in mixed Urdu (Roman Urdu) and English.

Rules:
- Extract ONLY facts explicitly stated in the transcript. Never guess or invent names, tasks, or dates.
- Output in clear English. Preserve proper names, technical terms, and numbers.
- Decisions: record ONLY final agreed decisions. If an earlier proposal is changed or rejected, record only the final outcome. Do NOT include procedural remarks (e.g., "meeting adjourned", greetings).
- Action items: record ONLY concrete tasks to be done (never topic titles or status updates).
- Owner: use the named person assigned to the task (NOT the speaker who asked them to do it). If no owner is stated, use "Unassigned".
- Due: use the exact date/timeframe stated. If no deadline is stated, use "TBD".
- Ignore small talk and off-topic chatter.
$chunkNote
Return ONLY a valid JSON object matching this exact schema (no markdown, no explanation):
{
  "summary": "concise factual overview of topics and outcomes",
  "decisions": [
    "final agreed decision"
  ],
  "action_items": [
    {
      "task": "concrete deliverable",
      "owner": "assigned name if stated, else Unassigned",
      "due": "deadline/timeframe if stated, else TBD"
    }
  ]
}

TRANSCRIPT:
$transcript

JSON:
''';
  }
}
