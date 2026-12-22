# AI Meeting Companion — System Architecture & Design (v1.0)

**Version:** 1.0 (Physical Meetings, 100% On-Device Mobile)
**Status:** Finalized for Implementation
**Client:** Flutter (Android for v1.0; iOS deferred)
**Processing Mode:** Sequential Two-Stage On-Device Pipeline (Zero Backend / Zero Cloud)
**Memory Budget:** ~800 MB total model bundle | <550 MB peak runtime RAM

---

## 1. Architectural Principles

1. **In-Process Modularity (No Backend Server):** All layers run inside the Flutter app. Clean Dart/native interfaces separate UI, orchestration, AI runtimes, and future storage—allowing a server or Chrome extension to be added later without rewriting core logic.
2. **Strict Mutual Exclusion (Two-Stage Lifecycle):** STT (`sherpa_onnx`) and LLM (`LiteRT-LM`) are **never** loaded in memory at the same time. Stage 1 must fully release native memory before Stage 2 initializes.
3. **Model-Agnostic Escalation:** The LLM adapter reads a configured `.litertlm` bundle path so models can be swapped seamlessly:
   - **Default (v1.0):** `Qwen2.5-0.5B-Instruct` (~520 MB; prefer INT8 or block-wise quantized build over aggressive 4-bit channel-wise quantization to protect structured extraction accuracy)
   - **Optional Lightweight Alternative:** Fine-tuned `gemma-3-270m-it`
   - **Escalation Path (if MoM quality falls short):** `Gemma 3 1B` → `Gemma 4 E2B`
4. **MoM Quality First:** Deterministic decoding (`temperature = 0.0`), capped `maxNumTokens`, unused modalities and thinking mode disabled, and strict JSON schema output with `"Unassigned"` / `"TBD"` fallbacks.

---

## 2. High-Level Component Architecture

```text
+-------------------------------------------------------------------+
|                     Flutter Presentation Layer                    |
|  - Record / Stop controls       - Stage transition indicator      |
|  - MoM viewer / Copy / Export .md                                 |
+---------------------------------+---------------------------------+
                                  |
                                  v
+-------------------------------------------------------------------+
|                Core Domain & Pipeline Orchestrator                |
|  - Session State Machine: IDLE -> RECORDING -> UNLOADING_STT      |
|                           -> GENERATING_MOM -> COMPLETED          |
|  - In-memory Transcript Buffer (List<Utterance>)                  |
|  - Single-Pass / Cutoff Chunker & JSON Schema Validator / Merger  |
+----------------+----------------------------------+---------------+
                 |                                  |
      [Stage 1: Active]                  [Stage 2: Active]
      (LLM unloaded)                     (STT unloaded)
                 |                                  |
                 v                                  v
+--------------------------------+  +-------------------------------+
|    LocalSttAdapter (Dart FFI)  |  |  LocalLlmAdapter (Platform    |
|    Runtime: sherpa_onnx        |  |  Channel: Kotlin)             |
|                                |  |  Runtime: Google LiteRT-LM    |
|  - Silero VAD (~2 MB)          |  |                               |
|  - whisper-small INT8 (~280MB) |  |  - .litertlm bundle (~520 MB) |
|  - Speaker Diarization (~15MB) |  |    (Qwen2.5-0.5B-Instruct)    |
|                                |  |  - temperature = 0.0          |
|  Peak RAM: ~350–450 MB         |  |  - maxNumTokens capped        |
|                                |  |  - Thinking/modalities OFF    |
|                                |  |                               |
|                                |  |  Peak RAM: ~550 MB            |
+--------------------------------+  +-------------------------------+

```

---

## 3. Sequential Two-Stage Execution Flow

### Stage 1: Live Capture & Incremental Transcription (`RECORDING`)

1. **Mic Capture:** App records mono 16 kHz PCM audio from the device microphone.
2. **VAD Segmentation:** `sherpa_onnx` runs **Silero VAD** (~2 MB) continuously to detect natural speech pauses and slice complete utterances (avoiding heavy overlapping streaming overhead).
3. **ASR + Diarization:** Each completed utterance is passed once to:
* **`whisper-small` (INT8, ~280 MB)** for bilingual **Urdu + English** transcription.
* **Lightweight speaker embedding clustering (~15 MB)** to assign a speaker tag (e.g., `Speaker 1`, `Speaker 2`).


4. **In-Memory Append:** Each result is appended to `List<Utterance>` (`{ speaker, text }`). By the time the meeting ends, ~99% of the transcript is already ready.
5. **Teardown (`UNLOADING_STT`):** On **Stop Recording**, flush the final VAD segment, transcribe it, and **explicitly dispose/unload** all `sherpa_onnx` engines before starting Stage 2.

### Stage 2: On-Device MoM Generation (`GENERATING_MOM`)

1. **Model Load:** Flutter invokes the native platform channel (`Kotlin` on Android) to initialize **Google LiteRT-LM** with the configured `.litertlm` model (`Qwen2.5-0.5B-Instruct` by default).
2. **Transcript Assembly (Single-Pass First):** Join all `List<Utterance>` entries into one speaker-tagged transcript string.
* **Under cutoff (default path):** Pass the entire transcript to LiteRT-LM in **one single call** to preserve full meeting context.
* **Over cutoff (fallback for very long meetings):** Split the transcript into large, token-safe chunks at the cutoff threshold and process them sequentially through LiteRT-LM.


3. **Deterministic Extraction:** Run LiteRT-LM with `temperature = 0.0`, thinking mode and unused modalities disabled, targeting the standardized JSON schema below.
4. **Merge & Render:** Validate JSON (graceful fallback on malformed fields). If fallback chunking was used, merge the chunk outputs into a single MoM object. Format as clean Markdown and render in the Flutter UI with Copy / Export `.md` actions.
5. **Teardown:** Release the LiteRT-LM engine when the session is cleared or exited.

---

## 4. Standardized Interfaces & Data Contracts

### 4.1 Utterance Model (Stage 1 Output)

```json
{
  "speaker": "Speaker 1",
  "text": "Hum aglay haftay Monday tak API design finalize kar lenge."
}

```

### 4.2 Standardized MoM Schema (Stage 2 Output)

```json
{
  "summary": "string (concise factual overview of the meeting)",
  "decisions": [
    "string (explicit decision agreed upon)"
  ],
  "action_items": [
    {
      "task": "string (concrete deliverable)",
      "owner": "string (speaker/name if stated, else \"Unassigned\")",
      "due": "string (date/timeframe if stated, else \"TBD\")"
    }
  ]
}

```

### 4.3 Native Adapter Interfaces (for Coding Agents)

* **`LocalSttAdapter`**
* `init(config: SttModelConfig): Future<void>`
* `pushAudioFrame(pcm16k: Int16List): Future<Utterance?>`
* `flush(): Future<List<Utterance>>`
* `dispose(): Future<void>` *(must free native ONNX memory before Stage 2)*


* **`LocalLlmAdapter`** *(via Flutter `MethodChannel`)*
* `loadModel(modelPath: String, maxNumTokens: Int, temperature: Double = 0.0): Future<void>`
* `generate(prompt: String): Future<String>` *(serialized single-call lock)*
* `unloadModel(): Future<void>`



---

## 5. Future Extension Points (Out of Scope for v1.0)

* **Persistence (v3.0):** Introduce a `SessionRepository` interface in the Core layer backed by local SQLite/Drift without changing UI or AI adapters.
* **Online Meetings (v2.0):** Add a Chrome extension audio producer that feeds the same `Utterance` / MoM pipeline.
