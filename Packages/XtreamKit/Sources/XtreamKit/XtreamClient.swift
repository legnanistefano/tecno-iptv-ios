import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Account Xtream Codes (quello dato dal fornitore IPTV).
public struct XtreamAccount: Codable, Hashable, Sendable {
    public var server: String   // es. "http://host:8080" (anche senza http:// o con /player_api.php)
    public var username: String
    public var password: String
    public init(server: String, username: String, password: String) {
        self.server = server; self.username = username; self.password = password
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

    public var errorDescription: String? {
        switch self {
        case .badURL: return "Indirizzo del server non valido"
        case .http(let code): return "Errore del server (\(code))"
        case .notAuthenticated: return "Nome utente o password non validi"
        case .subscription(let s): return "Abbonamento \(s)"
        case .decoding: return "Risposta non valida dal server"
        case .transport(let e): return e.localizedDescription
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

    public init(account: XtreamAccount,
                liveFormat: XtreamStreamFormat = .m3u8,
                session: URLSession = .shared) {
        self.account = account
        self.liveFormat = liveFormat
        self.session = session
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
        return comps.url
    }

    // MARK: - rete

    /// Risposta grezza (JSON) di player_api.php: l'app la salva su disco così le
    /// liste si aprono subito al riavvio, e la decodifica con gli stessi modelli.
    public func rawData(action: String, params: [String: String] = [:]) async throws -> Data {
        guard let url = apiURL(action, params) else { throw XtreamError.badURL }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(from: url) }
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
        try await get(XtreamLoginResponse.self, action: "")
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
        try await get(XtreamSeriesInfo.self, action: "get_series_info", params: ["series_id": seriesId])
    }

    public func vodInfo(streamId: String) async throws -> XtreamVODInfo {
        try await get(XtreamVODInfo.self, action: "get_vod_info", params: ["vod_id": streamId])
    }

    // MARK: - 5. URL di riproduzione

    private nonisolated func streamBase(_ kind: String) -> String {
        let u = account.username.addingPercentEncoding(withAllowedCharacters: .xtreamPath) ?? account.username
        let p = account.password.addingPercentEncoding(withAllowedCharacters: .xtreamPath) ?? account.password
        return "\(baseURL)/\(kind)/\(u)/\(p)/"
    }

    public nonisolated func liveURL(streamId: String, format: XtreamStreamFormat? = nil) -> URL? {
        URL(string: streamBase("live") + streamId + "." + (format ?? liveFormat).rawValue)
    }
    public nonisolated func movieURL(streamId: String, ext: String?) -> URL? {
        URL(string: streamBase("movie") + streamId + "." + (ext ?? "mp4"))
    }
    public nonisolated func seriesURL(episodeId: String, ext: String?) -> URL? {
        URL(string: streamBase("series") + episodeId + "." + (ext ?? "mp4"))
    }

    /// Regola del TecnoApp: se `direct_source` è valorizzato, riproduci quello.
    public nonisolated func playbackURL(live: XtreamLiveStream) -> URL? {
        if let ds = live.directSource, !ds.isEmpty { return URL(string: ds) }
        return liveURL(streamId: live.streamId)
    }
    public nonisolated func playbackURL(movie: XtreamVODStream) -> URL? {
        if let ds = movie.directSource, !ds.isEmpty { return URL(string: ds) }
        return movieURL(streamId: movie.streamId, ext: movie.containerExtension)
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
    public nonisolated var xmltvURL: URL? {
        guard var comps = URLComponents(string: baseURL + "/xmltv.php") else { return nil }
        comps.queryItems = [URLQueryItem(name: "username", value: account.username),
                            URLQueryItem(name: "password", value: account.password)]
        return comps.url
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
