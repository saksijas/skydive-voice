# Verified behaviour and limitations

Status on 2026-12-21, on the development Mac. "Verified" means a check was run and passed. Everything else is stated as not verified.

## Direct messages

The controller can use the waveform menu, **Speak Text…**, text input and **Send & Speak**. This requires the controller to already have the response to enter. No automatic reply event is available through those controls. The direct path uses the existing voice queue without observing other windows or monitoring the clipboard. Tests use synthetic input and mock voices. Live controller delivery and audio playback have not been tested for this path.

## Can the Skydive overlay be captured?

**Partly established. Not verified end to end.**

What was observed early in the work, as counts and metadata only (no text or images were kept):

- Skydive's windows were reported by macOS as shareable, and ScreenCaptureKit returned pixels for them.
- On-device text recognition found characters in those pixels.
- Skydive exposed almost no text through the Accessibility API.

Those checks read real windows. The user stopped that, and the probes were deleted. They have not been repeated, so:

- No full Skydive reply was ever read from start to end.
- The finished app has never been pointed at a Skydive window.
- Recognition accuracy on Skydive's fonts, colours and translucent background is unknown.

**Expectation, not proof:** text recognition of a chosen Skydive window should work. Accessibility probably will not, for Skydive.

**You can check it in a minute:** open a Skydive reply, Choose Window…, method Text recognition, switch Read Window on, ask Skydive something.

## Verified

| Behaviour | How |
| --- | --- |
| Capture of one window by ID and on-device recognition of its text | `skydive-voice selftest`, on a window the app draws itself |
| New text is detected and spoken; text visible before start is not; unchanged text is not repeated | Self-test and unit tests |
| Accessibility read of one window, matched by frame | Self-test (own window) and unit tests for the matching rule |
| Closing the chosen window stops reading and no other window is read | Self-test and unit test |
| Choosing a different window starts from a fresh baseline | Unit test |
| Missing permission makes the selection "not ready"; reading cannot start | Unit test |
| Connecting, agreeing, choosing a voice and playing a sample never turn ElevenLabs on | Unit tests on a mock transport, including a deliberate break of the rule to see the tests fail |
| ElevenLabs requests match the documented API; setup sends the key only; the sample sends one fixed sentence | Unit tests on a mock transport |
| Cloud failure falls back to the macOS voice and shows the error | Unit test |
| Menu bar app starts, answers `status`, `speak`, `stop-speaking`, quits cleanly and removes its socket | Launched on an isolated socket |
| Settings panel shows the host's state strings | Drawn off screen from made-up state (`ui-snapshot`) |
| App bundle, zip and disk image build; install script works | Built; installed into a temporary folder only |

## Not verified

These need a person at the Mac. None was exercised.

- Reading a real Skydive reply (see above).
- The window chooser dialog, including the window list and that Skydive windows appear in it. Skydive's overlay may be listed without a title, by size only.
- The ElevenLabs dialogs: connect, voice picker, turn-on confirmation, remove key.
- Clicking the menu bar menu items.
- A real ElevenLabs request. No key was configured. Voice quality, latency and error texts from the live service are unknown.
- Storing a key in the real Keychain. The app only looked up its own entry, which does not exist.
- The macOS permission prompts and the "quit and reopen" step. Self-test ran with permissions inherited from the terminal app.
- Audible playback. All checks ran at volume zero.
- Opening the zip or disk image on another Mac.

## Known limits

**The window**

- One window at a time. If the app recreates its window (for example a new overlay per reply, or after a restart), the old window ID is gone, reading stops, and you must choose again. Whether Skydive does this is not known. This is deliberate: following "any window of that app" was ruled out so that unrelated content is never read.
- The window must be on screen. A minimised or hidden window cannot be read.
- Window titles appear in the chooser only after Screen Recording is allowed. Before that, entries show app name and size.

**Text recognition**

- It reads everything visible in the window: buttons, labels, timestamps and your own messages, not only replies.
- It can misread words, especially small text, low contrast and code.
- Only visible text is read. Text scrolled out of view is never read. Scrolling old text into view can make it be read as new.
- A reply that streams slowly is spoken sentence by sentence, each after it has been stable for 1.2 seconds. A sentence that is rewritten after being spoken may be spoken again.
- The first recognition after a build or install sometimes took 33 to 62 seconds on this Mac, and 0.3 to 0.4 seconds at other times. The app warms recognition up at launch to hide this.
- macOS may show its screen capture indicator and periodic reminders while reading is on.

**Accessibility**

- Many apps expose little or no text. Skydive exposed almost none.
- If two windows of the app have the same position and size, the read is refused rather than guessed.
- Your own messages and other static text in the window are read too.

**Speech**

- Reading starts with what appears after you switch on. Earlier text is skipped.
- With ElevenLabs on, spoken text leaves the Mac. It can include private content from the chosen window.

**Packaging**

- Ad-hoc signature. macOS may ask for permissions again after each rebuild. Not notarised, so other Macs will block a downloaded copy until allowed in System Settings.

## Fallback when a window cannot be read

Copy the reply and run:

```bash
pbpaste | skydive-voice speak
```

This uses the same voice, queue and duplicate handling, and works with any app. It is manual: it does not detect new replies.

## Removed from scope

By the user's decision, this version has no Claude, ChatGPT or Orca connections, no hooks, no clipboard watching and no screen-region capture.
