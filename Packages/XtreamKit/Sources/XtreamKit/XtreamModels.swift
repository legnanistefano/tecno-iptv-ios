import Foundation

// MARK: - Login (player_api.php senza action)

public struct XtreamLoginResponse: Decodable {
    public let userInfo: XtreamUserInfo?
    public let serverInfo: XtreamServerInfo?

    private enum CodingKeys: String, CodingKey {
        case userInfo = "user_info"
        case serverInfo = "server_info"
    }
}

public struct XtreamUserInfo: Decodable {
    public let username: String?
    public let status: String?        // "Active" | "Expired" | "Banned" | ...
    public let auth: Int              // 1 = autenticato
    public let expDate: Date?         // nil = illimitato
    public let isTrial: Bool
    public let activeConnections: Int?
    public let maxConnections: Int?
    public let createdAt: Date?
    public let allowedOutputFormats: [String]

    /// Abbonamento utilizzabile ora.
    public var isActive: Bool { auth != 0 && (status == nil || status == "Active") }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        username = c.flexString(.username)
        status = c.flexString(.status)
        auth = c.flexInt(.auth) ?? 0
        expDate = c.flexEpochDate(.expDate)
        isTrial = c.flexBool(.isTrial)
        activeConnections = c.flexInt(.activeConnections)
        maxConnections = c.flexInt(.maxConnections)
        createdAt = c.flexEpochDate(.createdAt)
        allowedOutputFormats = (try? c.decode([String].self, forKey: .allowedOutputFormats)) ?? []
    }
    enum Key: String, CodingKey {
        case username, status, auth
        case expDate = "exp_date"
        case isTrial = "is_trial"
        case activeConnections = "active_cons"
        case maxConnections = "max_connections"
        case createdAt = "created_at"
        case allowedOutputFormats = "allowed_output_formats"
    }
}

public struct XtreamServerInfo: Decodable {
    public let url: String?
    public let port: String?
    public let httpsPort: String?
    public let serverProtocol: String?   // "http" | "https"
    public let timezone: String?         // es. "Europe/Rome" — serve al catchup
    public let timeNow: String?          // es. "2026-12-04 18:30:00" (ora parete del server)
    public let timestampNow: Int?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        url = c.flexString(.url)
        port = c.flexString(.port)
        httpsPort = c.flexString(.httpsPort)
        serverProtocol = c.flexString(.serverProtocol)
        timezone = c.flexString(.timezone)
        timeNow = c.flexString(.timeNow)
        timestampNow = c.flexInt(.timestampNow)
    }
    enum Key: String, CodingKey {
        case url, port, timezone
        case httpsPort = "https_port"
        case serverProtocol = "server_protocol"
        case timeNow = "time_now"
        case timestampNow = "timestamp_now"
    }
}

// MARK: - Categorie

public struct XtreamCategory: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let parentId: Int?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = c.flexString(.id) ?? ""
        name = c.flexString(.name) ?? ""
        parentId = c.flexInt(.parentId)
    }
    enum Key: String, CodingKey {
        case id = "category_id"
        case name = "category_name"
        case parentId = "parent_id"
    }
}

// MARK: - Canali live

public struct XtreamLiveStream: Decodable, Identifiable, Sendable {
    public let streamId: String
    public let name: String
    public let icon: String?
    public let epgChannelId: String?
    public let categoryId: String?
    public let number: Int?
    public let tvArchive: Bool           // true = ha catchup
    public let tvArchiveDuration: Int    // giorni di catchup disponibili
    public let directSource: String?
    /// Link diretto delle voci delle liste M3U (chiave "m3u_url", mai inviata dai server Xtream).
    public let m3uURL: String?

