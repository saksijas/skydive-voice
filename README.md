# Skydive Voice

A macOS menu bar app that speaks submitted text using your chosen voice. Optionally, it can also read new text in a selected window.

Unofficial. Not affiliated with OpenAI or ElevenLabs.

**Read this first:** reading a real Skydive reply end to end has not been verified. The pipeline is verified on a window the app draws itself. See [docs/LIMITATIONS.md](docs/LIMITATIONS.md) for exactly what is and is not proven, and for the fallback.

## What it does

- Lives in the menu bar. Click the waveform icon for the menu: Speak Text…, Read Window, Stop Speech, Choose Window…, ElevenLabs items, Settings…, Quit.
- Reads **one window you choose**, by one of two methods:
  - **Text recognition (OCR)**: pictures of only that window, recognized on this Mac with Apple's Vision framework.
  - **Accessibility**: the text the app exposes to assistive tools. No pictures.
- Speaks only new text. Text visible when you switch on is skipped. Repeats are dropped.
- Speaks with the macOS voice by default. Nothing leaves the Mac.
- Optional: an ElevenLabs voice. It stays off until you turn it on yourself and confirm.

## Requirements

- macOS 14 or later.
- To build: the Swift toolchain. Xcode Command Line Tools are enough (`xcode-select --install` if `swift --version` fails). No other downloads, no dependencies.

## Build

```bash
scripts/test.sh          # optional: run the tests (synthetic data only)
scripts/build-app.sh     # builds dist/SkydiveVoice.app
```

## Install

Pick one:

```bash
scripts/install.sh                     # copies the app to ~/Applications
DEST=/Applications scripts/install.sh  # or to /Applications
```

or run `scripts/package.sh` and open `dist/SkydiveVoice-0.3.1.dmg`, then drag the app to Applications. A zip is made next to it.

Start it with `open ~/Applications/SkydiveVoice.app`. A waveform icon appears in the menu bar and, the first time, the Settings window opens.

The app is signed ad hoc (no Apple developer account). On the Mac that built it, it opens normally. Copied to another Mac by download, macOS will block it until you allow it under System Settings › Privacy & Security. That path is not tested.

## Send a response directly

1. Click the waveform in the menu bar. Leave **Read Window** off for direct speech alone. If it is checked, click it to stop the independent reader, then reopen the menu.
2. Choose **Speak Text…**. This focuses **Text to speak** in the existing Settings panel. No source window or capture permission is needed.
3. Enter only the response you want spoken, using ordinary text input. Return adds a line. Review the voice shown above the field. If ElevenLabs is enabled, it receives spoken text.
4. Click **Send & Speak** or press **⌘Return**. A queued message clears the editor. Recent duplicates and text with no speakable content can be skipped. **Stop speech** cancels playback. Closing the panel discards unsent text.

A controller with text input and clicks can perform these steps when it has the response in its own context. The app does not subscribe to Skydive replies or fetch prior messages. The local command socket requires a caller with capabilities beyond ordinary UI control. No clipboard watcher or intermediate app is involved.

## Optional window reading

1. Open the window you want read aloud.
2. Menu bar icon › **Choose Window…** (or Settings › Choose window…). Pick the window and the method. Skydive windows are listed first.
3. macOS asks for a permission the first time (see below). Grant it, then quit and reopen Skydive Voice.
4. Switch **Read Window** on. New text in that window is spoken about one to three seconds after it stops changing.
5. **Stop Speech** silences the current and queued speech. Reading stays on.

If the chosen window closes, reading stops and the app says so. It never switches to another window by itself. Choose a window again.

## Permissions

| Method | macOS permission | Where |
| --- | --- | --- |
| Text recognition (OCR) | Screen Recording | System Settings › Privacy & Security › Screen & System Audio Recording |
| Accessibility | Accessibility | System Settings › Privacy & Security › Accessibility |

