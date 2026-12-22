# AI Meeting Companion — Software Requirements Specification (SRS)

**Version:** 1.0 (Core — Physical Meetings, 100% On-Device Mobile)
**Status:** Updated & Finalized
**Core Priority:** High-quality, accurate Minutes of Meeting (MoM) generation
**Approach:** Lean, modular, strictly on-device mobile app (zero cloud/API dependencies)

---

## 1. Purpose & Scope

### 1.1 Objective
AI Meeting Companion is a fully offline, on-device mobile meeting assistant that listens to physical (in-person) meetings via the device microphone, transcribes discussions incrementally, and focuses above all on producing **accurate, structured, professional Minutes of Meeting (MoM)** capturing summaries, key decisions, and action items with assigned owners.

### 1.2 Operating Environment (v1.0)
- **Client:** Mobile Application (Android for v1.0; iOS deferred)
- **Processing Architecture:** 100% on-device (no backend server, no cloud AI providers)
- **Audio Source:** Device microphone capturing physical room/speaker audio

### 1.3 In Scope (v1.0)
- Start/stop audio capture from the mobile device's microphone for physical meetings
- On-device chunked audio processing (incremental, real-time/near-real-time transcription)
- High-accuracy, on-device LLM-based MoM generation (core differentiator)
- Direct display of the generated MoM inside the mobile app UI (copyable/downloadable as Markdown or plain text)
- Swappable local on-device model layer (to benchmark and upgrade local STT/LLM models for better MoM quality)

### 1.4 Out of Scope (v1.0)
- Cloud AI providers, external APIs, or backend servers
- Online/browser-based meeting capture & Chrome extension (deferred to future versions)
- Email distribution & participant email lists
- Web dashboard & meeting history UI
- Manual editing or approval (Human-in-the-Loop) before MoM delivery
- Database persistence (all processing is ephemeral / in-session)
- User authentication / billing / multi-tenant isolation

---

## 2. Incremental Version Roadmap

| Version | Goal | Key Additions |
| :--- | :--- | :--- |
| **v1.0** | Core MoM Quality (Physical Meetings) | Mobile app, mic capture, chunked **on-device** STT, high-accuracy local MoM generation, direct output |
| **v2.0** | Online Meetings & Extension | Chrome extension (Google Chrome) for online meeting capture, routed to local/on-device pipeline |
| **v3.0** | Persistence & Review | Local/DB persistence, meeting history dashboard, manual MoM editing |
| **v4.0** | Distribution & Resilience | Automated email distribution, participant lists/calendar sync, all Chromium browsers |

---

## 3. Functional Requirements (v1.0)

### FR-1: Audio Capture (Mobile Microphone)
- The user can start and stop recording audio from the mobile device's microphone using a minimal in-app UI.
- Designed to capture spoken conversations in physical, in-person meeting environments.

### FR-2: Chunked On-Device Audio Processing
- While recording is active, the app shall continuously slice captured audio into fixed-interval chunks and pass them directly to the local processing pipeline.
- Recording the entire meeting before starting transcription is explicitly prohibited.

### FR-3: Incremental On-Device Speech-to-Text (STT)
- The app shall transcribe each audio chunk incrementally using a local on-device STT model and append the resulting text to the active in-memory session transcript in order.

### FR-4: Local Model Interface
- Both the STT engine and the LLM must be abstracted behind clean, swappable local interfaces (adapter pattern).
- **Strict Rule:** All implementations must run strictly on-device. No cloud API fallback or external network calls.

### FR-5: High-Quality MoM Generation (Core Product Priority)
- When the user stops recording, the app shall process the assembled transcript through the local LLM using structured prompting/extraction to produce a clear, grounded MoM containing:
  1. **Executive Summary:** Concise overview of what was discussed (no fluff or hallucinations).
  2. **Key Decisions Made:** Explicit decisions agreed upon during the meeting, distinct from open discussion.
  3. **Action Items & Owners:** Specific tasks, assigned owner (only if stated/clearly implied—never fabricated), and deadlines/timelines if mentioned.
  4. **Open Questions / Unresolved Topics:** Items raised without a final decision.
- **Accuracy Constraint:** Output must remain strictly faithful to the transcript. Ambiguous or missing details (e.g., an unnamed owner) must be explicitly marked as "Unnamed" or "TBD" rather than guessed.

### FR-6: Direct MoM Output
- The app shall display the generated MoM directly upon completion—no preview/approval or email-sending step is required.
- The user can copy the formatted MoM (Markdown/plain text) or export/download it as a `.md` file.

---

## 4. Non-Functional Requirements (v1.0)

- **NFR-1 — Platform Support:** Android mobile application for v1.0 (iOS deferred).
- **NFR-2 — Strictly Offline & On-Device:** Zero backend servers, zero cloud providers, zero outbound API calls for audio or text processing.
- **NFR-3 — MoM Quality First:** Model selection, chunking boundaries, and prompt design must prioritize factual accuracy, clear separation of decisions vs. tasks, and zero hallucination over raw generation speed.
- **NFR-4 — Statelessness:** No database required for v1.0; session transcripts are held in memory during the meeting and cleared after MoM delivery/exit.
- **NFR-5 — Modularity:** Keep audio capture, chunk queue, local STT adapter, local LLM adapter, and MoM prompt template cleanly decoupled so coding agents can iterate on MoM quality independently.

---

## 5. High-Level On-Device Data Flow (v1.0)

1. User taps **Start Recording** in the mobile app during a physical meeting.
2. App captures microphone audio and slices it into fixed-interval chunks.
3. Each chunk is passed immediately to the local **STT Adapter**, appending transcribed text to the in-memory session buffer.
4. User taps **Stop Recording**.
5. App passes the full assembled transcript (plus the structured MoM extraction prompt) to the local **LLM Adapter**.
6. Local LLM Adapter generates the grounded, structured MoM Markdown.
7. App displays the MoM directly; user views, copies, or exports it.