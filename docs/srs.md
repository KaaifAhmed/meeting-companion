# AI Meeting Companion — Software Requirements Specification (SRS v2.0)

**Version:** 2.0 (Cloud API Architecture)  
**Status:** Finalized for Fresh Repo Implementation  
**Client:** Flutter (Android / iOS)  
**Processing Mode:** External AI APIs (Provider-Agnostic; No On-Device ML Models)

---

## 1. Purpose & Scope
Build a lean mobile app for recording physical bilingual (**Urdu + English**) meetings and generating clean, structured **Minutes of Meeting (MoM)** using configurable external speech-to-text (STT) and large language model (LLM) APIs.

### In Scope (v2.0)
- One-tap Record / Stop audio capture for physical meetings.
- Remote speech-to-text transcription via a pluggable STT API adapter.
- Single-pass MoM extraction via a pluggable LLM API adapter into a standardized JSON schema.
- Clean Markdown MoM viewer with **Copy** and **Export `.md`** actions.
- Configurable API credentials/endpoint settings for local and dev testing.

### Out of Scope (v2.0)
- On-device STT/LLM models and native ML runtimes.
- Live utterance transcript streaming view.
- Persistent meeting history / database (deferred to a future version).
- Online meeting bots / Chrome extension.
- Custom backend proxy server (required before public app-store release).

---

## 2. Functional Requirements
- **FR-1 (Audio Capture):** The app shall record device microphone audio to a local standard audio file (e.g., `.m4a` / `.wav`) and stop cleanly on user action.
- **FR-2 (Transcription):** On stop, the app shall submit the recorded audio file to the configured **STT provider adapter** and receive a text transcript.
- **FR-3 (Single-Pass MoM Generation):** The app shall pass the entire transcript in a **single request** to the configured **LLM provider adapter** (deterministic settings, e.g., `temperature = 0.0`) requesting structured JSON matching the MoM schema.
- **FR-4 (Schema Grounding):** Missing owners shall default to `"Unassigned"` and missing deadlines shall default to `"TBD"`.
- **FR-5 (Output & Export):** The app shall render the MoM as readable Markdown and provide **Copy to Clipboard** and **Export `.md`** actions.
- **FR-6 (Error Handling):** The app shall surface clear UI states and retry options for network failures, rate limits (`429`), authentication errors, or malformed JSON responses.

---

## 3. Non-Functional Requirements
- **NFR-1 (App Footprint):** Pure Dart/Flutter client with minimal APK/IPA size (zero bundled model weights, zero custom native C++/FFI code).
- **NFR-2 (Responsiveness):** Audio encoding, file upload, and API requests must run asynchronously without blocking the Flutter UI thread.
- **NFR-3 (Modularity / Swappability):** Switching STT or LLM providers/models must only require updating the provider adapter or configuration—never the UI or domain models.
- **NFR-4 (Security):** API keys must not be hardcoded into public release builds; v2.0 uses dev/user-supplied key configuration until a lightweight backend proxy is introduced.
