import SwiftUI
import SwiftData

/// L'accueil de la maquette « Cadence » : le bandeau terracotta de la séance du jour,
/// puis « Au programme », la liste ouverte des quatre blocs, séparés par des filets.
/// La leçon Assimil, la conversation libre et la prononciation suivent sous « En plus ».
struct TodayView: View {
    /// L'accueil vient de se refermer : ouvrir le test de niveau.
    @Binding var openPlacement: Bool

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    @Environment(ServerStarter.self) private var starter
    @Environment(AbsorptionPreparer.self) private var absorption
    @Environment(VoicePreparer.self) private var voices
    @Environment(\.modelContext) private var context
    @Environment(\.manifest) private var manifest
    @Query private var sessions: [DailySession]
    @Query private var anchors: [CourseAnchor]
    @Query(sort: \PlacementResult.takenAt, order: .reverse) private var placements: [PlacementResult]
    @Query(sort: \StudySession.day, order: .reverse) private var studySessions: [StudySession]
    @State private var openedSession: DailySession?
    @State private var openedBlock: OpenedBlock?
    @State private var showPlacement = false
    @State private var showSettings = false

    /// Un bloc ouvert depuis l'accueil, avec sa séance.
    struct OpenedBlock: Identifiable, Hashable {
        let block: StudyBlock
        let session: StudySession
        var id: String { session.key + "/" + block.rawValue }
    }

    private var store: DailyCourseStore { DailyCourseStore(context: context, manifest: manifest) }
    private var pack: CurriculumPack? { CurriculumStore.spanish }

    /// Recalculé à chaque changement de jour publié par l'horloge, même app ouverte.
    private var status: DayStatus {
        DailyCourse.status(anchorUnit: anchors.first?.unit ?? min(max(1, settings.currentLesson), manifest.lessonCount),
                           anchorSetAt: anchors.first?.setAt ?? .distantPast,
                           sessions: sessions,
                           now: clock.today, manifest: manifest)
    }

    /// Le dernier cycle du jour de la séance adaptative.
    private var todaySession: StudySession? {
        guard let pack else { return nil }
        return studySessions
            .filter { $0.language == pack.language && Calendar.current.isDate($0.day, inSameDayAs: clock.today) }
            .max { $0.cycle < $1.cycle }
    }

    private var placementDone: Bool {
        guard let pack else { return false }
        return placements.contains { $0.language == pack.language && $0.isCompleted }
    }

