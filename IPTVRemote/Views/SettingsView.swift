import SwiftUI
import XtreamKit

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var info: XtreamUserInfo?
    @State private var loading = false
    @State private var confirmLogout = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    row("Utente", app.account?.username ?? "—")
                    row("Server", app.account?.server ?? "—")
                    row("Stato", info?.status ?? "—")
                    row("Scadenza", Fmt.day(info?.expDate))
                    if let max = info?.maxConnections {
                        row("Connessioni", "\(info?.activeConnections ?? 0) di \(max)")
                    }
                }

                Section {
                    Picker("Formato canali live", selection: Binding(
                        get: { app.preferredFormat },
                        set: { app.preferredFormat = $0 }
                    )) {
                        Text("HLS (m3u8)").tag(XtreamStreamFormat.m3u8)
                        Text("MPEG-TS (ts)").tag(XtreamStreamFormat.ts)
                    }
                } header: {
                    Text("Riproduzione")
                } footer: {
                    Text("HLS è lo standard su iPhone. Passa a MPEG-TS solo se un canale non parte in HLS; alcuni server offrono il live solo in .ts (che AVPlayer potrebbe non riprodurre).")
                }

                Section("Preferiti") {
                    row("Elementi salvati", "\(app.favorites.count)")
                }

                Section {
                    Button(role: .destructive) { confirmLogout = true } label: {
                        Text("Esci dall'account")
                    }
                }
            }
            .navigationTitle("Impostazioni")
            .task { await loadInfo() }
            .refreshable { await loadInfo() }
            .confirmationDialog("Vuoi uscire?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Esci", role: .destructive) { app.logout() }
                Button("Annulla", role: .cancel) {}
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundStyle(.secondary) }
    }

    private func loadInfo() async {
        guard let c = app.client, !loading else { return }
        loading = true
        defer { loading = false }
        info = (try? await c.accountInfo())?.userInfo
    }
}
