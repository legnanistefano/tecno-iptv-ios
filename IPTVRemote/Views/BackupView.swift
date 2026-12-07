import SwiftUI
import UniformTypeIdentifiers
import XtreamKit

/// Impostazioni › Backup e ripristino: salva le preferenze dell'app in un file JSON
/// e le rimette (su questo telefono o su uno nuovo). Download e registrazioni esclusi.
struct BackupView: View {
    @EnvironmentObject var app: AppState

    // Esporta
    @State private var includeAccounts = false
    @State private var prepared: PreparedBackup?
    @State private var showExporter = false
    @State private var exportNote: String?

    // Ripristina
    @State private var showImporter = false
    @State private var loading = false
    @State private var loaded: BackupFile?
    @State private var loadedName = ""
    @State private var summary: BackupSummary?
    @State private var mode: BackupRestoreMode = .merge
    @State private var restoreAccounts = true
    @State private var switchAccount = false
    @State private var askPIN = false
    @State private var pinAccepted = false
    @State private var confirmRestore = false
    @State private var restoring = false
    @State private var report: BackupRestoreReport?

    @State private var errorText: String?

    /// File pronto da condividere o salvare.
    private struct PreparedBackup {
        let url: URL
        let document: BackupDocument
        let fileName: String
        let size: Int
        let summary: BackupSummary
        let includesAccounts: Bool
    }

    var body: some View {
        Form {
            exportSection
            importSection
            if let summary { contentSection(summary) }
            if loaded != nil { restoreSection }
        }
        .navigationTitle("Backup e ripristino")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if prepared == nil { prepare() } }
        .onDisappear { discardPrepared() }
        .onChange(of: includeAccounts) { _ in prepare() }
        .sheet(isPresented: $askPIN, onDismiss: {
            // PIN giusto: il foglio si chiude e si chiede la conferma.
            if pinAccepted { pinAccepted = false; confirmRestore = true }
        }) {
            PINPadView(title: "Inserisci il PIN",
                       subtitle: "Il controllo genitori è attivo: serve il PIN per ripristinare un backup") { pin in
                // Verifica il PIN senza lasciare sbloccati i contenuti per adulti.
                let wasUnlocked = app.adultUnlocked
                guard app.unlockAdult(pin: pin) else { return false }
                if !wasUnlocked { app.lockAdult() }
                pinAccepted = true
                return true
            }
        }
        .confirmationDialog("Ripristinare il backup?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(mode == .replace ? "Sostituisci" : "Unisci", role: mode == .replace ? ButtonRole.destructive : nil) {
                startRestore()
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text(mode.explanation)
        }
        .alert("Ripristino completato", isPresented: Binding(
            get: { report != nil },
            set: { if !$0 { report = nil } }
        ), presenting: report) { r in
            Button("OK") {
                if let a = r.pendingSwitch { Task { await app.switchAccount(a) } }
            }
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
    }

    // MARK: - esporta

    private var exportSection: some View {
        Section {
            Toggle("Includi account e password", isOn: $includeAccounts)
            if includeAccounts {
                Label("Il file conterrà server, nomi utente, password e link delle liste M3U (e la chiave OpenSubtitles) in chiaro: chi lo apre può usare i tuoi abbonamenti. Conservalo in un posto sicuro e non inviarlo a nessuno.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if let p = prepared {
                ShareLink(item: p.url) {
                    Label("Condividi backup…", systemImage: "square.and.arrow.up")
                }
                Button {
                    showExporter = true
                } label: {
                    Label("Salva in File…", systemImage: "folder")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.fileName).font(.footnote.weight(.medium))
                    Text(exportDescription(p))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            } else {
                Button {
                    prepare()
                } label: {
                    Label("Crea backup", systemImage: "doc.badge.plus")
                }
            }

            if let exportNote {
                Text(exportNote).font(.footnote).foregroundStyle(.green)
            }
        } header: {
            Text("Esporta")
        } footer: {
            Text("Salva preferiti, canali recenti, categorie nascoste e ordinate, «Continua a guardare», promemoria e impostazioni (VPN, controllo genitori, player, playlist). Film scaricati e registrazioni non sono inclusi.")
        }
        .fileExporter(isPresented: $showExporter,
                      document: prepared?.document,
                      contentType: .json,
                      defaultFilename: prepared?.fileName) { result in
            switch result {
            case .success:
                exportNote = "Backup salvato."
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    errorText = "Salvataggio non riuscito: \(error.localizedDescription)"
                }
            }
        }
    }

    private func exportDescription(_ p: PreparedBackup) -> String {
        var parts = p.summary.items.map { "\($0.section.title): \($0.detail)" }
        if p.includesAccounts {
            parts.append(p.summary.accounts == 1 ? "1 account" : "\(p.summary.accounts) account")
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(p.size), countStyle: .file)
        if parts.isEmpty { return "Nessuna preferenza salvata finora · \(size)" }
        return parts.joined(separator: " · ") + " · " + size
    }

    /// Prepara il file (cartella temporanea) per Condividi e Salva in File.
    private func prepare() {
        exportNote = nil
        let file = BackupService.makeBackup(app: app, includeAccounts: includeAccounts)
        do {
            let data = try BackupService.encode(file)
            let name = BackupService.fileName(for: file.createdAt ?? Date())
            let url = try BackupService.writeTemporaryFile(data, name: name)
            prepared = PreparedBackup(url: url,
                                      document: BackupDocument(data: data),
                                      fileName: name,
                                      size: data.count,
                                      summary: BackupService.summary(of: file),
                                      includesAccounts: includeAccounts)
        } catch {
            prepared = nil
            errorText = error.localizedDescription
        }
    }