    public var id: String { streamId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        streamId = c.flexString(.streamId) ?? ""
        name = c.flexString(.name) ?? ""
        icon = c.flexString(.icon)
        epgChannelId = c.flexString(.epgChannelId)
        categoryId = c.flexString(.categoryId)
        number = c.flexInt(.number)
        tvArchive = c.flexBool(.tvArchive)
        tvArchiveDuration = c.flexInt(.tvArchiveDuration) ?? 0
        directSource = c.flexString(.directSource)
        m3uURL = c.flexString(.m3uURL)
    }
    enum Key: String, CodingKey {
        case name
        case streamId = "stream_id"
        case icon = "stream_icon"
        case epgChannelId = "epg_channel_id"
        case categoryId = "category_id"
        case number = "num"
        case tvArchive = "tv_archive"
        case tvArchiveDuration = "tv_archive_duration"
        case directSource = "direct_source"
        case m3uURL = "m3u_url"
    }
}

// MARK: - Film (VOD)

public struct XtreamVODStream: Decodable, Identifiable, Sendable {
    public let streamId: String
    public let name: String
    public let icon: String?
    public let categoryId: String?
    public let containerExtension: String?   // mp4, mkv, avi...
    public let rating: String?
    public let number: Int?
    public let directSource: String?
    /// Link diretto delle voci delle liste M3U (chiave "m3u_url", mai inviata dai server Xtream).
    public let m3uURL: String?
    /// Aggiunto al catalogo (epoch).
    public let added: Int?

    public var id: String { streamId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        added = c.flexInt(.added)
        streamId = c.flexString(.streamId) ?? ""
        name = c.flexString(.name) ?? ""
        icon = c.flexString(.icon)
        categoryId = c.flexString(.categoryId)
        containerExtension = c.flexString(.containerExtension)
        rating = c.flexString(.rating)
        number = c.flexInt(.number)
        directSource = c.flexString(.directSource)
        m3uURL = c.flexString(.m3uURL)
    }
    enum Key: String, CodingKey {
        case name, rating, added
        case streamId = "stream_id"
        case icon = "stream_icon"
        case categoryId = "category_id"
        case containerExtension = "container_extension"
        case number = "num"
        case directSource = "direct_source"
        case m3uURL = "m3u_url"
    }
}

// MARK: - Serie TV

public struct XtreamSeries: Decodable, Identifiable, Sendable {
    public let seriesId: String
    public let name: String
    public let cover: String?
    public let categoryId: String?
    public let plot: String?
    public let rating: String?
    // Campi usati dalle schermate delle piattaforme (get_series li manda già nella lista).
    public let genre: String?
    public let cast: String?
    public let director: String?
    public let releaseDate: String?
    /// Prima immagine di sfondo orizzontale (URL completo).
    public let backdrop: String?
    /// Ultima modifica (epoch): le novità del fornitore.
    public let lastModified: Int?

    public var id: String { seriesId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        seriesId = c.flexString(.seriesId) ?? ""
        name = c.flexString(.name) ?? ""
        cover = c.flexString(.cover)
        categoryId = c.flexString(.categoryId)
        plot = c.flexString(.plot)
        rating = c.flexString(.rating)
        genre = c.flexString(.genre)
        cast = c.flexString(.cast)
        director = c.flexString(.director)
        releaseDate = c.flexString(.releaseDate) ?? c.flexString(.releaseDateSnake)
        lastModified = c.flexInt(.lastModified)
        // backdrop_path: array di stringhe (anche con null) oppure stringa singola.
        var back: String?
        if let arr = try? c.decodeIfPresent([String?].self, forKey: .backdropPath) {
            back = arr.compactMap { $0 }.first
        } else {
            back = c.flexString(.backdropPath)
        }
        backdrop = back.flatMap { XtreamMediaDetails.imageURL($0) }
    }
    enum Key: String, CodingKey {
        case name, cover, plot, rating, genre, cast, director, releaseDate
        case seriesId = "series_id"
        case categoryId = "category_id"
        case releaseDateSnake = "release_date"
        case lastModified = "last_modified"
        case backdropPath = "backdrop_path"
    }
}

// MARK: - Scheda informativa comune (oggetto "info" di get_vod_info / get_series_info)

