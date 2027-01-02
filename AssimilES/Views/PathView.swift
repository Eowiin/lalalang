import SwiftUI
import SwiftData

/// L'écran principal : le chemin des leçons, de haut en bas, une unité après l'autre. Il
/// s'ouvre sur la leçon en cours. Toutes les leçons s'ouvrent, dans n'importe quel ordre.
struct PathView: View {
    /// L'accueil vient de se refermer : ouvrir le test de niveau.
    @Binding var openPlacement: Bool

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var clock: DayClock
    @Environment(ServerStatus.self) private var server
    @Environment(ServerStarter.self) private var starter
    @Environment(\.modelContext) private var context
    @Query(sort: \PlacementResult.takenAt, order: .reverse) private var placements: [PlacementResult]
    @Query(sort: \StudySession.day, order: .reverse) private var studySessions: [StudySession]
    @Query private var events: [StudyEvent]
    @Query private var progress: [UnitLessonProgress]
    @Query private var cards: [Card]
    @Query private var lexemes: [LexemeState]

    @State private var sheet: UnitFocus?
    @State private var showUnits = false
    @State private var showSettings = false
    @State private var lesson: OpenedLesson?
    @State private var testing: TestedUnit?
    /// Choisis dans la fiche, ouverts une fois qu'elle est fermée.
    @State private var chosenLesson: OpenedLesson?
    @State private var chosenTest: TestedUnit?
    @State private var reviewing = false
    @State private var showPlacement = false
    /// Les unités dont le titre est monté dans le haut de l'écran : la dernière est celle qu'on lit.
    @State private var passed: Set<String> = []
    @State private var currentVisible = true
    @State private var placed = false

    /// Une unité ouverte en fiche, et la leçon touchée pour l'ouvrir.
    struct UnitFocus: Identifiable {
        let unit: LearningUnit
        var touched: String?
        var id: String { unit.id }
    }
    struct OpenedLesson: Hashable {
        let entry: UnitCatalog.Entry
        let start: LessonStep?
    }
    struct TestedUnit: Hashable { let id: String }

    private static let entries = UnitCatalog.playable()
    private static let units = UnitCatalog.all.filter { unit in entries.contains { $0.unit.id == unit.id } }
    private static let nextLevel = "next-level"

