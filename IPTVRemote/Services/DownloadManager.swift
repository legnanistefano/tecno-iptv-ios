import Foundation
import Combine
import Network
import UIKit
import UserNotifications

// MARK: - Stato persistito di un download

/// Fasi di un download. Rawvalue stabile: viene salvato in JSON.
enum DownloadState: String, Codable {
    case queued        // in coda, task non ancora avviato (parte da solo quando si libera un posto)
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
    /// Momento dell'ingresso in coda: decide l'ordine di partenza (nil nei vecchi indici).
    var queuedAt: Date? = nil
    /// true se il task è partito nella sessione "solo Wi-Fi" (per mostrare "In attesa del Wi-Fi").
    var wifiOnly: Bool? = nil
    /// Server da cui arriva (impronta; nil nei vecchi indici): lo stesso id su un altro server è un altro video.
    var scope: String? = nil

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

    /// Cartella delle registrazioni delle dirette (Documents/Recordings), solo per
    /// calcolare lo spazio occupato: la gestisce `RecordingStore`.
    static let recordingsDir: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Recordings", isDirectory: true)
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

    /// Byte occupati su disco da una cartella (sottocartelle e file nascosti compresi).
    static func folderSize(_ dir: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }
}

// MARK: - DownloadManager

/// Gestore dei download offline. `ObservableObject` su `@MainActor`: la UI osserva
/// `items`. I callback di URLSession arrivano su un thread di background e sono
/// marcati `nonisolated`; rientrano sul main actor con `Task { @MainActor in … }`.
///
/// Usa sessioni URLSession *in background* (demone di sistema `nsurlsessiond`):
/// i download proseguono con l'app in background e persino se l'app viene terminata,
/// e iOS la rilancia a scaricamento finito (vedi `AppDelegate`).
///
/// Le sessioni sono DUE, con identificatori diversi (due sessioni in background con lo
/// stesso identificatore non possono coesistere): una con la rete cellulare consentita
/// (l'identificatore storico, così i task già avviati si ricollegano) e una "solo Wi-Fi".
/// L'impostazione "Solo Wi-Fi" sceglie la sessione dei task NUOVI: quelli già partiti
/// restano nella loro sessione e finiscono senza interruzioni.
///
/// Coda: al massimo 2 download alla volta (meno se l'abbonamento ha meno connessioni),
/// gli altri restano "In coda" e partono da soli appena se ne libera uno.
@MainActor
final class DownloadManager: NSObject, ObservableObject {

