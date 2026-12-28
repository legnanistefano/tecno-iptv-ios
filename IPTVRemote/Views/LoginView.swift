import SwiftUI
import XtreamKit

/// Tipo di account da aggiungere: Xtream Codes oppure lista M3U.
enum AccountLoginKind: Int, CaseIterable, Identifiable {
    case xtream = 0, m3u = 1
    var id: Int { rawValue }
    var label: String {
        switch self { case .xtream: return "Xtream Codes"; case .m3u: return "Lista M3U" }
    }
}

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @State private var kind: AccountLoginKind = .xtream
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var playlist = ""
    @State private var playlistName = ""

    private var canSubmit: Bool {
        guard app.phase != .loggingIn else { return false }
        switch kind {
        case .xtream: return !server.isEmpty && !username.isEmpty && !password.isEmpty
        case .m3u: return !playlist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AccountKindPicker(kind: $kind)
                }

                switch kind {
                case .xtream:
                    Section {
                        TextField("Server (es. http://host:8080)", text: $server)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Nome utente", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    } header: {
                        Text("Account Xtream Codes")
                    } footer: {
                        Text("Sono i dati che ti ha dato il fornitore IPTV: server, utente e password.")
                    }
                case .m3u:
                    M3UFieldsSection(url: $playlist, name: $playlistName)
                }

                if app.savedAccounts.count > 0 {
                    Section("Account salvati") {
                        ForEach(app.savedAccounts, id: \.self) { acc in
                            Button {
                                Task { await app.switchAccount(acc) }
                            } label: {
                                AccountRowLabel(account: acc)
                            }
                            .disabled(app.phase == .loggingIn)
                        }
                    }
                }

                if let err = app.loginError {
                    Section { Text(err).foregroundStyle(.red) }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if app.phase == .loggingIn { ProgressView() } else { Text("Accedi").bold() }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .navigationTitle("Tecno")
            .onAppear {
                guard let a = app.account else { return }
                if a.isM3U {
                    kind = .m3u; playlist = a.playlistURL ?? a.server; playlistName = a.username
                } else {
                    kind = .xtream; server = a.server; username = a.username; password = a.password
                }
            }
        }
    }

    private func submit() {
        switch kind {
        case .xtream:
            let s = server, u = username, p = password
            Task { await app.login(server: s, username: u, password: p) }
        case .m3u:
            let l = playlist, n = playlistName
            Task { await app.loginM3U(url: l, name: n) }
        }
    }
}

/// Selettore "Xtream Codes | Lista M3U" (accesso e "Aggiungi account").
struct AccountKindPicker: View {
    @Binding var kind: AccountLoginKind

    var body: some View {
        Picker("Tipo di account", selection: $kind) {
            ForEach(AccountLoginKind.allCases) { k in Text(k.label).tag(k) }
        }
        .pickerStyle(.segmented)
    }
}

/// Campi per una lista M3U: link della playlist e nome facoltativo.
struct M3UFieldsSection: View {
    @Binding var url: String
    @Binding var name: String

    var body: some View {
        Section {
            TextField("Link della lista (http://…/lista.m3u)", text: $url)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Nome (facoltativo)", text: $name)
                .autocorrectionDisabled()
        } header: {
            Text("Lista M3U")
        } footer: {
            Text("Incolla il link della playlist .m3u o .m3u8 (vanno bene anche i link get.php?…&type=m3u_plus). I canali finiscono in Live TV, i film in Film, le serie con stagioni e puntate in Serie.")
        }
    }
}