    private func entries(_ unit: LearningUnit) -> [UnitCatalog.Entry] { Self.entries.filter { $0.unit.id == unit.id } }
    private func isDone(_ unit: LearningUnit) -> Bool {
        entries(unit).allSatisfy { LessonPath.isDone($0, progress: progress) }
    }
    private var current: UnitCatalog.Entry? { LessonPath.next(in: Self.entries, progress: progress) }
    private var shownUnit: LearningUnit? { Self.units.last { passed.contains($0.id) } ?? Self.units.first }
    private var validatedDates: [Date] { Streak.dates(sessions: studySessions, events: events, lessons: progress) }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollViewReader { reader in
                    path(width: min(600, geometry.size.width))
                        .safeAreaInset(edge: .top, spacing: 0) { header(reader) }
                        .overlay(alignment: .bottomTrailing) { backButton(reader) }
                        .onAppear {
                            guard !placed else { return }
                            placed = true
                            scroll(reader, animated: false)
                            // Le bandeau a pris sa place : la position est juste cette fois.
                            Task { scroll(reader, animated: false) }
                        }
                        .onChange(of: current?.id) { scroll(reader, animated: true) }
                        .sheet(isPresented: $showUnits) {
                            UnitListSheet(units: Self.units, isDone: isDone, shown: shownUnit?.id) { unit in
                                showUnits = false
                                withAnimation { reader.scrollTo(unit.id, anchor: .top) }
                            }
                        }
                }
            }
            .background(StudyStyle.canvas)
            .sensoryFeedback(.success, trigger: validatedDates.count)
            .navigationTitle("")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                HomeToolbar(today: clock.today, streak: Streak.current(validatedOn: validatedDates, today: clock.today)) {
                    showSettings = true
                }
            }
            // La fiche se ferme d'abord, l'écran s'ouvre ensuite : les deux à la fois, un
            // appui pouvait se perdre juste après.
            .sheet(item: $sheet, onDismiss: {
                lesson = chosenLesson
                testing = chosenTest
                (chosenLesson, chosenTest) = (nil, nil)
            }) { focus in
                UnitSheet(unit: focus.unit, entries: entries(focus.unit), touched: focus.touched, progress: progress) {
                    chosenLesson = OpenedLesson(entry: $0, start: $1)
                    sheet = nil
                } test: {
                    chosenTest = TestedUnit(id: focus.unit.id)
                    sheet = nil
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .navigationDestination(item: $lesson) { LessonView(entry: $0.entry, start: $0.start) }
            .navigationDestination(item: $testing) { tested in
                if let unit = Self.units.first(where: { $0.id == tested.id }) { test(unit) }
            }
            .navigationDestination(isPresented: $reviewing) { VocabReviewView() }
            .navigationDestination(isPresented: $showPlacement) {
                if let pack = CurriculumStore.spanish { PlacementView(pack: pack) }
            }
            .onChange(of: openPlacement, initial: true) {
                guard openPlacement else { return }
                openPlacement = false
                showPlacement = true
            }
            .task { LessonWords.recordFinished(progress, in: context) }
        }
    }

    private func scroll(_ reader: ScrollViewProxy, animated: Bool) {
        let target = current?.id ?? Self.nextLevel
        if animated {
            withAnimation(.smooth) { reader.scrollTo(target, anchor: .center) }
        } else {
            reader.scrollTo(target, anchor: .center)
        }
    }

    private func test(_ unit: LearningUnit) -> some View {
        UnitTestView(unit: unit, parts: entries(unit).compactMap(\.lesson.test).first ?? []) { success in
            if success {
                let known = UnitLessonProgress.of(LessonPath.knownKey(unit.id), in: context)
                known.updatedAt = DayClock.systemNow()
                known.completedAt = known.completedAt ?? known.updatedAt
                try? context.save()
            }
            testing = nil
        }
        .background(StudyStyle.canvas)
        .sessionChrome("Test final")
    }

    // MARK: - Le chemin

    private func path(width: CGFloat) -> some View {
        let current = current
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(Self.units.enumerated()), id: \.element.id) { index, unit in
                    section(unit, index: index, current: current, width: width)
                }
                NextLevelSection()
                    .id(Self.nextLevel)
            }
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden(true, for: .top)
    }

    private func section(_ unit: LearningUnit, index: Int, current: UnitCatalog.Entry?, width: CGFloat) -> some View {
        let lessons = entries(unit)
        let ground = PathGround.of(index)
        return VStack(spacing: 0) {
            Button { sheet = UnitFocus(unit: unit) } label: { unitTitle(unit, lessons: lessons, ground: ground) }
                .buttonStyle(ProgramRowStyle())
                .accessibilityIdentifier("unit-\(unit.id)")
                .frame(maxWidth: 600)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < 320 } action: { isPast in
                    if isPast { passed.insert(unit.id) } else { passed.remove(unit.id) }
                }
            VStack(spacing: 0) {
                ForEach(Array(lessons.enumerated()), id: \.element.id) { place, entry in
                    let isCurrent = entry == current
                    if isCurrent { reviewReminder.padding(.bottom, 14) }
                    PathStep(entry: entry, place: place, width: width, ground: ground,
                             state: isCurrent ? .current : LessonPath.isDone(entry, progress: progress) ? .done : .upcoming,
                             doneSteps: progress.first { $0.key == entry.id }?.doneSteps.count ?? 0) {
                        sheet = UnitFocus(unit: unit, touched: entry.id)
                    }
                    .id(entry.id)
                    .onScrollVisibilityChange(threshold: 0.3) { if isCurrent { currentVisible = $0 } }
                }
            }
            .frame(width: width)
            .backgroundPreferenceValue(StoneCenters.self) { centers in
                GeometryReader { proxy in
                    PathRoad(points: lessons.indices.compactMap { centers[$0].map { proxy[$0] } },
                             done: lessons.map { LessonPath.isDone($0, progress: progress) }, ground: ground)
                }
            }
            // Tout est fini : le rappel attend au bout du chemin.
            if current == nil, unit.id == Self.units.last?.id { reviewReminder.padding(.top, 24) }
        }
        .padding(.top, 34)
        .padding(.bottom, 62)
        .frame(maxWidth: .infinity)
        .background {
            PathHill(flipped: index.isMultiple(of: 2))
                .fill(ground.fill)
                .shadow(color: .black.opacity(0.10), radius: 10, y: -3)
                // La colline recouvre le bas de la précédente.
                .padding(.top, index == 0 ? -400 : -30)
        }
        .id(unit.id)
    }

    private func unitTitle(_ unit: LearningUnit, lessons: [UnitCatalog.Entry], ground: PathGround) -> some View {
        let done = lessons.filter { LessonPath.isDone($0, progress: progress) }.count
        let state = LessonPath.isKnown(unit, progress: progress) ? "sue" : done == lessons.count ? "finie"
            : done > 0 ? "\(done) leçon\(done > 1 ? "s" : "") sur \(lessons.count)" : nil
        return HStack(spacing: 14) {
            UnitTile(symbol: unit.symbols?.first, done: done == lessons.count)
            VStack(alignment: .leading, spacing: 2) {
                Text("Unité \(unit.number)" + (state.map { " · \($0)" } ?? ""))
                    .font(.sans(.footnote))
                    .foregroundStyle(ground.caption)
                Text(unit.title)
                    .font(.serif(.title2))
                    .foregroundStyle(StudyStyle.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.sans(.footnote, .semibold))
                .foregroundStyle(ground.caption)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 26)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Le rappel de révision

    /// Juste avant la leçon en cours, jamais en travers : la leçon s'ouvre sans lui.
    @ViewBuilder
    private var reviewReminder: some View {
        let counts = RevisionView.counts(cards: cards, lexicon: LexiconWords(states: lexemes), today: clock.today)
        if let text = Self.reminder(due: counts.due, new: counts.new) {
            Button { reviewing = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.on.rectangle.angled")
                        .foregroundStyle(StudyStyle.ochre)
                        .accessibilityHidden(true)
                    let label = Text(text).font(.sans(.subheadline, .semibold)).foregroundStyle(StudyStyle.ink)
                    let time = Text("\(RevisionView.minutes(due: counts.due, new: counts.new)) min")
                        .font(.mono(.caption))
                        .foregroundStyle(StudyStyle.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { label; time }.lineLimit(1)
                        VStack(alignment: .leading, spacing: 2) { label; time }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(StudyStyle.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(StudyStyle.ochre.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            }
            .buttonStyle(ProgramRowStyle())
            .padding(.horizontal, 24)
            .accessibilityIdentifier("path-review")
        }
    }

    /// « 12 mots à revoir », « 5 nouveaux mots », ou rien.
    static func reminder(due: Int, new: Int) -> String? {
        if due > 0 { return "\(due + new) mot\(due + new > 1 ? "s" : "") à revoir" }
        if new > 0 { return new > 1 ? "\(new) nouveaux mots" : "1 nouveau mot" }
        return nil
    }

    // MARK: - Le bandeau

    private func header(_ reader: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            Button { showUnits = true } label: {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        let done = Self.units.filter(isDone).count
                        Text("\(shownUnit?.level ?? "") · \(done) unité\(done > 1 ? "s" : "") finie\(done > 1 ? "s" : "") sur \(Self.units.count)")
                            .font(.sans(.footnote))
                            .foregroundStyle(StudyStyle.heroInk.opacity(0.88))
                        Text(shownUnit?.title ?? "Parcours")
                            .font(.serif(.title2))
                            .foregroundStyle(StudyStyle.heroInk)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "list.bullet")
                        .font(.sans(.body, .semibold))
                        .foregroundStyle(StudyStyle.heroInk)
                        .padding(.bottom, 4)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(ProgramRowStyle())
            .accessibilityHint("Ouvre la liste des unités")
            .accessibilityIdentifier("path-units")
            if !PlacementNotice.isDone(placements) {
                PlacementNotice(placements: placements) { showPlacement = true }
            }
            if let line = ServerLine.make(address: settings.serverAddress, state: server.state, phase: starter.phase,
                                          workLeft: current != nil || !PlacementNotice.isDone(placements)) {
                ServerLineRow(line: line) { showSettings = true }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                LinearGradient(colors: [StudyStyle.heroStart, StudyStyle.heroEnd],
                               startPoint: UnitPoint(x: 0.29, y: 0), endPoint: UnitPoint(x: 0.71, y: 1))
                HeroWaves().stroke(StudyStyle.heroInk.opacity(0.16), lineWidth: 1.2)
            }
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .ignoresSafeArea(edges: .top)
        }
        // Le bandeau reste à l'écran : il ne doit pas le remplir en très grand texte.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private func backButton(_ reader: ScrollViewProxy) -> some View {
        if !currentVisible, current != nil {
            Button { scroll(reader, animated: true) } label: {
                Image(systemName: "scope")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(StudyStyle.accent)
                    .frame(width: 50, height: 50)
                    .background(StudyStyle.raised, in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            }
            .buttonStyle(ProgramRowStyle())
            .padding(20)
            .transition(.opacity)
            .accessibilityLabel("Revenir à ma leçon")
            .accessibilityIdentifier("path-back")
        }
    }
}

// MARK: - Le relief

/// Le sol d'une unité : trois teintes de terre qui se suivent, comme des collines.
struct PathGround {
    let fill: Color
    /// Les dessins posés sur le sol : ton sur ton, ils ne se lisent pas, ils se devinent.
    let drawing: Color
    let road: Color
    let roadEdge: Color
    let caption: Color

    private static let all: [PathGround] = [
        PathGround(fill: .study(0xF7EFE3, 0x1D1916), drawing: .study(0xE3D1B8, 0x3A3027), road: .study(0xFFFBF5, 0x2D2621),
                   roadEdge: .study(0xDDCDB8, 0x100D0B), caption: .study(0x6A5F56, 0xA89B90)),
        PathGround(fill: .study(0xE6EADB, 0x1A201A), drawing: .study(0xC5CFB3, 0x303C2F), road: .study(0xFBFCF6, 0x273027),
                   roadEdge: .study(0xC3CBB2, 0x0D120D), caption: .study(0x59604F, 0x9DA898)),
        PathGround(fill: .study(0xF6DFD0, 0x271A15), drawing: .study(0xE5BBA2, 0x4A2F25), road: .study(0xFFF8F3, 0x38261F),
                   roadEdge: .study(0xDDB49C, 0x140C09), caption: .study(0x6B564B, 0xB39C90)),
    ]
    static func of(_ index: Int) -> PathGround { all[index % all.count] }
}

/// Une colline : un rectangle dont le haut ondule.
struct PathHill: Shape {
    let flipped: Bool

    func path(in rect: CGRect) -> Path {
        let low = rect.minY + 26, high = rect.minY
        let (left, right) = flipped ? (low, high + 6) : (high + 6, low)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: left))
        path.addCurve(to: CGPoint(x: rect.maxX, y: right),
                      control1: CGPoint(x: rect.minX + rect.width * 0.35, y: flipped ? low + 14 : high - 10),
                      control2: CGPoint(x: rect.minX + rect.width * 0.62, y: flipped ? high - 14 : low + 16))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Les centres des pierres d'une unité, pour tracer le chemin entre elles.
struct StoneCenters: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [Int: Anchor<CGPoint>], nextValue: () -> [Int: Anchor<CGPoint>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Le chemin entre les pierres : une allée avec son ombre, sauge là où l'on est déjà passé.
struct PathRoad: View {
    let points: [CGPoint]
    let done: [Bool]
    let ground: PathGround

    var body: some View {
        ZStack {
            all.stroke(ground.roadEdge, style: StrokeStyle(lineWidth: 24, lineCap: .round)).offset(y: 4)
            all.stroke(ground.road, style: StrokeStyle(lineWidth: 22, lineCap: .round))
            all.stroke(ground.roadEdge, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 9]))
            walked.stroke(StudyStyle.sage.opacity(0.55), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        }
        .accessibilityHidden(true)
    }

    private var all: Path { Path { path in points.indices.dropFirst().forEach { add($0, to: &path) } } }
    private var walked: Path {
        Path { path in points.indices.dropFirst().filter { done[$0 - 1] }.forEach { add($0, to: &path) } }
    }
    private func add(_ index: Int, to path: inout Path) {
        let a = points[index - 1], b = points[index], middle = (a.y + b.y) / 2
        path.move(to: a)
        path.addCurve(to: b, control1: CGPoint(x: a.x, y: middle), control2: CGPoint(x: b.x, y: middle))
    }
}

/// Le carreau d'une unité, avec son dessin.
struct UnitTile: View {
    let symbol: String?
    var done = false

    var body: some View {
        Image(systemName: symbol ?? "book.fill")
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .background {
                let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                shape.fill(done ? StonePaint.done.edge : StonePaint.current.edge).offset(y: 4)
                shape.fill((done ? StonePaint.done : .current).gradient)
                shape.strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

/// La couleur d'une pierre : sa face, éclairée d'en haut, et sa tranche.
struct StonePaint {
    let top: Color
    let bottom: Color
    let edge: Color
    let glyph: Color
    var gradient: LinearGradient { LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom) }

    static let done = StonePaint(top: .study(0x5F9370, 0x568766), bottom: .study(0x4A7C59, 0x42704F),
                                 edge: .study(0x335A3F, 0x26432F), glyph: .white)
    static let current = StonePaint(top: .study(0xCB6040, 0xC4573A), bottom: .study(0xB0482B, 0xA84227),
                                    edge: .study(0x7C2F1A, 0x642513), glyph: .white)
    static let upcoming = StonePaint(top: .study(0xFFFFFF, 0x443A33), bottom: .study(0xF5EDE3, 0x362E28),
                                     edge: .study(0xCDBDA9, 0x0F0C0A), glyph: .study(0x6E635B, 0xC0B3A8))
}

/// Une leçon sur le chemin : sa pierre, son titre à côté, un dessin de l'autre côté.
struct PathStep: View {
    enum State { case done, current, upcoming }

    let entry: UnitCatalog.Entry
    /// Sa place parmi les leçons montrées de l'unité, à partir de 0.
    let place: Int
    let width: CGFloat
    let ground: PathGround
    let state: State
    let doneSteps: Int
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// L'écart au milieu : le chemin serpente.
    private static let offsets: [CGFloat] = [-74, -12, 70, 14, -66]
    private var offset: CGFloat { Self.offsets[place % Self.offsets.count] }
    private var size: CGFloat { state == .current ? 74 : 60 }
    private var box: CGFloat { state == .current ? 100 : 64 }
    /// En très grand texte, les pierres se rangent à gauche : le titre prend toute la place.
    private var lined: Bool { typeSize.isAccessibilitySize }
    private var textLeads: Bool { !lined && offset > 0 }
    private var steps: Int { LessonStep.steps(of: entry.lesson).count }

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(Pressed { row(pressed: $0) })
            .accessibilityLabel("Leçon \(entry.position), \(entry.lesson.title)")
            .accessibilityValue(state == .done ? "Faite" : doneSteps > 0 ? "\(doneSteps) étapes sur \(steps)"
                                : state == .current ? "Ta leçon" : "")
            .accessibilityIdentifier("lesson-\(entry.id)")
    }

    private func row(pressed: Bool) -> some View {
        let gap = lined ? 16 + (100 - box) / 2 : max(0, width / 2 - abs(offset) - box / 2)
        return HStack(spacing: 10) {
            if textLeads { title.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 20) }
            else { drawing.frame(width: max(0, gap - 10)) }
            stone(pressed: pressed)
                .frame(width: box, height: box)
                .anchorPreference(key: StoneCenters.self, value: .center) { [place: $0] }
            if textLeads { drawing.frame(width: max(0, gap - 10)) }
            else { title.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 20) }
        }
        .frame(minHeight: state == .current ? 124 : 98)
    }

    private var title: some View {
        VStack(alignment: textLeads ? .trailing : .leading, spacing: 3) {
            Text(entry.lesson.title)
                .font(state == .current ? .serif(.title3) : .sans(.subheadline, .medium))
                .foregroundStyle(StudyStyle.ink.opacity(state == .upcoming ? 0.82 : 1))
                .multilineTextAlignment(textLeads ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            if state != .done, doneSteps > 0 {
                Text("\(doneSteps) étape\(doneSteps > 1 ? "s" : "") sur \(steps)")
                    .font(.sans(.footnote))
                    .foregroundStyle(ground.caption)
            }
        }
    }

    /// Un dessin de l'unité dans le creux du virage, une leçon sur deux.
    @ViewBuilder
    private var drawing: some View {
        if !lined, place.isMultiple(of: 2), let symbols = entry.unit.symbols, !symbols.isEmpty {
            Image(systemName: symbols[(place / 2 + 1) % symbols.count])
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(ground.drawing)
                .rotationEffect(.degrees(place == 0 ? -10 : 9))
                .fixedSize()
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private func stone(pressed: Bool) -> some View {
        let paint: StonePaint = switch state { case .done: .done; case .current: .current; case .upcoming: .upcoming }
        return ZStack {
            if state == .current {
                Circle().fill(ground.road).shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                Circle().inset(by: 4).stroke(ground.roadEdge.opacity(0.7), lineWidth: 5)
                Circle().inset(by: 4)
                    .trim(from: 0, to: Double(doneSteps) / Double(max(1, steps)))
                    .stroke(StudyStyle.sage, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            ZStack {
                Circle().fill(paint.edge).offset(y: 6)
                    .shadow(color: .black.opacity(state == .current ? 0 : 0.16), radius: 4, y: 3)
                ZStack {
                    Circle().fill(paint.gradient)
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0)],
                                                         startPoint: .top, endPoint: .center), lineWidth: 1.5)
                    glyph.foregroundStyle(paint.glyph)
                }
                .offset(y: pressed ? 5 : 0)
            }
            .frame(width: size - (state == .current ? 2 : 0), height: size - (state == .current ? 2 : 0))
            .offset(y: -3)
        }
        .animation(.snappy(duration: 0.12), value: pressed)
    }

    @ViewBuilder
    private var glyph: some View {
        switch state {
        case .done: Image(systemName: "checkmark").font(.system(size: 22, weight: .bold))
        case .current: Image(systemName: entry.unit.symbols?.first ?? "book.fill").font(.system(size: 27, weight: .semibold))
        case .upcoming: Text("\(entry.position)").font(.custom("Fraunces-SemiBold", fixedSize: 22))
        }
    }

    /// La pierre s'enfonce sous le doigt : le style dessine la ligne lui-même.
    private struct Pressed<Row: View>: ButtonStyle {
        @ViewBuilder let row: (Bool) -> Row
        func makeBody(configuration: Configuration) -> some View {
            row(configuration.isPressed).contentShape(Rectangle())
        }
    }
}

/// Le changement de niveau : le A2, pas encore écrit. Rien ne s'y touche.
struct NextLevelSection: View {
    /// Les premières unités prévues (`unites/carte.md`).
    private static let planned = ["Faire des projets", "Tu fais quoi, là ?", "Aux fourneaux", "Chez le médecin", "Cette semaine"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A2").font(.custom("Fraunces-SemiBold", size: 72, relativeTo: .largeTitle))
            Text("Raconter, prévoir, se débrouiller").font(.serif(.title3))
            Text("En préparation. Ces leçons arriveront ici, à la suite.")
                .font(.sans(.subheadline))
                .opacity(0.92)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.planned, id: \.self) { title in
                    HStack(spacing: 12) {
                        Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [3, 4])).frame(width: 18, height: 18)
                        Text(title).font(.sans(.subheadline))
                    }
                }
            }
            .opacity(0.88)
            .padding(.top, 18)
        }
        .foregroundStyle(StudyStyle.heroInk)
        .padding(.horizontal, 24)
        .padding(.top, 56)
        .padding(.bottom, 48)
        .frame(maxWidth: 600, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                LinearGradient(colors: [StudyStyle.heroStart, StudyStyle.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing)
                HeroRings().stroke(StudyStyle.heroInk.opacity(0.22), style: StrokeStyle(lineWidth: 0.9, dash: [3, 5]))
            }
            .clipShape(PathHill(flipped: true))
            .shadow(color: .black.opacity(0.22), radius: 12, y: -4)
            .padding(.top, -30)
            // Le rebond du défilement ne montre pas le papier sous le bandeau.
            .padding(.bottom, -400)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("next-level")
    }
}

