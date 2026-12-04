import Foundation
import Combine
import UIKit
import UserNotifications

// MARK: - Stato persistito di un download

/// Fasi di un download. Rawvalue stabile: viene salvato in JSON.
enum DownloadState: String, Codable {
    case queued        // in coda, task non ancora avviato
    case downloading   // in corso
    case paused        // in pausa (dati di ripresa su disco)
    case completed     // file pronto su disco
    case failed        // errore
}

/// Un elemento scaricabile (film o episodio). `id` è la stessa chiave usata
/// altrove come `resumeKey` ("movie:123" oppure "ep:456"), così la vista di
/// riproduzione può trovare il file locale a partire da quella chiave.
struct DownloadItem: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var poster: String?        // URL (remota) della locandina, per la scheda Download
    var remoteURL: URL         // URL Xtream diretta (.../movie|series/user/pass/ID.mp4|.mkv)
    var fileName: String       // nome file STABILE su disco, es. "movie_123.mkv"
    var state: DownloadState
    var fractionCompleted: Double   // 0...1
    var receivedBytes: Int64
    var totalBytes: Int64           // -1 se il server non manda Content-Length
    var errorMessage: String?
    var addedAt: Date

    /// Percorso assoluto ricostruito OGNI VOLTA da `fileName`: la sandbox dell'app
    /// cambia a ogni reinstallazione/aggiornamento, quindi non si salva mai assoluto.
    var fileURL: URL { DownloadPaths.filesDir.appendingPathComponent(fileName) }
    var isPlayable: Bool { state == .completed }
}

// MARK: - Percorsi su disco

/// Tutte le funzioni qui sono pure (nessuno stato isolato ad attori): così il
/// delegato di URLSession, che gira su un thread di background, può calcolare la
/// destinazione del file senza toccare il main actor.
enum DownloadPaths {

    /// Cartella dei video: Documents/Downloads (visibile in "File" se abiliti la condivisione).
    static let filesDir: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Indice JSON in Application Support (fuori dai Documenti, non esportabile).
    static let indexFile: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("downloads.json")
    }()

    /// Cartella dei dati di ripresa (resume data) per mettere in pausa.
    static let resumeDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ResumeData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func resumeFile(fileName: String) -> URL {
        resumeDir.appendingPathComponent(fileName + ".resume")
    }

    /// Nome file stabile e sicuro: "<id ripulito>.<ext>". Tiene l'estensione
    /// (mp4/mkv/avi) perché a VLC fa comodo e l'utente la vede in "File".
    static func fileName(id: String, ext: String?) -> String {
        let raw = (ext ?? "mp4").lowercased()
        let e = String(raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return sanitize(id) + "." + (e.isEmpty ? "mp4" : e)
    }

    static func sanitize(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }
}

// MARK: - DownloadManager

/// Gestore dei download offline. `ObservableObject` su `@MainActor`: la UI osserva
/// `items`. I callback di URLSession arrivano su un thread di background e sono
/// marcati `nonisolated`; rientrano sul main actor con `Task { @MainActor in … }`.
///
/// Usa una sessione URLSession *in background* (demone di sistema `nsurlsessiond`):
/// i download proseguono con l'app in background e persino se l'app viene terminata,
/// e iOS la rilancia a scaricamento finito (vedi `AppDelegate`).
@MainActor
final class DownloadManager: NSObject, ObservableObject {

