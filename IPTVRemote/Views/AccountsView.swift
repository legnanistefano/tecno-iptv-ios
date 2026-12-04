import SwiftUI
import XtreamKit

/// Impostazioni → Account: elenco degli account salvati, cambio rapido, aggiunta.
struct AccountsView: View {
    @EnvironmentObject var app: AppState
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(app.savedAccounts, id: \.self) { acc in
                    Button {
                        guard !isActive(acc) else { return }
                        Task { await app.switchAccount(acc) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(acc.username).font(.body).foregroundStyle(.primary)
                                Text(acc.server).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if isActive(acc) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .swipeActions {
                        if !isActive(acc) {
                            Button(role: .destructive) { app.removeAccount(acc) } label: {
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
    }

    private func isActive(_ a: XtreamAccount) -> Bool {
        a.server == app.account?.server && a.username == app.account?.username
    }
}

private struct AddAccountSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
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
            }
            .navigationTitle("Aggiungi account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Accedi") {
                        let s = server, u = username, p = password
                        dismiss()
                        Task { await app.login(server: s, username: u, password: p) }
                    }
                    .disabled(server.isEmpty || username.isEmpty || password.isEmpty)
                }
            }
        }
    }
}