- You need only the permission for the method you chose.
- The app asks macOS to show its prompt. It cannot grant anything itself.
- After granting Screen Recording, quit and reopen the app.
- Because the app is signed ad hoc, macOS may ask again after each rebuild. Remove the old entry in System Settings and add the new build. To avoid this, sign with your own identity: `SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" scripts/build-app.sh`.
- Accessibility access is read-only in this app. It never clicks, types or changes anything.

## ElevenLabs (optional)

The macOS voice works without Keychain access. Starting with 0.3.1, startup, status refreshes and sending a direct message never request Keychain access. After each launch the app uses local speech until you choose **Unlock ElevenLabs…** and confirm. **Unlock and Resume** restores a previously enabled voice and sends subsequent spoken text to ElevenLabs. If you prefer local speech, leave it locked. You can also turn off the saved preference in the waveform menu.

A successful unlock holds the key in process memory until quit or removal. An external change to the Keychain item may require quitting and reopening the app. Cancelled or refused access leaves settings intact and is retried only on request. After an ad-hoc rebuild macOS may still ask for authorization when you explicitly unlock. No change to Keychain permissions is required for local speech.

For first-time setup:

1. Menu bar icon › **Connect ElevenLabs…** (or Settings › Connect…).
2. Read the disclosure. Paste your API key and press **Agree and Connect**. The key is checked with ElevenLabs and stored in the macOS Keychain. Only the key is sent at this step.
3. Pick a voice and model. **Play Sample** sends one fixed sentence, never text from a window. Press **Save**.
4. ElevenLabs is still **off**. To turn it on, tick "Use ElevenLabs for speech" in the voice dialog, or choose **Use ElevenLabs for Speech…** in the menu. A confirmation explains what is sent. Choose **Use ElevenLabs**.

While it is on, every sentence the app speaks is sent to `api.elevenlabs.io`. That text can include labels of the chosen window and your own messages. ElevenLabs may keep it in your account history and each request uses characters from your plan.

- Turn it off: same menu item. Speech returns to the macOS voice and nothing is sent.
- **Remove ElevenLabs Key…** deletes the key from the Keychain and clears your agreement and voice choice.
- If ElevenLabs fails (network, quota), that sentence is spoken with the macOS voice and the error is shown.
- A key restricted to text to speech and voice listing is enough. Create one in your ElevenLabs account settings.

## Command line

The app binary doubles as a command line tool. Each CLI process starts locked. Use `status` for the running app. The standalone `elevenlabs status` reports the CLI session only. Voice listing, voice selection and enabling cloud speech explicitly request access. The app still needs its own unlock.

```bash
alias skydive-voice="$HOME/Applications/SkydiveVoice.app/Contents/MacOS/skydive-voice"
skydive-voice speak "Read this aloud."     # speak any text through the running app
pbpaste | skydive-voice speak               # speak what you copied
skydive-voice status
skydive-voice stop-speaking
skydive-voice elevenlabs status             # also: disclosure, connect, agree, voices, voice ID, on, off, remove
skydive-voice selftest                      # checks capture, recognition, dedup on a window it draws itself
skydive-voice help
```

`speak` is the fallback when a window cannot be read: select the reply, copy it, run `pbpaste | skydive-voice speak`.

## Uninstall

1. Menu › Remove ElevenLabs Key… (if you connected one), then Quit.
2. Delete `SkydiveVoice.app`.
3. Optional: `defaults delete SkydiveVoice.settings`, and remove the app under Privacy & Security.

## More

- [docs/DESIGN.md](docs/DESIGN.md): how it works and why.
- [docs/LIMITATIONS.md](docs/LIMITATIONS.md): verified behaviour, limits, fallback.
- [docs/TESTING.md](docs/TESTING.md): tests, how to run them, results.
- [docs/UI.md](docs/UI.md) and [docs/ui-coordination.md](docs/ui-coordination.md): Settings panel and host wiring.
