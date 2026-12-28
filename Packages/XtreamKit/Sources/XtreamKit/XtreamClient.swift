import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Account IPTV: Xtream Codes (server + utente + password) oppure lista M3U.
///
/// Per una lista M3U `playlistURL` contiene il link della playlist; `server` e
/// `username` restano valorizzati (link della lista e nome scelto) perché sono
/// l'identità stabile dell'account: cartella della cache, account salvati, cambio rapido.
public struct XtreamAccount: Codable, Hashable, Sendable {
    public var server: String   // es. "http://host:8080" (anche senza http:// o con /player_api.php)
    public var username: String
    public var password: String
    /// Link della lista M3U (nil per gli account Xtream Codes).
    public var playlistURL: String?

    public init(server: String, username: String, password: String) {
        self.server = server; self.username = username; self.password = password
        self.playlistURL = nil
    }

    /// Account "Lista M3U": `name` è il nome mostrato (e parte dell'identità).
    public init(playlistURL: String, name: String) {
        self.server = playlistURL; self.username = name; self.password = ""
        self.playlistURL = playlistURL
    }

    /// Vero per gli account creati da una lista M3U.
    public var isM3U: Bool { !(playlistURL ?? "").isEmpty }

    private enum CodingKeys: String, CodingKey { case server, username, password, playlistURL }

    // Decodifica esplicita: gli account già salvati nel Portachiavi non hanno `playlistURL`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = try c.decode(String.self, forKey: .server)
        username = try c.decode(String.self, forKey: .username)
        password = (try c.decodeIfPresent(String.self, forKey: .password)) ?? ""
        playlistURL = try c.decodeIfPresent(String.self, forKey: .playlistURL)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(server, forKey: .server)
        try c.encode(username, forKey: .username)
        try c.encode(password, forKey: .password)
        try c.encodeIfPresent(playlistURL, forKey: .playlistURL)
    }
}

public enum XtreamStreamFormat: String { case ts, m3u8 }

public enum XtreamError: Error, LocalizedError {
    case badURL
    case http(Int)
    case notAuthenticated
    case subscription(String)
    case decoding(Error)
    case transport(Error)
    /// Problema con la lista M3U (vuota, non valida, funzione non disponibile).
    case playlist(String)

    public var errorDescription: String? {
        switch self {
        case .badURL: return "Indirizzo del server non valido"
        case .http(let code): return "Errore del server (\(code))"
        case .notAuthenticated: return "Nome utente o password non validi"
        case .subscription(let s): return "Abbonamento \(s)"
        case .decoding: return "Risposta non valida dal server"
        case .transport(let e): return e.localizedDescription
        case .playlist(let s): return s
        }
    }
}

