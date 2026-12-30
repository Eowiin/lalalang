import SwiftUI
import SwiftData
import AVFoundation

@main
struct AssimilESApp: App {

    @StateObject private var settings = AppSettings()
    @StateObject private var clock = DayClock()
    @State private var server = AppEnvironment.fakeServer ? ServerStatus.fakeOnline() : ServerStatus()
    /// « Allumer le serveur » : gardé ici pour survivre à la fermeture des Réglages.
    @State private var starter = ServerStarter()
    /// Le texte du bloc 2 et sa voix, préparés en tâche de fond d'un écran à l'autre.
    @State private var absorption = AbsorptionPreparer()
    /// La voix des phrases du bloc 1, gardée sur le disque (étape 5c).
    @State private var voices = VoicePreparer()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // La voix s'entend même téléphone en silencieux. Le micro change la catégorie le
        // temps d'une prise, puis la rend (`VoiceRecorder.handBack`).
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        // Avant toute vue, trois reprises de données, une seule fois chacune et dans cet
        // ordre. Elles restent tant qu'un iPhone peut avoir un stockage d'avant.
        //
        // Les mots déjà travaillés en révision Assimil entrent dans le lexique adaptatif,
        // une fois.
        LexiconMigration.finishIfNeeded(ranks: { CurriculumPack.bundled()?.ranks ?? [:] },
                                        in: container.mainContext)
        // L'ancien statut « actif » du lexique devient rappelé ou produit, une fois.
        // Après la reprise d'Assimil, qui pouvait encore l'écrire.
        LexemeStatusMigration.finishIfNeeded(in: container.mainContext)
        // Les cartes d'Assimil et leur journal quittent la révision, une fois. Après la
        // reprise d'Assimil dans le lexique, qui les lit.
        AssimilCardsRemoval.finishIfNeeded(in: container.mainContext)
        // La voix des phrases du bloc 1 d'une voix d'avant ne se rejoue plus (étape 5c).
        VoiceCache.purgeOtherVersions()
        Self.styleNavigationTitles()
    }

    /// Les titres des barres de navigation en Fraunces, comme ceux de la maquette.
    /// SwiftUI n'a pas de réglage pour eux : ils passent par UIKit.
    private static func styleNavigationTitles() {
        let bar = UINavigationBar.appearance()
        if let large = UIFont(name: "Fraunces-SemiBold", size: 34) {
            bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
        }
        if let inline = UIFont(name: "Fraunces-SemiBold", size: 17) {
            bar.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
        }
    }

    /// Ajouter ou retirer une entité est une migration légère : SwiftData ajoute ou retire
    /// sa table, les autres ne changent pas (`MigrationTests`). Les cinq tables d'Assimil
    /// (leçons, phrases marquées, ancienne séance) sont parties le 2026-12-28.
    private let container = AssimilESApp.makeContainer()

    var body: some Scene {
        WindowGroup {
            RootView()
                .font(.sans())
                .tint(StudyStyle.accent)
                .environmentObject(settings)
                .environmentObject(clock)
                .environment(server)
                .environment(starter)
                .environment(absorption)
                .environment(voices)
        }
        .modelContainer(container)
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                clock.refresh()
                // Le PC a pu s'allumer ou s'éteindre pendant que l'app dormait.
                Task { await server.check(address: settings.serverAddress) }
            }
            if scenePhase == .background { try? container.mainContext.save() }
        }
    }

    nonisolated static let models: [any PersistentModel.Type] = [
        Card.self, ReviewLog.self, StudyEvent.self, DataMigration.self, ConversationRecord.self,
        PronunciationRecord.self,
        // Le moteur adaptatif.
        ObjectiveProgress.self, ObjectiveEvidence.self, LexemeState.self, PlacementResult.self,
        StudySession.self, WritingRecord.self, TaskEvidence.self,
        // Les leçons des unités.
        UnitLessonProgress.self,
    ]

    private static func makeContainer() -> ModelContainer {
        let schema = Schema(models)
        let configuration = AppEnvironment.storeURL.map { ModelConfiguration(schema: schema, url: $0) }
            ?? ModelConfiguration(schema: schema)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("stockage indisponible : \(error)")
        }
    }
}
