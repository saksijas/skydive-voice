# Testing

## Rule: synthetic only

Tests and checks never read a real app's window, never use a real credential and never contact ElevenLabs.

- Text comes from fixed sentences in the test files.
- Screen capture and Accessibility are exercised only on a window the test process draws itself.
- ElevenLabs is a scripted mock transport. The key is the literal `test_fake_key_0000`.
- Secrets and settings are in-memory stores. The one test that touches the real Keychain is opt-in (`SKYDIVE_VOICE_KEYCHAIN_TEST=1`) and has never been run.
- Speech runs at volume zero.

## How to run

```bash
scripts/test.sh                                   # all unit tests
scripts/test.sh --filter VoiceEngineTests         # one suite
scripts/build-app.sh
dist/SkydiveVoice.app/Contents/MacOS/skydive-voice selftest        # own-window end-to-end check
dist/SkydiveVoice.app/Contents/MacOS/skydive-voice ui-snapshot /tmp/out   # Settings panel drawn off screen
```

`scripts/test.sh` retries when the toolchain reports "plugin for module 'TestingMacros' not found". That error is an intermittent fault of the Command Line Tools toolchain, usually on the first build after a source change, and goes away on a second run.

`selftest` needs Screen Recording for the capture step and Accessibility for one step. It inherits them from the terminal app that runs it. Without Accessibility that step is reported as skipped.

## Results, 2026-12-21

| Check | Result |
| --- | --- |
| Unit tests | 113 passed: 93 in `VoiceCoreTests` (12 suites), 20 in `VoiceMacTests` (5 suites). Keychain round trip skipped (opt-in). |
| `skydive-voice selftest` | 6 of 6 passed |
| `skydive-voice ui-snapshot` | 4 images written; state strings as expected |
| App launch on an isolated socket | `status`, empty `speak`, `stop-speaking` answered; quit on SIGTERM; socket removed |
| `scripts/build-app.sh` | `dist/SkydiveVoice.app`, 1.3 MB, ad-hoc signature verified |
| `scripts/package.sh` | zip 376 KB, disk image 700 KB, image verified with `hdiutil verify` |
| `scripts/install.sh` | Run with `DEST` set to a temporary folder; signature of the copy verified. Not installed into Applications. |

## What the unit tests cover

| Suite | Covers |
| --- | --- |
| `TextKeyTests`, `SegmenterTests`, `LayoutGroupingTests`, `TextTreeTests` | Normalising text, splitting sentences, grouping recognized lines into paragraphs, walking an accessibility tree and skipping menus and text inputs |
| `ResponseTrackerTests`, `WatchPipelineTests` | Baseline, settle time, growing sentences, fuzzy duplicates, memory expiry, minimum word count |
| `LedgerAndInboxTests` | One sentence from two routes is spoken once; command protocol; socket path |
| `SpeechTextTests`, `SpeechQueueTests` | Markdown to speakable text, code block handling, queue order, stop, fallback |
| `ElevenLabsClientTests`, `ElevenLabsAccountTests` | Request shape against the documented API, paging, errors, key checks, consent gate, sample sentence, preview changes no setting |
| `VoiceEngineTests` | One selected window, permissions, window closed means stop and nothing else read, fresh baseline on a new choice, explicit cloud switch, short state strings, status without reply text |
| `OCRTests`, `WindowMatchTests`, `InboxSocketTests`, `SpeechTests`, `KeychainTests` | Recognition of synthetic images, frame matching rule, socket permissions and same-user check, silent speech and audio playback |

The rule "choosing a voice never turns cloud speech on" was also checked by breaking it on purpose: with the rule violated, 8 expectations in 2 tests failed. The change was reverted.

## Self-test steps

1. Capture the test's own window by ID and recognize its text.
2. Add a new sentence to that window; it is detected and spoken (silently).
3. The sentence visible before start is not spoken.
4. Unchanged text is not spoken again.
5. Read the same window through Accessibility, matched by frame.
6. Close the window; reading stops and the state is "window gone".

## Not covered by any check

Interactive dialogs and menu clicks, permission prompts, audible playback, a real ElevenLabs request, the real Keychain, and reading a real Skydive window. See [LIMITATIONS.md](LIMITATIONS.md).

## Incident record

During early investigation, probes captured and read real Skydive, ChatGPT and Orca windows and their accessibility trees, to learn whether capture was possible. One of those runs happened after the instruction to use synthetic content only. Output was limited to counts and metadata; no text or image was saved, printed or sent anywhere. The user stopped this. The probes and the `probe` command were deleted, the display-region step was removed from the self-test, and all later checks use the test's own window. The findings from those probes are quoted in LIMITATIONS.md as unrepeated observations, not as verified behaviour.

During the launch check, the app looked up its own Keychain entry (service `SkydiveVoice`), which does not exist. Nothing was written to the Keychain, to `UserDefaults` or to macOS privacy settings.