    /// Singleton: il delegato della sessione in background deve esistere appena
    /// iOS rilancia l'app, prima ancora che SwiftUI crei le viste.
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadItem] = []

    /// Solo Wi-Fi (predefinito: sì). Vale per i download che partono da ora in poi.
    @Published var wifiOnly: Bool = (UserDefaults.standard.object(forKey: DownloadManager.wifiOnlyKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(wifiOnly, forKey: Self.wifiOnlyKey)
            // Quelli in coda useranno la sessione nuova; spegnendo "Solo Wi-Fi", i task
            // "solo Wi-Fi" fermi tornano in coda per ripartire sulla rete cellulare.
            if oldValue && !wifiOnly { requeueWiFiOnlyTasks() }
            pumpQueue()
        }
    }

    /// Rete attuale (da NWPathMonitor): serve a mostrare "In attesa del Wi-Fi".
    @Published private(set) var networkOnline = true
    @Published private(set) var networkExpensive = false

    /// I download "solo Wi-Fi" sono fermi: niente rete, oppure rete cellulare/hotspot.
    var waitingForWiFi: Bool { wifiOnly && (!networkOnline || networkExpensive) }

    /// Completion handler consegnati da iOS al risveglio (uno per sessione con eventi).
    /// `AppDelegate` assegna questa proprietà: ogni assegnazione si accoda.
    var backgroundCompletionHandler: (() -> Void)? {
        get { pendingBackgroundHandlers.first }
        set { if let h = newValue { pendingBackgroundHandlers.append(h) } }
    }
    private var pendingBackgroundHandlers: [() -> Void] = []

    /// Soglia minima di spazio libero per avviare un download (500 MB).
    private let minFreeBytes: Int64 = 500 * 1024 * 1024

    /// Download contemporanei al massimo (per cortesia verso il server).
    private static let maxParallel = 2

    // Set di `fileName` con una pausa/annullamento richiesti: servono a distinguere
    // in `didCompleteWithError` una cancellazione voluta da un errore reale.
    private var pauseRequested: Set<String> = []
    private var cancelRequested: Set<String> = []
    // Task "solo Wi-Fi" annullati per ripartire sulla rete cellulare (Solo Wi-Fi spento).
    private var requeueRequested: Set<String> = []

    /// La coda parte solo dopo la riconciliazione iniziale con i task ancora vivi:
    /// un task avviato prima verrebbe scambiato per "interrotto".
    private var reconciled = false

    private static let wifiOnlyKey = "downloadsWiFiOnly"
    private static let connectionLimitKey = "downloadsConnectionLimit"
    private static let sessionID = "it.iptvremote.app.downloads"            // cellulare consentito (storica)
    private static let wifiSessionID = "it.iptvremote.app.downloads.wifi"   // solo Wi-Fi

    private lazy var cellularSession: URLSession = self.makeSession(id: Self.sessionID, wifiOnly: false)
    private lazy var wifiSession: URLSession = self.makeSession(id: Self.wifiSessionID, wifiOnly: true)
    /// Sessione per i task nuovi, secondo l'impostazione attuale.
    private var currentSession: URLSession { wifiOnly ? wifiSession : cellularSession }

    private let pathMonitor = NWPathMonitor()

    private func makeSession(id: String, wifiOnly: Bool) -> URLSession {
        let cfg = URLSessionConfiguration.background(withIdentifier: id)
        cfg.isDiscretionary = false            // parti subito, non aspettare condizioni "ideali"
        cfg.sessionSendsLaunchEvents = true     // rilancia l'app a download finito
        cfg.allowsCellularAccess = !wifiOnly
        cfg.allowsExpensiveNetworkAccess = !wifiOnly
        cfg.waitsForConnectivity = true
        cfg.httpMaximumConnectionsPerHost = Self.maxParallel
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    private override init() {
        super.init()
        load()
        // Crea ENTRAMBE le sessioni → si ricollegano ai task ancora vivi di ciascuna.
        _ = cellularSession
        _ = wifiSession
        startNetworkMonitor()
        // Tornando in primo piano: fai partire ciò che è rimasto in coda.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pumpQueue() }
        }
        reconcileTasks()
    }

    // MARK: API pubblica

    func item(id: String) -> DownloadItem? { items.first { $0.id == id } }
    func isDownloaded(_ id: String) -> Bool { item(id: id)?.state == .completed }

    /// Download che stanno scaricando adesso / in attesa del loro turno.
    var activeCount: Int { items.filter { $0.state == .downloading }.count }
    var queuedCount: Int { items.filter { $0.state == .queued }.count }

    /// URL del file locale SOLO se il download è completo e il file esiste davvero.
    /// È quello che la vista di riproduzione deve preferire.
    func localURL(for id: String) -> URL? {
        guard let it = item(id: id), it.state == .completed else { return nil }
        return FileManager.default.fileExists(atPath: it.fileURL.path) ? it.fileURL : nil
    }

    /// Mette in coda il download di un elemento (parte subito se c'è un posto libero).
    /// `ext` è l'estensione del contenitore (mp4/mkv/avi) che arriva da Xtream.
    @discardableResult
    func start(id: String, title: String, poster: String?, remoteURL: URL, ext: String?) -> Bool {
        if let e = item(id: id), e.state == .completed || e.state == .downloading || e.state == .queued { return true }

        let name = DownloadPaths.fileName(id: id, ext: ext)
        var it = item(id: id) ?? DownloadItem(
            id: id, title: title, poster: poster, remoteURL: remoteURL, fileName: name,
            state: .queued, fractionCompleted: 0, receivedBytes: 0, totalBytes: -1,
            errorMessage: nil, addedAt: Date())
        it.title = title; it.poster = poster; it.remoteURL = remoteURL; it.fileName = name
        it.scope = AppState.current?.resumeScope

        guard availableBytes() > minFreeBytes else {
            it.state = .failed
            it.errorMessage = "Spazio insufficiente (liberi \(formatBytes(availableBytes())))"
            upsert(it); save(); return false
        }

        // Partenza da zero: i vecchi dati di ripresa (se c'erano) non valgono più.
        removeResumeData(fileName: name)
        it.fractionCompleted = 0; it.receivedBytes = 0
        it.state = .queued; it.errorMessage = nil; it.queuedAt = Date()
        upsert(it)
        save()
        pumpQueue()
        return true
    }

    /// Mette in pausa un download in corso (conservando i dati di ripresa) o in coda.
    func pause(id: String) {
        guard let it = item(id: id) else { return }
        if it.state == .queued, let i = idx(id: id) {
            items[i].state = .paused
            save()
            return
        }
        guard it.state == .downloading else { return }
        let name = it.fileName
        pauseRequested.insert(name)
        allDownloadTasks { downloads in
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

    /// Riprende un download in pausa o fallito (usa i dati di ripresa se presenti):
    /// torna in coda e riparte appena c'è un posto libero.
    func resume(id: String) {
        guard var it = item(id: id), it.state == .paused || it.state == .failed else { return }
        guard availableBytes() > minFreeBytes else {
            it.state = .failed; it.errorMessage = "Spazio insufficiente"; upsert(it); save(); return
        }
        it.state = .queued; it.errorMessage = nil; it.queuedAt = Date()
        upsert(it)
        save()
        pumpQueue()
    }

    /// Rimuove un download (in corso, in coda o completato): annulla il task, cancella
    /// il file e i dati di ripresa, toglie l'elemento dall'elenco.
    func remove(id: String) {
        remove(ids: [id])
    }

    /// Rimuove più download insieme; la coda riparte una volta sola alla fine
    /// (così non si avviano task destinati a essere annullati subito dopo).
    func remove(ids: [String]) {
        var names: Set<String> = []
        for id in ids {
            guard let it = item(id: id) else { continue }
            let name = it.fileName
            // Solo un task attivo manda la conferma di annullamento che consuma questa voce.
            if it.state == .downloading { cancelRequested.insert(name) }
            names.insert(name)
            try? FileManager.default.removeItem(at: it.fileURL)
            removeResumeData(fileName: name)
            items.removeAll { $0.id == id }
        }
        guard !names.isEmpty else { return }
        // Il posto di un task annullato si libera solo quando il task è finito davvero
        // (vedi `handleCompletion`); se non è già più vivo, si libera subito qui.
        let cancelling = names.intersection(cancelRequested)
        allDownloadTasks { downloads in
            let live = Set(downloads.compactMap { $0.taskDescription })
            for t in downloads where names.contains(t.taskDescription ?? "") { t.cancel() }
            let gone = cancelling.subtracting(live)
            if !gone.isEmpty {
                Task { @MainActor in
                    for n in gone { self.cancelRequested.remove(n) }
                    self.pumpQueue()
                }
            }
        }
        save()
        // Serve quando si tolgono solo elementi in coda/in pausa/completati.
        pumpQueue()
    }

    /// Limite di connessioni dell'abbonamento (`max_connections` di Xtream): la coda
    /// non supera mai questo numero. Salvato, perché la coda può ripartire anche
    /// a un risveglio in background, quando l'account non è ancora caricato.
    func setServerConnectionLimit(_ n: Int?) {
        guard let n = n, n > 0 else { return }
        if UserDefaults.standard.integer(forKey: Self.connectionLimitKey) != n {
            UserDefaults.standard.set(n, forKey: Self.connectionLimitKey)
        }
    }

    /// Quanti download possono girare insieme adesso.
    var maxConcurrent: Int {
        let limit = UserDefaults.standard.integer(forKey: Self.connectionLimitKey)   // 0 = sconosciuto
        return limit > 0 ? max(1, min(Self.maxParallel, limit)) : Self.maxParallel
    }

    // MARK: Riproduzione in corso (connessione unica)

    /// Flussi di rete aperti in questo momento (schermo intero, mini-lettore,
    /// multischermo, AirPlay/PiP), per chiave. Con UNA sola connessione la coda non
    /// parte mentre se ne guarda uno: il download prenderebbe la connessione e il
    /// lettore (o la TV in AirPlay) riceverebbe 403 finché il download non finisce.
    @Published private(set) var playbackHolds: Set<String> = []
    private var playbackResumeTask: Task<Void, Never>?

    /// C'è un flusso di rete aperto dall'app.
    var isPlaybackActive: Bool { !playbackHolds.isEmpty }

    /// La coda è ferma perché si sta guardando qualcosa con una sola connessione.
    var heldByPlayback: Bool { maxConcurrent == 1 && !playbackHolds.isEmpty }

    /// Un lettore ha aperto un flusso di rete (idempotente per chiave).
    func beginPlayback(_ key: String) {
        playbackHolds.insert(key)
        playbackResumeTask?.cancel(); playbackResumeTask = nil
    }

    /// Il lettore ha chiuso il flusso. Quando non ne resta nessuno la coda riparte dopo
    /// 20 s: il server libera la connessione ~10 s dopo un .ts e fino a ~40 s dopo
    /// l'HLS (un eventuale 403 residuo rimette comunque il download in coda).
    func endPlayback(_ key: String) {
        guard playbackHolds.remove(key) != nil, playbackHolds.isEmpty else { return }
        playbackResumeTask?.cancel()
        playbackResumeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.playbackResumeTask = nil
            self.pumpQueue()
        }
    }

    // MARK: Coda

    /// Avvia i download in coda (dal più vecchio) finché ci sono posti liberi.
    private func pumpQueue() {
        guard reconciled else { return }
        // Una sola connessione e un flusso aperto: si aspetta che il lettore si chiuda.
        if maxConcurrent == 1 && !playbackHolds.isEmpty { return }
        var changed = false
        // Gli annullamenti non ancora conclusi tengono ancora aperta la connessione:
        // contano come posti occupati (limite di connessioni del server).
        while activeCount + cancelRequested.count < maxConcurrent {
            let next = items.indices
                .filter { items[$0].state == .queued }
                .min { (items[$0].queuedAt ?? items[$0].addedAt) < (items[$1].queuedAt ?? items[$1].addedAt) }
            guard let i = next else { break }
            changed = true
            guard availableBytes() > minFreeBytes else {
                items[i].state = .failed
                items[i].errorMessage = "Spazio insufficiente (liberi \(formatBytes(availableBytes())))"
                continue
            }
            items[i].state = .downloading
            items[i].errorMessage = nil
            items[i].wifiOnly = wifiOnly
            let name = items[i].fileName
            launchTask(fileName: name, remoteURL: items[i].remoteURL, resumeData: loadResumeData(fileName: name))
        }
        if changed { save() }
    }

    // MARK: Avvio task

    private func launchTask(fileName: String, remoteURL: URL, resumeData: Data?) {
        let session = currentSession
        let task: URLSessionDownloadTask
        if let data = resumeData, !data.isEmpty {
            task = session.downloadTask(withResumeData: data)
        } else {
            // Il vincolo di rete lo decide solo la sessione (wifiSession / cellularSession):
            // se lo mettessimo anche sulla richiesta finirebbe nel resume data e resterebbe
            // anche riprendendo con "Solo Wi-Fi" disattivato.
            task = session.downloadTask(with: remoteURL)
        }
        // Tutto ciò che al delegato serve per calcolare la destinazione del file.
        task.taskDescription = fileName
        removeResumeData(fileName: fileName)
        task.resume()
    }

    /// Solo Wi-Fi spento: i task partiti "solo Wi-Fi" e fermi (niente Wi-Fi) tornano
    /// in coda e ripartono sulla sessione cellulare; liberano subito i posti.
    private func requeueWiFiOnlyTasks() {
        let stalled = !networkOnline || networkExpensive
        let names = Set(items.filter { $0.state == .downloading && $0.wifiOnly == true
                                       && (stalled || $0.receivedBytes == 0) }.map { $0.fileName })
        guard !names.isEmpty else { return }
        requeueRequested.formUnion(names)
        allDownloadTasks { downloads in
            let found = Set(downloads.compactMap { $0.taskDescription }).intersection(names)
            // Nessun resume data: la richiesta salvata porterebbe ancora il divieto di cellulare.
            for t in downloads where names.contains(t.taskDescription ?? "") { t.cancel() }
            Task { @MainActor in
                for n in names.subtracting(found) { self.finishRequeue(fileName: n) }
            }
        }
    }

    private func finishRequeue(fileName: String) {
        requeueRequested.remove(fileName)
        removeResumeData(fileName: fileName)
        guard let i = idx(fileName: fileName), items[i].state == .downloading else { return }
        items[i].state = .queued
        items[i].receivedBytes = 0; items[i].fractionCompleted = 0
        save(); pumpQueue()
    }

    /// Tutti i task di download vivi, di entrambe le sessioni. Il completion gira
    /// su un thread di background.
    private func allDownloadTasks(_ completion: @escaping ([URLSessionDownloadTask]) -> Void) {
        let a = cellularSession, b = wifiSession
        a.getTasksWithCompletionHandler { _, _, first in
            b.getTasksWithCompletionHandler { _, _, second in
                completion(first + second)
            }
        }
    }

    // MARK: Riconciliazione all'avvio

    /// All'avvio alcuni task potrebbero essere ancora vivi (scaricati in background):
    /// quelli che non lo sono più e risultavano "in corso" vengono messi in pausa
    /// (se c'è il resume data) o segnati come interrotti. Poi parte la coda.
    private func reconcileTasks() {
        allDownloadTasks { downloads in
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
        reconciled = true
        pumpQueue()
    }

    // MARK: Mutazioni sul main actor (chiamate dai callback)

    private func markCompleted(fileName: String) {
        guard let i = idx(fileName: fileName) else {
            // Eliminato mentre il download finiva: niente file orfani sul telefono.
            try? FileManager.default.removeItem(at: DownloadPaths.filesDir.appendingPathComponent(fileName))
            cancelRequested.remove(fileName)
            pauseRequested.remove(fileName)
            requeueRequested.remove(fileName)
            pumpQueue()
            return
        }
        requeueRequested.remove(fileName)
        busyRetries[fileName] = nil
        items[i].state = .completed
        items[i].fractionCompleted = 1
        let size = fileSize(items[i].fileURL)
        if size > 0 { items[i].totalBytes = size; items[i].receivedBytes = size }
        items[i].errorMessage = nil
        pauseRequested.remove(fileName)
        removeResumeData(fileName: fileName)
        save()
        pumpQueue()
    }

    /// Tentativi già fatti, per file, dopo un rifiuto "connessione occupata" (solo in memoria).
    private var busyRetries: [String: Int] = [:]

    /// Il server ha rifiutato il download (403/429/458) perché l'unica connessione
    /// dell'abbonamento è ancora occupata (di solito dal lettore appena chiuso: il server
    /// la libera dopo 10–40 s). Invece di fallire subito si rimette in coda e si riprova
    /// fra 15 s, fino a 6 volte.
    private func requeueAfterBusy(fileName name: String, code: Int) {
        requeueRequested.remove(name)
        guard let i = idx(fileName: name) else {
            if cancelRequested.remove(name) != nil { pumpQueue() }
            return
        }
        guard items[i].state == .downloading else { pumpQueue(); return }
        // Messo in pausa dall'utente proprio adesso: resta in pausa.
        if pauseRequested.contains(name) { markPaused(fileName: name); return }
        let n = (busyRetries[name] ?? 0) + 1
        guard n <= 6 else {
            busyRetries[name] = nil
            markFailed(fileName: name, message: "Errore del server (HTTP \(code))")
            return
        }
        busyRetries[name] = n
        items[i].state = .queued
        items[i].queuedAt = Date()
        items[i].errorMessage = "Attendo che il server liberi la connessione…"
        save()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            self?.pumpQueue()
        }
    }

    private func markFailed(fileName: String, message: String) {
        requeueRequested.remove(fileName)
        guard let i = idx(fileName: fileName) else {
            if cancelRequested.remove(fileName) != nil { pumpQueue() }
            return
        }
        items[i].state = .failed
        items[i].errorMessage = message
        save()
        pumpQueue()
    }

    private func markPaused(fileName: String) {
        guard let i = idx(fileName: fileName), items[i].state == .downloading else { return }
        items[i].state = .paused
        pauseRequested.remove(fileName)
        save()
        pumpQueue()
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
            if cancelRequested.remove(fileName) != nil { pauseRequested.remove(fileName); pumpQueue(); return }
            // Solo Wi-Fi spento: riparte da capo sulla sessione cellulare.
            if requeueRequested.contains(fileName) { pauseRequested.remove(fileName); finishRequeue(fileName: fileName); return }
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
            pumpQueue()
            return
        }
        // Errore reale: conserva eventuali dati di ripresa per riprovare.
        if let d = resumeData { saveResumeData(fileName: fileName, data: d) }
        markFailed(fileName: fileName, message: message)
    }

    // MARK: Rete

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            Task { @MainActor in
                guard let self else { return }
                if self.networkOnline != online { self.networkOnline = online }
                if self.networkExpensive != expensive { self.networkExpensive = expensive }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "it.iptvremote.downloads.path"))
    }

    // MARK: Spazio disco

    /// Spazio occupato da download e registrazioni, e spazio libero sul telefono.
    struct StorageUsage: Equatable {
        var downloads: Int64
        var recordings: Int64
        var free: Int64?        // nil se iOS non lo sa dire
        var total: Int64 { downloads + recordings }
    }

    func storageUsage() -> StorageUsage {
        StorageUsage(downloads: DownloadPaths.folderSize(DownloadPaths.filesDir),
                     recordings: DownloadPaths.folderSize(DownloadPaths.recordingsDir),
                     free: freeBytes())
    }

    /// Spazio libero "per uso importante" (iOS può liberare cache per farlo spazio).
    func freeBytes() -> Int64? {
        if let v = try? DownloadPaths.filesDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = v.volumeAvailableCapacityForImportantUsage {
            return cap
        }
        return nil
    }

    private func availableBytes() -> Int64 { freeBytes() ?? .max }

    /// Dimensione di un contenuto chiesta al server con una richiesta HEAD (stima per
    /// "Scarica stagione"). Solo se non ci sono download in corso (non si occupa una
    /// connessione in più) e se la VPN non è richiesta e spenta. nil se non si sa.
    func estimateSize(of url: URL) async -> Int64? {
        // Con una sola connessione la HEAD la occuperebbe proprio mentre parte il primo
        // episodio (403): la stima è facoltativa, si rinuncia.
        guard activeCount == 0, !isPlaybackActive,
              UserDefaults.standard.integer(forKey: Self.connectionLimitKey) != 1,
              !VPNMonitor.shared.needsGate(for: url) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "HEAD"
        guard let result = try? await URLSession.shared.data(for: req),
              let http = result.1 as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        if let mime = http.mimeType?.lowercased(), mime.hasPrefix("text/") || mime.contains("json") { return nil }
        let len = http.expectedContentLength
        return len > 1_000_000 ? len : nil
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
        // Download fatti prima che si salvasse il server: si ricava dall'indirizzo (".../movie/utente/..."). Solo id
        // numerici: quelli delle liste M3U hanno indirizzi qualunque.
        for i in items.indices where items[i].scope == nil {
            guard let id = items[i].id.split(separator: ":").last, Int(id) != nil else { continue }
            let u = items[i].remoteURL.absoluteString
            if let r = u.range(of: "/movie/") ?? u.range(of: "/series/") {
                items[i].scope = AppState.fingerprint(String(u[..<r.lowerBound]))
            }
        }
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
            if code == 403 || code == 429 || code == 458 {
                // Spesso è solo la connessione unica ancora occupata: si riprova da soli.
                Task { @MainActor in self.requeueAfterBusy(fileName: name, code: code) }
            } else {
                Task { @MainActor in self.markFailed(fileName: name, message: "Errore del server (HTTP \(code))") }
            }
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

    /// Tutti gli eventi in background di UNA sessione sono stati consegnati: chiama
    /// uno dei completion handler che iOS ci aveva dato (uno per sessione risvegliata),
    /// così il sistema sa che abbiamo finito.
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            guard !self.pendingBackgroundHandlers.isEmpty else { return }
            let handler = self.pendingBackgroundHandlers.removeFirst()
            handler()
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
