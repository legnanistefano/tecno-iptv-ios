import Foundation
import SwiftUI
import CryptoKit
import XtreamKit

/// Le tre liste del catalogo, salvate su disco e aggiornate separatamente.
enum CatalogKind: String, CaseIterable, Identifiable {
    case live, vod, series
    var id: String { rawValue }
    var title: String {
        switch self { case .live: return "Canali"; case .vod: return "Film"; case .series: return "Serie" }
    }
    var catsAction: String {
        switch self {
        case .live: return "get_live_categories"
        case .vod: return "get_vod_categories"
        case .series: return "get_series_categories"
        }
    }
    var itemsAction: String {
        switch self {
        case .live: return "get_live_streams"
        case .vod: return "get_vod_streams"
        case .series: return "get_series"
        }
    }
}

/// Dati per la fila "Continua a guardare".
struct ResumeMeta: Codable, Equatable {
    var title: String
    var poster: String?
    var kind: String          // "movie" | "ep"
    var ext: String?
    var seconds: Double = 0
    var duration: Double = 0
    var updatedAt = Date()
    /// Visto fino in fondo (nil nei dati salvati prima di questo campo).
    var seen: Bool? = nil
    /// Server in cui è stato guardato (impronta): gli id del fornitore valgono solo lì (nil = non si sa).
    var scope: String? = nil

    /// Iniziato e non finito.
    var inProgress: Bool { seconds >= 30 && (duration <= 0 || seconds < duration * 0.95) }

    var remainingLabel: String {
        guard duration > 0 else { return "Ripresa da \(Self.clock(seconds))" }
        let left = max(0, duration - seconds)
        return left >= 3600 ? "Mancano \(Int(left / 3600)) h \(Int(left.truncatingRemainder(dividingBy: 3600) / 60)) min"
                            : "Mancano \(max(1, Int(left / 60))) min"
    }
    static func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Stato globale: account, sessione, preferiti, ripresa visione e cache del catalogo.
@MainActor
final class AppState: ObservableObject {

    enum Phase: Equatable { case loggedOut, loggingIn, loggedIn }

    @Published private(set) var phase: Phase = .loggedOut
    @Published private(set) var account: XtreamAccount?
    @Published private(set) var userInfo: XtreamUserInfo?
    @Published var loginError: String?

    @Published private(set) var favorites: Set<String> = []

    // Account salvati (passaggio rapido fra più abbonamenti).
    @Published private(set) var savedAccounts: [XtreamAccount] = []

    // Guida TV (XMLTV) indicizzata per epg_channel_id.
    @Published private(set) var epg = EPGIndex()
    @Published private(set) var epgLoading = false
    private var epgTask: Task<Void, Never>?
    private var epgToken = UUID()
    /// Liste M3U: guida XMLTV indicata nella playlist (salvata nella cartella dell'account).
    private var m3uEPGURL: URL?

    // Controllo genitori.
    @Published private(set) var parentalEnabled = false
    @Published private(set) var adultUnlocked = false
    private var pinHash: String?

    // "Continua a guardare": aggiornato in memoria a ogni secondo di visione,
    // pubblicato (ridisegno delle schede) solo quando il player si chiude.
    private var resumeMeta: [String: ResumeMeta] = [:] { didSet { resumeVersion &+= 1 } }
    /// Cresce a ogni cambio della ripresa: le piattaforme rifanno «Continua a guardare» solo se serve.
    private(set) var resumeVersion = 0
    private var resumeSaveTask: Task<Void, Never>?
    @Published var preferredFormat: XtreamStreamFormat = .m3u8 {
        didSet { persistFormat(); rebuildClient() }
    }

    private(set) var client: XtreamClient?
    private var resume: [String: Double] = [:] { didSet { resumeVersion &+= 1 } }

    // Cache del catalogo (riempite una volta, condivise fra Live/Film/Serie/Cerca).
    private var liveCache: (cats: [XtreamCategory], items: [XtreamLiveStream])?
    private var vodCache: (cats: [XtreamCategory], items: [XtreamVODStream])?
    private var seriesCache: (cats: [XtreamCategory], items: [XtreamSeries])?

    // Stato degli aggiornamenti della playlist (mostrato nelle liste e in Impostazioni).
    @Published private(set) var catalogUpdated: [CatalogKind: Date] = [:]
    @Published private(set) var refreshing: Set<CatalogKind> = []
    @Published private(set) var refreshFailed: Set<CatalogKind> = []
    /// Ogni quante ore aggiornare da sola la playlist: 0 = a ogni avvio, -1 = solo a mano.
    @Published var autoRefreshHours: Int = 12 {
        didSet { defaults.set(autoRefreshHours, forKey: "autoRefreshHours") }
    }
    private var refreshedThisLaunch: Set<CatalogKind> = []
    private var inflight: [CatalogKind: Task<Void, Error>] = [:]

    private let defaults = UserDefaults.standard

    /// Vero se l'account attivo è una lista M3U (niente scadenza, catchup).
    var isM3U: Bool { account?.isM3U == true }

    init() {
        Self.current = self      // raggiungibile da Siri / Comandi Rapidi (App Intents)
        loadPersisted()
        if let data = Keychain.load(),
           let acc = try? JSONDecoder().decode(XtreamAccount.self, from: data) {
            account = acc
            client = makeClient(acc)
            if !savedAccounts.contains(where: { $0.server == acc.server && $0.username == acc.username }) {
                rememberAccount(acc)
            }
            loadCatalogDates()
            Task { await resumeLogin() }
        }
    }

    // MARK: - login

    func login(server: String, username: String, password: String) async {
        let acc = XtreamAccount(server: server.trimmingCharacters(in: .whitespacesAndNewlines),
                                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                password: password)
        await login(account: acc)
    }

    /// Accesso con una lista M3U: `url` è il link della playlist, `name` (facoltativo)
    /// il nome dell'account; se vuoto si usa il nome del server.
    func loginM3U(url: String, name: String) async {
        guard let u = M3UParser.normalizedURL(url) else {
            loginError = "Indirizzo della lista non valido: deve cominciare con http:// o https://"
            return
        }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = XtreamAccount(playlistURL: u.absoluteString, name: n.isEmpty ? (u.host ?? "Lista M3U") : n)
        await login(account: acc)
    }

    /// Accesso (Xtream o M3U). Per le liste M3U il "login" scarica e legge la playlist.
    private func login(account acc: XtreamAccount) async {
        let c = makeClient(acc)
        // Cambio/aggiunta account da dentro l'app: se fallisce si resta su quello di prima.
        let wasLoggedIn = (phase == .loggedIn && account != nil)
        phase = .loggingIn; loginError = nil
        do {
            let resp = try await c.login()
            rememberServerTimeZone(resp.serverInfo?.timezone, for: acc)
            account = acc; client = c; userInfo = resp.userInfo
            applyConnectionLimit(isM3U: acc.isM3U)
            if let data = try? JSONEncoder().encode(acc) { Keychain.save(data) }
            rememberAccount(acc)
            epg = EPGIndex(); epgTask?.cancel(); epgTask = nil; epgLoading = false; epgToken = UUID()
            resetCaches()
            loadCatalogDates()
            phase = .loggedIn
            if acc.isM3U {
                // La playlist appena scaricata va subito su disco (Canali + Film, poi le Serie),
                // senza un secondo download: il client la tiene per qualche minuto.
                Task { [weak self] in
                    _ = try? await self?.live(force: true)
                    _ = try? await self?.seriesCatalog(force: true)
                }
            }
        } catch {
            loginError = errorText(error)
            phase = wasLoggedIn ? .loggedIn : .loggedOut
        }
    }

