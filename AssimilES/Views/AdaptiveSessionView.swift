import SwiftUI
import SwiftData

/// Ce qui se prépare en tâche de fond quand on ouvre un bloc de la séance adaptative
/// (`docs/moteur-adaptatif.md`, étapes 4 et 5). L'accueil montre les quatre blocs
/// (« Au programme ») et ouvre directement le prochain.
@MainActor
enum AdaptivePreparation {
    /// Le texte du bloc 2 et sa voix prennent une minute : ils se préparent dès le
    /// bloc 1. Un appel à l'IA même si le bloc 2 est passé ensuite. La voix des phrases
    /// du bloc 1 (micro-leçon, cartes du lexique) se garde pour toujours : seules celles
    /// qui manquent partent.
    static func start(_ session: StudySession, pack: CurriculumPack, server: ServerStatus,
                      absorption: AbsorptionPreparer, voices: VoicePreparer, in context: ModelContext) {
        if let service = server.absorption {
            let lexicon = LexiconWords(states: (try? context.fetch(FetchDescriptor<LexemeState>())) ?? [],
                                       language: pack.language)
            let microlesson = session.objectiveID.flatMap { pack.microlessons[$0] }
            voices.prepare(VoiceCache.blockOneTexts(microlesson: microlesson, lexicon: lexicon), service: service)
        }
        if !session.blocks.isSettled(.absorption), absorption.phase(for: session) == .idle,
           let service = server.absorption {
            absorption.prepare(session, pack: pack, service: service, in: context)
        }
    }
}

extension StudyBlock {
    /// Ce que le bloc contient, en une ligne.
    var summary: String {
        switch self {
        case .surgery: "Révisions et micro-leçon"
        case .absorption: "Le texte du jour, à écouter puis à répéter"
        case .conversation: "Le jeu de rôle de l'objectif"
        case .automation: "Oral en rafale, puis un court écrit"
        }
    }
}

/// Un bloc de la séance : son contenu, le temps passé, et un seul bouton pour la suite.
/// La séance s'enchaîne sur place, bloc après bloc, sans repasser par l'accueil : un
/// bloc dont une partie est faite compte fait, sinon passé (pas de choix à faire).
///
/// Le temps du bloc court tant qu'il est ouvert, écrans qu'il ouvre compris (la révision,
/// la prononciation) : c'est lui qui s'affiche et qui vise quelques minutes (`DailyPlanner.minutesPerBlock`). Ces écrans inscrivent
/// déjà leur temps d'étude ; le bloc n'inscrit que le sien propre, sans compter deux fois.
struct StudyBlockView: View {
    let session: StudySession
    let pack: CurriculumPack
    @State private var block: StudyBlock

    init(block: StudyBlock, session: StudySession, pack: CurriculumPack) {
        self.session = session
        self.pack = pack
        _block = State(initialValue: block)
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Le bloc entier, écrans ouverts compris.
    @State private var clock = BlockClock()
    /// Le bloc seul, arrêté pendant qu'un autre écran est ouvert par-dessus.
    @State private var ownClock = BlockClock()
    /// Une partie ouverte par-dessus le bloc : on n'en est pas sorti.
    @State private var childOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Label(Self.elapsed(clock.seconds(at: context.date) + (session.blocks.seconds[block] ?? 0)),
                          systemImage: "clock")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("block-time")
                }
                Button(Self.continueTitle(after: block, partDone: partDone)) { finish() }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("block-continue")
            }
            .padding(20)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Un bloc neuf repart de zéro et en haut de l'écran : rien du précédent ne le suit.
        .id(block)
        .background(StudyStyle.paper)
        .sessionChrome(block.title,
                       step: ((StudyBlock.allCases.firstIndex(of: block) ?? 0) + 1, StudyBlock.allCases.count))
        .onAppear {
            childOpen = false
            clock.resume()
            ownClock.resume()
        }
        .onDisappear {
            ownClock.pause()
            if !childOpen { saveTime() }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                clock.resume()
                if !childOpen { ownClock.resume() }
            } else {
                clock.pause()
                ownClock.pause()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            switch block {
            case .surgery:
                SurgeryBlockContent(session: session, pack: pack) { childOpen = true }
            case .absorption:
                AbsorptionBlockContent(session: session, pack: pack) { childOpen = true }
            case .conversation:
                ConversationBlockContent(session: session, pack: pack) { childOpen = true }
            case .automation:
                AutomationBlockContent(session: session, pack: pack) { childOpen = true }
            }
        }
    }

    /// Une partie du bloc est faite (la micro-leçon, le texte lu, le jeu de rôle…).
    private var partDone: Bool {
        Self.hasPart(of: block, in: session.blocks)
    }

    nonisolated static func hasPart(of block: StudyBlock, in blocks: StudyBlockProgress) -> Bool {
        blocks.parts.keys.contains { $0.hasPrefix(block.rawValue + ".") }
    }

    /// « Continuer · Absorption », « Passer · Absorption », ou la fin de la séance.
    nonisolated static func continueTitle(after block: StudyBlock, partDone: Bool) -> String {
        let all = StudyBlock.allCases
        guard let index = all.firstIndex(of: block), index + 1 < all.count else {
            return partDone ? "Terminer la séance" : "Passer et terminer la séance"
        }
        return (partDone ? "Continuer · " : "Passer · ") + all[index + 1].title
    }

    /// « 4 min 12 s » ; l'heure n'est pas visée, mais elle s'affiche.
    static func elapsed(_ seconds: Double) -> String {
        let total = Int(seconds)
        return "\(total / 60) min \(String(format: "%02d", total % 60)) s"
    }

    private func finish() {
        let seconds = clock.take()
        if partDone {
            StudySessionProgress.complete(block, seconds: seconds, in: session, at: .now)
        } else {
            StudySessionProgress.skip(block, seconds: seconds, in: session, at: .now)
        }
        StudyTime.record(ownClock.take(), as: .adaptive, in: context)
        try? context.save()
        if let next = session.blocks.next {
            withAnimation { block = next }
        } else {
            dismiss()
        }
    }

    /// Parti sans finir : le temps est gardé dans le bloc.
    private func saveTime() {
        let seconds = clock.take()
        let own = ownClock.take()
        guard seconds >= 1 else { return }
        StudySessionProgress.addTime(seconds, to: block, in: session)
        StudyTime.record(own, as: .adaptive, in: context)
        try? context.save()
    }
}

/// Le temps passé dans un bloc : il court tant que l'écran est au premier plan.
struct BlockClock {
    private var runningSince: Date?
    private var banked: Double = 0

    mutating func resume(at date: Date = .now) {
        if runningSince == nil { runningSince = date }
    }

    mutating func pause(at date: Date = .now) {
        guard let start = runningSince else { return }
        banked += max(0, date.timeIntervalSince(start))
        runningSince = nil
    }

    func seconds(at date: Date = .now) -> Double {
        banked + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    /// Le temps accumulé, remis à zéro (l'horloge continue si elle courait).
    mutating func take(at date: Date = .now) -> Double {
        let total = seconds(at: date)
        banked = 0
        if runningSince != nil { runningSince = date }
        return total
    }
}
