# AI Meeting Companion — v1.0 Implementation & Testing Plan

**Goal:** Ship a working, 100% on-device Flutter app (Android for v1.0; iOS deferred) for physical Urdu+English meetings with sequential STT → LLM memory lifecycle.

---

## Phase 1: Stage 2 — MoM Pipeline (Riskiest First)
**Build:**
- `LocalLlmAdapter` via Flutter `MethodChannel` (Kotlin / Android) wrapping **Google LiteRT-LM** (`Qwen2.5-0.5B-Instruct`, `temperature = 0.0`, capped `maxNumTokens`, thinking/unused modalities OFF).
- Single-pass prompt builder with cutoff-based fallback chunking + JSON validator/merger (`summary`, `decisions`, `action_items`).

**Test & Exit Criteria:**
- Feed a hardcoded bilingual Urdu+English `List<Utterance>` (under cutoff & over cutoff).
- Verify valid JSON output with zero hallucinated owners/dates (missing values default to `"Unassigned"` / `"TBD"`).
- Confirm `unloadModel()` frees native memory. *(If quality fails, swap to `Gemma 3 1B` or `Gemma 4 E2B` before moving on.)*

---

## Phase 2: Stage 1 — Audio & Transcription
**Build:**
- 16 kHz mono mic capture feeding `LocalSttAdapter` (`sherpa_onnx`: Silero VAD + `whisper-small` INT8 + speaker diarization).
- Output clean `List<Utterance>` (`{ speaker, text }`) in memory.

**Test & Exit Criteria:**
- Record a 3–5 min mixed Urdu+English physical conversation; verify final utterance flushes cleanly on stop.
- Verify speaker tags separate distinct voices reasonably well.
- Confirm `dispose()` releases native ONNX RAM via Android Studio Profiler (<450 MB peak).

---

## Phase 3: Orchestrator & Bare-Bones UI
**Build:**
- Session state machine: `IDLE` → `RECORDING` → `UNLOADING_STT` → `GENERATING_MOM` → `COMPLETED`.
- Minimal Flutter UI: Record/Stop button, stage status indicator, MoM Markdown viewer, Copy & Export `.md`.

**Test & Exit Criteria (End-to-End):**
- Run a full physical test meeting (no network / airplane mode ON).
- Confirm Stage 1 fully unloads **before** Stage 2 loads (peak RAM stays ~550 MB or under).
- Verify Copy and `.md` export produce clean, readable Minutes of Meeting.