    /// Il file temporaneo può contenere password: via quando si esce dalla schermata.
    private func discardPrepared() {
        prepared = nil
        BackupService.removeTemporaryFiles()
    }

    // MARK: - ripristina

    private var importSection: some View {
        Section {
            Button {
                showImporter = true
            } label: {
                if loading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Lettura del file…")
                    }
                } else {
                    Label(loaded == nil ? "Scegli file di backup…" : "Scegli un altro file…",
                          systemImage: "square.and.arrow.down")
                }
            }
            .disabled(loading || restoring)
        } header: {
            Text("Ripristina")
        } footer: {
            if loaded == nil {
                Text("Scegli un file «Tecno-backup-….json»: prima di ripristinare vedrai cosa contiene.")
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                load(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    errorText = "Impossibile aprire il file: \(error.localizedDescription)"
                }
            }
        }
    }

    private func contentSection(_ s: BackupSummary) -> some View {
        Section {
            row("File", loadedName)
            if let d = s.createdAt {
                row("Creato il", "\(Fmt.day(d)) alle \(Fmt.clock(d))")
            }
            if !s.appVersion.isEmpty { row("Versione app", s.appVersion) }
            ForEach(s.items) { item in
                HStack {
                    Label(item.section.title, systemImage: item.section.icon)
                    Spacer()
                    Text(item.detail).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
            if s.accounts > 0 {
                HStack {
                    Label("Account e password", systemImage: "person.2")
                    Spacer()
                    Text("\(s.accounts)").foregroundStyle(.secondary)
                }
            }
            if s.items.isEmpty && s.accounts == 0 {
                Text("Il backup non contiene preferenze riconosciute.").foregroundStyle(.secondary)
            }
            if s.invalidEntries > 0 {
                Label(s.invalidEntries == 1 ? "1 voce non valida verrà ignorata."
                                            : "\(s.invalidEntries) voci non valide verranno ignorate.",
                      systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if s.newerFormat {
                Label("Creato da una versione più recente di Tecno: le voci che questa versione non conosce verranno ignorate.",
                      systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Contenuto del backup")
        }
    }

    private var restoreSection: some View {
        Section {
            Picker("Modalità", selection: $mode) {
                ForEach(BackupRestoreMode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)

            if (summary?.accounts ?? 0) > 0 {
                Toggle("Ripristina anche gli account", isOn: $restoreAccounts)
                if restoreAccounts, let a = backupActiveAccountToSwitch {
                    Toggle("Passa all'account «\(a.username)»", isOn: $switchAccount)
                }
            }

            Button {
                beginRestore()
            } label: {
                if restoring {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Ripristino in corso…")
                    }
                } else {
                    Label("Ripristina", systemImage: "arrow.counterclockwise")
                }
            }
            .disabled(restoring || loading)

            Button("Annulla", role: .cancel) { clearLoaded() }
                .disabled(restoring)
        } footer: {
            Text(mode.explanation)
        }
    }

    /// Account attivo nel backup, se diverso da quello in uso adesso.
    private var backupActiveAccountToSwitch: XtreamAccount? {
        guard let a = summary?.activeAccount else { return nil }
        if let cur = app.account, BackupService.same(cur, a) { return nil }
        return a
    }

    private func load(_ url: URL) {
        loading = true
        report = nil
        Task {
            let result: Result<BackupFile, Error> = await Task.detached(priority: .userInitiated) {
                Result { try BackupService.read(url: url) }
            }.value
            loading = false
            switch result {
            case .success(let file):
                loaded = file
                loadedName = url.lastPathComponent
                summary = BackupService.summary(of: file)
                mode = .merge
                restoreAccounts = file.accounts != nil
                switchAccount = false
            case .failure(let error):
                clearLoaded()
                errorText = error.localizedDescription
            }
        }
    }

    private func clearLoaded() {
        loaded = nil
        summary = nil
        loadedName = ""
        switchAccount = false
    }

    /// Con il controllo genitori attivo serve prima il PIN (il backup può cambiarlo).
    private func beginRestore() {
        guard loaded != nil, !restoring else { return }
        if app.parentalEnabled {
            pinAccepted = false
            askPIN = true
        } else {
            confirmRestore = true
        }
    }

    private func startRestore() {
        guard let file = loaded, !restoring else { return }
        restoring = true
        let hasAccounts = (summary?.accounts ?? 0) > 0
        let options = BackupRestoreOptions(mode: mode,
                                           restoreAccounts: restoreAccounts && hasAccounts,
                                           switchToBackupAccount: switchAccount && backupActiveAccountToSwitch != nil)
        Task {
            let r = await BackupService.restore(file, options: options, app: app)
            restoring = false
            clearLoaded()
            // Con un cambio account in arrivo la schermata sta per chiudersi: niente nuovo file temporaneo (può contenere password).
            // Altrimenti il backup da esportare ora riflette le preferenze ripristinate.
            if r.pendingSwitch == nil { prepare() }
            report = r
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
            Spacer()
            Text(v).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}
