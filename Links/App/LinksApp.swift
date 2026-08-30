import SwiftUI

@main
struct LinksApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                // App-wide accent -- a sand-trap tan instead of system
                // blue, so every button/link/selected tab feels like one
                // consistent product.
                .tint(LinksTheme.accent)
                .task {
                    await appState.bootstrap()
                }
        }
    }
}

/// Top-level router: shows auth if signed out, otherwise the main tab experience.
struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            switch appState.authState {
            case .loading:
                ProgressView("Loading…")
            case .signedOut:
                LoginView()
            case .signedIn:
                MainTabView()
            }
        }
        .animation(.default, value: appState.authState)
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }

            // Covers both season-long Leagues and short Trips (segmented
            // control inside LeaguesListView) — "Groups" rather than
            // "Leagues" so a Trip is discoverable from the tab bar without
            // needing to already know it lives alongside leagues.
            LeaguesListView()
                .tabItem { Label("Groups", systemImage: "trophy.fill") }

            RangefinderView()
                .tabItem { Label("Rangefinder", systemImage: "location.north.circle.fill") }

            StatsView()
                .tabItem { Label("Stats", systemImage: "chart.bar.fill") }

            FriendsView()
                .tabItem { Label("Friends", systemImage: "person.2.fill") }
        }
    }
}