    /// Singleton: il delegato della sessione in background deve esistere appena
    /// iOS rilancia l'app, prima ancora che SwiftUI crei le viste.
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadItem] = []

    /// Completion handler consegnato da iOS al risveglio per i download in background.
    var backgroundCompletionHandler: (() -> Void)?

    /// Soglia minima di spazio libero per avviare un download (500 MB).
    private let minFreeBytes: Int64 = 500 * 1024 * 1024

    // Set di `fileName` con una pausa/annullamento richiesti: servono a distinguere
    // in `didCompleteWithError` una cancellazione voluta da un errore reale.
    private var pauseRequested: Set<String> = []
    private var cancelRequested: Set<String> = []

    private static let sessionID = "it.iptvremote.app.downloads"
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        cfg.isDiscretionary = false            // parti subito, non aspettare condizioni "ideali"
        cfg.sessionSendsLaunchEvents = true     // rilancia l'app a download finito
        cfg.allowsCellularAccess = true
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        super.init()
        load()
        _ = session          // crea la sessione → si ricollega ai task ancora vivi
        reconcileTasks()
    }

    // MARK: API pubblica

    func item(id: String) -> DownloadItem? { items.first { $0.id == id } }
    func isDownloaded(_ id: String) -> Bool { item(id: id)?.state == .completed }

    /// URL del file locale SOLO se il download è completo e il file esiste davvero.
    /// È quello che la vista di riproduzione deve preferire.
    func localURL(for id: String) -> URL? {
        guard let it = item(id: id), it.state == .completed else { return nil }
        return FileManager.default.fileExists(atPath: it.fileURL.path) ? it.fileURL : nil
    }

    /// Avvia (o riavvia) il download di un elemento. `ext` è l'estensione del
    /// contenitore (mp4/mkv/avi) che arriva da Xtream.
    @discardableResult
    func start(id: String, title: String, poster: String?, remoteURL: URL, ext: String?) -> Bool {
        if let e = item(id: id), e.state == .completed || e.state == .downloading { return true }

        let name = DownloadPaths.fileName(id: id, ext: ext)
        var it = item(id: id) ?? DownloadItem(
            id: id, title: title, poster: poster, remoteURL: remoteURL, fileName: name,
            state: .queued, fractionCompleted: 0, receivedBytes: 0, totalBytes: -1,
            errorMessage: nil, addedAt: Date())
        it.title = title; it.poster = poster; it.remoteURL = remoteURL; it.fileName = name

        guard availableBytes() > minFreeBytes else {
            it.state = .failed
            it.errorMessage = "Spazio insufficiente (liberi \(formatBytes(availableBytes())))"
            upsert(it); save(); return false
        }

        it.state = .downloading; it.errorMessage = nil
        upsert(it)
        launchTask(fileName: name, remoteURL: remoteURL, resumeData: nil)
        save()
        return true
    }

    /// Mette in pausa un download in corso, conservando i dati di ripresa.
    func pause(id: String) {
        guard let it = item(id: id), it.state == .downloading else { return }
        let name = it.fileName
        pauseRequested.insert(name)
        session.getTasksWithCompletionHandler { _, _, downloads in
            if let task = downloads.first(where: { $0.taskDescription == name }) {
                // Salva i dati di ripresa sia qui sia (come fallback) da didCompleteWithError.
                task.cancel(byProducingResumeData: { data in
                    if let data = data {
                        try? data.write(to: DownloadPaths.resumeFile(fileName: name), options: .atomic)
                    }
                })
            } else {
                Task { @MainActor in self.markPaused(fileName: name) }
            }
        }
    }

    /// Riprende un download in pausa o fallito (usa i dati di ripresa se presenti).
    func resume(id: String) {
        guard var it = item(id: id), it.state == .paused || it.state == .failed else { return }
        guard availableBytes() > minFreeBytes else {
            it.state = .failed; it.errorMessage = "Spazio insufficiente"; upsert(it); save(); return
        }
        let data = loadResumeData(fileName: it.fileName)
        it.state = .downloading; it.errorMessage = nil; upsert(it)
        launchTask(fileName: it.fileName, remoteURL: it.remoteURL, resumeData: data)
        save()
    }

    /// Rimuove un download (in corso o completato): annulla il task, cancella il
    /// file e i dati di ripresa, toglie l'elemento dall'elenco.
    func remove(id: String) {
        guard let it = item(id: id) else { return }
        let name = it.fileName
        // Solo un task attivo manda la conferma di annullamento che consuma questa voce.
        if it.state == .downloading { cancelRequested.insert(name) }
        session.getTasksWithCompletionHandler { _, _, downloads in
            downloads.first(where: { $0.taskDescription == name })?.cancel()
        }
        try? FileManager.default.removeItem(at: it.fileURL)
        removeResumeData(fileName: name)
        items.removeAll { $0.id == id }
        save()
    }

    // MARK: Avvio task

    private func launchTask(fileName: String, remoteURL: URL, resumeData: Data?) {
        let task: URLSessionDownloadTask
        if let data = resumeData, !data.isEmpty {
            task = session.downloadTask(withResumeData: data)
        } else {
            task = session.downloadTask(with: remoteURL)
        }
        // Tutto ciò che al delegato serve per calcolare la destinazione del file.
        task.taskDescription = fileName
        removeResumeData(fileName: fileName)
        task.resume()
    }

    // MARK: Riconciliazione all'avvio

    /// All'avvio alcuni task potrebbero essere ancora vivi (scaricati in background):
    /// quelli che non lo sono più e risultavano "in corso" vengono messi in pausa
    /// (se c'è il resume data) o segnati come interrotti.
    private func reconcileTasks() {
        session.getTasksWithCompletionHandler { _, _, downloads in
            let live = Set(downloads.compactMap { $0.taskDescription })
            Task { @MainActor in self.reconcile(live: live) }
        }
    }

    private func reconcile(live: Set<String>) {
        var changed = false
        for i in items.indices where items[i].state == .downloading {
            if live.contains(items[i].fileName) { continue }
            if hasResumeData(fileName: items[i].fileName) {
                items[i].state = .paused
            } else {
                items[i].state = .failed
                items[i].errorMessage = "Interrotto"
            }
            changed = true
        }
        if changed { save() }
    }

    // MARK: Mutazioni sul main actor (chiamate dai callback)

    private func markCompleted(fileName: String) {
        guard let i = idx(fileName: fileName) else {
            // Eliminato mentre il download finiva: niente file orfani sul telefono.
            try? FileManager.default.removeItem(at: DownloadPaths.filesDir.appendingPathComponent(fileName))
            cancelRequested.remove(fileName)
            pauseRequested.remove(fileName)
            return
        }
        items[i].state = .completed
        items[i].fractionCompleted = 1
        let size = fileSize(items[i].fileURL)
        if size > 0 { items[i].totalBytes = size; items[i].receivedBytes = size }
        items[i].errorMessage = nil
        pauseRequested.remove(fileName)
        removeResumeData(fileName: fileName)
        save()
    }

    private func markFailed(fileName: String, message: String) {
        guard let i = idx(fileName: fileName) else { return }
        items[i].state = .failed
        items[i].errorMessage = message
        save()
    }

    private func markPaused(fileName: String) {
        guard let i = idx(fileName: fileName), items[i].state == .downloading else { return }
        items[i].state = .paused
        pauseRequested.remove(fileName)
        save()
    }

    private func updateProgress(fileName: String, received: Int64, total: Int64, fraction: Double) {
        guard let i = idx(fileName: fileName) else { return }
        if fraction >= 0 {
            // Pubblica solo a ogni punto percentuale: evita di sovraccaricare la UI.
            let newPct = Int(fraction * 100), oldPct = Int(items[i].fractionCompleted * 100)
            if items[i].state == .downloading && newPct == oldPct { return }
            items[i].fractionCompleted = fraction
        } else {
            // Dimensione sconosciuta: aggiorna ogni ~4 MB.
            if items[i].state == .downloading && received - items[i].receivedBytes < 4_000_000 { return }
            items[i].fractionCompleted = 0
        }
        items[i].state = .downloading
        items[i].receivedBytes = received
        items[i].totalBytes = total
    }

    private func handleCompletion(fileName: String, cancelled: Bool, resumeData: Data?, message: String) {
        if cancelled {
            // Eliminazione chiesta dall'utente: l'elemento è già fuori dal modello.
            if cancelRequested.remove(fileName) != nil { pauseRequested.remove(fileName); return }
            guard let i = idx(fileName: fileName) else { pauseRequested.remove(fileName); return }
            // Pausa, oppure annullamento da parte di iOS (app chiusa dal multitasking,
            // poche risorse...): conserva i dati per riprendere da dove era arrivato.
            if let d = resumeData { saveResumeData(fileName: fileName, data: d) }
            pauseRequested.remove(fileName)
            if hasResumeData(fileName: fileName) {
                items[i].state = .paused
                items[i].errorMessage = nil
            } else {
                items[i].state = .failed
                items[i].errorMessage = "Interrotto: tocca ↻ per riprovare"
            }
            save()
            return
        }
        // Errore reale: conserva eventuali dati di ripresa per riprovare.
        if let d = resumeData { saveResumeData(fileName: fileName, data: d) }
        markFailed(fileName: fileName, message: message)
    }

    // MARK: Spazio disco

    private func availableBytes() -> Int64 {
        if let v = try? DownloadPaths.filesDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = v.volumeAvailableCapacityForImportantUsage {
            return cap
        }
        return .max
    }

    private func fileSize(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
    }

    func formatBytes(_ n: Int64) -> String {
        guard n >= 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    // MARK: Resume data

    private func saveResumeData(fileName: String, data: Data) {
        try? data.write(to: DownloadPaths.resumeFile(fileName: fileName), options: .atomic)
    }
    private func loadResumeData(fileName: String) -> Data? {
        try? Data(contentsOf: DownloadPaths.resumeFile(fileName: fileName))
    }
    private func hasResumeData(fileName: String) -> Bool {
        FileManager.default.fileExists(atPath: DownloadPaths.resumeFile(fileName: fileName).path)
    }
    private func removeResumeData(fileName: String) {
        try? FileManager.default.removeItem(at: DownloadPaths.resumeFile(fileName: fileName))
    }

    // MARK: Persistenza

    private func load() {
        guard let data = try? Data(contentsOf: DownloadPaths.indexFile),
              let decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) else { return }
        // Tieni i completati solo se il file c'è ancora (l'utente può averlo tolto da "File").
        items = decoded.filter { $0.state != .completed || FileManager.default.fileExists(atPath: $0.fileURL.path) }
    }

    private func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(items) {
            try? data.write(to: DownloadPaths.indexFile, options: .atomic)
        }
    }

    // MARK: Helper elenco

    private func upsert(_ it: DownloadItem) {
        if let i = idx(id: it.id) { items[i] = it } else { items.append(it) }
    }
    private func idx(id: String) -> Int? { items.firstIndex { $0.id == id } }
    private func idx(fileName: String) -> Int? { items.firstIndex { $0.fileName == fileName } }
}

