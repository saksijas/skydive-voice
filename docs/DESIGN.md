# Design

## Goal

Read new replies in one user-chosen window aloud, using public macOS APIs only. No private Skydive or ChatGPT interface is used or assumed.

## Why a chosen window

Skydive (`com.openai.sky.dive`) declares no URL scheme, scripting dictionary or service in its Info.plist, and no public developer API for its replies was found. The only supported ways to get its visible text are the ones macOS offers for any window: ScreenCaptureKit plus text recognition, and the Accessibility API. Both are user-directed and gated by a macOS permission.

Scope is one window. The app never captures a display, a screen region or all windows of an app, because those can contain unrelated content.

## Parts

| Target | Role |
| --- | --- |
| `VoiceCore` | Pure logic, no macOS frameworks: text tracking, deduplication, speech queue, ElevenLabs client and account rules, engine. Fully testable with fakes. |
| `VoiceMac` | ScreenCaptureKit capture, Vision text recognition, Accessibility reading, AVFoundation speech, Keychain, local socket, self-test. |
| `SkydiveVoice` | The app: menu bar item, Settings window host, setup dialogs, command line. The Settings panel (`UI/VoicePanel.swift`) is owned by the UI worker. |

Swift, SwiftPM, no third-party dependencies. Go was the first preference but is not installed on this Mac, and every API needed here is a native macOS framework, so Swift with the existing Command Line Tools was used.

## Pipeline

```
chosen window ──► snapshot (OCR or Accessibility) ──► paragraphs ──► sentences
     ──► tracker (baseline, settle, dedup) ──► ledger ──► speech queue ──► macOS voice or ElevenLabs
```

1. **Snapshot**, once per second while reading is on.
   - OCR: `SCScreenshotManager` with `SCContentFilter(desktopIndependentWindow:)` for the chosen window ID, then `VNRecognizeTextRequest` (accurate level). The image stays in memory and is dropped. Recognition is skipped when the pixels did not change.
   - Accessibility: the app's `AXWindows` are matched to the chosen window by frame. Exactly one must match within 3 points; otherwise the read is refused. Static text is collected; menus and text inputs are skipped. Read-only.
2. **Tracker**. The first snapshot is the baseline and is not spoken. A sentence is spoken once it has stayed unchanged for 1.2 seconds. Near-identical text (trigram similarity 0.86 or more) counts as already spoken, which absorbs small recognition differences. A sentence that grows is spoken once, when it settles. Spoken text is remembered for 15 minutes. Fragments of one word are skipped.
3. **Ledger**. The same sentence arriving again from the window or from `skydive-voice speak` is spoken once.
4. **Speech queue**. One utterance at a time. Stop Speech clears the queue. If the cloud voice fails, the sentence is spoken locally and the error is shown.

## No silent fallback

The selection is a window ID plus the owning process ID. Before each poll the engine checks that this window still exists and belongs to the same process. If not, reading stops, the status says the window is no longer open, and nothing else is read. The user chooses again. Choosing a different window starts from a fresh baseline.

## ElevenLabs rules

These live in `ElevenLabsAccount` and `VoiceEngine` and are covered by tests.

- Default voice is local. Nothing is sent.
- Text is sent only when all of these hold: a key is in the Keychain, the current disclosure was agreed to, a voice is chosen, and the user turned cloud speech on.
- Connecting, agreeing, choosing a voice and playing a sample never turn cloud speech on. Only `setUseElevenLabs(true)` does, and the app calls it only after the user confirms a dialog that states what is sent.
- Connecting sends the key only. The sample sends one fixed sentence.
- The key is stored as a generic password, this device only, not synchronised. It is sent only to `api.elevenlabs.io`.
- Revoking consent or removing the key switches back to the local voice.
- Endpoints used (documented REST API): `GET /v2/voices`, `GET /v1/models`, `POST /v1/text-to-speech/{voice_id}`.

## Menu bar and Settings

- `NSStatusItem` with a menu that opens on either click and is rebuilt each time it opens.
- One reusable Settings window hosts `VoicePanel(model:)`. The host publishes short state strings only (`Example · OCR`, `Off · Beta`). The panel shows the fixed disclosures.
- Setup dialogs are standard system alerts: window chooser, ElevenLabs connect, voice picker, turn-on confirmation, remove key.

## Local command socket

`skydive-voice speak|status|stop-speaking` talk to the running app over a Unix domain socket in the user's Application Support folder. The socket is owner-only and the server checks the caller is the same user. Nothing listens on the network. `status` never contains reply text.

## What is stored

| Data | Where |
| --- | --- |
| Settings: chosen window (IDs, app name, method), voice choice, consent date | `UserDefaults` suite `SkydiveVoice.settings` |
| ElevenLabs API key | macOS Keychain, service `SkydiveVoice` |
| Window pictures, recognized text, spoken text | Memory only. Never written to disk or logged. |
