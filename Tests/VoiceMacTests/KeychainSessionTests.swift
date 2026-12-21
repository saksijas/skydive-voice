import Foundation
import Testing
import VoiceCore
@testable import VoiceMac

/// No Security.framework calls. Only the explicit action should ever reach this boundary.
private final class MockVault: KeychainBackend {
    enum Failure: Error { case denied }
    var reads = 0, writes = 0, deletes = 0
    var denied = false
    var item: String? = "synthetic"
    var onLoad: (() -> Void)?
    func load(_ name: String) throws -> String? {
        reads += 1
        onLoad?()
        if denied { throw Failure.denied }
        return item
    }
    func write(_ name: String, value: String) throws {
        writes += 1
        if denied { throw Failure.denied }
        item = value
    }
    func delete(_ name: String) throws {
        deletes += 1
        if denied { throw Failure.denied }
        item = nil
    }
}

@MainActor @Suite struct KeychainSessionTests {
    private func savedVoice(_ vault: MockVault) -> MessageFixture {
        let fixture = MessageFixture(secrets: KeychainSecretStore(backend: vault))
        let e = fixture.engine
        e.grantElevenLabsConsent()
        e.chooseElevenLabsVoice(id: "example-bella", name: "Bella")
        e.updateSettings { $0.provider = .elevenLabs }
        return fixture
    }

    private func refresh(_ e: VoiceEngine) {
        for _ in 0..<100 {
            // Published status, menu construction, and socket status polling.
            _ = e.voiceName
            _ = e.elevenConnected
            _ = e.elevenLabsSummary
            _ = e.cloudVoiceState
            _ = e.account.hasKey
            _ = e.handle(InboxRequest(cmd: .status))
        }
    }

    @Test func coldStartDenialAndRetryAreBounded() async {
        let vault = MockVault()
        let f = savedVoice(vault)
        let e = f.engine
        let before = e.settings
        refresh(e)
        #expect(vault.reads == 0)
        #expect(e.cloudVoiceState == .locked)
        #expect(e.account.effectiveProvider == .local)
        vault.denied = true
        vault.onLoad = { [weak e] in
            #expect(e?.account.requestKeyAccess() == .requesting)
            #expect(e?.cloudVoiceState == .unlocking)
        }
        #expect(e.account.requestKeyAccess() == .unavailable)
        refresh(e)
        #expect(e.cloudVoiceState == .unavailable)
        f.type("Synthetic offline message.")
        f.view.send.performClick(nil)
        await e.waitUntilQuiet()
        #expect(f.local.messages == ["Synthetic offline message."])
        #expect(vault.reads == 1)
        #expect(e.settings == before)
        vault.denied = false
        #expect(e.account.requestKeyAccess() == .available)
        refresh(e)
        #expect(e.account.requestKeyAccess() == .available)
        #expect(e.voiceName.contains("Bella"))
        f.type("Synthetic unlocked message.")
        f.view.send.performClick(nil)
        await e.waitUntilQuiet()
        #expect(f.cloud.messages == ["Synthetic unlocked message."])
        #expect(vault.reads == 2)
        #expect(vault.writes == 0 && vault.deletes == 0)
        #expect(e.settings == before)
    }

    @Test func oneAllowCoversSessionButNeverPersistsTheUnlock() {
        let vault = MockVault()
        let e = savedVoice(vault).engine
        #expect(e.account.requestKeyAccess() == .available)
        for _ in 0..<10 { _ = e.environment.secrets.read(ElevenLabsAccount.secretName) }
        refresh(e)
        #expect(vault.reads == 1)
        let another = savedVoice(vault).engine
        refresh(another)
        #expect(another.cloudVoiceState == .locked)
        #expect(vault.reads == 1)
    }

    @Test func missingKeyAndFailedChangesAreDistinct() throws {
        let vault = MockVault()
        vault.item = nil
        let e = savedVoice(vault).engine
        let store = e.environment.secrets
        let name = ElevenLabsAccount.secretName
        #expect(e.account.requestKeyAccess() == .missing)
        refresh(e)
        #expect(e.cloudVoiceState == .notConnected)
        #expect(vault.reads == 1)
        try store.write(name, value: "synthetic")
        let before = e.settings
        vault.denied = true
        #expect(throws: MockVault.Failure.self) { try store.write(name, value: "other") }
        #expect(throws: MockVault.Failure.self) { try e.removeElevenLabsKey() }
        #expect(e.settings == before)
        #expect(store.read(name) == "synthetic")
        vault.denied = false
        try e.removeElevenLabsKey()
        #expect(store.read(name) == nil)
        #expect(e.cloudVoiceState == .notConnected)
        #expect(e.account.effectiveProvider == .local)
        #expect(vault.reads == 1)
    }
}