    private func resumeLogin() async {
        guard let c = client else { return }
        if c.isM3U {
            // Nessun abbonamento da verificare: si entra subito con le liste salvate;
            // l'aggiornamento automatico riscarica la playlist quando serve.
            phase = .loggedIn
            return
        }
        phase = .loggingIn
        do {
            let resp = try await c.login()
            userInfo = resp.userInfo
            if let acc = account { rememberServerTimeZone(resp.serverInfo?.timezone, for: acc) }
            applyConnectionLimit(isM3U: c.isM3U)
            phase = .loggedIn
        } catch XtreamError.notAuthenticated {
            loginError = errorText(XtreamError.notAuthenticated)
            phase = .loggedOut
        } catch let XtreamError.subscription(s) {
            loginError = errorText(XtreamError.subscription(s))
            phase = .loggedOut
        } catch {
            // Senza rete o server giù: entra lo stesso, così le liste salvate e i
            // film scaricati restano utilizzabili offline.
            phase = .loggedIn
        }
    }

    func logout() {
        if let dir = catalogDir { try? FileManager.default.removeItem(at: dir) }
        Keychain.delete()
        epg = EPGIndex(); epgTask?.cancel(); epgTask = nil; epgLoading = false; epgToken = UUID()
        account = nil; client = nil; userInfo = nil; loginError = nil
        m3uEPGURL = nil
        M3UEpisodeStore.shared.open(nil)
        resetCaches()
        phase = .loggedOut
    }

    /// Limite di connessioni dell'abbonamento (user_info.max_connections), dopo il login.
    /// - I download non ne aprono più di quante ne ammette il server.
    /// - Con UNA sola connessione le dirette in VLC passano a MPEG-TS, se l'utente non
    ///   ha scelto un formato: dopo un .ts il server libera la connessione in ~10 s,
    ///   dopo HLS fino a ~40 s (zapping molto più rapido). AirPlay e Chromecast usano
    ///   comunque la versione .m3u8 (vedi AirPlayPlayerView.compatibleURL).
    private func applyConnectionLimit(isM3U: Bool) {
        DownloadManager.shared.setServerConnectionLimit(userInfo?.maxConnections)
        // Niente passaggio automatico al .ts con una sola connessione: con HLS (.m3u8) i
        // riquadri del multischermo riescono ad alternarsi sull'unica connessione, con il
        // .ts no (ogni riquadro tiene una connessione fissa e il server la chiude).
    }

    private func rebuildClient() {
        guard let acc = account else { return }
        // Il formato cambia solo le URL di riproduzione: le liste restano valide.
        client = makeClient(acc)
    }

    /// Client per l'account, con il fuso del server salvato all'ultimo login: un client
    /// ricreato (cambio formato) o avviato offline non perde il fuso del catchup.
    private func makeClient(_ acc: XtreamAccount) -> XtreamClient {
        let tz = defaults.string(forKey: "serverTZ.\(Self.scope(for: acc))").flatMap { TimeZone(identifier: $0) }
        return XtreamClient(account: acc, liveFormat: preferredFormat, serverTimeZone: tz)
    }

    private func rememberServerTimeZone(_ id: String?, for acc: XtreamAccount) {
        guard let id, TimeZone(identifier: id) != nil else { return }
        defaults.set(id, forKey: "serverTZ.\(Self.scope(for: acc))")
    }

    // MARK: - catalogo: memoria -> disco -> rete

    /// `force == false`: restituisce subito la copia in memoria o quella salvata sul
    /// telefono (apertura istantanea). `force == true`: riscarica dal server.
    func live(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamLiveStream]) {
        if !force {
            if let c = liveCache { return c }
            if let d: (cats: [XtreamCategory], items: [XtreamLiveStream]) = await diskLoad(.live) {
                liveCache = d; return d
            }
        }
        try await refresh(.live)
        guard let c = liveCache else { throw XtreamError.notAuthenticated }
        return c
    }

