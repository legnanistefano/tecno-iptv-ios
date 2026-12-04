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

    public var id: String { streamId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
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
        case name, rating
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

    public var id: String { seriesId }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        seriesId = c.flexString(.seriesId) ?? ""
        name = c.flexString(.name) ?? ""
        cover = c.flexString(.cover)
        categoryId = c.flexString(.categoryId)
        plot = c.flexString(.plot)
        rating = c.flexString(.rating)
    }
    enum Key: String, CodingKey {
        case name, cover, plot, rating
        case seriesId = "series_id"
        case categoryId = "category_id"
    }
}

// MARK: - Dettaglio film (get_vod_info)

public struct XtreamVODInfo: Decodable {
    public let plot: String?
    public let cast: String?
    public let director: String?
    public let genre: String?
    public let releaseDate: String?
    public let rating: String?
    public let durationSecs: Int?
    public let cover: String?
    public let trailer: String?
    public let containerExtension: String?   // da movie_data (più affidabile della lista)
    public let streamId: String?

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Root.self)
        let info = try? root.nestedContainer(keyedBy: Info.self, forKey: .info)
        let movie = try? root.nestedContainer(keyedBy: Movie.self, forKey: .movieData)
        plot = info?.flexString(.plot) ?? info?.flexString(.description)
        cast = info?.flexString(.cast) ?? info?.flexString(.actors)
        director = info?.flexString(.director)
        genre = info?.flexString(.genre)
        releaseDate = info?.flexString(.releasedate) ?? info?.flexString(.releaseDate)
        rating = info?.flexString(.rating)
        durationSecs = info?.flexInt(.durationSecs)
        cover = info?.flexString(.coverBig) ?? info?.flexString(.movieImage)
        trailer = info?.flexString(.youtubeTrailer)
        containerExtension = movie?.flexString(.containerExtension)
        streamId = movie?.flexString(.streamId)
    }
    enum Root: String, CodingKey { case info; case movieData = "movie_data" }
    enum Info: String, CodingKey {
        case plot, description, cast, actors, director, genre, rating
        case releasedate, releaseDate
        case durationSecs = "duration_secs"
        case coverBig = "cover_big"
        case movieImage = "movie_image"
        case youtubeTrailer = "youtube_trailer"
    }
    enum Movie: String, CodingKey {
        case streamId = "stream_id"
        case containerExtension = "container_extension"
    }
}

// MARK: - Dettaglio serie (get_series_info)

public struct XtreamSeriesInfo: Decodable {
    public let episodesBySeason: [Int: [XtreamEpisode]]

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
        }
        episodesBySeason = map
    }
    enum Key: String, CodingKey { case episodes }
}

public struct XtreamEpisode: Decodable, Identifiable {
    public let id: String
    public let title: String?
    public let episodeNum: Int?
    public let season: Int?
    public let containerExtension: String?
    public let directSource: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = c.flexString(.id) ?? ""
        title = c.flexString(.title)
        episodeNum = c.flexInt(.episodeNum)
        season = c.flexInt(.season)
        containerExtension = c.flexString(.containerExtension)
        directSource = c.flexString(.directSource)
    }
    enum Key: String, CodingKey {
        case id, title, season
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
