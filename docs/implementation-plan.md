# AI Meeting Companion — Implementation Plan (v2.1)

**Strategy:** Mock-First Skeleton → Real Hardware & API Wiring  
**Client:** Fresh Flutter Repository (Android-Only for v2.0; Pure Dart, Zero On-Device ML Plugins)  
**Architecture:** Vendor- & Model-Agnostic (`SttProvider`, `LlmProvider`, `AudioRecorderService`)

---

## Phase 1: Project Scaffolding & Core Contracts
**Goal:** A clean, minimal Flutter repo with locked-down data models and provider interfaces.
1. [x] **Initialize repo:** Run `flutter create --platforms=android .` in a fresh directory and archive the old repo for reference.
2. [x] **Add minimal dependencies:**
   - Core/Export: `path_provider`, `share_plus`
   - Networking & Hardware (can be added now or in Phase 3): `record`, `http` (or `dio`), `permission_handler`, `flutter_secure_storage` (or `--dart-define` for dev keys)
3. [x] **Create core models & abstract interfaces:**
   - `lib/models/mom_models.dart` — `MeetingMinutes` and `ActionItem` DTOs, `fromJson` (defaulting missing owners to `"Unassigned"` and missing deadlines to `"TBD"`), and `toMarkdown()`.
   - `lib/services/stt_service.dart` — Abstract `SttProvider` (`Future<String> transcribe(File audioFile)`).
   - `lib/services/llm_service.dart` — Abstract `LlmProvider` (`Future<MeetingMinutes> generateMom(String transcript)`).
  4. [x] **Copy test fixtures:** Move `kUnderCutoffTranscript`, `kOverCutoffTranscript` from `test-utterance.dart`, and `{under/over}cut.wav` into `test/fixtures/`.

*Exit Criteria:* `flutter analyze` passes cleanly; unit tests verify `MeetingMinutes.fromJson()` defaults (`"Unassigned"`, `"TBD"`) and `toMarkdown()`.

---

## Phase 2: Mock-First Working Skeleton (End-to-End UI & State Machine)
**Goal:** Complete, clickable app skeleton running through every state with zero API cost and no aesthetic polish.
1. [x] **Implement mock adapters:**
   - `MockSttProvider` — Waits `~2s`, returns `kUnderCutoffTranscript`, supports a `shouldFail` toggle for testing errors.
   - `MockLlmProvider` — Waits `~2s`, returns a hardcoded `MeetingMinutes` object (including one `"Unassigned"` task and one `"TBD"` due date), supports a `shouldFail` toggle.
   - `MockAudioRecorderService` — Simulates recording with an elapsed timer and returns a dummy `File` reference on Stop.
2. [x] **Build bare-bones `lib/screens/home_screen.dart`:**
   - Wire the full session state machine:
     `IDLE` → `RECORDING` → `TRANSCRIBING` → `GENERATING_MOM` → `COMPLETED` (with `ERROR` + Retry from any async step).
   - Minimal Material UI controls:
     - **Record / Stop** button + elapsed timer.
     - Clear status indicator during `TRANSCRIBING` and `GENERATING MINUTES OF MEETING`.
     - Plain **Markdown MoM viewer** in `COMPLETED`.
     - **Copy to Clipboard** and **Export `.md`** buttons (via `share_plus`).
     - **Retry / New Recording** controls on `ERROR` and `COMPLETED`.
     - Simple debug toggle (optional) to trigger `shouldFail` and verify error recovery.

*Exit Criteria:* Entire user journey works smoothly end-to-end on device/emulator—including error/retry recovery, clipboard copy, and `.md` file sharing—without spending a single API call.

---

## Phase 3: Wire Real Audio Capture
**Goal:** Replace `MockAudioRecorderService` with real microphone recording without touching the UI layer.
1. [x] **Configure platform permissions:**
   - Android: `RECORD_AUDIO` in `android/app/src/main/AndroidManifest.xml` (plus `INTERNET` for release builds when wiring APIs in Phase 4).
2. [x] **Implement `RealAudioRecorderService` (`lib/services/audio_recorder_service.dart`):**
   - `startRecording()` — checks permission, records to a temp `.m4a` / `.wav` file.
   - `stopRecording()` — stops cleanly and returns the `File`.
   - `dispose()` — releases recorder resources.
3. [x] **Swap dependency** in `main.dart` (one-line change).

*Exit Criteria:* Tapping Start → speaking 30s → tapping Stop produces a valid, playable local audio file on a physical device.

---

## Phase 4: Wire Real STT & LLM API Adapters
**Goal:** Replace mock providers with live external API calls behind the existing interfaces.
1. [x] **Implement `LlmProvider` API adapter:**
   - Single-pass HTTP call with `temperature: 0.0` and strict JSON-only system prompt.
   - Defensive JSON extraction (strip markdown code fences if wrapped in ```` ```json ````).
   - Map HTTP errors (`401`, `429`, timeouts, malformed JSON) to typed app exceptions.
2. [x] **Validate MoM quality:** Run `kUnderCutoffTranscript` and `kOverCutoffTranscript` through the real `LlmProvider` to verify decisions, reversals, `"Unassigned"`, and `"TBD"` traps.
3. [x] **Implement `SttProvider` API adapter:**
   - Encode/upload the recorded audio file per the chosen provider contract and return the raw transcript string.
   - Map network, rate-limit, and empty-transcript errors cleanly.
4. [x] **Validate STT quality:** Run `test_meeting.wav` through the real `SttProvider` to verify bilingual Urdu+English accuracy.
5. [] **Swap dependencies** in `main.dart` and add a simple dev config input for API key / endpoint / model overrides.

*Exit Criteria:* Real physical meeting flow works end-to-end on device (Record → Stop → Live Transcribe → Live MoM → Copy / Export `.md`), including graceful retry when offline or rate-limited.

---

## Phase 5: Hardening & Pre-Release Prep
**Goal:** Clean up edge cases before broader testing or UI styling.
1. [] Delete temporary audio files after successful MoM generation (or on discard) to save storage.
2. [] Add request timeouts and cancellation handling so stalled HTTP calls don't trap the UI.
3. [] Plan the lightweight backend proxy before any public release so API keys never ship in the client binary.
4. [] *(Optional)* Layer on visual polish / Material 3 styling once core functionality is proven.