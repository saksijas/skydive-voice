import SwiftUI
import VoiceMac

/// The host publishes confirmed state. Button presses only request changes.
@MainActor
final class VoicePanelModel: ObservableObject {
    let message = DirectMessageView()
    @Published var needsUnlock = false
    @Published var elevenConnected = false
    @Published var isReading = false
    @Published var canStart = false
    @Published var status = "Ready for a message."
    @Published var voiceName = "macOS voice (on this Mac)"
    @Published var connections: [VoiceService: String] = [:]
    @Published var setupAvailable: Set<VoiceService> = []
    @Published var onReading: ((Bool) -> Void)?
    @Published var onStop: (() -> Void)?
    @Published var onSetup: ((VoiceService) -> Void)?
}

enum VoiceService: String, CaseIterable {
    case skydive = "Skydive"
    case elevenLabs = "ElevenLabs"
}

struct VoicePanel: View {
    @ObservedObject var model: VoicePanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skydive Voice").font(.title2.bold())
                    Text("Task updates and replies").foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Read window", isOn: Binding(
                    get: { model.isReading },
                    set: { model.onReading?($0) }
                ))
                .toggleStyle(.switch)
                .disabled(model.onReading == nil || (!model.canStart && !model.isReading))
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.status).fixedSize(horizontal: false, vertical: true)
                    Label(model.voiceName, systemImage: "speaker.wave.2")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop speech") { model.onStop?() }
                    .disabled(model.onStop == nil)
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 8) {
                Text("Text to speak").font(.headline)
                MessageEditor(view: model.message)
                    .frame(height: 116)
                Text("No window needed. With ElevenLabs on, spoken text is sent to ElevenLabs.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Settings").font(.headline)
                GroupBox {
                    VStack(spacing: 0) {
                        ForEach(VoiceService.allCases, id: \.self) { service in
                            if service != .skydive { Divider() }
                            ServiceRow(service: service, model: model)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ServiceRow: View {
    let service: VoiceService
    @ObservedObject var model: VoicePanelModel

    var body: some View {
        let window = service == .skydive
        let title = window ? "Reading window" : "ElevenLabs"
        let action = window ? "Choose window…" : model.needsUnlock ? "Unlock…" : model.elevenConnected ? "Choose voice…" : "Connect…"
        let status = model.connections[service]
        HStack(spacing: 10) {
            Image(systemName: window ? "macwindow" : "waveform")
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if let status, !status.isEmpty {
                    Text(status).foregroundStyle(.secondary)
                }
                Text(window
                     ? "On-device OCR or Accessibility may read labels and your own text."
                     : "When enabled, ElevenLabs receives the text read aloud.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action) { model.onSetup?(service) }
                .fixedSize()
                .disabled(model.onSetup == nil || !model.setupAvailable.contains(service))
                .accessibilityLabel(window ? action : "ElevenLabs: \(action)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
    }
}


private struct MessageEditor: NSViewRepresentable {
    let view: DirectMessageView
    func makeNSView(context: Context) -> DirectMessageView { view }
    func updateNSView(_ nsView: DirectMessageView, context: Context) {}
}