    /// Un jour compte dans la série si la leçon Assimil y a été validée ou si un cycle de
    /// la séance adaptative y a été fini.
    private var validatedDates: [Date] {
        sessions.compactMap(\.completedAt) + studySessions.compactMap(\.completedAt)
    }
    private var streak: Int { Streak.current(validatedOn: validatedDates, today: clock.today) }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero(topInset: geometry.safeAreaInsets.top)
                        if let line = serverLine {
                            serverRow(line)
                                .padding(.horizontal, 24)
                                .padding(.top, 12)
                                .frame(maxWidth: 600)
                                .frame(maxWidth: .infinity)
                        }
                        program
                            .padding(.horizontal, 24)
                            .padding(.top, 20)
                            .padding(.bottom, 28)
                        .frame(maxWidth: 600)
                        .frame(maxWidth: .infinity)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .scrollEdgeEffectHidden(true, for: .top)
            }
            .background(StudyStyle.canvas)
            .sensoryFeedback(.success, trigger: validatedDates.count)
            // La barre reste, transparente et sans titre : c'est elle qui passe la barre
            // d'état en clair sur le bandeau terracotta.
            .navigationTitle("")
            .toolbarBackground(Color.clear, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            // La ligne du haut du bandeau vit dans la barre : la date, la série, puis les
            // réglages (seul bouton en verre, comme le veut iOS).
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(clock.today.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst)
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.heroInk.opacity(0.8))
                        .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    Text("Série \(streak) j")
                        .font(.mono(.caption2, .medium))
                        .foregroundStyle(StudyStyle.heroInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .fixedSize()
                        .accessibilityLabel("Série")
                        .accessibilityValue("\(streak) \(streak > 1 ? "jours" : "jour") de suite")
                        .accessibilityIdentifier("streak")
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Réglages", systemImage: "gearshape") { showSettings = true }
                        .tint(StudyStyle.heroInk)
                        .accessibilityIdentifier("open-settings")
                }
            }
            .navigationDestination(item: $openedSession) { session in
                DailySessionView(session: session)
            }
            .navigationDestination(item: $openedBlock) { opened in
                if let pack {
                    StudyBlockView(block: opened.block, session: opened.session, pack: pack)
                        .toolbar(.hidden, for: .tabBar)
                }
            }
            .navigationDestination(isPresented: $showPlacement) {
                if let pack { PlacementView(pack: pack) }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            // La séance adaptative du jour se prépare une fois par jour, dès l'accueil, et
            // dès qu'un placement est validé (sinon elle attendrait le lendemain).
            .onChange(of: openPlacement, initial: true) {
                guard openPlacement else { return }
                openPlacement = false
                showPlacement = true
            }
            .task(id: "\(clock.today.timeIntervalSince1970)-\(placements.filter(\.isCompleted).count)") {
                guard let pack else { return }
                _ = try? DailyPlanner.today(pack: pack, now: DayClock.systemNow(), in: context)
            }
        }
    }

    // MARK: - Bandeau

    private func hero(topInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) { heroBody }
            .padding(.horizontal, 24)
            .padding(.top, topInset + 4)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    // 155° comme la maquette : du haut, un peu à gauche, vers le bas.
                    LinearGradient(colors: [StudyStyle.heroStart, StudyStyle.heroEnd],
                                   startPoint: UnitPoint(x: 0.29, y: 0), endPoint: UnitPoint(x: 0.71, y: 1))
                    HeroWaves()
                        .stroke(StudyStyle.heroInk.opacity(0.16), lineWidth: 1.2)
                    HeroRings()
                        .stroke(StudyStyle.heroInk.opacity(0.16), style: StrokeStyle(lineWidth: 0.9, dash: [3, 5]))
                }
                .clipShape(HeroShape())
            }
    }

    @ViewBuilder
    private var heroBody: some View {
        if pack == nil {
            heroTitle("Aujourd'hui", subtitle: nil)
        } else if !placementDone {
            heroTitle("Test de niveau", subtitle: placementDetail)
            let title = placementInProgress ? "Reprendre le test" : "Commencer le test"
            heroButton(title, id: "start-placement", accessibility: title + ", " + placementDetail) {
                showPlacement = true
            }
        } else if let session = todaySession, let pack {
            let blocks = session.blocks
            if blocks.isDone {
                heroTitle("Séance faite",
                          subtitle: "\(Int(blocks.totalSeconds / 60)) min aujourd'hui. Un autre cycle si tu as le temps.")
                    .accessibilityIdentifier("adaptive-done")
                heroButton("Lancer un nouveau cycle", id: "new-cycle") {
                    _ = try? DailyPlanner.newCycle(pack: pack, now: DayClock.systemNow(), in: context)
                }
            } else {
                let started = blocks.next != StudyBlock.allCases.first || blocks.totalSeconds > 0
                heroTitle(session.cycle > 1 ? "Cycle \(session.cycle)" : "Séance du jour",
                          subtitle: session.objectiveID.flatMap(pack.objective)?.title ?? "Tous les objectifs sont acquis")
                heroButton(started ? "Reprendre la séance" : "Commencer la séance", id: "start-adaptive",
                           accessibility: (started ? "Reprendre la séance, " : "Commencer la séance, ")
                               + Self.adaptiveProgress(blocks)) {
                    if let next = blocks.next { open(next, in: session) }
                }
            }
        } else {
            heroTitle("Séance du jour", subtitle: "En préparation…")
        }
    }

    private func heroTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.serif())
                .foregroundStyle(StudyStyle.heroInk)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.heroInk.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func heroButton(_ title: String, id: String, accessibility: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "arrow.right")
            }
            .font(.sans(.footnote, .semibold))
            .foregroundStyle(StudyStyle.heroPillInk)
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(StudyStyle.heroPill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 20)
        .accessibilityLabel(accessibility ?? title)
        .accessibilityIdentifier(id)
    }

    private var placementInProgress: Bool {
        guard let pack else { return false }
        return placements.contains { $0.language == pack.language && !$0.isCompleted }
    }

    private var placementDetail: String {
        guard let pack, let vocabulary = placements.first(where: { $0.language == pack.language && !$0.isCompleted })?
            .placementDetails.vocabulary
        else { return "Ton vocabulaire, pour situer ton niveau" }
        return "Vocabulaire : environ \(VocabularyTest.rounded(vocabulary.estimate).formatted()) mots (\(vocabulary.level))"
    }

    // MARK: - PC éteint

    /// Il reste à faire aujourd'hui : le test, ou une séance pas finie.
    private var workLeft: Bool {
        !placementDone || todaySession?.blocks.isDone != true
    }

    private var serverLine: ServerLine? {
        ServerLine.make(address: settings.serverAddress, state: server.state, phase: starter.phase,
                        workLeft: workLeft)
    }

    private func serverRow(_ line: ServerLine) -> some View {
        HStack(spacing: 14) {
            if case .starting = line {
                ProgressView().controlSize(.mini).tint(StudyStyle.ochre).frame(width: 10)
            } else {
                Circle().fill(line.isFailure ? StudyStyle.accent : StudyStyle.ochre).frame(width: 10, height: 10)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                    .font(.sans(.subheadline, .semibold))
                    .foregroundStyle(StudyStyle.ink)
                Text(line.detail)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 8)
            if let action = line.action {
                Button(action) {
                    if case .noAddress = line { return showSettings = true }
                    Task {
                        await starter.start(serverAddress: settings.serverAddress, upSnap: settings.upSnap,
                                            status: server)
                    }
                }
                .buttonStyle(StudySecondaryButtonStyle(compact: true))
                .accessibilityIdentifier("server-line-action")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(StudyStyle.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("server-line")
    }

    private func open(_ block: StudyBlock, in session: StudySession) {
        if let pack {
            AdaptivePreparation.start(session, pack: pack, server: server, absorption: absorption,
                                      voices: voices, in: context)
        }
        openedBlock = OpenedBlock(block: block, session: session)
    }

    // MARK: - Au programme

    /// La liste de la maquette : les quatre blocs, puis la leçon Assimil du jour, et le
    /// rythme du jour sous un filet. Avant le placement, la leçon seule.
    @ViewBuilder
    private var program: some View {
        let session = placementDone ? todaySession : nil
        if session != nil || hasAssimilRow {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    SectionCaption("Au programme"
                                   + (session?.objectiveID.flatMap { pack?.objective($0) }.map { " · \($0.level)" } ?? ""))
                    Spacer()
                    let count = (session == nil ? 0 : StudyBlock.allCases.count) + (hasAssimilRow ? 1 : 0)
                    Text("\(count) étape\(count > 1 ? "s" : "")")
                        .font(.mono(.caption2))
                        .foregroundStyle(StudyStyle.secondary)
                }
                .padding(.bottom, 4)
                if let session {
                    ForEach(StudyBlock.allCases) { block in
                        if block != StudyBlock.allCases.first { Hairline() }
                        blockRow(block, blocks: session.blocks, session: session)
                    }
                }
                if hasAssimilRow {
                    if session != nil { Hairline() }
                    assimilRow
                }
                if let session {
                    Hairline()
                        .padding(.top, 4)
                    rhythm(session.blocks)
                        .padding(.top, 16)
                }
            }
        }
    }

    private func blockRow(_ block: StudyBlock, blocks: StudyBlockProgress, session: StudySession) -> some View {
        let isNext = blocks.next == block
        let minutes = Int((blocks.seconds[block] ?? 0) / 60)
        return Button {
            open(block, in: session)
        } label: {
            ProgramRow(dot: Self.dotColor(block, blocks: blocks), title: block.title,
                       detail: Self.blockDetail(block, blocks: blocks),
                       meta: blocks.isSettled(block) ? nil : "\(max(minutes, DailyPlanner.minutesPerBlock)) min",
                       chevron: isNext)
        }
        .buttonStyle(ProgramRowStyle())
        // L'ordre est fixe : seul le prochain bloc s'ouvre. Les autres ne sont pas grisés :
        // un bloc réglé dit ce qui a été fait, un bloc à venir ce qui attend.
        .allowsHitTesting(isNext)
        .disabled(!isNext && !blocks.isSettled(block))
        .accessibilityIdentifier("block-\(block.rawValue)")
    }

    /// Fait en sauge, le prochain en terracotta, passé en gris chaud, à venir en ocre.
    static func dotColor(_ block: StudyBlock, blocks: StudyBlockProgress) -> Color {
        if blocks.completed[block] != nil { return StudyStyle.sage }
        if blocks.next == block { return StudyStyle.accent }
        if blocks.skipped[block] != nil { return StudyStyle.secondary }
        return StudyStyle.ochre
    }

    /// « Fait · 14 min », « Passé », ou ce que le bloc contient.
    static func blockDetail(_ block: StudyBlock, blocks: StudyBlockProgress) -> String {
        let minutes = Int((blocks.seconds[block] ?? 0) / 60)
        if blocks.completed[block] != nil { return "Fait · \(minutes) min" }
        if blocks.skipped[block] != nil { return minutes > 0 ? "Passé · \(minutes) min" : "Passé" }
        return block.summary
    }

    /// Le temps du jour sur le temps visé, sans chronomètre qui coupe.
    private func rhythm(_ blocks: StudyBlockProgress) -> some View {
        let target = DailyPlanner.minutesPerBlock * StudyBlock.allCases.count
        let spent = Int(blocks.totalSeconds / 60)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Rythme du jour")
                    .font(.sans(.caption))
                    .foregroundStyle(StudyStyle.secondary)
                Spacer()
                Text("\(spent) / \(target) min")
                    .font(.mono(.caption, .medium))
                    .foregroundStyle(StudyStyle.ink)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(StudyStyle.hairline)
                    Capsule().fill(StudyStyle.heroStart)
                        .frame(width: geometry.size.width * min(1, Double(spent) / Double(max(1, target))))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rythme du jour")
        .accessibilityValue("\(spent) minutes sur \(target)")
    }

    /// « Bloc 2 sur 4 · Absorption », ou « Faite ».
    static func adaptiveProgress(_ blocks: StudyBlockProgress) -> String {
        guard let next = blocks.next, let index = StudyBlock.allCases.firstIndex(of: next) else { return "Faite" }
        return "Bloc \(index + 1) sur \(StudyBlock.allCases.count) · \(next.title)"
    }

    /// « 14 à revoir · 20 nouveaux »
    static func vocabDetail(due: Int, new: Int) -> String {
        var parts: [String] = []
        if due > 0 { parts.append("\(due) à revoir") }
        if new > 0 { parts.append("\(new) nouveau\(new > 1 ? "x" : "")") }
        return parts.joined(separator: " · ")
    }

    // MARK: - La leçon Assimil

    /// Le parcours Assimil fini, la ligne disparaît : le contenu est appelé à partir.
    private var hasAssimilRow: Bool {
        if case .courseComplete = status { return false }
        return true
    }

    @ViewBuilder
    private var assimilRow: some View {
        switch status {
        case .ready(let plan):
            assimilButton(plan, action: "Commencer", progress: nil)
        case .inProgress(let session, let plan):
            assimilButton(plan, action: "Reprendre : \(session.progress.current.title.lowercased())",
                          progress: session.progress)
        case .doneToday(let session, let plan, let tomorrow):
            HStack(spacing: 14) {
                Circle().fill(StudyStyle.sage).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Leçon du jour validée")
                        .font(.sans(.subheadline, .semibold))
                        .accessibilityIdentifier("today-done")
                    Text(tomorrow.map { TomorrowText.describe($0, after: plan) }
                         ?? "C’était la dernière séance du parcours.")
                        .font(.sans(.footnote))
                        .foregroundStyle(StudyStyle.secondary)
                        .lineLimit(1)
                        .accessibilityIdentifier("tomorrow")
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Revoir la séance", systemImage: "arrow.counterclockwise") { openedSession = session }
                    Toggle("Retravailler cette leçon demain", isOn: Binding(
                        get: { session.repeatTomorrow },
                        set: { store.setRepeatTomorrow(session, $0) }))
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.sans(.footnote, .semibold))
                        .foregroundStyle(StudyStyle.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, -12)
                .accessibilityLabel("Options de la leçon")
            }
            .padding(.vertical, 6)
        case .courseComplete:
            EmptyView()
        }
    }

    private func assimilButton(_ plan: DailyPlan, action: String, progress: DailyProgress?) -> some View {
        let number = plan.headlineLesson
        let title = LessonTextStore.text(for: number)?.titleES ?? "Leçon \(number)"
        return Button {
            openedSession = store.startOrResume(now: clock.now(), legacyLesson: settings.currentLesson)
        } label: {
            ProgramRow(dot: StudyStyle.secondary, title: "Assimil · " + title,
                       detail: assimilCaption(plan) + " · " + action, meta: nil, chevron: true)
        }
        .buttonStyle(ProgramRowStyle())
        .accessibilityValue(Self.stageLabel(plan, progress: progress))
        .accessibilityIdentifier("start-session")
    }

    /// « Étape 2 sur 5 · Répétition » : dit à VoiceOver où en est la leçon.
    static func stageLabel(_ plan: DailyPlan, progress: DailyProgress?) -> String {
        let stages = plan.stages.filter { $0 != .finish }
        let current = progress?.current ?? stages.first
        return current.flatMap { stages.firstIndex(of: $0) }
            .map { "Étape \($0 + 1) sur \(stages.count) · \(stages[$0].title)" }
            ?? "Toutes les étapes sont faites · reste à valider"
    }

    private func assimilCaption(_ plan: DailyPlan) -> String {
        guard let number = plan.newLesson else {
            return "Deuxième vague · leçon \(plan.headlineLesson)"
        }
        let count = manifest.lesson(number)?.dialogue.count ?? 0
        return "Leçon \(number) · \(count) phrases" + (plan.isWeeklyReview ? " · révision" : "")
    }
}