// MARK: - Delegato URLSession (gira su un thread di background → nonisolated)

extension DownloadManager: URLSessionDownloadDelegate {

    /// Download finito: il file temporaneo viene cancellato appena questo metodo
    /// ritorna, quindi lo si sposta SUBITO, in modo sincrono, fuori dal main actor.
    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let name = downloadTask.taskDescription else { return }
        // Un errore HTTP (401/403/404/5xx, "troppe connessioni"...) arriva qui come un
        // download "riuscito" della pagina di errore: non va salvato come film.
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let code = http.statusCode
            Task { @MainActor in self.markFailed(fileName: name, message: "Errore del server (HTTP \(code))") }
            return
        }
        if let mime = downloadTask.response?.mimeType?.lowercased(),
           mime.hasPrefix("text/") || mime.contains("json") {
            Task { @MainActor in self.markFailed(fileName: name, message: "Il server ha risposto con un errore, non con il video") }
            return
        }
        let dest = DownloadPaths.filesDir.appendingPathComponent(name)
        let fm = FileManager.default
        // La cartella può essere stata cancellata dall'utente nell'app File: ricreala.
        try? fm.createDirectory(at: DownloadPaths.filesDir, withIntermediateDirectories: true)
        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: location, to: dest)
            // I file grandi NON vanno nel backup iCloud (altrimenti App Store li rifiuta).
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var mutable = dest; try? mutable.setResourceValues(values)
            Task { @MainActor in self.markCompleted(fileName: name) }
        } catch {
            let msg = (error as NSError).localizedDescription
            Task { @MainActor in self.markFailed(fileName: name, message: msg) }
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard let name = downloadTask.taskDescription else { return }
        let total = totalBytesExpectedToWrite
        let fraction = total > 0 ? Double(totalBytesWritten) / Double(total) : -1
        Task { @MainActor in
            self.updateProgress(fileName: name, received: totalBytesWritten, total: total, fraction: fraction)
        }
    }

    nonisolated func urlSession(_ session: URLSession,
                                task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let name = task.taskDescription, let err = error as NSError? else { return } // nil = successo
        let resume = err.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let cancelled = err.code == NSURLErrorCancelled
        let msg = err.localizedDescription
        Task { @MainActor in
            self.handleCompletion(fileName: name, cancelled: cancelled, resumeData: resume, message: msg)
        }
    }

    /// Tutti gli eventi in background sono stati consegnati: chiama il completion
    /// handler che iOS ci aveva dato, così il sistema sa che abbiamo finito.
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            let handler = self.backgroundCompletionHandler
            self.backgroundCompletionHandler = nil
            handler?()
        }
    }
}

