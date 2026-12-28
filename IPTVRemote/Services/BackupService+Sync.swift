import Foundation
import XtreamKit

// >>> onda5-social (file nuovo): sincronizzazione fra dispositivi (iPhone ↔ iPad)
//
// Riusa il formato e le regole di "Unisci" del backup (BackupService): si scambia un
// file di backup ridotto alle sole parti personali condivisibili — preferiti,
// "Continua a guardare", canali recenti, categorie nascoste e ordinate — senza
// impostazioni, promemoria, account o password.

/// Dimensione massima accettata per i dati ricevuti (rete o file).
let deviceSyncMaxBytes = 5 * 1024 * 1024

enum DeviceSyncError: LocalizedError {
    case tooLarge
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge: return "I dati ricevuti sono troppo grandi (massimo 5 MB)."
        case .unreadable(let s): return "Impossibile leggere il file: \(s)"
        }
    }
}

/// Riepilogo di ciò che è arrivato dall'altro dispositivo (o dal file).
struct DeviceSyncReport: Equatable {
    var source: String
    var favorites = 0
    var newFavorites = 0
    var movies = 0
    var episodes = 0
    var otherResume = 0
    /// Titoli già visti fino in fondo.
    var seen = 0
    /// Voti, ordine della lista e puntate delle piattaforme.
    var platformData = false
    var recents = 0
    var hiddenCategories = 0
    var categoryOrders = 0
    var skipped = 0

    var isEmpty: Bool {
        favorites == 0 && movies == 0 && episodes == 0 && otherResume == 0 && recents == 0
            && hiddenCategories == 0 && categoryOrders == 0 && seen == 0 && !platformData
    }

    var message: String {
        guard !isEmpty else {
            return "Da «\(source)» non è arrivato nulla da unire (preferiti, «Continua a guardare», recenti e categorie sono vuoti)."
        }
        var parts: [String] = []
        if favorites > 0 {
            let fav = favorites == 1 ? "1 preferito" : "\(favorites) preferiti"
            parts.append(newFavorites > 0 ? "\(fav) (\(newFavorites) nuovi)" : fav)
        }
        var resume: [String] = []
        if movies > 0 { resume.append(movies == 1 ? "1 film" : "\(movies) film") }
        if episodes > 0 { resume.append(episodes == 1 ? "1 episodio" : "\(episodes) episodi") }
        if otherResume > 0 { resume.append(otherResume == 1 ? "1 titolo" : "\(otherResume) titoli") }
        if !resume.isEmpty { parts.append(resume.joined(separator: " e ") + " da riprendere") }
        if seen > 0 { parts.append(seen == 1 ? "1 titolo già visto" : "\(seen) titoli già visti") }
        if platformData { parts.append("voti e liste delle piattaforme") }
        if recents > 0 { parts.append(recents == 1 ? "1 canale recente" : "\(recents) canali recenti") }
        if hiddenCategories > 0 {
            parts.append(hiddenCategories == 1 ? "1 categoria nascosta" : "\(hiddenCategories) categorie nascoste")
        }
        if categoryOrders > 0 {
            parts.append(categoryOrders == 1 ? "1 ordine delle categorie" : "\(categoryOrders) ordini delle categorie")
        }
        var text = "Ricevuti da «\(source)»: " + parts.joined(separator: ", ") + "."
        text += "\nTutto è stato unito a ciò che c'era già su questo dispositivo."
        if skipped > 0 { text += "\nVoci non valide ignorate: \(skipped)." }
        return text
    }
}

extension BackupService {

    /// Le chiavi che si sincronizzano fra dispositivi.
    nonisolated static func isSyncKey(_ key: String) -> Bool {
        guard BackupKeys.isAppKey(key) else { return false }
        switch BackupKeys.section(for: key) {
        case .favorites, .recents, .categories, .resume: return true
        case .settings, .reminders, .other: return false
        }
    }

    /// Lo stesso file ridotto alle sole parti sincronizzabili (mai account).
    nonisolated static func syncOnly(_ file: BackupFile) -> BackupFile {
        var prefs: [String: [String: BackupValue]] = [:]
        for (_, dict) in file.prefs {
            for (k, v) in dict where isSyncKey(k) {
                prefs[BackupKeys.section(for: k).rawValue, default: [:]][k] = v
            }
        }
        return BackupFile(createdAt: file.createdAt ?? Date(), appVersion: file.appVersion,
                          prefs: prefs, accounts: nil)
    }

    /// Dati da inviare all'altro dispositivo.
    static func makeSyncFile(app: AppState) -> BackupFile {
        syncOnly(makeBackup(app: app, includeAccounts: false))
    }