/// Une ligne de « Au programme », aux mesures de la maquette : pastille de 10 pt, titre
/// en 15 pt, détail sur une ligne, durée en chasse fixe, 16 pt au-dessus et au-dessous.
struct ProgramRow: View {
    let dot: Color
    let title: String
    let detail: String
    let meta: String?
    let chevron: Bool
    var detailLines = 1

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(dot).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.sans(.subheadline, .semibold))
                    .foregroundStyle(StudyStyle.ink)
                    .lineLimit(1)
                Text(detail)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .lineLimit(detailLines)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let meta {
                    Text(meta)
                        .font(.mono(.caption))
                        .foregroundStyle(StudyStyle.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.sans(.caption, .medium))
                    .foregroundStyle(StudyStyle.secondary)
                    .opacity(chevron ? 1 : 0)
            }
        }
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

/// Les lignes ne pâlissent pas quand elles sont inactives : seul l'appui les éclaircit.
struct ProgramRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.65 : 1)
    }
}

// MARK: - Pièces communes

/// Une ligne de liste ouverte : pictogramme, titre, détail, chevron. Au moins 60 pt.
struct LineRow: View {
    let symbol: String
    let title: String
    let detail: String
    var trailing: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 14) {
            LineIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.sans(.callout, .semibold))
                    .foregroundStyle(StudyStyle.ink)
                Text(detail)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.mono(.caption, .medium))
                    .foregroundStyle(StudyStyle.secondary)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.sans(.caption, .semibold))
                    .foregroundStyle(StudyStyle.secondary)
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

