import SwiftUI
import SwiftData

/// Une leçon d'une unité : ce qu'on saura faire, les étapes, et l'étape suivante. On
/// s'arrête où l'on veut : chaque étape finie est gardée.
struct LessonView: View {
    let entry: UnitCatalog.Entry

    @Environment(\.modelContext) private var context
    @Environment(ServerStatus.self) private var server
    @Query private var stored: [UnitLessonProgress]
    @State private var step: LessonStep?

    /// `start` : l'étape à ouvrir tout de suite, pour reprendre une leçon commencée.
    init(entry: UnitCatalog.Entry, start: LessonStep? = nil) {
        self.entry = entry
        _step = State(initialValue: start)
    }

    /// Pas de filtre dans la requête : recréée avec la vue, elle la redessinait sans fin.
    private var progress: UnitLessonProgress? { stored.first { $0.key == entry.id } }
    private var steps: [LessonStep] { LessonStep.steps(of: entry.lesson) }
    private var next: LessonStep? { progress.map { $0.next(in: steps) } ?? steps.first }
    private func isDone(_ step: LessonStep) -> Bool { progress?.isDone(step) == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionCaption("\(entry.unit.title) · Leçon \(entry.position)")
                    Text(entry.lesson.title)
                        .font(.serif())
                        .accessibilityAddTraits(.isHeader)
                    Text(next == nil ? "Leçon finie. Tu peux refaire l'étape que tu veux." : entry.lesson.goal)
                        .font(.sans(.subheadline))
                        .foregroundStyle(StudyStyle.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("lesson-goal")
                }
                VStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.element) { index, item in
                        Hairline()
                        row(item, number: index + 1)
                    }
                    Hairline()
                }
                if let next {
                    Button(next == steps.first ? "Commencer" : "Continuer : \(next.title)") { step = next }
                        .buttonStyle(StudyPrimaryButtonStyle())
                        .accessibilityIdentifier("lesson-continue")
                }
            }
            .padding(24)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(StudyStyle.canvas)
        .sessionChrome("Leçon \(entry.position)")
        .navigationDestination(item: $step) { LessonStepView(entry: entry, step: $0) { finish($0) } }
    }

    private func row(_ item: LessonStep, number: Int) -> some View {
        Button { step = item } label: {
            HStack(spacing: 14) {
                Image(systemName: isDone(item) ? "checkmark.circle.fill" : "\(number).circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isDone(item) ? StudyStyle.sage : next == item ? StudyStyle.accent : StudyStyle.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.sans(.subheadline, .semibold))
                        .foregroundStyle(StudyStyle.ink)
                    Text(item.needsServer(in: entry.lesson) && server.lessons == nil ? "Demande le PC, qui ne répond pas"
                         : item.summary(of: entry.lesson))
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(StudyStyle.secondary)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lesson-step-\(item.rawValue)")
        .accessibilityValue(isDone(item) ? "Fait" : "")
    }

    private func finish(_ done: LessonStep) {
        UnitLessonProgress.of(entry.id, in: context).finish(done, of: steps, at: DayClock.systemNow())
        if done == .understand { LessonWords.record(entry, at: DayClock.systemNow(), in: context) }
        try? context.save()
        // Retour à la leçon : on voit ce qui est coché, et ce qui vient.
        step = nil
    }
}

/// Une étape ouverte. `onDone` la coche et revient à la leçon.
private struct LessonStepView: View {
    let entry: UnitCatalog.Entry
    let step: LessonStep
    let onDone: (LessonStep) -> Void

    @Environment(ServerStatus.self) private var server
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = LessonClock()
    /// Le service au moment où l'étape s'ouvre : le PC peut s'éteindre en route, l'étape
    /// reste à l'écran et l'échec se dit au tour suivant.
    @State private var service: (any LessonService)?

    private var steps: [LessonStep] { LessonStep.steps(of: entry.lesson) }

    var body: some View {
        Group {
            switch step {
            case .listen: LessonListenView(entry: entry) { finish() }
            case .understand: LessonUnderstandView(entry: entry) { finish() }
            case .read: LessonReadView(entry: entry) { finish() }
            case .say:
                if let service {
                    LessonSayView(entry: entry, service: service, pronunciation: server.pronunciation) { finish() }
                } else { noServer }
            case .write: LessonWriteView(entry: entry, onType: { clock.touch() }) { finish() }
            case .mission:
                if entry.lesson.mission.isWritten {
                    LessonWriteView(entry: entry, mission: true, onType: { clock.touch() }) { finish() }
                } else if let service {
                    LessonMissionView(entry: entry, service: service) { finish() }
                } else { noServer }
            case .test: UnitTestView(unit: entry.unit, parts: entry.lesson.test ?? []) { _ in finish() }
            }
        }
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyStyle.canvas)
        .sessionChrome(step.title, step: ((steps.firstIndex(of: step) ?? 0) + 1, steps.count))
        .onChange(of: server.isOnline, initial: true) { if service == nil { service = server.lessons } }
        // Le temps se compte entre deux gestes.
        .simultaneousGesture(TapGesture().onEnded { clock.touch() })
        .onAppear { clock.touch() }
        .onDisappear { record(clock.stop(), as: .lesson) }
        .onChange(of: scenePhase) {
            if scenePhase == .active { clock.touch() } else { record(clock.stop(), as: .lesson) }
        }
    }

    /// Une étape finie s'inscrit toujours, même sans temps : c'est elle qui fait la série.
    private func finish() {
        record(max(1, clock.stop()), as: .lessonDone)
        onDone(step)
    }

    private func record(_ seconds: Double, as activity: StudyActivity) {
        guard seconds >= 1 else { return }
        StudyTime.record(seconds, as: activity, in: context, now: DayClock.systemNow())
        try? context.save()
    }

    private var noServer: some View { LessonNoServer().padding(24) }
}

/// Le PC ne répond pas : dire quoi faire.
struct LessonNoServer: View {
    @EnvironmentObject private var settings: AppSettings
    @Environment(ServerStatus.self) private var server
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cette partie demande le PC")
                .font(.sans(.headline))
            Text(server.isOnline ? "Le serveur répond, mais il est d'avant les leçons : mets-le à jour."
                 : AppVariant.isBeta ? AppVariant.manualServerHint : "Allume-le dans les Réglages, puis réessaie.")
                .font(.sans(.subheadline))
                .foregroundStyle(StudyStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(checking ? "Vérification…" : "Réessayer") {
                Task {
                    checking = true
                    await server.check(address: settings.serverAddress)
                    checking = false
                }
            }
            .buttonStyle(StudySecondaryButtonStyle())
            .disabled(checking)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("lesson-no-server")
    }
}

// MARK: - Pièces communes

/// Ce qu'il faut faire maintenant, toujours en haut.
struct LessonInstruction: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.serif(.title3))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lesson-instruction")
            if let detail {
                Text(detail)
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Une page d'étape : le contenu défile, l'action reste en bas.
struct LessonPage<Content: View, Action: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let action: Action

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) { action }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(StudyStyle.canvas)
        }
    }
}

