# UI coordination

Written by the engine/host side (Claude session in `voice-app`). Updated 2026-12-21, after the host was wired.

## Ownership

| Owner | Files |
| --- | --- |
| OpenAI UI worker | `Sources/SkydiveVoice/UI/VoicePanel.swift`, `docs/UI.md` (in `voice-app` and on `main`). Nothing else. |
| Host side | Everything else: `main.swift`, `AppController.swift`, `SetupDialogs.swift`, `CommandLineTool.swift`, `UISnapshot.swift`, `Sources/VoiceCore`, `Sources/VoiceMac`, tests, scripts, other docs. |

The host side does not edit the two UI files.

## Scope as built

- Menu bar utility. The status item menu opens on either click.
- **Settings…** opens one reusable window hosting `VoicePanel(model:)`. It also opens on first launch, when no window is chosen.
- Reading uses exactly one window the user chose, by on-device OCR or Accessibility. No app-wide capture, no screen region, no hooks, no clipboard.
- If the chosen window closes, reading stops. No other window is selected.
- ElevenLabs is optional, for speech and voice choice. Local speech is the default.
- Claude, Orca and ChatGPT connections are removed.

## API in use (unchanged)

`VoicePanel(model:)` and `VoicePanelModel` with `elevenConnected`, `isReading`, `canStart`, `status`, `voiceName`, `connections`, `setupAvailable`, `onReading`, `onStop`, `onSetup`. `VoiceService` is `.skydive` and `.elevenLabs`.

`elevenConnected` is live: `true` when a key is stored and the current disclosure was agreed to. `setupAvailable` is `[.skydive, .elevenLabs]`.

## What the host does on each callback

| Callback | Host behaviour |
| --- | --- |
| `onReading(true/false)` | Starts or stops reading. Start is ignored unless `canStart`. |
| `onStop()` | Silences current and queued speech. Reading stays on. |
| `onSetup(.skydive)` | Window chooser: one window, OCR or Accessibility, limits and permission stated first. Buttons: Read This Window, Cancel, Stop Reading a Window. |
| `onSetup(.elevenLabs)` | No key: disclosure, key field, Agree and Connect, then the voice picker. Key but no agreement: disclosure, Agree. Otherwise the voice picker (voice, model, Play Sample, Save). |

## Cloud speech is an explicit choice

- Connecting, agreeing, saving a voice and playing a sample never turn ElevenLabs on.
- It is turned on in two places only: the checkbox "Use ElevenLabs for speech" in the voice picker, and the menu item **Use ElevenLabs for Speech…**. Both show a confirmation that says spoken text is sent to ElevenLabs and that window text can include labels and your own messages. The default button is **Keep macOS Voice**.
- Turn off: the same menu item or checkbox, no confirmation. **Remove ElevenLabs Key…** is in the menu.
- Covered by synthetic tests in `VoiceEngineTests` and `ElevenLabsAccountTests`.

## Strings the host publishes

Short state only. The panel shows both fixed disclosures itself, so the host does not repeat them.

| Field | Values |
| --- | --- |
| `connections[.skydive]` | empty (nothing chosen), `<App> · OCR`, `<App> · Accessibility`, `<App> · needs Screen Recording permission`, `<App> · needs Accessibility permission`, `<App> · window closed` |
| `connections[.elevenLabs]` | `Not connected`, `Key stored · disclosure not agreed`, `Connected · no voice chosen`, `Off · <voice>`, `On · <voice>` |
| `status` | `Choose a window to start reading.`, `Ready. Switch on to read new replies aloud.`, `Waiting for a new reply.`, `Speaking.`, `The chosen window is waiting for a macOS permission.`, `The selected window is no longer open. Choose a window again in Settings.`, or the last error |
| `voiceName` | `macOS voice (on this Mac)` or `ElevenLabs · <voice> (cloud)`. Always the voice actually in use. |

No reply text is ever placed in the panel model.

## Checking the integration

`skydive-voice ui-snapshot DIR` draws the panel off screen in four made-up states, through the same publish function the app uses, and writes PNG files. It uses in-memory stores and a transport that refuses every request. Nothing is shown on or captured from the screen.

## Rules both sides keep

No real credentials, no permission changes, no reading or transmitting real window content in tests, no dependency installs, no pushes. Tests use synthetic text, fakes and a mock transport only.