/// Le pictogramme d'une ligne, en terracotta, sans pastille.
struct LineIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.sans(.body, .medium))
            .foregroundStyle(StudyStyle.accent)
            .frame(width: 24)
            .accessibilityHidden(true)
    }
}

/// Le filet de 1 px entre deux lignes.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(StudyStyle.hairline).frame(height: 1)
    }
}

/// Le bas du bandeau : une courbe douce qui remonte au milieu, comme la maquette.
struct HeroShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY),
                          control: CGPoint(x: rect.midX, y: rect.maxY - 18))
        path.closeSubpath()
        return path
    }
}

/// Les trois ondes acoustiques de la maquette, tracées dans sa boîte de 380 × 260 et
/// étirées au bandeau.
struct HeroWaves: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 380, y: rect.minY + rect.height * y / 260)
        }
        var path = Path()
        let waves: [[Double]] = [
            [-20, 185, 65, 128, 145, 232, 235, 158, 298, 106, 342, 148, 400, 116],
            [-20, 155, 72, 98, 154, 202, 245, 128, 308, 76, 346, 118, 400, 88],
            [-20, 214, 65, 156, 142, 254, 232, 184, 296, 134, 344, 176, 400, 144],
        ]
        for w in waves {
            path.move(to: p(w[0], w[1]))
            path.addCurve(to: p(w[6], w[7]), control1: p(w[2], w[3]), control2: p(w[4], w[5]))
            path.addCurve(to: p(w[12], w[13]), control1: p(w[8], w[9]), control2: p(w[10], w[11]))
        }
        return path
    }
}

