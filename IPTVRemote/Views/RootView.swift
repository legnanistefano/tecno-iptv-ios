import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        switch app.phase {
        case .loggedIn:
            MainTabView()
        case .loggingIn where app.account != nil:
            VStack(spacing: 16) {
                ProgressView()
                Text("Connessione…").foregroundStyle(.secondary)
            }
        default:
            LoginView()
        }
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            LiveTVView()
                .tabItem { Label("Live TV", systemImage: "tv") }
            MoviesView()
                .tabItem { Label("Film", systemImage: "film") }
            SeriesView()
                .tabItem { Label("Serie", systemImage: "rectangle.stack") }
            SearchView()
                .tabItem { Label("Cerca", systemImage: "magnifyingglass") }
            SettingsView()
                .tabItem { Label("Impostazioni", systemImage: "gearshape") }
        }
    }
}