    func vod(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamVODStream]) {
        if !force {
            if let c = vodCache { return c }
            let current = m3uFilesCurrent
            if var d: (cats: [XtreamCategory], items: [XtreamVODStream]) = await diskLoad(.vod) {
                if isM3U, !current {
                    // Intanto è arrivata la lista nuova: quella appena letta è vecchia.
                    if m3uFilesCurrent { return try await vod() }
                    // Lista salvata da una versione di prima: le puntate non sono film.
                    d.cats.removeAll { $0.name.hasPrefix("Serie · ") }
                    let keep = Set(d.cats.map { $0.id })
                    d.items.removeAll { !keep.contains($0.categoryId ?? "") }
                }
                vodCache = d; return d
            }
        }
        try await refresh(.vod)
        guard let c = vodCache else { throw XtreamError.notAuthenticated }
        return c
    }

    func seriesCatalog(force: Bool = false) async throws -> (cats: [XtreamCategory], items: [XtreamSeries]) {
        if !force {
            if let c = seriesCache { return c }
            if let d: (cats: [XtreamCategory], items: [XtreamSeries]) = await diskLoad(.series) {
                seriesCache = d; return d
            }
        }
        try await refresh(.series)
        guard let c = seriesCache else { throw XtreamError.notAuthenticated }
        return c
    }

    /// Aggiorna tutte e tre le liste (Impostazioni → "Aggiorna adesso").
    func refreshAll() async {
        if isM3U {
            // Una sola playlist per Canali e Film: aggiornarne una salva anche l'altra.
            _ = try? await live(force: true)
            _ = try? await seriesCatalog(force: true)
            return
        }
        _ = try? await live(force: true)
        _ = try? await vod(force: true)
        _ = try? await seriesCatalog(force: true)
    }

    /// Vero se la lista va aggiornata secondo la preferenza "Aggiornamento automatico".
    func isStale(_ kind: CatalogKind) -> Bool {
        switch autoRefreshHours {
        case ..<0: return catalogUpdated[kind] == nil
        case 0: return !refreshedThisLaunch.contains(kind)
        default:
            guard let d = catalogUpdated[kind] else { return true }
            return Date().timeIntervalSince(d) > Double(autoRefreshHours) * 3600
        }
    }

    /// Ritorno in primo piano (l'app resta sospesa anche per giorni): le liste già
    /// aperte e scadute secondo "Aggiornamento automatico" si aggiornano in background.
    /// Le viste seguono `catalogUpdated`.
    func refreshStaleLoaded() {
        guard phase == .loggedIn, client != nil else { return }
        if liveCache != nil, isStale(.live), inflight[.live] == nil {
            Task { [weak self] in _ = try? await self?.live(force: true) }
        }
        // M3U: i film stanno nella stessa playlist, già aggiornata con i canali.
        if !isM3U, vodCache != nil, isStale(.vod), inflight[.vod] == nil {
            Task { [weak self] in _ = try? await self?.vod(force: true) }
        }
        if seriesCache != nil, isStale(.series), inflight[.series] == nil {
            Task { [weak self] in _ = try? await self?.seriesCatalog(force: true) }
        }
    }

    /// Un solo download per lista alla volta, anche se lo chiedono più schede.
    private func refresh(_ kind: CatalogKind) async throws {
        if let t = inflight[kind] { return try await t.value }
        let t = Task { @MainActor [weak self] in
            guard let self else { return }
            let acc = self.account
            switch kind {
            case .live:
                let r: (cats: [XtreamCategory], items: [XtreamLiveStream]) = try await self.networkLoad(.live)
                guard self.account == acc else { return }
                self.liveCache = r
            case .vod:
                let r: (cats: [XtreamCategory], items: [XtreamVODStream]) = try await self.networkLoad(.vod)
                guard self.account == acc else { return }
                self.vodCache = r
            case .series:
                let r: (cats: [XtreamCategory], items: [XtreamSeries]) =
                    acc?.isM3U == true ? try await self.m3uSeriesLoad() : try await self.networkLoad(.series)
                guard self.account == acc else { return }
                self.seriesCache = r
            }
        }
        inflight[kind] = t
        defer { if inflight[kind] == t { inflight[kind] = nil } }
        try await t.value
    }

    private func networkLoad<C: Decodable & Sendable, I: Decodable & Sendable>(_ kind: CatalogKind) async throws -> (cats: [C], items: [I]) {
        guard let cl = client else { throw XtreamError.notAuthenticated }
        let acc = account
        let dir = catalogDir          // cartella dell'account di PARTENZA
        refreshing.insert(kind)
        defer { refreshing.remove(kind) }
        do {
            async let a = cl.rawData(action: kind.catsAction)
            async let b = cl.rawData(action: kind.itemsAction)
            let catsData = try await a
            let itemsData = try await b
            try Task.checkCancellation()
            guard account == acc else { throw CancellationError() }
            // Decodifica e salvataggio fuori dal main thread: le liste VOD possono pesare decine di MB.
            let r = try await Task.detached(priority: .userInitiated) { () throws -> (cats: [C], items: [I]) in
                let cats: [C], items: [I]
                do {
                    cats = try JSONDecoder().decode([C].self, from: catsData)
                    items = try JSONDecoder().decode([I].self, from: itemsData)
                } catch { throw XtreamError.decoding(error) }
                M3ULinkStore.shared.register(items)   // liste M3U: link per id
                if let dir {
                    let fm = FileManager.default
                    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? catsData.write(to: dir.appendingPathComponent("\(kind.rawValue)_cats.json"), options: .atomic)
                    try? itemsData.write(to: dir.appendingPathComponent("\(kind.rawValue)_items.json"), options: .atomic)
                }
                return (cats, items)
            }.value
            guard account == acc else { throw CancellationError() }
            // Liste M3U: la lista "gemella" si salva PRIMA di annunciare l'aggiornamento.
            // Tra la data pubblicata, `return r` e la cache aggiornata in refresh() non deve
            // esserci nessuna attesa, altrimenti le viste ricaricano la cache vecchia.
            if cl.isM3U, kind != .series {
                await storeM3USibling(of: kind, client: cl, account: acc, dir: dir)
                guard account == acc else { throw CancellationError() }
            }
            catalogUpdated[kind] = Date()
            refreshedThisLaunch.insert(kind)
            refreshFailed.remove(kind)
            return r
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if account == acc { refreshFailed.insert(kind) }
            throw error
        }
    }

    /// Liste M3U: Canali e Film vengono dalla STESSA playlist. Scaricata una lista,
    /// salva anche l'altra (stessi dati, nessun nuovo download) e la guida indicata
    /// nell'intestazione, così un giro di aggiornamento scarica la playlist una volta sola.
    private func storeM3USibling(of kind: CatalogKind, client cl: XtreamClient, account acc: XtreamAccount?, dir: URL?) async {
        let other: CatalogKind = kind == .live ? .vod : .live
        let epgSource = await cl.playlistEPGURL
        guard account == acc, let dir else { return }
        let catsData = try? await cl.rawData(action: other.catsAction)
        let itemsData = try? await cl.rawData(action: other.itemsAction)
        guard account == acc else { return }
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let epgFile = dir.appendingPathComponent("m3u_epg.txt")
            if let epgSource {
                try? Data(epgSource.absoluteString.utf8).write(to: epgFile, options: .atomic)
            } else {
                try? fm.removeItem(at: epgFile)
            }
            if let catsData, let itemsData {
                try? catsData.write(to: dir.appendingPathComponent("\(other.rawValue)_cats.json"), options: .atomic)
                try? itemsData.write(to: dir.appendingPathComponent("\(other.rawValue)_items.json"), options: .atomic)
            }
        }.value
        guard account == acc else { return }
        if m3uEPGURL != epgSource {
            // La playlist indica un'altra guida: quella salvata non vale più.
            m3uEPGURL = epgSource
            epg = EPGIndex(); epgTask?.cancel(); epgTask = nil; epgLoading = false; epgToken = UUID()
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("epg.json"))
        }
        guard catsData != nil, itemsData != nil else { return }
        // Da qui Canali e Film su disco sono quelli nuovi, senza puntate fra i film.
        try? Data(Self.m3uFormat.utf8).write(to: dir.appendingPathComponent("m3u_format.txt"), options: .atomic)
        guard inflight[other] == nil else { return }
        // L'altra lista è cambiata su disco: la scheda la rilegge (onChange della data).
        if other == .live { liveCache = nil } else { vodCache = nil }
        catalogUpdated[other] = Date()
        refreshedThisLaunch.insert(other)
        refreshFailed.remove(other)
    }

    // MARK: serie delle liste M3U

    private static let m3uFormat = "2"
    /// Falso per le liste salvate dalle versioni che mettevano ogni puntata tra i film: si riscaricano subito.
    private var m3uFilesCurrent: Bool {
        guard let dir = catalogDir else { return false }
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("m3u_format.txt").path)
    }

    /// Serie, stagioni e puntate di una lista M3U (dal pannello o ricostruite dalla playlist).
    private func m3uSeriesLoad() async throws -> (cats: [XtreamCategory], items: [XtreamSeries]) {
        guard let cl = client else { throw XtreamError.notAuthenticated }
        let acc = account, dir = catalogDir
        let archive = dir?.appendingPathComponent("series_episodes.dat")
        let hasArchive = archive.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        // Serie già salvate dal pannello (nessun archivio): un suo errore non le sostituisce, gli id sarebbero altri.
        let fromServer = fileDate(.series) != nil && !hasArchive
        refreshing.insert(.series)
        defer { refreshing.remove(.series) }
        do {
            let raw = try await cl.m3uSeries(onlyServer: fromServer)
            try Task.checkCancellation()
            guard account == acc else { throw CancellationError() }
            // Dalla playlist al pannello: gli id cambiano, quelli usati finora si traducono prima di togliere l'archivio.
            let rebuilt = hasArchive && raw.episodes == nil ? await rebuiltIDs(dir) : nil
            let r = try await Task.detached(priority: .userInitiated) { () throws -> (cats: [XtreamCategory], items: [XtreamSeries]) in
                let cats: [XtreamCategory], items: [XtreamSeries]
                do {
                    cats = try JSONDecoder().decode([XtreamCategory].self, from: raw.categories)
                    items = try JSONDecoder().decode([XtreamSeries].self, from: raw.series)
                } catch { throw XtreamError.decoding(error) }
                if let dir, let archive {
                    let fm = FileManager.default
                    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    // L'archivio per primo: senza, le schede delle serie ricostruite resterebbero vuote.
                    if let e = raw.episodes { try e.write(to: archive, options: .atomic) } else { try? fm.removeItem(at: archive) }
                    try? raw.categories.write(to: dir.appendingPathComponent("series_cats.json"), options: .atomic)
                    try? raw.series.write(to: dir.appendingPathComponent("series_items.json"), options: .atomic)
                }
                return (cats, items)
            }.value
            guard account == acc else { throw CancellationError() }
            M3UEpisodeStore.shared.open(archive)
            let old = await oldM3U?.value
            guard account == acc else { throw CancellationError() }
            let names = SeriesNames(cats: r.cats, items: r.items)
            if let old { adopt(old, names, cats: r.cats, fromServer: raw.episodes == nil, dir: dir) }
            if let rebuilt { adopt(rebuilt, names, cats: r.cats) }
            catalogUpdated[.series] = Date()
            refreshedThisLaunch.insert(.series)
            refreshFailed.remove(.series)
            return r
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if account == acc { refreshFailed.insert(.series) }
            throw error
        }
    }

    /// Trova una serie dal nome: prima nella stessa cartella, altrimenti solo se quel nome è di una serie sola.
    private struct SeriesNames {
        private var inFolder: [String: XtreamSeries] = [:]
        private var byName: [String: [XtreamSeries]] = [:]
        init(cats: [XtreamCategory], items: [XtreamSeries]) {
            let names = Dictionary(cats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            for s in items {
                let k = M3UParser.seriesKey(s.name), f = Self.folder(names[s.categoryId ?? ""] ?? "") + "|" + k
                if inFolder[f] == nil { inFolder[f] = s }
                byName[k, default: []].append(s)
            }
        }
        static func folder(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        func find(_ name: String, folder: String) -> XtreamSeries? {
            let k = M3UParser.seriesKey(name)
            if let s = inFolder[Self.folder(folder) + "|" + k] { return s }
            return byName[k].flatMap { $0.count == 1 ? $0[0] : nil }
        }
    }

    /// Quello che le versioni di prima trattavano da film: puntate iniziate, scaricate o fra i preferiti,
    /// e le cartelle di serie nascoste a mano.
    private struct OldM3U: Codable, Sendable {
        struct Episode: Codable, Sendable { let id: String, name: String, url: String, folder: String }
        var episodes: [Episode] = []
        var hidden: [String] = []
    }
    private var oldM3U: Task<OldM3U?, Never>?

    /// Lo legge dalla vecchia lista dei film prima che la nuova la sostituisca, e lo tiene da parte finché serve.
    private func collectOldM3U() {
        oldM3U = nil
        guard isM3U, let dir = catalogDir else { return }
        let file = dir.appendingPathComponent("m3u_old.json"), current = m3uFilesCurrent
        let used = Array(resumeMeta.keys) + Array(favorites) + DownloadManager.shared.items.map { $0.id }
        let wanted = Set(used.filter { $0.hasPrefix("movie:m") }.map { String($0.dropFirst(6)) })
        let hidden = userHiddenCats[.vod] ?? []
        oldM3U = Task.detached(priority: .userInitiated) {
            if let d = try? Data(contentsOf: file), let o = try? JSONDecoder().decode(OldM3U.self, from: d) { return o }
            let mark = "Serie · "
            guard !current, !wanted.isEmpty || !hidden.isEmpty,
                  let c = try? Data(contentsOf: dir.appendingPathComponent("vod_cats.json")),
                  let cats = try? JSONDecoder().decode([XtreamCategory].self, from: c) else { return nil }
            let names = Dictionary(cats.map { ($0.id, $0.name.replacingOccurrences(of: mark, with: "")) }, uniquingKeysWith: { a, _ in a })
            var out = OldM3U()
            out.hidden = cats.filter { hidden.contains($0.id) && $0.name.hasPrefix(mark) }.map { String($0.name.dropFirst(mark.count)) }
            if !wanted.isEmpty, let d = try? Data(contentsOf: dir.appendingPathComponent("vod_items.json")),
               let list = try? JSONDecoder().decode([XtreamVODStream].self, from: d) {
                out.episodes = list.compactMap { m in
                    guard wanted.contains(m.streamId), let u = m.m3uURL, M3UParser.isEpisode(name: m.name, url: u) else { return nil }
                    return OldM3U.Episode(id: m.streamId, name: m.name, url: u, folder: names[m.categoryId ?? ""] ?? "")
                }
            }
            guard !out.episodes.isEmpty || !out.hidden.isEmpty else { return nil }
            if let d = try? JSONEncoder().encode(out) { try? d.write(to: file, options: .atomic) }
            return out
        }
    }

    /// Porta ripresa, preferiti, download e cartelle nascoste di quelle puntate sulla loro serie.
    private func adopt(_ old: OldM3U, _ names: SeriesNames, cats: [XtreamCategory], fromServer: Bool, dir: URL?) {
        oldM3U = nil
        var notes: [(key: String, ref: EpRef)] = []
        for e in old.episodes {
            let from = "movie:\(e.id)"
            let code = M3UEpisodeName.parse(e.name, loose: true)
            let s = names.find(code?.series ?? e.name, folder: e.folder)
            if let s { moveFavorite(from, to: "series:\(s.seriesId)") }
            let ref = s.flatMap { s in
                code.map { EpRef(seriesID: s.seriesId, seriesName: s.name, season: $0.season, number: $0.number,
                                 name: $0.title, minutes: nil, image: nil, next: nil) }
            }
            // Un file già scaricato tiene il suo nome (e la sua ripresa), ma si sa di che serie è.
            if DownloadManager.shared.item(id: from) != nil {
                if let ref { notes.append((key: from, ref: ref)) }
                continue
            }
            guard let id = fromServer ? M3UParser.panelID(e.url, kind: "series") : e.id else { continue }
            moveResume(from, to: "ep:\(id)")
            if let ref { notes.append((key: "ep:\(id)", ref: ref)) }
        }
        hideFolders(old.hidden, in: cats)
        if !notes.isEmpty { PlatformStore.shared.note(notes) }
        commitResume()
        if let dir { try? FileManager.default.removeItem(at: dir.appendingPathComponent("m3u_old.json")) }
    }

    /// Id delle serie e delle puntate ricostruite dalla playlist che l'utente ha usato.
    private struct RebuiltIDs: Sendable {
        var episodes: [String: String] = [:]                       // "ep:m…" → "ep:123"
        var series: [String: (name: String, folder: String)] = [:] // "s…" → nome e cartella
        var hidden: [String] = []                                  // cartelle nascoste a mano
    }
    private func rebuiltIDs(_ dir: URL?) async -> RebuiltIDs? {
        guard let dir else { return nil }
        let used = Array(resumeMeta.keys) + DownloadManager.shared.items.map { $0.id }
        let keys = Set(used.filter { $0.hasPrefix("ep:m") }), hidden = userHiddenCats[.series] ?? []
        return await Task.detached(priority: .userInitiated) {
            var out = RebuiltIDs()
            for k in keys {
                if let u = M3UEpisodeStore.shared.url(for: String(k.dropFirst(3))),
                   let id = M3UParser.panelID(u.absoluteString, kind: "series") { out.episodes[k] = "ep:\(id)" }
            }
            guard let c = try? Data(contentsOf: dir.appendingPathComponent("series_cats.json")),
                  let i = try? Data(contentsOf: dir.appendingPathComponent("series_items.json")),
                  let cats = try? JSONDecoder().decode([XtreamCategory].self, from: c),
                  let items = try? JSONDecoder().decode([XtreamSeries].self, from: i) else { return out }
            let names = Dictionary(cats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            out.hidden = cats.filter { hidden.contains($0.id) }.map { $0.name }
            for s in items { out.series[s.seriesId] = (name: s.name, folder: names[s.categoryId ?? ""] ?? "") }
            return out
        }.value
    }
    private func adopt(_ ids: RebuiltIDs, _ names: SeriesNames, cats: [XtreamCategory]) {
        PlatformStore.shared.note([])       // carica le puntate note di questo account, se nessuno l'ha ancora fatto
        hideFolders(ids.hidden, in: cats)
        func new(_ id: String) -> String? { ids.series[id].flatMap { names.find($0.name, folder: $0.folder)?.seriesId } }
        for f in favorites where f.hasPrefix("series:s") {
            if let id = new(String(f.dropFirst(7))) { moveFavorite(f, to: "series:\(id)") }
        }
        var notes: [(key: String, ref: EpRef)] = []
        for (from, to) in ids.episodes {
            let file = DownloadManager.shared.item(id: from) != nil
            if var ref = PlatformStore.shared.ref(from), let id = new(ref.seriesID) {
                ref.seriesID = id
                ref.next = ref.next.flatMap { ids.episodes[$0] }
                notes.append((key: file ? from : to, ref: ref))
            }
            if !file { moveResume(from, to: to) }
        }
        if !notes.isEmpty { PlatformStore.shared.note(notes) }
        commitResume()
    }

    private func hideFolders(_ list: [String], in cats: [XtreamCategory]) {
        let hidden = Set(list.map { SeriesNames.folder($0) })
        for c in cats where hidden.contains(SeriesNames.folder(c.name)) { setCategory(c.id, hidden: true, kind: .series) }
    }
    private func moveFavorite(_ from: String, to: String) {
        guard favorites.contains(from) else { return }
        favorites.remove(from)
        favorites.insert(to)
        defaults.set(Array(favorites), forKey: "favorites")
    }
    private func moveResume(_ from: String, to: String) {
        guard var m = resumeMeta[from] else { return }
        m.kind = "ep"
        if resumeMeta[to] == nil { resumeMeta[to] = m; resume[to] = resume[from] }
        resumeMeta[from] = nil; resume[from] = nil
        movedKeys[from] = to
    }

    private func diskLoad<C: Decodable & Sendable, I: Decodable & Sendable>(_ kind: CatalogKind) async -> (cats: [C], items: [I])? {
        guard let dir = catalogDir else { return nil }
        let acc = account
        // Liste M3U: una lista vuota su disco (playlist con soli canali o soli film) è valida.
        let allowEmpty = isM3U
        let r = await Task.detached(priority: .userInitiated) { () -> (cats: [C], items: [I])? in
            guard let cd = try? Data(contentsOf: dir.appendingPathComponent("\(kind.rawValue)_cats.json")),
                  let id = try? Data(contentsOf: dir.appendingPathComponent("\(kind.rawValue)_items.json")),
                  let cats = try? JSONDecoder().decode([C].self, from: cd),
                  let items = try? JSONDecoder().decode([I].self, from: id),
                  allowEmpty || !items.isEmpty
            else { return nil }
            M3ULinkStore.shared.register(items)   // liste M3U: link per id
            return (cats, items)
        }.value
        guard account == acc else { return nil }   // account cambiato durante la lettura: scarta
        if r != nil, catalogUpdated[kind] == nil { catalogUpdated[kind] = fileDate(kind) }
        return r
    }

    /// Cartella della cache per QUESTO account (server+utente, senza password).
    private var catalogDir: URL? {
        guard let acc = account else { return nil }
        let raw = Data("\(acc.server.lowercased())|\(acc.username)".utf8)
        let key = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined().prefix(16)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Catalog/\(key)", isDirectory: true)
    }

    private func fileDate(_ kind: CatalogKind) -> Date? {
        guard let dir = catalogDir else { return nil }
        // Liste M3U salvate dalle versioni di prima (puntate fra i film): valgono come mai aggiornate.
        if isM3U, kind != .series, !m3uFilesCurrent { return nil }
        let f = dir.appendingPathComponent("\(kind.rawValue)_items.json")
        return (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date
    }

    private func loadCatalogDates() {
        catalogUpdated = [:]
        for k in CatalogKind.allCases { if let d = fileDate(k) { catalogUpdated[k] = d } }
        loadM3UEPGSource()
        M3UEpisodeStore.shared.open(isM3U ? catalogDir?.appendingPathComponent("series_episodes.dat") : nil)
        reloadAccountLists()     // recenti e categorie personalizzate dell'account attivo
        collectOldM3U()
    }

    /// Liste M3U: la guida indicata dalla playlist (salvata all'ultimo aggiornamento).
    private func loadM3UEPGSource() {
        m3uEPGURL = nil
        guard isM3U, let dir = catalogDir,
              let d = try? Data(contentsOf: dir.appendingPathComponent("m3u_epg.txt")),
              let s = String(data: d, encoding: .utf8) else { return }
        m3uEPGURL = URL(string: s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func resetCaches() {
        liveCache = nil; vodCache = nil; seriesCache = nil
        refreshedThisLaunch = []; refreshFailed = []
        // Download di liste ancora in corso per l'account precedente: annullali.
        inflight.values.forEach { $0.cancel() }
        inflight = [:]
        refreshing = []
    }

    // MARK: - preferiti

    func favKey(_ kind: String, _ id: String) -> String { "\(kind):\(id)" }
    func isFavorite(_ kind: String, _ id: String) -> Bool { favorites.contains(favKey(kind, id)) }
    func toggleFavorite(_ kind: String, _ id: String) {
        let k = favKey(kind, id)
        if favorites.contains(k) { favorites.remove(k) } else { favorites.insert(k) }
        defaults.set(Array(favorites), forKey: "favorites")
    }

    // MARK: - ripresa visione (secondi)

    /// Chiavi cambiate mentre l'app è aperta: un lettore già partito continua a usare quella vecchia.
    private var movedKeys: [String: String] = [:]

    func resumePosition(_ id: String) -> Double {
        let id = movedKeys[id] ?? id
        if let m = resumeMeta[id], !isMine(id, m) { return 0 }
        return resume[id] ?? 0
    }
    /// Dati di ripresa di un film o di una puntata (nil se mai aperto). Usato dalle piattaforme.
    func resumeInfo(_ id: String) -> ResumeMeta? { resumeMeta[id].flatMap { isMine(id, $0) ? $0 : nil } }
    /// Solo di questo server: le piattaforme cercano il titolo nel suo catalogo.
    var resumeEntries: [String: ResumeMeta] {
        let here = resumeScope
        return resumeMeta.filter { $0.value.scope == nil || $0.value.scope == here }
    }
    /// Server del video che partirebbe con questo id: quello del file scaricato, se c'è, altrimenti quello attivo.
    private func owner(_ id: String) -> String? {
        if DownloadManager.shared.localURL(for: id) != nil, let s = DownloadManager.shared.item(id: id)?.scope { return s }
        return resumeScope
    }
    private func isMine(_ id: String, _ m: ResumeMeta) -> Bool {
        m.scope == nil || m.scope == owner(id)
    }
    /// Gli id dei video valgono per il server: cambiando utente sullo stesso server la ripresa resta.
    var resumeScope: String? {
        guard let acc = account else { return nil }
        if let m = serverMemo, m.raw == acc.server { return m.scope }
        let s = Self.serverScope(of: acc)
        serverMemo = (raw: acc.server, scope: s)
        return s
    }
    /// Impronta del server, uguale comunque sia scritto l'indirizzo ("host:80", "http://host:80/").
    private static func serverScope(of acc: XtreamAccount) -> String {
        fingerprint(XtreamClient(account: acc).baseURL)
    }
    static func fingerprint(_ base: String) -> String {
        String(SHA256.hash(data: Data(base.lowercased().utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }
    private var serverMemo: (raw: String, scope: String)?

    /// Chiamata a ogni avanzamento del player: aggiorna in memoria, salva su disco
    /// al massimo ogni pochi secondi (niente ridisegni durante la visione).
    func setResume(_ id: String, seconds: Double, duration: Double = 0) {
        let id = movedKeys[id] ?? id
        if seconds < 5 { resume[id] = nil } else { resume[id] = seconds }
        if var m = resumeMeta[id] {
            m.seconds = seconds
            if duration > 0 { m.duration = duration }
            m.updatedAt = Date()
            // La spunta "visto" resta finché non se ne rivedono almeno 30 secondi.
            if seconds >= 30 { m.seen = m.duration > 0 && seconds >= m.duration * 0.95 }
            resumeMeta[id] = m
        }
        scheduleResumeSave()
    }

    /// Finito: niente ripresa e spunta "visto". `duration` 0 = quella già nota.
    func markWatched(_ id: String, duration: Double) {
        let id = movedKeys[id] ?? id
        resume[id] = nil
        if var m = resumeMeta[id] {
            m.seconds = 0
            if duration > 0 { m.duration = duration }
            m.seen = true
            m.updatedAt = Date()
            resumeMeta[id] = m
        }
        scheduleResumeSave()
    }

    /// Prima di aprire il player per un film/episodio: titolo e locandina per la fila.
    func noteWatching(_ id: String, title: String, poster: String?, kind: String, ext: String?) {
        let kind = movedKeys[id] == nil ? kind : "ep"
        let id = movedKeys[id] ?? id
        // Stesso id ma di un altro server: è un altro video.
        if let old = resumeMeta[id], !isMine(id, old) { resume[id] = nil; resumeMeta[id] = nil }
        var m = resumeMeta[id] ?? ResumeMeta(title: title, poster: poster, kind: kind, ext: ext)
        if m.seen == nil { m.seen = isWatched(id) }
        m.scope = owner(id)
        m.title = title
        if let poster, !poster.isEmpty { m.poster = poster }
        m.kind = kind
        if let ext, !ext.isEmpty { m.ext = ext }
        m.seconds = resume[id] ?? 0
        m.updatedAt = Date()
        resumeMeta[id] = m
        scheduleResumeSave()
    }

    /// Chiamata alla chiusura del player: salva e aggiorna le schede.
    func commitResume() {
        resumeSaveTask?.cancel(); resumeSaveTask = nil
        persistResume()
        objectWillChange.send()
    }

    func forgetResume(_ id: String) {
        resume[id] = nil; resumeMeta[id] = nil
        commitResume()
    }

    /// Film/episodi iniziati e non finiti, dal più recente.
    func continueWatching(kind: String) -> [(key: String, meta: ResumeMeta)] {
        resumeMeta
            .filter { k, m in
                m.kind == kind && isMine(k, m) && (resume[k] ?? 0) >= 30 &&
                (m.duration <= 0 || m.seconds < m.duration * 0.95)
            }
            .sorted { $0.value.updatedAt > $1.value.updatedAt }
            .prefix(15)
            .map { (key: $0.key, meta: $0.value) }
    }

    /// Film/episodio guardato fino in fondo (o quasi): a fine visione il player
    /// azzera la ripresa lasciando la durata. Serve a "Elimina tutti i guardati".
    func isWatched(_ id: String) -> Bool {
        guard let m = resumeMeta[id], m.duration > 0, isMine(id, m) else { return false }
        let pos = resume[id] ?? 0
        if let seen = m.seen { return pos >= m.duration * 0.95 || (seen && pos < 30) }
        return pos < 5 ? m.seconds <= 0 : pos >= m.duration * 0.95
    }

    private func scheduleResumeSave() {
        guard resumeSaveTask == nil else { return }
        resumeSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.persistResume()
            self.resumeSaveTask = nil
        }
    }

    private func persistResume() {
        defaults.set(resume, forKey: "resume")
        // Tiene le ultime 400 voci: servono anche alle spunte "vista" delle puntate.
        if resumeMeta.count > 400 {
            let keep = resumeMeta.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(400)
            resumeMeta = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if let d = try? JSONEncoder().encode(resumeMeta) { defaults.set(d, forKey: "resumeMeta") }
    }

    // MARK: - guida TV (XMLTV)

    /// Ultimo tentativo di scaricare la guida, per account (vedi `ensureEPG`).
    private var epgLastAttempt: [String: Date] = [:]

    /// Scarica e indicizza la guida (una volta ogni 6 ore; prima prova la copia salvata).
    func ensureEPG(force: Bool = false) {
        // Xtream: xmltv.php del server. Liste M3U: url-tvg della playlist (se manca, niente guida).
        guard epgTask == nil, let cl = client, let dir = catalogDir,
              let xml = cl.isM3U ? m3uEPGURL : cl.xmltvURL else { return }
        if !force, !epg.isEmpty, Date().timeIntervalSince(epg.builtAt) < 6 * 3600 { return }
        // Guida vuota o errore del server: non si riscarica tutto l'XMLTV a ogni apertura
        // di una scheda; si riprova dopo un'ora (o a mano).
        let scope = listScope
        if !force, epg.isEmpty, let t = epgLastAttempt[scope], Date().timeIntervalSince(t) < 3600 { return }
        let ids = Set((liveCache?.items ?? []).compactMap { $0.epgChannelId?.lowercased() }.filter { !$0.isEmpty })
        guard !ids.isEmpty else { return }
        epgLastAttempt[scope] = Date()
        epgLoading = true
        let file = dir.appendingPathComponent("epg.json")
        let token = UUID()
        epgToken = token
        epgTask = Task { [weak self] in
            defer {
                // solo se nel frattempo non è partito un altro download (cambio account)
                if self?.epgToken == token { self?.epgLoading = false; self?.epgTask = nil }
            }
            if !force, self?.epg.isEmpty == true {
                let cached = await Task.detached(priority: .utility) { () -> EPGIndex? in
                    guard let d = try? Data(contentsOf: file) else { return nil }
                    return try? JSONDecoder().decode(EPGIndex.self, from: d)
                }.value
                if let cached, !cached.isEmpty, !Task.isCancelled {
                    self?.epg = cached
                    if Date().timeIntervalSince(cached.builtAt) < 6 * 3600 { return }
                }
            }
            let tz = await cl.serverTimeZone
            do {
                let (tmp, resp) = try await URLSession.shared.download(from: xml)
                if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    try? FileManager.default.removeItem(at: tmp)
                    return
                }
                let raw = dir.appendingPathComponent("epg_raw.xml")
                let fm = FileManager.default
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? fm.removeItem(at: raw)
                try fm.moveItem(at: tmp, to: raw)
                let now = Date()
                let idx = await Task.detached(priority: .utility) { () -> EPGIndex in
                    // Le guide delle liste M3U sono spesso .xml.gz: prima si decomprimono.
                    var source = raw
                    let plain = dir.appendingPathComponent("epg_raw_plain.xml")
                    if GzipFile.isGzip(raw), GzipFile.decompress(raw, to: plain) { source = plain }
                    let i = XMLTVParser.parse(fileURL: source, channelIds: ids,
                                              from: now.addingTimeInterval(-6 * 3600),
                                              to: now.addingTimeInterval(48 * 3600),
                                              serverTimeZone: tz)
                    try? FileManager.default.removeItem(at: raw)
                    try? FileManager.default.removeItem(at: plain)
                    if !i.isEmpty, let d = try? JSONEncoder().encode(i) {
                        try? d.write(to: file, options: .atomic)
                    }
                    return i
                }.value
                if !idx.isEmpty, !Task.isCancelled, self?.epgToken == token { self?.epg = idx }
            } catch {
                // senza guida l'app funziona lo stesso
            }
        }
    }

    // MARK: - controllo genitori

    private static let adultWords = ["xxx", "adult", "adulti", "18+", "+18", "porn", "porno", "sex",
                                     "erotic", "erotico", "eroti", "hustler", "playboy", "brazzers",
                                     "for adults", "hot club", "privé", "prive"]

    func isAdultCategory(_ c: XtreamCategory) -> Bool {
        let n = c.name.lowercased()
        return Self.adultWords.contains { n.contains($0) }
    }

    /// Id delle categorie da nascondere adesso (vuoto se il blocco è spento o sbloccato).
    func hiddenCategoryIDs(_ cats: [XtreamCategory]) -> Set<String> {
        guard parentalEnabled && !adultUnlocked else { return [] }
        return Set(cats.filter(isAdultCategory).map(\.id))
    }

    func enableParental(pin: String) {
        pinHash = Self.hash(pin)
        defaults.set(pinHash, forKey: "parentalPIN")
        parentalEnabled = true; adultUnlocked = false
        defaults.set(true, forKey: "parentalEnabled")
    }

    func disableParental(pin: String) -> Bool {
        guard Self.hash(pin) == pinHash else { return false }
        parentalEnabled = false; adultUnlocked = false
        defaults.set(false, forKey: "parentalEnabled")
        return true
    }

    func unlockAdult(pin: String) -> Bool {
        guard Self.hash(pin) == pinHash else { return false }
        adultUnlocked = true
        return true
    }

    func lockAdult() { adultUnlocked = false }

    private static func hash(_ pin: String) -> String {
        SHA256.hash(data: Data(("tecno-pin|" + pin).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - più account

    func switchAccount(_ acc: XtreamAccount) async {
        await login(account: acc)   // Xtream o lista M3U, com'era stato salvato
    }

    func removeAccount(_ acc: XtreamAccount) {
        savedAccounts.removeAll { $0.server == acc.server && $0.username == acc.username }
        persistAccounts()
        let raw = Data("\(acc.server.lowercased())|\(acc.username)".utf8)
        let key = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined().prefix(16)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("Catalog/\(key)", isDirectory: true))
        // Tutto il resto salvato per lo stesso account: promemoria, canali recenti, categorie.
        let scope = String(key)
        let rm = ReminderManager.shared
        for r in Array(rm.reminders.values) where r.scope == scope {
            rm.cancel(scope: r.scope, streamId: r.streamId, start: r.start)
        }
        defaults.removeObject(forKey: "recentChannels.\(scope)")
        for k in CatalogKind.allCases {
            defaults.removeObject(forKey: "hiddenCats.\(scope).\(k.rawValue)")
            defaults.removeObject(forKey: "catOrder.\(scope).\(k.rawValue)")
        }
        for n in ["likes", "listOrder"] { defaults.removeObject(forKey: "pf.\(n).\(scope)") }
        // Puntate viste: valgono per il server, si tolgono solo con il suo ultimo account.
        let server = Self.serverScope(of: acc)
        if !savedAccounts.contains(where: { Self.serverScope(of: $0) == server }) {
            for n in ["episodes", "dismissed"] { defaults.removeObject(forKey: "pf.\(n).\(server)") }
        }
    }

    private func rememberAccount(_ acc: XtreamAccount) {
        savedAccounts.removeAll { $0.server == acc.server && $0.username == acc.username }
        savedAccounts.insert(acc, at: 0)
        persistAccounts()
    }

    private func persistAccounts() {
        if let d = try? JSONEncoder().encode(savedAccounts) { Keychain.save(d, key: "xtream.accounts") }
    }

    // MARK: - liste personali per account (canali recenti, categorie nascoste e ordinate)

    /// Canali aperti di recente (dal più recente, max 20), salvati per account.
    @Published private(set) var recentChannelIDs: [String] = []
    /// Categorie nascoste a mano dall'utente, per tipo di lista.
    @Published private(set) var userHiddenCats: [CatalogKind: Set<String>] = [:]
    /// Ordine personalizzato delle categorie (id), per tipo di lista. Assente = ordine del fornitore.
    @Published private(set) var categoryOrder: [CatalogKind: [String]] = [:]
    /// Canale da aprire nella scheda Live TV (tocco su un promemoria).
    @Published var pendingLiveStreamID: String?
    /// Canale in diretta a schermo intero in questo momento (non @Published: nessun ridisegno).
    /// Watch, widget, Siri e promemoria che chiedono proprio questo canale non chiudono e
    /// riaprono il player: con una sola connessione la riapertura riceverebbe 403.
    var playingLiveStreamID: String?

    private static let maxRecentChannels = 20

    /// Chiave dell'account attivo (server+utente, senza password): la stessa della cache del catalogo.
    var listScope: String {
        guard let acc = account else { return "nessuno" }
        // Si legge di continuo (ripresa, liste): l'impronta si calcola una volta per account.
        let raw = "\(acc.server)|\(acc.username)"
        if let m = scopeMemo, m.raw == raw { return m.scope }
        let s = Self.scope(for: acc)
        scopeMemo = (raw: raw, scope: s)
        return s
    }
    private var scopeMemo: (raw: String, scope: String)?

    static func scope(for acc: XtreamAccount) -> String {
        let raw = Data("\(acc.server.lowercased())|\(acc.username)".utf8)
        return String(SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    private var recentKey: String { "recentChannels.\(listScope)" }
    private func hiddenKey(_ kind: CatalogKind) -> String { "hiddenCats.\(listScope).\(kind.rawValue)" }
    private func orderKey(_ kind: CatalogKind) -> String { "catOrder.\(listScope).\(kind.rawValue)" }

    /// Ricarica recenti e categorie personalizzate quando cambia l'account.
    private func reloadAccountLists() {
        recentChannelIDs = defaults.stringArray(forKey: recentKey) ?? []
        var hidden: [CatalogKind: Set<String>] = [:]
        var order: [CatalogKind: [String]] = [:]
        for k in CatalogKind.allCases {
            let h = defaults.stringArray(forKey: hiddenKey(k)) ?? []
            if !h.isEmpty { hidden[k] = Set(h) }
            let o = defaults.stringArray(forKey: orderKey(k)) ?? []
            if !o.isEmpty { order[k] = o }
        }
        userHiddenCats = hidden
        categoryOrder = order
    }

    /// Da chiamare quando parte un canale: lo porta in cima ai "Visti di recente".
    func noteRecentChannel(_ streamId: String) {
        guard !streamId.isEmpty else { return }
        var list = recentChannelIDs.filter { $0 != streamId }
        list.insert(streamId, at: 0)
        if list.count > Self.maxRecentChannels { list = Array(list.prefix(Self.maxRecentChannels)) }
        guard list != recentChannelIDs else { return }
        recentChannelIDs = list
        defaults.set(list, forKey: recentKey)
    }

    func removeRecentChannel(_ streamId: String) {
        guard recentChannelIDs.contains(streamId) else { return }
        recentChannelIDs.removeAll { $0 == streamId }
        defaults.set(recentChannelIDs, forKey: recentKey)
    }

    /// Categorie da escludere adesso: quelle nascoste dal controllo genitori
    /// più quelle nascoste a mano dall'utente.
    func excludedCategoryIDs(_ cats: [XtreamCategory], kind: CatalogKind) -> Set<String> {
        hiddenCategoryIDs(cats).union(userHiddenCats[kind] ?? [])
    }

    func isCategoryUserHidden(_ id: String, kind: CatalogKind) -> Bool {
        userHiddenCats[kind]?.contains(id) ?? false
    }

    func setCategory(_ id: String, hidden: Bool, kind: CatalogKind) {
        var set = userHiddenCats[kind] ?? []
        if hidden { set.insert(id) } else { set.remove(id) }
        userHiddenCats[kind] = set.isEmpty ? nil : set
        if set.isEmpty { defaults.removeObject(forKey: hiddenKey(kind)) }
        else { defaults.set(Array(set), forKey: hiddenKey(kind)) }
    }

    /// "Mostra tutte": nessuna categoria nascosta a mano.
    func showAllCategories(_ kind: CatalogKind) {
        userHiddenCats[kind] = nil
        defaults.removeObject(forKey: hiddenKey(kind))
    }

    /// Categorie nell'ordine scelto dall'utente; quelle nuove (mai riordinate)
    /// restano in fondo nell'ordine del fornitore.
    func orderedCategories(_ cats: [XtreamCategory], kind: CatalogKind) -> [XtreamCategory] {
        guard let order = categoryOrder[kind], !order.isEmpty else { return cats }
        let pos = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return cats.enumerated()
            .sorted { a, b in
                let pa = pos[a.element.id] ?? Int.max
                let pb = pos[b.element.id] ?? Int.max
                return pa != pb ? pa < pb : a.offset < b.offset
            }
            .map { $0.element }
    }

    /// Salva il nuovo ordine delle categorie mostrate (`shownIDs`); quelle non mostrate
    /// (es. bloccate dal controllo genitori) mantengono la loro posizione.
    func setCategoryOrder(shownIDs: [String], allCategories: [XtreamCategory], kind: CatalogKind) {
        let full = orderedCategories(allCategories, kind: kind).map { $0.id }
        let shown = Set(shownIDs)
        var it = shownIDs.makeIterator()
        var merged = full.map { shown.contains($0) ? (it.next() ?? $0) : $0 }
        // Id mostrati ma assenti dalla lista completa (non dovrebbe succedere): in coda.
        while let extra = it.next() { merged.append(extra) }
        categoryOrder[kind] = merged
        defaults.set(merged, forKey: orderKey(kind))
    }

    /// "Ripristina ordine": torna all'ordine del fornitore.
    func resetCategoryOrder(_ kind: CatalogKind) {
        categoryOrder[kind] = nil
        defaults.removeObject(forKey: orderKey(kind))
    }

    // MARK: - ripristino da backup (BackupService)

    /// Rilegge da UserDefaults e Portachiavi ciò che un backup ha appena ripristinato:
    /// preferiti, ripresa visione, controllo genitori, formato, account salvati,
    /// canali recenti e categorie dell'account attivo.
    func reloadAfterRestore() {
        resumeSaveTask?.cancel(); resumeSaveTask = nil
        resume = [:]; resumeMeta = [:]
        if defaults.object(forKey: "autoRefreshHours") == nil, autoRefreshHours != 12 { autoRefreshHours = 12 }
        if defaults.string(forKey: "liveFormat") == nil, preferredFormat != .m3u8 { preferredFormat = .m3u8 }
        loadPersisted()
        adultUnlocked = false
        reloadAccountLists()
        PlatformStore.shared.reloadSaved()
        objectWillChange.send()
    }
    // MARK: - Siri, Comandi Rapidi e link tecno:// (deep link)

    /// Scheda da aprire (tecno://tab/…): "live", "film", "serie", "cerca", "download", "guida".
    @Published var pendingTab: String?
    /// Testo da cercare nella scheda Cerca (tecno://cerca?q=…, "Cerca in Tecno").
    @Published var pendingSearch: String?
    /// Apri la Guida TV sopra la scheda Live TV ("Apri la guida", widget).
    @Published var pendingOpenGuide = false
    /// Cartella da mostrare in Live TV ("Riguarda" dalla Home). Si azzera appena usata.
    @Published var pendingLiveCategory: String?
    /// L'istanza attiva (una sola, creata dall'App): la usano gli App Intents.
    static weak var current: AppState?

    // MARK: - persistenza

    private func loadPersisted() {
        if defaults.object(forKey: "autoRefreshHours") != nil {
            autoRefreshHours = defaults.integer(forKey: "autoRefreshHours")
        }
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        resume = (defaults.dictionary(forKey: "resume") as? [String: Double]) ?? [:]
        if let d = defaults.data(forKey: "resumeMeta"),
           let m = try? JSONDecoder().decode([String: ResumeMeta].self, from: d) { resumeMeta = m }
        parentalEnabled = defaults.bool(forKey: "parentalEnabled")
        pinHash = defaults.string(forKey: "parentalPIN")
        if parentalEnabled && pinHash == nil { parentalEnabled = false }
        if let d = Keychain.load(key: "xtream.accounts"),
           let list = try? JSONDecoder().decode([XtreamAccount].self, from: d) { savedAccounts = list }
        // Una versione di prova passava da sola al .ts con gli abbonamenti a una
        // connessione: si torna una volta sola all'HLS (il multischermo smetteva di andare).
        if !defaults.bool(forKey: "liveFormatAutoTSReverted") {
            defaults.set(true, forKey: "liveFormatAutoTSReverted")
            if defaults.string(forKey: "liveFormat") == XtreamStreamFormat.ts.rawValue {
                defaults.removeObject(forKey: "liveFormat")
            }
        }
        if let f = defaults.string(forKey: "liveFormat"), let fmt = XtreamStreamFormat(rawValue: f) {
            preferredFormat = fmt
        }
    }
    private func persistFormat() { defaults.set(preferredFormat.rawValue, forKey: "liveFormat") }
}