/// Metadati "da locandina" di un film o di una serie: trama, cast, regia, genere,
/// anno, durata, voto, paese, trailer YouTube, immagini di sfondo.
///
/// Tutti i campi sono opzionali e letti in modo tollerante: i pannelli usano nomi
/// diversi per la stessa cosa (`releasedate`/`releaseDate`/`release_date`,
/// `cast`/`actors`, `plot`/`description`) e `backdrop_path` può essere un array
/// di URL oppure una stringa singola.
public struct XtreamMediaDetails: Decodable, Sendable {
    public let name: String?
    public let plot: String?
    public let cast: String?
    public let director: String?
    public let genre: String?
    public let releaseDate: String?
    /// Anno a 4 cifre ("2023"), dalla data di uscita o dal campo `year`.
    public let year: String?
    /// Durata in secondi (film: `duration_secs` o `duration` "01:52:00";
    /// serie: `episode_run_time` in minuti, cioè la durata di un episodio).
    public let durationSecs: Int?
    /// Voto su 10 (da `rating`, altrimenti `rating_5based` × 2). `nil` se assente o 0.
    public let rating: Double?
    /// Voto così come arriva dal server (testo), per compatibilità.
    public let ratingText: String?
    public let country: String?
    /// Valore grezzo di `youtube_trailer`: un ID video oppure un URL completo.
    public let trailer: String?
    /// Immagini di sfondo orizzontali (URL completi), nell'ordine del server.
    public let backdrops: [String]
    public let tmdbId: String?
    /// Locandina grande (`cover_big`, `movie_image` o `cover`).
    public let cover: String?

    /// URL del trailer da aprire (app YouTube o Safari). Accetta sia l'ID sia un URL completo.
    public var trailerURL: URL? {
        guard let t = trailer?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: t) }
        if lower.hasPrefix("www.") || lower.hasPrefix("youtube.com") || lower.hasPrefix("m.youtube.com")
            || lower.hasPrefix("youtu.be") {
            return URL(string: "https://" + t)
        }
        let id = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? t
        return URL(string: "https://www.youtube.com/watch?v=" + id)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = Self.text(c, .name, .oName)
        plot = Self.text(c, .plot, .description)
        cast = Self.text(c, .cast, .actors)
        director = Self.text(c, .director)
        genre = Self.text(c, .genre)
        let release = Self.text(c, .releasedate, .releaseDate, .releaseDateSnake, .airDate)
        releaseDate = release
        year = Self.yearIn(release) ?? Self.yearIn(Self.text(c, .year))
        country = Self.text(c, .country)
        trailer = Self.text(c, .youtubeTrailer, .trailer)
        tmdbId = Self.text(c, .tmdbId, .tmdb)
        cover = Self.text(c, .coverBig, .movieImage, .cover)

        // Durata: secondi espliciti, poi "hh:mm:ss", poi minuti per episodio.
        var secs: Int?
        if let s = c.flexInt(.durationSecs), s > 0 { secs = s }
        if secs == nil, let d = Self.text(c, .duration) { secs = Self.parseClock(d) }
        if secs == nil, let m = Self.leadingNumber(Self.text(c, .episodeRunTime)), m > 0 { secs = Int(m * 60) }
        durationSecs = secs

        // Voto: su 10, oppure su 5 raddoppiato. Alcuni pannelli lo danno su 100.
        let raw = Self.text(c, .rating)
        ratingText = raw
        var r = Self.leadingNumber(raw)
        if let v = r, v > 10, v <= 100 { r = v / 10 }
        if r == nil || r == 0 || (r ?? 0) > 10 {
            if let v5 = Self.leadingNumber(Self.text(c, .rating5)), v5 > 0, v5 <= 5 { r = v5 * 2 } else { r = nil }
        }
        rating = r

        // backdrop_path: array di stringhe (anche con null) oppure stringa singola.
        var list: [String] = []
        if let arr = try? c.decodeIfPresent([String?].self, forKey: .backdropPath) {
            list = arr.compactMap { $0 }
        } else if let one = c.flexString(.backdropPath) {
            list = [one]
        }
        backdrops = list.compactMap(Self.imageURL)
    }

    enum Key: String, CodingKey {
        case name, plot, description, cast, actors, director, genre, year, country
        case duration, rating, trailer, tmdb, cover
        case oName = "o_name"
        case releasedate, releaseDate
        case releaseDateSnake = "release_date"
        case airDate = "air_date"
        case durationSecs = "duration_secs"
        case episodeRunTime = "episode_run_time"
        case rating5 = "rating_5based"
        case youtubeTrailer = "youtube_trailer"
        case backdropPath = "backdrop_path"
        case tmdbId = "tmdb_id"
        case coverBig = "cover_big"
        case movieImage = "movie_image"
    }

    /// Primo campo testuale non vuoto tra le chiavi indicate.
    private static func text(_ c: KeyedDecodingContainer<Key>, _ keys: Key...) -> String? {
        for k in keys {
            if let s = c.flexString(k)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return nil
    }

    /// Anno 19xx/20xx contenuto nel testo ("2023-05-12", "12/05/2023", "2023").
    private static func yearIn(_ s: String?) -> String? {
        guard let s = s, let r = s.range(of: "(19|20)[0-9]{2}", options: .regularExpression) else { return nil }
        return String(s[r])
    }

    /// Primo numero nel testo ("7.4", "7,4/10", "45 min") → Double.
    private static func leadingNumber(_ s: String?) -> Double? {
        guard let s = s?.replacingOccurrences(of: ",", with: "."),
              let r = s.range(of: "[0-9]+(\\.[0-9]+)?", options: .regularExpression) else { return nil }
        return Double(s[r])
    }

    /// "01:52:00" / "52:10" → secondi. `nil` se il formato non è a orologio o vale 0.
    private static func parseClock(_ s: String) -> Int? {
        let parts = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 2, parts.count <= 3, !parts.contains(where: { $0 == nil }) else { return nil }
        let n = parts.compactMap { $0 }
        let total = n.count == 3 ? n[0] * 3600 + n[1] * 60 + n[2] : n[0] * 60 + n[1]
        return total > 0 ? total : nil
    }

    /// URL immagine completo: i percorsi TMDB relativi ("/abc.jpg") diventano assoluti.
    static func imageURL(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.lowercased() == "null" { return nil }
        if t.hasPrefix("//") { return "https:" + t }
        if t.hasPrefix("/") { return "https://image.tmdb.org/t/p/w1280" + t }
        return t
    }
}

