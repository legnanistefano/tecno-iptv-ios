import SwiftUI
import XtreamKit

/// Impostazioni → Account: elenco degli account salvati, cambio rapido, aggiunta.
struct AccountsView: View {
    @EnvironmentObject var app: AppState
    @State private var adding = false
    /// Account da eliminare, in attesa di conferma.
    @State private var toDelete: XtreamAccount?

    var body: some View {
        List {
            Section {
                ForEach(app.savedAccounts, id: \.self) { acc in
                    Button {
                        guard !isActive(acc) else { return }
                        Task { await app.switchAccount(acc) }
                    } label: {
                        HStack {
                            AccountRowLabel(account: acc)
                            Spacer()
                            if isActive(acc) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .swipeActions {
                        if !isActive(acc) {
                            Button(role: .destructive) { toDelete = acc } label: {
                                Label("Elimina", systemImage: "trash")
                            }
                        }
                    }
                }
            } footer: {
                Text("Tocca un account per passare a quello. Ogni account ha le sue liste salvate.")
            }
            Section {
                Button { adding = true } label: { Label("Aggiungi account", systemImage: "plus.circle") }
            }
        }
        .navigationTitle("Account")
        .sheet(isPresented: $adding) { AddAccountSheet() }
        .confirmationDialog("Eliminare l'account?",
                            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                if let a = toDelete { app.removeAccount(a) }
                toDelete = nil
            }
        } message: {
            Text("Server, utente e password verranno tolti da questo iPhone.")
        }
    }

    private func isActive(_ a: XtreamAccount) -> Bool {
        a.server == app.account?.server && a.username == app.account?.username
    }
}

extension XtreamAccount {
    /// Server da mostrare: per le liste M3U solo "Lista M3U · host" (il link completo può contenere utente e password).
    var serverLabel: String {
        guard isM3U else { return server }
        let host = URL(string: playlistURL ?? "")?.host
        return host.map { "Lista M3U · \($0)" } ?? "Lista M3U"
    }
}

/// Riga di un account salvato: nome e server (Xtream) oppure "Lista M3U · host".
struct AccountRowLabel: View {
    let account: XtreamAccount

    private var subtitle: String { account.serverLabel }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: account.isM3U ? "list.bullet.rectangle" : "server.rack")
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.username).font(.body).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private struct AddAccountSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var kind: AccountLoginKind = .xtream
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var playlist = ""
    @State private var playlistName = ""

    private var canSubmit: Bool {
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
                    Section("Nuovo account Xtream Codes") {
                        TextField("Server (es. http://host:8080)", text: $server)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Nome utente", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                    }
                case .m3u:
                    M3UFieldsSection(url: $playlist, name: $playlistName)
                }
            }
            .navigationTitle("Aggiungi account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Accedi") {
                        let k = kind
                        let s = server, u = username, p = password
                        let l = playlist, n = playlistName
                        dismiss()
                        Task {
                            switch k {
                            case .xtream: await app.login(server: s, username: u, password: p)
                            case .m3u: await app.loginM3U(url: l, name: n)
                            }
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
        }
    }
}
