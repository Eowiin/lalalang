import SwiftUI
import SwiftData

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var selectedTab = 0
    @Query private var placements: [PlacementResult]
    /// L'accueil vient de se refermer : le test de niveau s'ouvre sur Aujourd'hui.
    @State private var openPlacement = false

    var body: some View {
        tabs
    }

    private var welcomeShown: Binding<Bool> {
        Binding(get: { WelcomeView.isNeeded(done: settings.welcomeDone, hasPlacement: !placements.isEmpty) },
                set: { if !$0 { settings.welcomeDone = true } })
    }

    /// Les quatre onglets de la maquette (`docs/refonte-cadence.md`). Les réglages
    /// s'ouvrent depuis Aujourd'hui.
    private var tabs: some View {
        TabView(selection: $selectedTab) {
            TodayView(openPlacement: $openPlacement)
                .tabItem { Label("Aujourd'hui", systemImage: "calendar") }
                .tag(0)
            ParcoursView(openToday: { selectedTab = 0 })
                .tabItem { Label("Parcours", systemImage: "list.bullet.indent") }
                .tag(1)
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
