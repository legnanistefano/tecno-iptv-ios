import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        switch app.phase {
        case .loggedIn:
            MainTabView()
                .alert("Accesso non riuscito", isPresented: Binding(
                    get: { app.loginError != nil },
                    set: { if !$0 { app.loginError = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text((app.loginError ?? "") + "\nResti collegato all'account di prima.")
                }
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
        // 5 schede (oltre la 5ª iOS le nasconderebbe in "Altro").
        // Le Impostazioni si aprono dall'ingranaggio in alto a sinistra.
        TabView {
            LiveTVView()
                .tabItem { Label("Live TV", systemImage: "tv") }
            MoviesView()
                .tabItem { Label("Film", systemImage: "film") }
            SeriesView()
                .tabItem { Label("Serie", systemImage: "rectangle.stack") }
            SearchView()
                .tabItem { Label("Cerca", systemImage: "magnifyingglass") }
            DownloadsView()
                .tabItem { Label("Download", systemImage: "arrow.down.circle") }
        }
    }
}