// MARK: - Les fiches

/// La fiche d'une unité : ce qui est fait, ce qui reste, et une seule action pour continuer.
/// Pas commencée, elle propose aussi le test final.
struct UnitSheet: View {
    let unit: LearningUnit
    let entries: [UnitCatalog.Entry]
    let touched: String?
    let progress: [UnitLessonProgress]
    let open: (UnitCatalog.Entry, LessonStep?) -> Void
    let test: () -> Void

    @State private var contentHeight: CGFloat = 420
    @State private var actionsHeight: CGFloat = 130

    private var offer: LessonPath.Offer? { LessonPath.offer(entries, touched: touched, progress: progress) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    UnitTile(symbol: unit.symbols?.first, done: offer == nil)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(unit.level) · Unité \(unit.number)").font(.sans(.footnote)).foregroundStyle(StudyStyle.secondary)
                        Text(unit.title)
                            .font(.serif(.title2))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                Text(unit.canDo)
                    .font(.sans(.subheadline))
                    .foregroundStyle(StudyStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 2) { ForEach(entries) { row($0) } }
                    .padding(.horizontal, -12)
            }
            .padding(.horizontal, 24)
            .padding(.top, 30)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actions.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
        }
        .background(StudyStyle.canvas)
        .presentationDetents([.height(contentHeight + actionsHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackground(StudyStyle.canvas)
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            if let offer {
                Button(offer.title) { open(offer.entry, resume(offer.entry)) }
                    .buttonStyle(StudyPrimaryButtonStyle())
                    .accessibilityIdentifier("unit-continue")
                if offer.test, entries.contains(where: { $0.lesson.test != nil }) {
                    Button("Passer le test", action: test)
                        .buttonStyle(StudySecondaryButtonStyle(fullWidth: true))
                        .accessibilityHint("Réussi, il finit l'unité sans faire les leçons")
                        .accessibilityIdentifier("unit-test")
                }
            } else {
                Text("Unité finie. Tu peux refaire la leçon que tu veux.")
                    .font(.sans(.footnote))
                    .foregroundStyle(StudyStyle.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(StudyStyle.canvas)
    }

    /// Une leçon commencée reprend à l'étape suivante ; une leçon neuve s'ouvre sur sa page.
    private func resume(_ entry: UnitCatalog.Entry) -> LessonStep? {
        guard let item = stored(entry), !item.doneSteps.isEmpty else { return nil }
        return item.next(in: LessonStep.steps(of: entry.lesson))
    }

    private func stored(_ entry: UnitCatalog.Entry) -> UnitLessonProgress? { progress.first { $0.key == entry.id } }

    private func row(_ entry: UnitCatalog.Entry) -> some View {
        let done = LessonPath.isDone(entry, progress: progress)
        let steps = stored(entry)?.doneSteps.count ?? 0
        let detail = !done && steps > 0 ? "\(steps) étape\(steps > 1 ? "s" : "") sur \(LessonStep.steps(of: entry.lesson).count)" : nil
        return Button { open(entry, nil) } label: {
            HStack(spacing: 14) {
                Image(systemName: done ? "checkmark.circle.fill" : detail == nil ? "circle" : "circle.lefthalf.filled")
                    .font(.system(size: 22))
                    .foregroundStyle(done ? StudyStyle.sage : detail == nil ? StudyStyle.secondary : StudyStyle.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.lesson.title)
                        .font(.sans(.callout, entry == offer?.entry ? .semibold : .regular))
                        .foregroundStyle(StudyStyle.ink)
                        .multilineTextAlignment(.leading)
                    if let detail {
                        Text(detail).font(.sans(.footnote)).foregroundStyle(StudyStyle.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(StudyStyle.secondary)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 50)
            .background(entry.id == (touched ?? offer?.entry.id) ? StudyStyle.surface : .clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ProgramRowStyle())
        .accessibilityLabel(entry.lesson.title)
        .accessibilityValue(done ? "Faite" : detail ?? "À faire")
        .accessibilityIdentifier("open-\(entry.id)")
    }
}

/// Toutes les unités, pour aller loin sans défiler.
struct UnitListSheet: View {
    let units: [LearningUnit]
    let isDone: (LearningUnit) -> Bool
    let shown: String?
    let go: (LearningUnit) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Les unités")
                    .font(.serif())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 12)
                ForEach(units) { unit in
                    if unit.id != units.first?.id { Hairline() }
                    Button { go(unit) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: unit.symbols?.first ?? "book.fill")
                                .foregroundStyle(isDone(unit) ? StudyStyle.sage : StudyStyle.accent)
                                .frame(width: 30)
                                .accessibilityHidden(true)
                            Text("\(unit.number). \(unit.title)")
                                .font(.sans(.callout, unit.id == shown ? .semibold : .regular))
                                .foregroundStyle(StudyStyle.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if isDone(unit) {
                                Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(StudyStyle.sage)
                                    .accessibilityLabel("Finie")
                            }
                        }
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ProgramRowStyle())
                    .accessibilityIdentifier("jump-\(unit.id)")
                }
            }
            .padding(24)
        }
        .presentationBackground(StudyStyle.canvas)
        .presentationDragIndicator(.visible)
    }
}