struct LessonSpeaker: View {
    let label: String
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.2.fill")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(StudyStyle.accent)
        .accessibilityLabel(isPlaying ? "Arrêter" : "Écouter : \(label)")
    }
}

/// Une question à choix : on touche, la bonne réponse se montre, avec son explication.
struct LessonChoice: View {
    let question: String?
    let options: [String]
    let answer: Int
    var why: String?
    @Binding var chosen: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let question {
                Text(question)
                    .font(.sans(.headline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(options.indices, id: \.self) { index in
                Button { chosen = index } label: {
                    HStack {
                        Text(options[index])
                            .font(.sans())
                            .foregroundStyle(StudyStyle.ink)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if let chosen, index == answer || index == chosen {
                            Image(systemName: index == answer ? "checkmark" : "xmark")
                                .foregroundStyle(index == answer ? StudyStyle.sage : StudyStyle.accent)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(border(index), lineWidth: 1.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(chosen == nil)
                .accessibilityIdentifier(index == answer ? "choice-right" : "choice-\(index)")
            }
            if chosen != nil, let why {
                Text((chosen == answer ? "Oui. " : "Non. ") + why)
                    .font(.sans(.subheadline))
                    .marginNote()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func border(_ index: Int) -> Color {
        guard let chosen else { return StudyStyle.hairline }
        if index == answer { return StudyStyle.sage }
        return index == chosen ? StudyStyle.accent : StudyStyle.hairline
    }
}
