import SwiftUI
import SwiftData

// MARK: - Progrès

/// L'onglet Progrès de la maquette : trois chiffres en ligne, les 7 derniers jours en
/// barres fines, puis les piliers que l'app mesure vraiment. Rien n'est inventé : un
/// pilier sans mesure n'apparaît pas.
struct ProgressTabView: View {
    @EnvironmentObject private var clock: DayClock
    @Query private var studySessions: [StudySession]
    @Query private var events: [StudyEvent]
    @Query private var lessons: [UnitLessonProgress]
    @Query private var lexemes: [LexemeState]
    @Query private var objectives: [ObjectiveProgress]
    @Query private var pronunciations: [PronunciationRecord]
    @Query private var conversations: [ConversationRecord]
    @Query(sort: \PlacementResult.takenAt, order: .reverse) private var placements: [PlacementResult]
    @Query(sort: \TaskEvidence.at) private var taskEvidences: [TaskEvidence]
    @State private var selectedDay: Date?

    private let entries = UnitCatalog.playable()

    /// Le niveau de l'apprenant (`LearnerLevel`) : les tâches, jamais sous le placement.
    private func learnerLevel(_ pack: CurriculumPack) -> String? {
        let placement = placements.first { $0.isCompleted && $0.language == pack.language }?.level
        return TaskProgress.level(placement: placement, pack: pack, evidences: evidences(pack),
                                  units: LessonPath.validatedLevel(in: entries, progress: lessons))
    }

    private func evidences(_ pack: CurriculumPack) -> [TaskEvidence] {
        taskEvidences.filter { $0.language == pack.language }
    }