/// Client Xtream Codes per iOS/tvOS. Costruisce le URL come il TecnoApp e scarica
/// via URLSession. Equivalente Swift di `xtream.js`.
public actor XtreamClient {

    public let account: XtreamAccount
    /// Formato dei canali live. Su iOS conviene `.m3u8` (AVPlayer lo riproduce nativamente).
    /// È immutabile perché le funzioni `nonisolated` che costruiscono le URL lo leggono;
    /// per un singolo stream puoi comunque passare il formato a `liveURL(streamId:format:)`.
    public let liveFormat: XtreamStreamFormat
    private let session: URLSession
    /// Fuso del server (per il catchup). Impostato automaticamente dal login.
    public private(set) var serverTimeZone: TimeZone?

    // Liste M3U: la playlist scaricata e già convertita nel JSON di player_api.php,
    // riusata per un paio di minuti (un solo download per Canali + Film).
    private var playlistCache: (date: Date, catalog: M3UCatalog)?
    private var playlistTask: Task<M3UCatalog, Error>?
    private var playlistReleaseTask: Task<Void, Never>?
    /// Il server dà le serie complete? nil = non ancora provato.
    private var serverSeries: Bool?
    /// Liste M3U prese da un pannello (get.php?username=…&password=…): lo stesso server dà anche
    /// stagioni, trame e immagini, che nella playlist non ci sono. nil per tutte le altre liste.
    private nonisolated let panel: XtreamClient?
    /// Guida XMLTV indicata nell'intestazione della playlist (url-tvg / x-tvg-url).
    public private(set) var playlistEPGURL: URL?

    /// Vero se l'account è una lista M3U (niente player_api.php).
    public nonisolated var isM3U: Bool { account.isM3U }

    /// `serverTimeZone`: fuso già noto da un login precedente (salvato dall'app), così
    /// il catchup è giusto anche con un client ricreato senza login o avviato offline.
    public init(account: XtreamAccount,
                liveFormat: XtreamStreamFormat = .m3u8,
                session: URLSession = .shared,
                serverTimeZone: TimeZone? = nil) {
        self.account = account
        self.liveFormat = liveFormat
        self.session = session
        self.serverTimeZone = serverTimeZone
        self.panel = Self.panelAccount(account).map { XtreamClient(account: $0, liveFormat: liveFormat, session: session) }
    }

    /// Accesso al pannello contenuto nel link della lista, se c'è:
    /// ".../get.php?username=…&password=…" oppure ".../playlist/utente/password/m3u_plus".
    static func panelAccount(_ account: XtreamAccount) -> XtreamAccount? {
        guard let raw = account.playlistURL, let url = M3UParser.normalizedURL(raw),
              var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var parts = c.path.split(separator: "/").map(String.init)
        let user: String, pass: String
        if parts.last?.lowercased() == "get.php" {
            func value(_ n: String) -> String { c.queryItems?.first { $0.name.lowercased() == n }?.value ?? "" }
            user = value("username"); pass = value("password")
            parts.removeLast()
        } else if let i = parts.firstIndex(where: { $0.lowercased() == "playlist" }), parts.count >= i + 3 {
            user = parts[i + 1]; pass = parts[i + 2]
            parts.removeSubrange(i...)
        } else { return nil }
        guard !user.isEmpty, !pass.isEmpty else { return nil }
        c.path = parts.isEmpty ? "" : "/" + parts.joined(separator: "/")
        c.query = nil; c.fragment = nil
        c.scheme = c.scheme?.lowercased()
        return c.string.map { XtreamAccount(server: $0, username: user, password: pass) }
    }

    /// Imposta il fuso del server conosciuto (nil = lascia quello attuale).
    public func setServerTimeZone(_ tz: TimeZone?) {
        if let tz { serverTimeZone = tz }
    }

    // MARK: - URL di base

    /// Normalizza il server: toglie /player_api.php e lo slash finale, aggiunge http:// se manca.
    public nonisolated var baseURL: String {
        var s = account.server.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "/player_api.php", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        while s.hasSuffix("/") { s.removeLast() }
        if !(s.hasPrefix("http://") || s.hasPrefix("https://")) { s = "http://" + s }
        return s
    }

    /// URL di player_api.php con action + parametri.
    public nonisolated func apiURL(_ action: String, _ params: [String: String] = [:]) -> URL? {
        guard var comps = URLComponents(string: baseURL + "/player_api.php") else { return nil }
        var items = [URLQueryItem(name: "username", value: account.username),
                     URLQueryItem(name: "password", value: account.password)]
        if !action.isEmpty { items.append(URLQueryItem(name: "action", value: action)) }
        for (k, v) in params { items.append(URLQueryItem(name: k, value: v)) }
        comps.queryItems = items
        // Un "+" nella password altrimenti arriva al server come spazio.
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return comps.url
    }

    // MARK: - rete

    /// Risposta grezza (JSON) di player_api.php: l'app la salva su disco così le
    /// liste si aprono subito al riavvio, e la decodifica con gli stessi modelli.
    public func rawData(action: String, params: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        if isM3U { return try await m3uRawData(action: action) }
        guard let url = apiURL(action, params) else { throw XtreamError.badURL }
        let data: Data, response: URLResponse
        // Timeout proprio (URLSession.shared aspetterebbe 60 s): il login/stato risponde
        // in fretta o non risponde; le liste complete possono essere grandi.
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout ?? (action.isEmpty ? 15 : 45)
        do { (data, response) = try await session.data(for: req) }
        catch { throw XtreamError.transport(error) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw XtreamError.http(http.statusCode)
        }
        return data
    }

    private func get<T: Decodable>(_ type: T.Type, action: String, params: [String: String] = [:]) async throws -> T {
        let data = try await rawData(action: action, params: params)
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw XtreamError.decoding(error) }
    }

    // MARK: - 1. login

    @discardableResult
    public func login() async throws -> XtreamLoginResponse {
        if isM3U {
            // Lista M3U: "accedere" = scaricare e leggere la playlist (errore chiaro se vuota).
            _ = try await m3uCatalog(maxAge: 0)
            return Self.emptyLoginResponse()
        }
        let resp = try await get(XtreamLoginResponse.self, action: "")
        guard let ui = resp.userInfo, ui.auth != 0 else { throw XtreamError.notAuthenticated }
        if let st = ui.status, st != "Active" {
            let it = st == "Expired" ? "scaduto" : (st == "Banned" ? "bloccato" : st)
            throw XtreamError.subscription(it)
        }
        if let tz = resp.serverInfo?.timezone, let z = TimeZone(identifier: tz) {
            serverTimeZone = z
        }
        return resp
    }

    public func accountInfo() async throws -> XtreamLoginResponse {
        // Le liste M3U non hanno stato/scadenza dell'abbonamento.
        if isM3U { return Self.emptyLoginResponse() }
        return try await get(XtreamLoginResponse.self, action: "")
    }

    /// Risposta senza user_info/server_info (liste M3U).
    private static func emptyLoginResponse() -> XtreamLoginResponse {
        try! JSONDecoder().decode(XtreamLoginResponse.self, from: Data("{}".utf8))
    }

    // MARK: - 2. categorie

    public func liveCategories() async throws -> [XtreamCategory] {
        try await get([XtreamCategory].self, action: "get_live_categories")
    }
    public func vodCategories() async throws -> [XtreamCategory] {
        try await get([XtreamCategory].self, action: "get_vod_categories")
    }
    public func seriesCategories() async throws -> [XtreamCategory] {
        try await get([XtreamCategory].self, action: "get_series_categories")
    }

    // MARK: - 3. liste (categoryId opzionale)

    public func liveStreams(categoryId: String? = nil) async throws -> [XtreamLiveStream] {
        try await get([XtreamLiveStream].self, action: "get_live_streams", params: cat(categoryId))
    }
    public func vodStreams(categoryId: String? = nil) async throws -> [XtreamVODStream] {
        try await get([XtreamVODStream].self, action: "get_vod_streams", params: cat(categoryId))
    }
    public func series(categoryId: String? = nil) async throws -> [XtreamSeries] {
        try await get([XtreamSeries].self, action: "get_series", params: cat(categoryId))
    }
    private func cat(_ id: String?) -> [String: String] { id.map { ["category_id": $0] } ?? [:] }

    // MARK: - 4. dettaglio serie

    public func seriesInfo(seriesId: String) async throws -> XtreamSeriesInfo {
        if isM3U {
            // Id "s…" = serie ricostruita dalla playlist; gli altri sono del pannello.
            if let d = M3UEpisodeStore.shared.info(seriesId) {
                do { return try JSONDecoder().decode(XtreamSeriesInfo.self, from: d) }
                catch { throw XtreamError.decoding(error) }
            }
            guard let panel, !seriesId.hasPrefix("s") else {
                throw XtreamError.playlist("Puntate non trovate: aggiorna la lista")
            }
            return try await panel.seriesInfo(seriesId: seriesId)
        }
        return try await get(XtreamSeriesInfo.self, action: "get_series_info", params: ["series_id": seriesId])
    }

    /// Vero se la scheda del film si può chiedere (sempre, tranne che per le liste M3U senza pannello).
    public nonisolated func hasMovieInfo(streamId: String) -> Bool { !isM3U || panelMovieID(streamId) != nil }
    private nonisolated func panelMovieID(_ id: String) -> String? {
        guard panel != nil, let u = M3ULinkStore.shared.url(for: id) else { return nil }
        return M3UParser.panelID(u.absoluteString, kind: "movie")
    }

    public func vodInfo(streamId: String) async throws -> XtreamVODInfo {
        if isM3U {
            guard let panel, let id = panelMovieID(streamId) else { throw XtreamError.playlist("Non disponibile con le liste M3U") }
            return try await panel.vodInfo(streamId: id)
        }
        return try await get(XtreamVODInfo.self, action: "get_vod_info", params: ["vod_id": streamId])
    }

    // MARK: - 5. URL di riproduzione

    private nonisolated func streamBase(_ kind: String) -> String {
        let u = account.username.addingPercentEncoding(withAllowedCharacters: .xtreamPath) ?? account.username
        let p = account.password.addingPercentEncoding(withAllowedCharacters: .xtreamPath) ?? account.password
        return "\(baseURL)/\(kind)/\(u)/\(p)/"
    }

    // Per le liste M3U le URL non si costruiscono: si cercano per id fra i link
    // della playlist (registrati quando le liste vengono lette, da rete o da disco).

    public nonisolated func liveURL(streamId: String, format: XtreamStreamFormat? = nil) -> URL? {
        if isM3U { return M3ULinkStore.shared.url(for: streamId) }
        return URL(string: streamBase("live") + streamId + "." + (format ?? liveFormat).rawValue)
    }
    public nonisolated func movieURL(streamId: String, ext: String?) -> URL? {
        if isM3U { return M3ULinkStore.shared.url(for: streamId) }
        return URL(string: streamBase("movie") + streamId + "." + (ext ?? "mp4"))
    }
    public nonisolated func seriesURL(episodeId: String, ext: String?) -> URL? {
        if isM3U {
            // "m…" = puntata della playlist; gli id del pannello sono numeri.
            if let panel, !episodeId.hasPrefix("m") { return panel.seriesURL(episodeId: episodeId, ext: ext) }
            return M3ULinkStore.shared.url(for: episodeId)
        }
        return URL(string: streamBase("series") + episodeId + "." + (ext ?? "mp4"))
    }

    /// Regola del TecnoApp: se `direct_source` è valorizzato, riproduci quello.
    /// Le voci delle liste M3U hanno il loro link diretto (`m3uURL`).
    public nonisolated func playbackURL(live: XtreamLiveStream) -> URL? {
        if let u = live.m3uURL, !u.isEmpty { return URL(string: u) }
        if let ds = live.directSource, !ds.isEmpty { return URL(string: ds) }
        return liveURL(streamId: live.streamId)
    }
    public nonisolated func playbackURL(movie: XtreamVODStream) -> URL? {
        if let u = movie.m3uURL, !u.isEmpty { return URL(string: u) }
        if let ds = movie.directSource, !ds.isEmpty { return URL(string: ds) }
        return movieURL(streamId: movie.streamId, ext: movie.containerExtension)
    }

    /// URL da passare ad AirPlay per un canale: per Xtream la versione HLS (.m3u8),
    /// per le liste M3U il link della playlist così com'è.
    public nonisolated func castURL(live: XtreamLiveStream) -> URL? {
        if let u = live.m3uURL, !u.isEmpty { return URL(string: u) }
        if isM3U { return M3ULinkStore.shared.url(for: live.streamId) }
        return liveURL(streamId: live.streamId, format: .m3u8)
    }
    public nonisolated func playbackURL(episode: XtreamEpisode) -> URL? {
        if let ds = episode.directSource, !ds.isEmpty { return URL(string: ds) }
        return seriesURL(episodeId: episode.id, ext: episode.containerExtension)
    }

    // MARK: - 6. catchup / timeshift

    /// URL catchup: /timeshift/{user}/{pass}/{durataMin}/{yyyy-MM-dd:HH-mm}/{streamId}.ts
    /// `start` è l'inizio del programma; viene formattato nel fuso del server.
    /// Solo canali con `tvArchive == true`.
    public func catchupURL(streamId: String, start: Date, durationMinutes: Int) -> URL? {
        if isM3U { return nil }   // le liste M3U non hanno il catchup Xtream
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = serverTimeZone ?? .current
        fmt.dateFormat = "yyyy-MM-dd:HH-mm"
        let when = fmt.string(from: start)
        let dmin = max(1, durationMinutes)
        return URL(string: streamBase("timeshift") + "\(dmin)/\(when)/\(streamId).ts")
    }

    // MARK: - 7. EPG

    public func shortEPG(streamId: String, limit: Int = 10) async throws -> [XtreamEPGEntry] {
        try await get(XtreamEPGResponse.self, action: "get_short_epg",
                      params: ["stream_id": streamId, "limit": String(limit)]).listings
    }
    public func epgTable(streamId: String) async throws -> [XtreamEPGEntry] {
        try await get(XtreamEPGResponse.self, action: "get_simple_data_table",
                      params: ["stream_id": streamId]).listings
    }

    /// URL dell'XMLTV completo (da scaricare una volta e indicizzare per epg_channel_id).
    /// nil per le liste M3U: la loro guida è in `playlistEPGURL` (intestazione della playlist).
    public nonisolated var xmltvURL: URL? {
        if isM3U { return nil }
        guard var comps = URLComponents(string: baseURL + "/xmltv.php") else { return nil }
        comps.queryItems = [URLQueryItem(name: "username", value: account.username),
                            URLQueryItem(name: "password", value: account.password)]
        return comps.url
    }
}