// MARK: - Dettaglio film (get_vod_info)

public struct XtreamVODInfo: Decodable {
    /// Scheda completa (`nil` se il server non manda l'oggetto "info", es. `"info": []`).
    public let details: XtreamMediaDetails?
    public let containerExtension: String?   // da movie_data (più affidabile della lista)
    public let streamId: String?

    // Scorciatoie compatibili con l'uso precedente.
    public var plot: String? { details?.plot }
    public var cast: String? { details?.cast }
    public var director: String? { details?.director }
    public var genre: String? { details?.genre }
    public var releaseDate: String? { details?.releaseDate }
    public var rating: String? { details?.ratingText }
    public var durationSecs: Int? { details?.durationSecs }
    public var cover: String? { details?.cover }
    public var trailer: String? { details?.trailer }
    public var backdrops: [String] { details?.backdrops ?? [] }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Root.self)
        details = try? root.decodeIfPresent(XtreamMediaDetails.self, forKey: .info)
        let movie = try? root.nestedContainer(keyedBy: Movie.self, forKey: .movieData)
        let ext = movie?.flexString(.containerExtension)?.trimmingCharacters(in: .whitespacesAndNewlines)
        containerExtension = (ext?.isEmpty ?? true) ? nil : ext
        streamId = movie?.flexString(.streamId)
    }
    enum Root: String, CodingKey { case info; case movieData = "movie_data" }
    enum Movie: String, CodingKey {
        case streamId = "stream_id"
        case containerExtension = "container_extension"
    }
}

// MARK: - Dettaglio serie (get_series_info)

public struct XtreamSeriesInfo: Decodable {
    public let episodesBySeason: [Int: [XtreamEpisode]]
    /// Scheda della serie (trama, cast, sfondi, trailer...). `nil` se assente.
    public let details: XtreamMediaDetails?