    /// Les mêmes jours que la série de l'accueil.
    private var validatedDates: [Date] { Streak.dates(sessions: studySessions, events: events, lessons: lessons) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        TabTitle("Progrès")
                        Spacer()
                        if let level = CurriculumStore.spanish.flatMap(learnerLevel) {
                            Text("Niveau \(level)")
                                .font(.mono(.caption, .medium))
                                .foregroundStyle(StudyStyle.sage)
                        }
                    }
                    metrics
                        .padding(.top, 12)
                    week
                        .padding(.top, 24)
                    if AppVariant.learnsByLessons {
                        canDoUnits
                            .padding(.top, 28)
                    } else if let pack = CurriculumStore.spanish, !pack.tasks.isEmpty {
                        canDo(pack)
                            .padding(.top, 28)
                    }
                    pillars
                        .padding(.top, 28)
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(StudyStyle.canvas)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }

    // MARK: Les trois chiffres

    private var metrics: some View {
        let streak = Streak.current(validatedOn: validatedDates, today: clock.today)
        let seconds = events.reduce(0) { $0 + $1.seconds }
        // La maîtrise : les mots produits, pas seulement rappelés en révision.
        let produced = lexemes.filter { $0.status == LexemeState.Status.produced }.count
        return VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .top, spacing: 8) {
                metric("\(streak) j", "Série")
                metric(Self.duration(seconds), "Temps total")
                metric(produced.formatted(), "Mots produits")
            }
            .padding(.vertical, 20)
            Hairline()
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value)
                .font(.serif(.title2))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.sans(.caption))
                .foregroundStyle(StudyStyle.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// « 2h 39 », « 45 min ».
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        guard minutes >= 60 else { return "\(minutes) min" }
        return "\(minutes / 60)h \(String(format: "%02d", minutes % 60))"
    }

    // MARK: Les 7 derniers jours

    private var lastSevenDays: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: clock.today)
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    private var minutesByDay: [Date: Int] {
        let calendar = Calendar.current
        var seconds: [Date: Double] = [:]
        for event in events { seconds[calendar.startOfDay(for: event.day), default: 0] += event.seconds }
        return seconds.mapValues { Int($0 / 60) }
    }

    private var week: some View {
        let days = lastSevenDays
        let minutes = minutesByDay
        let selected = selectedDay ?? days.last ?? clock.today
        let target = DailyPlanner.minutesPerBlock * StudyBlock.allCases.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionCaption("7 derniers jours")
                Spacer()
                Text(selected.formatted(.dateTime.weekday(.abbreviated).day()).capitalizedFirst
                     + " · \(minutes[selected] ?? 0) min")
                    .font(.mono(.caption, .medium))
            }
            WeekBars(days: days, minutes: minutes, selected: selected, target: target) { selectedDay = $0 }
                .frame(height: 120)
        }
    }

    // MARK: « Je peux… », par les unités

    /// Le premier niveau qui a encore une unité à finir, unité par unité ; les niveaux finis
    /// en une ligne.
    private var canDoUnits: some View {
        let counts = CurriculumPack.levels.map { ($0, LessonPath.count(level: $0, in: entries, progress: lessons)) }
            .filter { $0.1.total > 0 }
        return VStack(alignment: .leading, spacing: 0) {
            Hairline()
            SectionCaption("Je peux…")
                .padding(.top, 24)
                .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(counts.filter { $0.1.done == $0.1.total }, id: \.0) { level, count in
                    Label("\(level) validé · \(count.total) unités sur \(count.total)", systemImage: "checkmark.seal.fill")
                        .font(.sans(.subheadline, .medium))
                        .foregroundStyle(StudyStyle.sage)
                }
                if let (level, count) = counts.first(where: { $0.1.done < $0.1.total }) {
                    toward(level, done: count.done, needed: count.total, note: "Une unité finie, et sa phrase est acquise.")
                    ForEach(UnitCatalog.all.filter { unit in unit.level == level && entries.contains { $0.unit.id == unit.id } }) {
                        unitRow($0)
                    }
                }
            }
        }
        .accessibilityIdentifier("progress-can-do")
    }

    private func unitRow(_ unit: LearningUnit) -> some View {
        let own = entries.filter { $0.unit.id == unit.id }
        let done = own.filter { LessonPath.isDone($0, progress: lessons) }.count
        return if done == own.count {
            canDoRow(unit.canDo, icon: "checkmark.circle.fill", color: StudyStyle.sage, label: "acquise")
        } else if LessonPath.isStarted(unit, progress: lessons) {
            canDoRow(unit.canDo, icon: "circle.lefthalf.filled", color: StudyStyle.accent,
                     label: "en cours, \(done) leçon\(done > 1 ? "s" : "") sur \(own.count)")
        } else {
            canDoRow(unit.canDo, icon: "circle", color: StudyStyle.secondary, label: "à faire")
        }
    }

    private func toward(_ level: String, done: Int, needed: Int, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Vers \(level)").font(.sans(.subheadline, .medium))
                Spacer()
                Text("\(done) sur \(needed)")
                    .font(.mono(.caption))
                    .foregroundStyle(StudyStyle.secondary)
            }
            ThinBar(value: Double(done) / Double(max(1, needed)), color: StudyStyle.accent)
            Text(note)
                .font(.sans(.caption))
                .foregroundStyle(StudyStyle.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Les tâches « je peux… » de l'ancienne séance

    /// Le niveau de travail, tâche par tâche ; les niveaux déjà validés en une ligne.
    private func canDo(_ pack: CurriculumPack) -> some View {
        let evidences = evidences(pack)
        let working = TaskProgress.workingLevel(from: learnerLevel(pack), pack: pack, evidences: evidences)
        let validated = CurriculumPack.levels.filter {
            TaskProgress.isValidated($0, pack: pack, evidences: evidences)
        }
        return VStack(alignment: .leading, spacing: 0) {
            Hairline()
            SectionCaption("Je peux…")
                .padding(.top, 24)
                .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(validated, id: \.self) { level in
                    let count = TaskProgress.count(level: level, pack: pack, evidences: evidences)
                    Label("\(level) validé · \(count.acquired) tâches sur \(count.total)", systemImage: "checkmark.seal.fill")
                        .font(.sans(.subheadline, .medium))
                        .foregroundStyle(StudyStyle.sage)
                }
                if let working {
                    let count = TaskProgress.count(level: working, pack: pack, evidences: evidences)
                    toward(working, done: count.acquired, needed: min(TaskProgress.required, count.total),
                           note: "Une tâche est acquise réussie deux jours différents, face aux deux obstacles.")
                    ForEach(pack.tasks.filter { $0.level == working }) { task in
                        taskRow(task, state: TaskProgress.state(of: task, evidences: evidences))
                    }
                }
            }
        }
        .accessibilityIdentifier("progress-can-do")
    }

    private func taskRow(_ task: CurriculumPack.CanDoTask, state: TaskProgress.State) -> some View {
        let (icon, color, label): (String, Color, String) = switch state {
        case .acquired: ("checkmark.circle.fill", StudyStyle.sage, "acquise")
        case .halfway: ("circle.lefthalf.filled", StudyStyle.accent, "réussie une fois")
        case .notYet: ("circle.dashed", StudyStyle.ochre, "pas encore")
        case .untried: ("circle", StudyStyle.secondary, "à faire")
        }
        return canDoRow(task.canDo, icon: icon, color: color, label: label)
    }

    private func canDoRow(_ canDo: String, icon: String, color: Color, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(canDo.replacingOccurrences(of: "Je peux ", with: "").capitalizedFirst)
                    .font(.sans(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                Text(label)
                    .font(.sans(.caption))
                    .foregroundStyle(StudyStyle.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Les piliers

    private var pillars: some View {
        let items = pillarItems
        return VStack(alignment: .leading, spacing: 0) {
            Hairline()
            SectionCaption("\(items.count) pilier\(items.count > 1 ? "s" : "")")
                .padding(.top, 24)
                .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(items, id: \.label) { pillar in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(pillar.label).font(.sans(.subheadline, .medium))
                            Spacer()
                            Text("\(Int((pillar.value * 100).rounded())) %")
                                .font(.mono(.caption))
                                .foregroundStyle(StudyStyle.secondary)
                        }
                        ThinBar(value: pillar.value, color: pillar.value >= 0.75 ? StudyStyle.sage : StudyStyle.accent)
                        Text(pillar.detail)
                            .font(.sans(.caption))
                            .foregroundStyle(StudyStyle.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private struct Pillar {
        let label: String
        let value: Double
        let detail: String
    }

    private var pillarItems: [Pillar] {
        var items: [Pillar] = []
        guard let pack = CurriculumStore.spanish else { return items }
        // Vocabulaire : les lemmes connus parmi les 5 000 du lexique.
        if let placement = placements.first(where: { $0.isCompleted && $0.language == pack.language }) {
            let frontier = LexicalFrontier.measure(
                pack: pack, known: KnownVocabulary.lemmas(pack: pack, estimate: placement.lexiconEstimate,
                                                          states: lexemes))
            let recalled = lexemes.filter { $0.language == pack.language && $0.recalledAt != nil }.count
            let produced = lexemes.filter { $0.language == pack.language && $0.status == LexemeState.Status.produced }.count
            items.append(Pillar(label: "Vocabulaire", value: Double(frontier.known) / Double(max(1, frontier.size)),
                                detail: (frontier.coverageLabel ?? frontier.wordsLabel)
                                    + " · dont \(recalled) rappelé\(recalled > 1 ? "s" : ""), \(produced) produit\(produced > 1 ? "s" : "")"))
        }
        // Grammaire : les points vus en leçon, ou les objectifs acquis de l'ancienne séance.
        if AppVariant.learnsByLessons {
            let levels = CurriculumPack.levels.filter { LessonPath.count(level: $0, in: entries, progress: lessons).total > 0 }
            let level = levels.first { LessonPath.count(level: $0, in: entries, progress: lessons).done
                < LessonPath.count(level: $0, in: entries, progress: lessons).total } ?? levels.last ?? ""
            let points = LessonPath.grammar(level: level, in: entries, progress: lessons)
            if points.total > 0 {
                items.append(Pillar(label: "Grammaire", value: Double(points.seen) / Double(points.total),
                                    detail: "\(points.seen) point\(points.seen > 1 ? "s" : "") du \(level) vu\(points.seen > 1 ? "s" : "") en leçon sur \(points.total)"))
            }
        } else if let level = ObjectiveLevels.current(objectives: objectives) {
            let ids = Set(pack.objectives.filter { $0.level == level }.map(\.id))
            let acquired = objectives.filter { ids.contains($0.objectiveID) && $0.status == ObjectiveProgress.Status.acquired }.count
            items.append(Pillar(label: "Grammaire", value: Double(acquired) / Double(max(1, ids.count)),
                                detail: "\(acquired) objectif\(acquired > 1 ? "s" : "") \(level) acquis sur \(ids.count)"))
        }
        // Prononciation : la part de sons justes, au premier essai, sur 30 jours.
        let stats = PhonemeStats(records: pronunciations, now: DayClock.systemNow())
        let judged = stats.counts.values.filter { $0.expected >= PhonemeStats.minimumExpected }
        let expected = judged.reduce(0) { $0 + $1.expected }
        if expected > 0 {
            let faults = judged.reduce(0) { $0 + $1.faults }
            items.append(Pillar(label: "Prononciation", value: 1 - Double(faults) / Double(expected),
                                detail: "θ, jota, r et v justes au premier essai, sur 30 jours"))
        }
        // Réflexe : la part des réponses de rafale lancées sous 4,5 s, sur 14 jours.
        let reflex = ReflexHistory(records: conversations, today: clock.today)
        if let share = reflex.reflexShare, let detail = reflex.detail {
            items.append(Pillar(label: "Réflexe", value: share, detail: detail))
        }
        // Régularité : les jours d'étude sur les 14 derniers.
        let calendar = Calendar.current
        let since = calendar.date(byAdding: .day, value: -13, to: calendar.startOfDay(for: clock.today)) ?? clock.today
        // Une minute dans la journée, toutes activités confondues.
        let studied = Set(minutesByDay.filter { $0.key >= since && $0.value >= 1 }.keys)
        items.append(Pillar(label: "Régularité", value: Double(studied.count) / 14,
                            detail: "\(studied.count) jour\(studied.count > 1 ? "s" : "") d'étude sur les 14 derniers"))
        return items
    }
}

/// Les barres des 7 jours, dessinées comme la maquette : un rail pâle, la barre en sauge,
/// le jour choisi en terracotta, et la ligne pointillée du temps visé.
struct WeekBars: View {
    let days: [Date]
    let minutes: [Date: Int]
    let selected: Date
    let target: Int
    let onSelect: (Date) -> Void

    var body: some View {
        GeometryReader { geometry in
            let labelHeight: CGFloat = 22
            let chartHeight = geometry.size.height - labelHeight
            let top: CGFloat = 12
            let railHeight = chartHeight - top
            let maximum = Double(max(36, target + 10, minutes.values.max() ?? 0))
            let targetY = top + railHeight * (1 - Double(target) / maximum)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: targetY))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: targetY))
                }
                .stroke(StudyStyle.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                Text("\(target)m")
                    .font(.mono(.caption2))
                    .foregroundStyle(StudyStyle.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: targetY - 16)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        let value = minutes[day] ?? 0
                        let isSelected = Calendar.current.isDate(day, inSameDayAs: selected)
                        Button { onSelect(day) } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 6).fill(StudyStyle.hairline.opacity(0.45))
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isSelected ? StudyStyle.accent : StudyStyle.sage.opacity(0.55))
                                        .frame(height: railHeight * min(1, Double(value) / maximum))
                                }
                                .frame(width: 24, height: railHeight)
                                Text(day, format: .dateTime.weekday(.narrow))
                                    .font(.sans(.caption, isSelected ? .bold : .medium))
                                    .foregroundStyle(isSelected ? StudyStyle.ink : StudyStyle.secondary)
                                    .frame(height: labelHeight - 6)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month()))
                        .accessibilityValue("\(value) minutes")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.top, top)
            }
        }
    }
}