// MARK: - Liste M3U

extension XtreamClient {

    /// Playlist scaricata e convertita. `maxAge`: secondi per cui una copia già
    /// scaricata è ancora buona (0 = riscarica). Download concorrenti vengono uniti.
    public func m3uCatalog(maxAge: TimeInterval = 120) async throws -> M3UCatalog {
        if maxAge > 0, let c = playlistCache, Date().timeIntervalSince(c.date) <= maxAge {
            return c.catalog
        }
        let t: Task<M3UCatalog, Error>
        if let running = playlistTask {
            t = running
        } else {
            guard let raw = account.playlistURL, let url = M3UParser.normalizedURL(raw) else {
                throw XtreamError.playlist("Indirizzo della lista M3U non valido")
            }
            let s = session, panel = self.panel, known = serverSeries
            t = Task.detached(priority: .userInitiated) {
                // Mentre la lista si scarica si vede se le serie le dà il server: in quel caso
                // le puntate della playlist (anche 250.000) non servono.
                let server = Task { await XtreamClient.givesSeries(panel, known: known) }
                return try await XtreamClient.fetchPlaylist(url: url, session: s) { await !server.value }
            }
            playlistTask = t
        }
        do {
            let catalog = try await withTaskCancellationHandler {
                try await t.value
            } onCancel: {
                t.cancel()
            }
            if playlistTask == t { playlistTask = nil }
            playlistCache = (Date(), catalog)
            playlistEPGURL = catalog.epgURL
            scheduleRelease()
            return catalog
        } catch {
            if playlistTask == t { playlistTask = nil }
            throw error
        }
    }