    /// Tutti gli episodi ordinati per stagione poi per numero.
    public var allEpisodes: [XtreamEpisode] {
        episodesBySeason.keys.sorted().flatMap { season in
            (episodesBySeason[season] ?? []).sorted { ($0.episodeNum ?? 0) < ($1.episodeNum ?? 0) }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        // "episodes" è un oggetto { "1": [...], "2": [...] } con chiavi-stringa.
        var map: [Int: [XtreamEpisode]] = [:]
        if let eps = try? c.decodeIfPresent([String: [XtreamEpisode]].self, forKey: .episodes) {
            for (k, v) in eps { map[Int(k) ?? 0] = v }
        } else if let arr = try? c.decodeIfPresent([[XtreamEpisode]].self, forKey: .episodes) {
            // Alcuni pannelli (XUI, vecchi Xtream) mandano un array per stagione.
            for (i, list) in arr.enumerated() {
                for ep in list { map[ep.season ?? (i + 1), default: []].append(ep) }
            }
        }
        episodesBySeason = map
        details = try? c.decodeIfPresent(XtreamMediaDetails.self, forKey: .info)
    }
    enum Key: String, CodingKey { case episodes, info }
}

public struct XtreamEpisode: Decodable, Identifiable {
    public let id: String
    public let title: String?
    public let episodeNum: Int?
    public let season: Int?
    public let containerExtension: String?
    public let directSource: String?
    // Dall'oggetto "info" della puntata (nil se il server non lo manda).
    public let plot: String?
    public let image: String?
    public let durationSecs: Int?
    public let releaseDate: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let i = try? c.nestedContainer(keyedBy: InfoKey.self, forKey: .info)
        plot = i?.flexString(.plot)
        image = i?.flexString(.movieImage).flatMap { XtreamMediaDetails.imageURL($0) }
        durationSecs = i?.flexInt(.durationSecs)
        releaseDate = i?.flexString(.releasedate) ?? i?.flexString(.releaseDate)
        id = c.flexString(.id) ?? ""
        title = c.flexString(.title)
        episodeNum = c.flexInt(.episodeNum)
        season = c.flexInt(.season)
        containerExtension = c.flexString(.containerExtension)
        directSource = c.flexString(.directSource)
    }
    enum InfoKey: String, CodingKey {
        case plot, releasedate
        case movieImage = "movie_image"
        case durationSecs = "duration_secs"
        case releaseDate = "release_date"
    }
    enum Key: String, CodingKey {
        case id, title, season, info
        case episodeNum = "episode_num"
        case containerExtension = "container_extension"
        case directSource = "direct_source"
    }
}

// MARK: - EPG

public struct XtreamEPGEntry: Decodable, Identifiable {
    public let id = UUID()
    public let title: String          // già decodificato da Base64
    public let description: String    // già decodificato da Base64
    public let start: Date
    public let stop: Date
    public let nowPlaying: Bool

    /// Voce costruita dall'app (es. guida XMLTV delle liste M3U).
    public init(title: String, description: String, start: Date, stop: Date, nowPlaying: Bool = false) {
        self.title = title; self.description = description
        self.start = start; self.stop = stop; self.nowPlaying = nowPlaying
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        title = xtreamDecodeBase64(c.flexString(.title))
        description = xtreamDecodeBase64(c.flexString(.description))
        start = c.flexEpochDate(.startTimestamp) ?? Date(timeIntervalSince1970: 0)
        stop = c.flexEpochDate(.stopTimestamp) ?? Date(timeIntervalSince1970: 0)
        nowPlaying = c.flexBool(.nowPlaying)
    }
    enum Key: String, CodingKey {
        case title, description
        case startTimestamp = "start_timestamp"
        case stopTimestamp = "stop_timestamp"
        case nowPlaying = "now_playing"
    }
}

struct XtreamEPGResponse: Decodable {
    let listings: [XtreamEPGEntry]
    enum Key: String, CodingKey { case epgListings = "epg_listings" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        listings = (try? c.decode([XtreamEPGEntry].self, forKey: .epgListings)) ?? []
    }
}