/// Une barre de progression de 6 pt sur un rail en filet.
struct ThinBar: View {
    let value: Double
    var color: Color = StudyStyle.sage
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(StudyStyle.hairline)
                Capsule().fill(color).frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Parcours

/// Les niveaux du référentiel, dans l'ordre.
@MainActor
enum ObjectiveLevels {
    static let order = ["A0", "A1", "A2", "B1", "B2", "C1", "C2"]

    static func sorted(_ levels: some Sequence<String>) -> [String] {
        levels.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
    }

    /// Le niveau de l'objectif actif ; sinon celui du premier objectif non acquis qui a
    /// un état. Nil avant le placement.
    static func current(objectives: [ObjectiveProgress]) -> String? {
        guard let pack = CurriculumStore.spanish, !objectives.isEmpty else { return nil }
        let status = Dictionary(objectives.map { ($0.objectiveID, $0.status) }, uniquingKeysWith: { first, _ in first })
        if let active = pack.objectives.first(where: { status[$0.id] == ObjectiveProgress.Status.active }) {
            return active.level
        }
        return pack.objectives.first { status[$0.id] != ObjectiveProgress.Status.acquired }?.level
    }
}

/// L'onglet Parcours de l'ancienne séance (`PathView` l'a remplacé) : le niveau en cours vers le suivant, sa barre, puis
/// la frise verticale posée sur le canevas. Les niveaux validés et le suivant y tiennent
/// chacun en une étape ; les objectifs du niveau en cours y sont un par un.
struct ParcoursView: View {
    let openToday: () -> Void
    @Query private var objectives: [ObjectiveProgress]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let pack = CurriculumStore.spanish {
                        content(pack)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(StudyStyle.canvas)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }

    private func content(_ pack: CurriculumPack) -> some View {
        let status = Dictionary(objectives.filter { $0.language == pack.language }.map { ($0.objectiveID, $0) },
                                uniquingKeysWith: { first, _ in first })
        let levels = ObjectiveLevels.sorted(Set(pack.objectives.map(\.level)))
        let current = ObjectiveLevels.current(objectives: objectives) ?? levels.first ?? ""
        let index = levels.firstIndex(of: current) ?? 0
        let next = index + 1 < levels.count ? levels[index + 1] : nil
        let inLevel = pack.objectives.filter { $0.level == current }
        let acquired = inLevel.filter { status[$0.id]?.status == ObjectiveProgress.Status.acquired }.count
        let share = Double(acquired) / Double(max(1, inLevel.count))
        let steps = Self.steps(pack: pack, levels: levels, index: index, status: status)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TabTitle(next.map { "Parcours \(current) → \($0)" } ?? "Parcours \(current)")
                Spacer()
                Text("\(Int((share * 100).rounded())) %")
                    .font(.mono(.caption, .semibold))
                    .foregroundStyle(StudyStyle.accent)
            }
            Text("Espagnol d'Espagne · \(acquired) objectif\(acquired > 1 ? "s" : "") acquis sur \(inLevel.count)")
                .font(.sans(.footnote))
                .foregroundStyle(StudyStyle.secondary)
                .padding(.top, 4)
            ThinBar(value: share)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { offset, step in
                    TimelineStep(step: step, isLast: offset == steps.count - 1, openToday: openToday)
                }
            }
            .padding(.top, 32)
        }
    }

    /// Une étape de la frise.
    struct Step: Identifiable {
        enum State { case done, active, reinject, upcoming }
        let id: String
        let title: String
        let detail: String
        let meta: String
        let state: State
    }

    static func steps(pack: CurriculumPack, levels: [String], index: Int,
                      status: [String: ObjectiveProgress]) -> [Step] {
        var steps: [Step] = []
        for level in levels.prefix(index) {
            let count = pack.objectives.filter { $0.level == level }.count
            steps.append(Step(id: "level-\(level)", title: "Niveau \(level)", detail: "Les bases de ce niveau sont acquises.",
                              meta: "Validé · \(count) objectifs", state: .done))
        }
        if index < levels.count {
            for objective in pack.objectives where objective.level == levels[index] {
                let progress = status[objective.id]
                let state: Step.State = switch progress?.status {
                case ObjectiveProgress.Status.acquired: .done
                case ObjectiveProgress.Status.active: .active
                case ObjectiveProgress.Status.toReinject: .reinject
                default: .upcoming
                }
                let successes = progress?.successes ?? 0
                let meta = switch state {
                case .done: "Acquis"
                case .active: "En cours" + (successes > 0 ? " · \(successes) réussite\(successes > 1 ? "s" : "")" : "")
                case .reinject: "À reprendre"
                case .upcoming: "À venir"
                }
                steps.append(Step(id: objective.id, title: objective.title, detail: objective.rule,
                                  meta: meta, state: state))
            }
        }
        if index + 1 < levels.count {
            let level = levels[index + 1]
            let count = pack.objectives.filter { $0.level == level }.count
            steps.append(Step(id: "level-\(level)", title: "Niveau \(level)", detail: "Le palier suivant.",
                              meta: "À venir · \(count) objectifs", state: .upcoming))
        }
        return steps
    }
}