    /// Libera la memoria della playlist dopo qualche minuto (le liste sono già su disco).
    private func scheduleRelease() {
        playlistReleaseTask?.cancel()
        playlistReleaseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.releasePlaylist()
        }
    }

    private func releasePlaylist() { playlistCache = nil }

    /// Una risposta di player_api.php che contiene almeno una voce ("[]" o un errore = no).
    private static func hasRows(_ d: Data) -> Bool {
        let head = d.prefix(64).filter { $0 > 0x20 }
        return head.first == UInt8(ascii: "[") && head.dropFirst().first == UInt8(ascii: "{")
    }
    private static func givesSeries(_ panel: XtreamClient?, known: Bool?) async -> Bool {
        guard let panel else { return false }
        if let known { return known }
        guard let d = try? await panel.rawData(action: "get_series_categories", timeout: 15) else { return false }
        return hasRows(d)
    }

    /// Le serie di una lista M3U: dal pannello, se il link è il suo (stagioni, trame, immagini),
    /// altrimenti ricostruite dalle puntate della playlist. `onlyServer`: quelle salvate vengono dal
    /// pannello, quindi un suo errore passeggero non le sostituisce con quelle, più povere, della playlist.
    public func m3uSeries(onlyServer: Bool) async throws -> M3USeriesData {
        if let panel {
            do {
                func ask() async throws -> (Data, Data) {
                    async let a = panel.rawData(action: "get_series_categories")
                    async let b = panel.rawData(action: "get_series")
                    return try await (a, b)
                }
                var got = try? await ask()
                if got == nil, !Task.isCancelled {
                    // Un inciampo passeggero non deve far ripiegare sulla playlist: gli id sarebbero altri.
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    got = try await ask()
                }
                guard let (cats, items) = got else { throw CancellationError() }
                guard Self.hasRows(cats), Self.hasRows(items) else { throw XtreamError.playlist("Il server non dà le serie") }
                serverSeries = true
                return M3USeriesData(categories: cats, series: items, episodes: nil)
            } catch {
                if onlyServer || Task.isCancelled { throw error }
                serverSeries = false
            }
        }
        if let s = try await m3uCatalog().series { return s }
        // La playlist in memoria era stata letta senza puntate.
        guard let s = try await m3uCatalog(maxAge: 0).series else { throw XtreamError.playlist("Impossibile leggere le serie della lista") }
        return s
    }

    /// Stesse risposte di player_api.php, ricavate dalla playlist.
    private func m3uRawData(action: String) async throws -> Data {
        switch action {
        case "get_live_categories": return try await m3uCatalog().liveCategories
        case "get_live_streams": return try await m3uCatalog().liveStreams
        case "get_vod_categories": return try await m3uCatalog().vodCategories
        case "get_vod_streams": return try await m3uCatalog().vodStreams
        default:
            throw XtreamError.playlist("Non disponibile con le liste M3U")
        }
    }

    /// Scarica la playlist su file e la legge fuori dal main thread.
    static func fetchPlaylist(url: URL, session: URLSession,
                              withSeries: @Sendable () async -> Bool = { true }) async throws -> M3UCatalog {
        var req = URLRequest(url: url)
        req.timeoutInterval = 90
        let tmp: URL, response: URLResponse
        do { (tmp, response) = try await session.download(for: req) }
        catch is CancellationError { throw CancellationError() }
        catch { throw XtreamError.transport(error) }
        defer { try? FileManager.default.removeItem(at: tmp) }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw XtreamError.http(http.statusCode)
        }
        try Task.checkCancellation()
        // Mappata in memoria: anche liste da decine di MB non pesano sulla RAM.
        let data: Data
        do { data = try Data(contentsOf: tmp, options: .alwaysMapped) }
        catch { throw XtreamError.transport(error) }
        let playlist = M3UParser.parse(data)
        try Task.checkCancellation()
        guard !playlist.entries.isEmpty else {
            throw XtreamError.playlist("La lista M3U è vuota o non valida: controlla il link")
        }
        return try M3UParser.catalog(from: playlist, withSeries: await withSeries())
    }
}

extension CharacterSet {
    /// Caratteri ammessi in un segmento di path (per user/pass nelle URL di stream).
    static let xtreamPath: CharacterSet = {
        var s = CharacterSet.urlPathAllowed
        s.remove(charactersIn: "/")
        return s
    }()
}