    /// "Tecno-preferiti-2026-12-07.json"
    static func syncFileName(for date: Date = Date()) -> String {
        fileName(for: date).replacingOccurrences(of: "Tecno-backup-", with: "Tecno-preferiti-")
    }

    /// File JSON nella cartella temporanea, per AirDrop/Condividi. Toglie quelli precedenti.
    static func writeSyncTemporaryFile(app: AppState) throws -> URL {
        let data = try encode(makeSyncFile(app: app))
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Sync", isDirectory: true)
        try? fm.removeItem(at: dir)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(syncFileName())
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            throw BackupError.write(error.localizedDescription)
        }
    }

    static func removeSyncTemporaryFiles() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Sync", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Controlla i dati ricevuti (dimensione, JSON, formato del backup) e tiene solo le parti
    /// sincronizzabili. Un file valido ma senza nulla da unire dà un file vuoto, non un errore.
    nonisolated static func decodeSync(_ data: Data) throws -> BackupFile {
        guard data.count <= deviceSyncMaxBytes else { throw DeviceSyncError.tooLarge }
        do {
            return syncOnly(try decode(data))
        } catch BackupError.emptyBackup {
            return BackupFile(createdAt: Date(), appVersion: "", prefs: [:], accounts: nil)
        }
    }

    /// Legge un file scelto con `.fileImporter` (anche un backup completo: si prendono
    /// solo le parti sincronizzabili, mai gli account).
    nonisolated static func readSync(url: URL) throws -> BackupFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        var coordError: NSError?
        var result: Result<Data, Error> = .failure(DeviceSyncError.unreadable("file non disponibile"))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordError) { u in
            if let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > deviceSyncMaxBytes {
                result = .failure(DeviceSyncError.tooLarge)
                return
            }
            do { result = .success(try Data(contentsOf: u)) } catch { result = .failure(error) }
        }
        if let coordError { throw DeviceSyncError.unreadable(coordError.localizedDescription) }
        switch result {
        case .success(let data):
            return try decodeSync(data)
        case .failure(let e as DeviceSyncError):
            throw e
        case .failure(let e as BackupError):
            throw e
        case .failure(let e):
            throw DeviceSyncError.unreadable(e.localizedDescription)
        }
    }

    /// Unisce i dati ricevuti con quelli di questo dispositivo (regole di "Unisci" del backup):
    /// preferiti e categorie nascoste = unione; "Continua a guardare" = per ogni titolo vince
    /// la visione più recente; recenti = quelli di qui in cima, poi gli altri, max 20;
    /// ordine delle categorie = resta quello di qui se già personalizzato.
    static func mergeSync(_ incoming: BackupFile, from source: String, app: AppState) async -> DeviceSyncReport {
        let file = syncOnly(incoming)
        var r = DeviceSyncReport(source: source)

        var values: [String: BackupValue] = [:]
        for (_, dict) in file.prefs {
            for (k, v) in dict {
                if let ok = BackupKeys.validated(v, for: k) { values[k] = ok }
            }
        }

        if let favs = values[BackupKeys.favorites]?.stringArray {
            r.favorites = favs.count
            r.newFavorites = favs.filter { !app.favorites.contains($0) }.count
        }
        if let data = values[BackupKeys.resumeMeta]?.dataValue,
           let meta = try? JSONDecoder().decode([String: ResumeMeta].self, from: data) {
            let open = meta.values.filter { $0.inProgress }
            r.movies = open.filter { $0.kind == "movie" }.count
            r.episodes = open.filter { $0.kind == "ep" }.count
            r.otherResume = open.count - r.movies - r.episodes
            r.seen = meta.values.filter { $0.seen == true && !$0.inProgress }.count
        } else if let secs = values[BackupKeys.resume]?.numberDict {
            r.otherResume = secs.count
        }
        for (k, v) in values {
            if k.hasPrefix(BackupKeys.recentPrefix) { r.recents += v.stringArray?.count ?? 0 }
            if k.hasPrefix("pf.likes."), !(v.numberDict?.isEmpty ?? true) { r.platformData = true }
            if k.hasPrefix("pf.listOrder."), !(v.stringArray?.isEmpty ?? true) { r.platformData = true }
            if k.hasPrefix(BackupKeys.hiddenPrefix) { r.hiddenCategories += v.stringArray?.count ?? 0 }
            if k.hasPrefix(BackupKeys.orderPrefix), !(v.stringArray?.isEmpty ?? true) { r.categoryOrders += 1 }
        }

        guard !values.isEmpty else { return r }
        let options = BackupRestoreOptions(mode: .merge, restoreAccounts: false, switchToBackupAccount: false)
        let report = await restore(file, options: options, app: app)
        r.skipped = report.skipped
        return r
    }
}

// <<< onda5-social
