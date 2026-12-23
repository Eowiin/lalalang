import SwiftUI
import SwiftData

/// Le bloc 3, « Conversation » : la tâche « je peux… » du cycle (chantier 5), jouée contre
/// un obstacle que l'IA tient ; sans tâche, le jeu de rôle de l'objectif du jour. L'IA joue
/// au niveau de l'apprenant, avec les mots connus et ceux du texte du jour. Au
/// récapitulatif, la tâche est jugée réussie ou pas encore, chaque emploi de l'objectif
/// devient une preuve (une réussite au plus par conversation) et les mots dits montent.
struct ConversationBlockContent: View {
    let session: StudySession
    let pack: CurriculumPack
    /// La conversation s'ouvre par-dessus le bloc : son temps n'est pas celui du bloc seul.
    let onOpen: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(ServerStatus.self) private var server
    /// Le réglage de la conversation ouverte ; nil quand elle est fermée.
    @State private var opened: ConversationSetup?
    /// La tâche du cycle, choisie à la première ouverture du bloc ; nil sans tâche.
    @State private var task: CurriculumPack.CanDoTask?
    /// L'issue de la dernière tâche jouée dans ce cycle, relue au retour du récapitulatif.
    @State private var outcome: TaskEvidence?

    private var objective: CurriculumPack.Objective? { session.objectiveID.flatMap(pack.objective) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let task {
                VStack(alignment: .leading, spacing: 8) {
                    Text(task.canDo)
                        .font(.serif(.title3))
                        .accessibilityIdentifier("task-can-do")
                    Text(task.brief)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("task-brief")
                    if let objective {
                        Text("En passant : \(objective.title)")
                            .font(.sans(.subheadline))
                            .foregroundStyle(.secondary)
                    }
                }
                .studySection()
                Text("L'IA joue l'autre rôle, et ne te facilite pas la tâche. Obtiens ce que tu veux ; "
                     + "dès que c'est réglé, touche « C'est réglé ».")
                    .font(.sans(.subheadline))
                    .foregroundStyle(.secondary)
            } else {
                if let objective {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(objective.title)
                            .font(.serif(.title3))
                        Text(objective.rule)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .studySection()
                }
                Text("L'IA joue une scène où l'objectif vient tout seul. Parle autant que tu veux, "
                     + "puis touche Terminer : le récapitulatif dit où tu l'as employé.")
                    .font(.sans(.subheadline))
                    .foregroundStyle(.secondary)
            }
            if done {
                Label(tallyLine, systemImage: outcome?.achieved == false ? "circle.dashed" : "checkmark.circle.fill")
                    .foregroundStyle(outcome?.achieved == false ? StudyStyle.ochre : StudyStyle.accent)
                    .accessibilityIdentifier("roleplay-tally")
            }
            // Fait, il se refait, mais « Continuer » redevient l'action principale.
            if done {
                Button(task == nil ? "Refaire le jeu de rôle" : "Rejouer la scène",
                       systemImage: "bubble.left.and.bubble.right", action: open)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .disabled(unavailable != nil)
                    .accessibilityIdentifier("roleplay-start")
            } else {
                Button(task == nil ? "Lancer le jeu de rôle" : "Lancer la scène",
                       systemImage: "bubble.left.and.bubble.right", action: open)
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .disabled(unavailable != nil)
                    .accessibilityIdentifier("roleplay-start")
            }
            if let unavailable {
                Text(unavailable)
                    .font(.sans(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            task = SessionTask.task(for: session, pack: pack, in: context)?.task
            outcome = SessionTask.outcome(for: session, in: context)
        }
        .onChange(of: opened == nil) {
            if opened == nil { outcome = SessionTask.outcome(for: session, in: context) }
        }
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened, let service = server.conversation {
                ConversationView(service: service, setup: opened)
            }
        }
    }

    private var done: Bool { session.blocks.parts[SessionConversation.part] != nil }

    /// La tâche : « Fait · tâche réussie » ou « pas encore ». Sans issue (pas de tâche, ou
    /// le juge n'a pas répondu) : « 2 emplois réussis sur 3 », pour toute la séance.
    private var tallyLine: String {
        if let outcome {
            return outcome.achieved ? "Fait · tâche réussie" : "Fait · tâche pas encore réussie"
        }
        let tally = SessionConversation.tally(for: session, language: pack.language, in: context)
        switch tally.total {
        case 0: return "Fait · objectif pas encore employé"
        case 1: return tally.valid == 1 ? "Fait · objectif employé et réussi" : "Fait · objectif tenté, pas encore réussi"
        default: return "Fait · \(tally.valid) emploi\(tally.valid > 1 ? "s" : "") réussi\(tally.valid > 1 ? "s" : "") sur \(tally.total)"
        }
    }

    /// Pourquoi le jeu de rôle ne peut pas s'ouvrir, nil s'il le peut.
    private var unavailable: String? {
        if objective == nil && task == nil { return "Pas d'objectif aujourd'hui : pas de jeu de rôle." }
        if server.conversation == nil { return "Le PC ne répond pas : passe ce bloc, ou reviens plus tard." }
        return nil
    }

    private func open() {
        guard let profile = SessionConversation.profile(for: session, pack: pack, in: context) else { return }
        let words = profile.words.isEmpty ? "" : " · mots du jour : " + profile.words.joined(separator: ", ")
        let intro = task.map { "Tâche · \($0.brief)" } ?? "Jeu de rôle · \(objective?.title ?? "")" + words
        onOpen()
        opened = ConversationSetup(profile: profile, turns: SessionConversation.roleplayTurns, intro: intro,
                                   closesScene: true, limitHint: "La scène est finie : touche Terminer",
                                   playbackRate: LearnerLevel.playbackRate(profile.level),
                                   allowsAsk: LearnerLevel.isBeginner(profile.level),
                                   settles: profile.task != nil, onReview: { review in
            try? SessionConversation.record(review, in: session, pack: pack, at: .now, in: context)
            try? context.save()
        })
    }
}
