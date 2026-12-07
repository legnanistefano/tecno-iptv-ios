import SwiftUI
import UniformTypeIdentifiers
import MultipeerConnectivity

// >>> onda5-social (file nuovo)

/// Impostazioni › Sincronizza con un altro dispositivo: iPhone ↔ iPad senza iCloud
/// (MultipeerConnectivity), con il ripiego del file JSON via AirDrop/Condividi.
struct DeviceSyncView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var sync = DeviceSyncService()

    @State private var shareURL: URL?
    @State private var showImporter = false
    @State private var importing = false
    @State private var fileReport: DeviceSyncReport?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    statusIcon
                    Text(sync.status.text)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // onda5-fix: lo stesso codice compare sull'altro dispositivo, per riconoscersi.
                LabeledContent("Questo dispositivo", value: sync.ownName)
            } header: {
                Text("Stato")
            }

            Section {
                if sync.peers.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Nessun dispositivo trovato per ora")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(sync.peers, id: \.self) { peer in
                        Button {
                            sync.invite(peer)
                        } label: {
                            HStack {
                                Label(peer.displayName, systemImage: "ipad.and.iphone")
                                Spacer()
                                Text("Sincronizza")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(sync.status.isBusy)
                    }
                }
            } header: {
                Text("Dispositivi vicini")
            } footer: {
                Text("Apri questa schermata anche sull'altro dispositivo (stessa rete Wi-Fi o Bluetooth attivo), tocca il suo nome qui e conferma là. I due dispositivi si scambiano preferiti, «Continua a guardare», canali recenti, categorie nascoste e ordinate, e li uniscono a quelli già presenti. Account e password non vengono mai inviati. Il collegamento è cifrato.")
            }

            Section {
                if let url = shareURL {
                    ShareLink(item: url) {
                        Label("Invia i preferiti con AirDrop/Condividi…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Label("Preparo il file…", systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }
                Button {
                    showImporter = true
                } label: {
                    if importing {
                        HStack(spacing: 10) { ProgressView(); Text("Unisco…") }
                    } else {
                        Label("Importa un file ricevuto…", systemImage: "square.and.arrow.down")
                    }
                }
                .disabled(importing)
            } header: {
                Text("Se i dispositivi non si vedono")
            } footer: {
                Text("Il file contiene gli stessi dati (senza account né password). Sull'altro dispositivo salvalo in File e importalo da qui: viene unito, niente viene cancellato.")
            }
        }
        .navigationTitle("Sincronizza")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            sync.start(app: app)
            prepareFile()
        }
        .onDisappear {
            sync.stop()
            BackupService.removeSyncTemporaryFiles()
            shareURL = nil
        }
        // Dopo una sincronizzazione il file da condividere va rifatto (dati uniti).
        .onChange(of: sync.report) { r in if r != nil { prepareFile() } }
        .alert("Sincronizzare con «\(sync.invitation?.name ?? "")»?", isPresented: Binding(
            get: { sync.invitation != nil },
            set: { if !$0 { sync.invitation = nil; sync.invitationDismissed() } }
        )) {
            Button("Sincronizza") { sync.respond(accept: true) }
            Button("Rifiuta", role: .cancel) { sync.respond(accept: false) }
        } message: {
            Text("Questo dispositivo e l'altro si scambieranno preferiti, «Continua a guardare», canali recenti e categorie, unendoli a quelli presenti. Account e password non vengono inviati.")
        }
        .alert("Sincronizzazione completata", isPresented: Binding(
            get: { sync.report != nil && sync.invitation == nil },
            set: { if !$0 { sync.report = nil } }
        ), presenting: sync.report) { _ in
            Button("OK") {}
        } message: { r in
            Text(r.message)
        }
        .alert("File importato", isPresented: Binding(
            get: { fileReport != nil },
            set: { if !$0 { fileReport = nil } }
        ), presenting: fileReport) { _ in
            Button("OK") {}
        } message: { r in
            Text(r.message)
        }
        .alert("Errore", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        ), presenting: errorText) { _ in
            Button("OK") {}
        } message: { text in
            Text(text)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                importFile(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    errorText = "Impossibile aprire il file: \(error.localizedDescription)"
                }
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch sync.status {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .inviting, .connecting, .exchanging:
            ProgressView()
        case .searching, .idle:
            Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(Color.accentColor)
        }
    }

    private func prepareFile() {
        do {
            shareURL = try BackupService.writeSyncTemporaryFile(app: app)
        } catch {
            shareURL = nil
            errorText = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) {
        importing = true
        let name = url.lastPathComponent
        Task { @MainActor in
            defer { importing = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try BackupService.readSync(url: url)
                }.value
                let r = await BackupService.mergeSync(file, from: name, app: app)
                fileReport = r
                prepareFile()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// <<< onda5-social
