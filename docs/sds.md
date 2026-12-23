# AI Meeting Companion — System Architecture & Design (SDS v2.0)

**Version:** 2.0 (Cloud API Architecture)  
**Status:** Finalized for Implementation  
**Tech Stack:** Flutter / Dart (pure Dart, zero native ML plugins)

---

## 1. High-Level Architecture

```text
+-------------------------------------------------------------------+
|                     Flutter Presentation Layer                    |
|  - home_screen.dart                                               |
|    • Record / Stop button       • State / progress indicator      |
|    • Markdown MoM viewer        • Copy / Export .md               |
+---------------------------------+---------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
|                     Core Services & Data Models                   |
|  - audio_recorder_service.dart  (Mic -> local .m4a / .wav file)   |
|  - stt_service.dart             (Abstract STT provider interface) |
|  - llm_service.dart             (Abstract LLM provider interface) |
|  - mom_models.dart              (JSON parser + Markdown renderer) |
+----------------+----------------------------------+---------------+
                 |                                  |
                 v                                  v
      [External STT API]                 [External LLM API]
      (Pluggable Adapter)                (Pluggable Adapter)

```

---

## 2. Project File Structure

```text
lib/
├── main.dart
├── services/
│   ├── audio_recorder_service.dart   # Record to .m4a/.wav, return File path
│   ├── stt_service.dart              # Abstract SttProvider + active adapter
│   └── llm_service.dart              # Abstract LlmProvider + active adapter
├── models/
│   └── mom_models.dart               # MeetingMinutes DTO + toMarkdown()
└── screens/
    └── home_screen.dart              # Minimal UI & session state machine

```

---

## 3. Session State Machine

```text
IDLE ──(Start)──▶ RECORDING ──(Stop)──▶ TRANSCRIBING ──▶ GENERATING_MOM ──▶ COMPLETED
                                              │                 │
                                              └────(Error)──────┴──▶ ERROR (Retry)

```

---

## 4. Data Contracts & Adapter Interfaces

### 4.1 `AudioRecorderService`

* `Future<void> startRecording()`
* `Future<File> stopRecording()` *(returns local `.m4a` / `.wav` file)*

### 4.2 `SttProvider`

* `Future<String> transcribe(File audioFile)`
* Sends recorded audio to the configured external STT endpoint and returns the raw transcript string.



### 4.3 `LlmProvider`

* `Future<MeetingMinutes> generateMom(String transcript)`
* Sends the full transcript in **one single pass** (with deterministic decoding) to the configured external LLM endpoint and returns a parsed `MeetingMinutes` object.



### 4.4 Standardized MoM JSON Schema

```json
{
  "summary": "string (concise factual overview of the meeting)",
  "decisions": [
    "string (explicit final decision agreed upon)"
  ],
  "action_items": [
    {
      "task": "string (concrete deliverable)",
      "owner": "string (name/speaker if stated, else \"Unassigned\")",
      "due": "string (date/timeframe if stated, else \"TBD\")"
    }
  ]
}

```

---

## 5. Archived / Removed Components (From v1.0)

* On-device STT engines, Silero VAD, Whisper binaries, speaker diarization, background Dart `Isolate`.
* On-device LLM runtimes, native Kotlin/Swift `MethodChannel` bindings, bundled model weights.
* Cutoff-based transcript chunker and chunk-merging logic.
