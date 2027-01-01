import SwiftUI
import XtreamKit

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    /// true quando è aperta come foglio dall'ingranaggio (mostra "Fine").
    var showsClose = false
    @State private var info: XtreamUserInfo?
    @State private var loading = false
    @State private var confirmLogout = false
    /// Dati dell'abbonamento: quelli appena letti, altrimenti quelli del login.
    private var accountInfo: XtreamUserInfo? { info ?? app.userInfo }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Utente", app.account?.username ?? "—")
                    row("Server", app.account?.serverLabel ?? "—")
                    // Dati appena chiesti al server, altrimenti quelli del login: mai
                    // "Illimitato" solo perché la richiesta è in corso o non è riuscita.
                    row("Stato", accountInfo?.status ?? "—")
                    row("Scadenza", accountInfo == nil ? (loading ? "…" : "—") : Fmt.day(accountInfo?.expDate))
                    if let max = accountInfo?.maxConnections {
                        row("Connessioni", "\(accountInfo?.activeConnections ?? 0) di \(max)")
                    }
                    NavigationLink {
                        AccountsView()
                    } label: {
                        Label(app.savedAccounts.count > 1 ? "Cambia account (\(app.savedAccounts.count))" : "Aggiungi o cambia account",
                              systemImage: "person.2")
                    }
                } header: {
                    Text("Account")
                } footer: {
                    if accountInfo?.maxConnections == 1 {
                        Text("Una sola connessione: dopo aver chiuso un canale il server la libera dopo 10–40 secondi; multischermo e download la occupano.")
                    }
                }

                ParentalSettingsSection()

                VPNSettingsSection()

                // >>> onda5-player
                PlayerAudioSettingsSection()
                SubtitleSettingsSection()
                RealKeysSection()
                // <<< onda5-player
                // >>> onda5-system: Live Activity / Dynamic Island e widget con i programmi.
                SystemFeaturesSection()
                // <<< onda5-system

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
                    Text(app.userInfo?.maxConnections == 1
                         ? "Il lettore VLC integrato riproduce sia HLS che MPEG-TS. Con una sola connessione MPEG-TS libera il server prima (≈10 s invece di ≈40 s): zapping più rapido. AirPlay e Chromecast usano comunque HLS."
                         : "Il lettore VLC integrato riproduce sia HLS che MPEG-TS. Cambia formato solo se un canale non parte: alcuni server offrono la diretta in uno solo dei due.")
                }

                Section {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        VStack(spacing: 10) {
                            ForEach(CatalogKind.allCases) { k in
                                HStack {
                                    Text(k.title)
                                    Spacer()
                                    if app.refreshing.contains(k) {
                                        ProgressView().controlSize(.small)
                                    } else if let d = app.catalogUpdated[k] {
                                        Text(Fmt.ago(d, now: ctx.date)).foregroundStyle(.secondary)
                                    } else {
                                        Text("mai").foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Picker("Aggiornamento automatico", selection: $app.autoRefreshHours) {
                        Text("A ogni avvio").tag(0)
                        Text("Ogni 6 ore").tag(6)
                        Text("Ogni 12 ore").tag(12)
                        Text("Una volta al giorno").tag(24)
                        Text("Solo a mano").tag(-1)
                    }
                    Button {
                        Task { await app.refreshAll() }
                    } label: {
                        Label("Aggiorna adesso", systemImage: "arrow.clockwise")
                    }
                    .disabled(!app.refreshing.isEmpty)
                } header: {
                    Text("Playlist")
                } footer: {
                    Text("Le liste restano salvate sul telefono: l'app si apre subito e poi le aggiorna da sola quando sono più vecchie del tempo scelto. Puoi aggiornarle a mano anche con ↻ in alto o trascinando la lista verso il basso.")
                }

                // >>> onda5-social: anteprima tenendo premuto un canale
                ChannelPreviewSettingsSection()
                // <<< onda5-social

                HomeSettingsSection()

                Section("Preferiti") {
                    row("Elementi salvati", "\(app.favorites.count)")
                }

                Section {
                    NavigationLink {
                        BackupView()
                    } label: {
                        Label("Backup e ripristino", systemImage: "externaldrive")
                    }
                    // >>> onda5-social: sincronizzazione iPhone ↔ iPad
                    NavigationLink {
                        DeviceSyncView()
                    } label: {
                        Label("Sincronizza con un altro dispositivo", systemImage: "ipad.and.iphone")
                    }
                    // <<< onda5-social
                }

                Section {
                    Button(role: .destructive) { confirmLogout = true } label: {
                        Text("Esci dall'account")
                    }
                }
            }
            .navigationTitle("Impostazioni")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if showsClose { Button("Fine") { dismiss() } }
                }
            }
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

/// Sezione "VPN": stato, controllo prima di guardare e come attivarla.
struct VPNSettingsSection: View {
    @ObservedObject private var vpn = VPNMonitor.shared
    @State private var diag = ""

    var body: some View {
        Section {
            HStack {
                if vpn.isActive {
                    Label("VPN attiva", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("VPN non attiva", systemImage: "xmark.shield.fill")
                        .foregroundStyle(.red)
                }
                Spacer()
                Button { vpn.refresh(); diag = VPNMonitor.diagnostics() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Ricontrolla la VPN")
            }
            Text(diag)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .onAppear { diag = VPNMonitor.diagnostics() }
                .onChange(of: vpn.isActive) { _ in diag = VPNMonitor.diagnostics() }

            Picker("Controllo prima di guardare", selection: $vpn.mode) {
                ForEach(VPNCheckMode.allCases) { m in Text(m.label).tag(m) }
            }

            Picker("Come attivarla", selection: $vpn.activationMethod) {
                ForEach(VPNActivationMethod.allCases) { m in Text(m.label).tag(m) }
            }

            if vpn.activationMethod == .shortcut {
                HStack {
                    Text("Nome comando")
                    TextField(VPNMonitor.defaultShortcutName, text: $vpn.shortcutName)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                vpn.activate()
            } label: {
                Label("Attiva VPN ora", systemImage: "lock.shield")
            }

            if let err = vpn.activationError {
                Text(err).font(.footnote).foregroundStyle(.orange)
            }
        } header: {
            Text("VPN")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let check: String
        switch vpn.mode {
        case .off:   check = "Nessun controllo prima di guardare."
        case .warn:  check = "Se la VPN è spenta, prima di un canale o di un film compare un avviso: puoi attivarla o guardare lo stesso."
        case .block: check = "Se la VPN è spenta, canali e film non partono finché non la attivi."
        }
        let how: String
        switch vpn.activationMethod {
        case .shortcut:
            let typed = vpn.shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = typed.isEmpty ? VPNMonitor.defaultShortcutName : typed
            how = "Crea il comando una volta sola: Comandi Rapidi → + → azione «Imposta VPN» → scegli la VPN di OpenVPN → «Connetti» → chiamalo «\(name)»."
        case .openVPNApp:
            how = "Si apre OpenVPN Connect: tocca l'interruttore per collegarti e torna qui."
        }
        return check + " I file scaricati si guardano sempre. " + how
    }
}
