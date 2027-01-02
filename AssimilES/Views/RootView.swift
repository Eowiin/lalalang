import SwiftUI
import SwiftData

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var selectedTab = 0
    @Query private var placements: [PlacementResult]
    /// L'accueil vient de se refermer : le test de niveau s'ouvre sur le premier onglet.
    @State private var openPlacement = false

    var body: some View {
        tabs
    }

    private var welcomeShown: Binding<Bool> {
        Binding(get: { WelcomeView.isNeeded(done: settings.welcomeDone, hasPlacement: !placements.isEmpty) },
                set: { if !$0 { settings.welcomeDone = true } })
    }

    /// Parcours, Révision, Progrès. L'ancienne séance garde ses quatre onglets. Les réglages
    /// s'ouvrent depuis le premier.
    private var tabs: some View {
        TabView(selection: $selectedTab) {
            if AppVariant.learnsByLessons {
                PathView(openPlacement: $openPlacement)
                    .tabItem { Label("Parcours", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                    .tag(0)
            } else {
                TodayView(openPlacement: $openPlacement)
                    .tabItem { Label("Aujourd'hui", systemImage: "calendar") }
                    .tag(0)
                ParcoursView(openToday: { selectedTab = 0 })
                    .tabItem { Label("Parcours", systemImage: "list.bullet.indent") }
                    .tag(1)
            }
            RevisionView()
                .tabItem { Label("Révision", systemImage: "arrow.left.arrow.right") }
                .tag(2)
            ProgressTabView()
                .tabItem { Label("Progrès", systemImage: "chart.bar") }
                .tag(3)
        }
        .tint(StudyStyle.accent)
        .fullScreenCover(isPresented: welcomeShown) {
            WelcomeView {
                settings.welcomeDone = true
                selectedTab = 0
                openPlacement = true
            }
            .interactiveDismissDisabled()
        }
        .task {
            // Une installation qui a déjà un test, commencé ou validé, n'a pas besoin d'accueil.
            if !settings.welcomeDone && !placements.isEmpty { settings.welcomeDone = true }
        }
    }
}