// MARK: - AppDelegate per i risvegli in background

/// SwiftUI non ha un AppDelegate di serie: lo si aggancia con
/// `@UIApplicationDelegateAdaptor`. Serve a ricevere il completion handler quando
/// iOS rilancia l'app perché un download in background è terminato, e a gestire
/// le notifiche dei promemoria (banner ad app aperta, tocco = apri il canale).
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Va impostato prima della fine dell'avvio, per ricevere anche il tocco
        // che ha lanciato l'app da chiusa.
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Promemoria arrivato con l'app in primo piano: mostralo comunque come banner.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    /// Tocco sul promemoria: apri il canale nella scheda Live TV.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let streamId = response.notification.request.content.userInfo["streamId"] as? String
        let scope = response.notification.request.content.userInfo["scope"] as? String
        if let streamId, !streamId.isEmpty,
           response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            Task { @MainActor in
                // Prima l'account: deve essere pronto quando RootView riceve il canale.
                ReminderManager.shared.tappedScope = scope
                ReminderManager.shared.tappedStreamID = streamId
                ReminderManager.shared.pruneExpired()
            }
        }
        completionHandler()
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        DownloadManager.shared.backgroundCompletionHandler = completionHandler
    }

    /// Orientamenti consentiti: il player può forzare il landscape (pulsante Ruota).
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
