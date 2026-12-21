import AppKit
import Foundation
import VoiceCore
import VoiceMac

enum CommandLineTool {
    static let version = "0.3.1"
    static let settingsSuite = "SkydiveVoice.settings"

    static let usage = """
    skydive-voice \(version)

    Usage:
      skydive-voice                         Start the menu bar app
      skydive-voice speak [--source NAME] [TEXT]
                                            Read TEXT (or standard input) aloud through the running app
      skydive-voice status                  Show whether the app is running and reading
      skydive-voice stop-speaking           Silence current and queued speech
      skydive-voice elevenlabs <status|disclosure|connect|agree|voices|voice VOICE_ID|on|off|remove>
      skydive-voice selftest [--audible]    End-to-end check that reads only a window it draws itself
      skydive-voice ui-snapshot DIR         Development check: draw the Settings panel off screen from made-up state

    The window to read is chosen in the app (menu bar icon > Choose Window…).
    """

    static func run(_ arguments: [String]) -> Never {
        var args = arguments
        let command = args.removeFirst()
        switch command {
        case "-h", "--help", "help":
            print(usage); exit(0)
        case "--version", "version":
            print(version); exit(0)
        case "speak":
            var source = "cli"
            if let i = args.firstIndex(of: "--source"), i + 1 < args.count { source = args[i + 1]; args.removeSubrange(i...(i + 1)) }
            let text = args.isEmpty ? readStandardInput() : args.joined(separator: " ")
            exit(send(InboxRequest(cmd: .speak, text: text, source: source)))
        case "status":
            exit(send(InboxRequest(cmd: .status)))
        case "stop-speaking":
            exit(send(InboxRequest(cmd: .stopSpeaking)))
        case "elevenlabs", "selftest", "ui-snapshot":
            runOnMainLoop { await mainActorCommand(command, args) }
        default:
            FileHandle.standardError.write(Data("Unknown command: \(command)\n\n\(usage)\n".utf8))
            exit(64)
        }
    }

    private static func readStandardInput() -> String {
        let data = FileHandle.standardInput.readDataToEndOfFile().prefix(InboxProtocol.maxBytes - 4096)
        return String(decoding: data, as: UTF8.self)
    }

    private static func send(_ request: InboxRequest) -> Int32 {
        do {
            let reply = try InboxClient.send(request)
            print(reply.status)
            return reply.ok ? 0 : 1
        } catch {
            FileHandle.standardError.write(Data("Skydive Voice is not running. Open the app first.\n".utf8))
            return 2
        }
    }

    private static func runOnMainLoop(_ body: @escaping @MainActor () async -> Int32) -> Never {
        Task { @MainActor in
            let code = await body()
            exit(code)
        }
        NSApplication.shared.run()
        exit(0)
    }

    @MainActor static func makeEngine() -> VoiceEngine {
        let settings = UserDefaultsSettingsStore(defaults: UserDefaults(suiteName: settingsSuite) ?? .standard)
        return VoiceEngine(environment: LiveEnvironment.make(settings: settings, localSpeaker: LocalSpeechProvider()))
    }

    @MainActor private static func mainActorCommand(_ command: String, _ args: [String]) async -> Int32 {
        switch command {
        case "selftest": return await SelfTest.run(audible: args.contains("--audible")) ? 0 : 1
        case "elevenlabs": return await elevenLabs(args)
        case "ui-snapshot": return await UISnapshot.write(to: args.first ?? ".") ? 0 : 1
        default: return 64
        }
    }

    @MainActor private static func elevenLabs(_ args: [String]) async -> Int32 {
        let engine = makeEngine()
        func fail(_ error: Error) -> Int32 { FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)); return 1 }
        func unlock() -> Bool {
            guard engine.account.requestKeyAccess() == .available else {
                print("ElevenLabs key unavailable. No settings changed.")
                return false
            }
            return true
        }
        switch args.first ?? "status" {
        case "status":
            print("ElevenLabs: \(engine.elevenLabsSummary)")
            print("voice in use: \(engine.voiceName)")
            return 0
        case "disclosure":
            print(ElevenLabsDisclosure.text)
            return 0
        case "connect":
            // The key is typed by the user at a hidden prompt, checked with ElevenLabs, then stored in the Keychain.
            guard let raw = getpass("ElevenLabs API key (input hidden): ") else { return 1 }
            do {
                try await engine.connectElevenLabs(key: String(cString: raw))
                print("Key accepted and stored in the Keychain. \(engine.cloudVoices.count) voices available. ElevenLabs is still off.")
                print("Next: `skydive-voice elevenlabs agree`, `voices`, `voice VOICE_ID`, then `on`.")
                return 0
            } catch { return fail(error) }
        case "agree":
            print(ElevenLabsDisclosure.text)
            print("\nType AGREE to accept this. ElevenLabs stays off until you run `elevenlabs on`: ", terminator: "")
            guard readLine() == "AGREE" else { print("Not agreed. Nothing changed."); return 1 }
            engine.grantElevenLabsConsent()
            print("Recorded.")
            return 0
        case "voices":
            guard unlock() else { return 1 }
            do {
                try await engine.reloadElevenLabsVoices()
                for voice in engine.cloudVoices { print("\(voice.id)  \(voice.name)\(voice.category.map { "  (\($0))" } ?? "")") }
                return 0
            } catch { return fail(error) }
        case "voice":
            guard args.count > 1 else { return 64 }
            guard unlock() else { return 1 }
            let name = (try? await engine.account.refresh().voices.first { $0.id == args[1] }?.name) ?? args[1]
            engine.chooseElevenLabsVoice(id: args[1], name: name)
            print("Voice set to \(name). ElevenLabs: \(engine.elevenLabsSummary)")
            return 0
        case "on":
            print(ElevenLabsDisclosure.useConfirmation)
            print("\nType ON to send spoken text to ElevenLabs: ", terminator: "")
            guard readLine() == "ON" else { print("Nothing changed. The macOS voice is used."); return 1 }
            guard unlock() else { return 1 }
            do { try engine.setUseElevenLabs(true); print("ElevenLabs is on."); return 0 } catch { return fail(error) }
        case "off":
            try? engine.setUseElevenLabs(false); print("ElevenLabs is off. The macOS voice is used and nothing is sent."); return 0
        case "remove":
            do { try engine.removeElevenLabsKey() } catch { return fail(error) }
            print("Key removed from the Keychain. ElevenLabs is off."); return 0
        default:
            return 64
        }
    }
}
