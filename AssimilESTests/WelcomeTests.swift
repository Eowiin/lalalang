import AVFAudio
import Foundation
import Testing
@testable import AssimilES

@Suite("L'accueil et la ligne « PC éteint »")
@MainActor
struct WelcomeTests {

    @Test("L'accueil ne s'affiche qu'aux nouveaux venus")
    func welcomeOnlyForNewcomers() {
        #expect(WelcomeView.isNeeded(done: false, hasPlacement: false))
        #expect(!WelcomeView.isNeeded(done: true, hasPlacement: false))
        // Un test commencé ou validé : l'installation n'est pas neuve.
        #expect(!WelcomeView.isNeeded(done: false, hasPlacement: true))
    }

    @Test("L'accès au micro")
    func voiceAccess() {
        #expect(VoiceAccess(.granted) == .granted)
        #expect(VoiceAccess(.undetermined) == .undetermined)
        #expect(VoiceAccess(.denied) == .denied)
    }

    private let offline = ServerStatus.State.offline("injoignable")

    @Test("Rien à faire aujourd'hui : pas de ligne")
    func nothingLeft() {
        #expect(ServerLine.make(address: "pc.ts.net", state: offline, phase: .idle, workLeft: false) == nil)
    }

    @Test("Serveur en ligne ou en cours de contact : pas de ligne")
    func onlineOrChecking() {
        let health = ServerHealth(status: "ok", version: "t", api: HomeServer.supportedAPI, gpu: nil, modules: [])
        #expect(ServerLine.make(address: "pc.ts.net", state: .online(health), phase: .idle, workLeft: true) == nil)
        #expect(ServerLine.make(address: "pc.ts.net", state: .checking, phase: .idle, workLeft: true) == nil)
    }

    @Test("PC éteint, sans adresse, en démarrage, en échec")
    func states() {
        #expect(ServerLine.make(address: "pc.ts.net", state: offline, phase: .idle, workLeft: true) == .off)
        #expect(ServerLine.make(address: " ", state: .unset, phase: .idle, workLeft: true) == .noAddress)
        #expect(ServerLine.make(address: "pc.ts.net", state: offline, phase: .waking, workLeft: true)
                == .starting("Réveil du PC…"))
        #expect(ServerLine.make(address: "pc.ts.net", state: offline, phase: .failed("NAS injoignable"),
                                workLeft: true) == .failed("NAS injoignable"))
        // L'arrêt se fait depuis les Réglages : Aujourd'hui ne l'annonce pas.
        let health = ServerHealth(status: "ok", version: "t", api: HomeServer.supportedAPI, gpu: nil, modules: [])
        #expect(ServerLine.make(address: "pc.ts.net", state: .online(health), phase: .stopping, workLeft: true) == nil)
    }

    @Test("Chaque ligne a son action")
    func actions() {
        #expect(ServerLine.noAddress.action == "Régler")
        #expect(ServerLine.off.action == "Allumer")
        #expect(ServerLine.starting("x").action == nil)
        #expect(ServerLine.failed("x").action == "Réessayer")
    }
}
