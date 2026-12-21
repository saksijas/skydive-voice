# Skydive Voice settings

Right-click the waveform in the macOS menu bar and choose **Settings…**. The app stays in the menu bar when the window closes. Keep routine playback controls in the menu so opening Settings is optional after setup.

The 440-point settings panel shows reading state, the voice in use and two setup actions. **Read window** controls the optional reader. **Speak Text…** focuses the multiline editor in this same panel. **Send & Speak** or ⌘Return submits to the current voice without starting window reading. Closing the panel clears the draft. **Stop speech** cancels current and queued audio while leaving reading enabled. Status text should explain what needs attention without showing reply content.

| Action | Expected result |
| --- | --- |
| Choose window… | Select the task window and use local text recognition or Accessibility. Explain the required permission and capture scope before starting. Always show that on-device OCR or Accessibility can include labels and your own text. |
| Connect… | Always show that ElevenLabs receives spoken text when enabled, even while disconnected or off. Require an explicit choice to enable cloud speech. Saving a key or picking a voice alone should keep local speech active. Keep macOS speech available without an account. |
| Choose voice… | When a key and current consent are present, open the voice picker directly. Show the effective voice after selection or fallback. |

## Host implementation plan

1. Host `VoicePanel(model:)` in one reusable Settings window. Size to the hosted view as status messages change. Expose Settings through the status item menu on either click.
2. Retain one `VoicePanelModel` on the main actor. Bind `onReading` and `onStop` to the engine. Publish confirmed `isReading`, `canStart`, `status` and `voiceName`. Keep start disabled until a scoped input is ready. Always allow stopping if access is lost.
3. Enable the supported routes in `setupAvailable`. Handle `onSetup(.skydive)` with the window chooser and `onSetup(.elevenLabs)` with the connection or voice dialog. Publish `elevenConnected` from stored-key presence and current consent. Keep enablement and key removal in the menu. Supply brief state labels in `connections`, such as “Skydive · OCR” or “Off”. The panel supplies both disclosures separately in all states.
4. Exercise both settings routes with fake input and a mock transport. Verify cancellation leaves state unchanged, loss of the chosen window never selects another silently, and already visible content and duplicate updates remain silent. Confirm the menu and panel stay in sync after stopping speech, changing voice or switching to local speech.