/// Une étape de la frise : la pastille (cochée, cerclée de terracotta ou vide), le trait
/// vers la suivante, le titre, l'objectif et son état en chasse fixe.
struct TimelineStep: View {
    let step: ParcoursView.Step
    let isLast: Bool
    let openToday: () -> Void

    private var metaColor: Color {
        switch step.state {
        case .done: StudyStyle.sage
        case .active: StudyStyle.accent
        case .reinject: StudyStyle.ochre
        case .upcoming: StudyStyle.secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .top) {
                if !isLast {
                    Rectangle()
                        .fill(step.state == .done ? StudyStyle.sage : StudyStyle.hairline)
                        .frame(width: 1.5)
                        .padding(.top, 22)
                }
                dot.padding(.top, 2)
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.sans(.subheadline, .semibold))
                    .foregroundStyle(step.state == .upcoming ? StudyStyle.secondary : StudyStyle.ink)
                Text(step.detail)
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
                    .lineLimit(step.state == .active ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(step.meta)
                    .font(.mono(.caption2))
                    .foregroundStyle(metaColor)
                    .padding(.top, 2)
                if step.state == .active {
                    Button(action: openToday) {
                        HStack(spacing: 6) {
                            Text("Ouvrir la séance")
                            Image(systemName: "arrow.right")
                        }
                        .font(.sans(.caption, .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 34)
                        .background(StudyStyle.button, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 10)
                    .accessibilityIdentifier("parcours-open-today")
                }
            }
            .padding(.bottom, isLast ? 4 : 28)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var dot: some View {
        switch step.state {
        case .done:
            Circle().fill(StudyStyle.sage)
                .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white))
                .frame(width: 20, height: 20)
        case .active:
            Circle().fill(StudyStyle.canvas)
                .overlay(Circle().strokeBorder(StudyStyle.accent, lineWidth: 2.5))
                .overlay(Circle().fill(StudyStyle.accent).frame(width: 8, height: 8))
                .frame(width: 20, height: 20)
        case .reinject:
            Circle().fill(StudyStyle.canvas)
                .overlay(Circle().strokeBorder(StudyStyle.ochre, lineWidth: 2))
                .frame(width: 20, height: 20)
        case .upcoming:
            Circle().fill(StudyStyle.canvas)
                .overlay(Circle().strokeBorder(StudyStyle.hairline, lineWidth: 2))
                .frame(width: 20, height: 20)
        }
    }
}

/// Le titre d'un onglet sans bandeau : Fraunces SemiBold 26, comme la maquette.
struct TabTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.custom("Fraunces-SemiBold", size: 26, relativeTo: .title))
            .tracking(-0.4)
            .accessibilityAddTraits(.isHeader)
    }
}