/// Les deux cercles de la maquette, en haut à droite, en pointillés discrets.
struct HeroRings: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = rect.width / 380
        let center = CGPoint(x: rect.minX + 326 * scale, y: rect.minY + 68 * scale)
        var path = Path()
        path.addEllipse(in: CGRect(x: center.x - 70 * scale, y: center.y - 70 * scale,
                                   width: 140 * scale, height: 140 * scale))
        path.addEllipse(in: CGRect(x: center.x - 42 * scale, y: center.y - 42 * scale,
                                   width: 84 * scale, height: 84 * scale))
        return path
    }
}

/// La ligne « PC éteint » d'Aujourd'hui : elle n'apparaît que si le serveur manque et
/// qu'il reste à faire, et allume le serveur sans passer par les Réglages.
enum ServerLine: Equatable {
    case noAddress
    case off
    case starting(String)
    case failed(String)

    static func make(address: String, state: ServerStatus.State, phase: ServerStarter.Phase,
                     workLeft: Bool) -> ServerLine? {
        guard workLeft else { return nil }
        if phase != .stopping, phase != .shuttingDown, let label = phase.label { return .starting(label) }
        if case .online = state { return nil }
        if address.trimmingCharacters(in: .whitespaces).isEmpty { return .noAddress }
        if case .failed(let reason) = phase { return .failed(reason) }
        if case .offline = state { return .off }
        return nil
    }

    var title: String {
        switch self {
        case .noAddress: "Pas de PC réglé"
        case .off: AppVariant.isBeta ? "Serveur dev éteint" : "PC éteint"
        case .starting(let label): label
        case .failed: "Le serveur ne s'allume pas"
        }
    }

    var detail: String {
        switch self {
        case .off where AppVariant.isBeta: AppVariant.manualServerHint
        case .noAddress, .off: "La conversation, la voix et la correction attendent le serveur."
        case .starting: "Le PC peut mettre deux ou trois minutes à démarrer."
        case .failed(let reason): reason
        }
    }

    var action: String? {
        switch self {
        case .noAddress: "Régler"
        case .off: AppVariant.controlsServerPower ? "Allumer" : "Vérifier"
        case .starting: nil
        case .failed: "Réessayer"
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
