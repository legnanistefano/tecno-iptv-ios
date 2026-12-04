import SwiftUI

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""

    private var canSubmit: Bool {
        !server.isEmpty && !username.isEmpty && !password.isEmpty && app.phase != .loggingIn
    }

    var body: some View {
        NavigationStack {
            Form {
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

                if app.savedAccounts.count > 0 {
                    Section("Account salvati") {
                        ForEach(app.savedAccounts, id: \.self) { acc in
                            Button {
                                Task { await app.switchAccount(acc) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(acc.username)
                                    Text(acc.server).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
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
                        Task { await app.login(server: server, username: username, password: password) }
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
                if let a = app.account { server = a.server; username = a.username; password = a.password }
            }
        }
    }
}
