import Foundation

// MARK: - Serie nelle liste M3U
//
// Una playlist elenca ogni puntata come voce a sé ("Il collegio S10 E01"). Qui le puntate
// tornano sotto la loro serie, divise per stagione, nello stesso JSON di player_api.php
// (get_series_categories, get_series e, per ogni serie, get_series_info).
// Se il link della lista è quello del pannello (get.php?username=…&password=…) le serie si
// chiedono invece al server, che ha anche trame e immagini: vedi `XtreamClient.m3uSeries`.

/// "Il collegio S10 E01 - Titolo" → serie, stagione, numero, titolo della puntata.
public struct M3UEpisodeName: Equatable, Sendable {
    public let series: String
    public let season: Int
    public let number: Int
    /// Quello che segue il codice (nil se non c'è niente).
    public let title: String?

    /// Legge "S10E01", "S10 E01", "s1.ep2", "Stagione 1 Episodio 2"; con `loose` (voci che di
    /// sicuro sono puntate) anche "1x02" e "Episodio 5". nil se nel nome non c'è un codice.
    public static func parse(_ name: String, loose: Bool) -> M3UEpisodeName? {
        // Spazi fissi e trattini lunghi attaccati al codice valgono come quelli normali.
        let name = name.replacingOccurrences(of: "\u{A0}", with: " ")
            .replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        if let r = scan(Array(name.utf8)) { return r }
        let low = name.lowercased()
        if low.contains("ep") || low.contains("puntata"), let r = match(long, name, season: 1, number: 2) { return r }
        if low.contains("episod") || low.contains("puntata") {
            if loose, let r = match(single, name, season: nil, number: 1) { return r }
        }
        if loose { return match(cross, name, season: 1, number: 2) ?? match(short, name, season: nil, number: 1) }
        return nil
    }

    private static func regex(_ p: String) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])   // modelli costanti
    }
    private static let long = regex(#"\b(?:s|stagione|season|serie)\s*(\d{1,4})\s*[-,:.]?\s*(?:episodio|episode|puntata|ep\.?)\s*(\d{1,4})"#)
    private static let single = regex(#"\b(?:episodio|episode|puntata)\s*(\d{1,4})\b"#)
    private static let cross = regex(#"\b(\d{1,2})x(\d{2,3})\b"#)
    private static let short = regex(#"\bep?\.?\s*(\d{1,4})\b"#)

    private static func match(_ r: NSRegularExpression, _ s: String, season: Int?, number: Int) -> M3UEpisodeName? {
        guard let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let all = Range(m.range, in: s),
              let nr = Range(m.range(at: number), in: s), let n = Int(s[nr]) else { return nil }
        let se = season.flatMap { Range(m.range(at: $0), in: s) }.flatMap { Int(s[$0]) } ?? 1
        return M3UEpisodeName(series: trim(String(s[..<all.lowerBound])), season: se, number: n, title: rest(String(s[all.upperBound...])))
    }

    /// Ricerca a mano di "S<cifre> E<cifre>": una lista può avere 250.000 puntate.
    private static func scan(_ b: [UInt8]) -> M3UEpisodeName? {
        func digit(_ i: Int) -> Bool { i < b.count && b[i] >= 0x30 && b[i] <= 0x39 }
        func number(_ i: inout Int) -> Int? {
            let start = i
            var v = 0
            while digit(i), i - start < 5 { v = v * 10 + Int(b[i] - 0x30); i += 1 }
            return i > start && i - start <= 4 ? v : nil
        }
        func gap(_ i: inout Int) {
            var n = 0
            while i < b.count, n < 3, [0x20, 0x2E, 0x5F, 0x2D].contains(b[i]) { i += 1; n += 1 }
        }
        for p in b.indices where b[p] | 0x20 == 0x73 && digit(p + 1) {       // s, S
            if p > 0 {
                let c = b[p - 1], l = c | 0x20
                if c >= 0x80 || (l >= 0x61 && l <= 0x7A) || (c >= 0x30 && c <= 0x39) { continue }
            }
            var i = p + 1
            guard let season = number(&i) else { continue }
            gap(&i)
            guard i < b.count, b[i] | 0x20 == 0x65 else { continue }         // e, E
            i += 1
            if i < b.count, b[i] | 0x20 == 0x70 { i += 1 }                   // "Ep"
            gap(&i)
            guard let n = number(&i) else { continue }
            return M3UEpisodeName(series: trim(String(decoding: b[..<p], as: UTF8.self)), season: season, number: n,
                                  title: rest(String(decoding: b[i...], as: UTF8.self)))
        }
        return nil
    }

    private static let edges = CharacterSet(charactersIn: " -–—:.|_,•").union(.whitespacesAndNewlines)
    /// Toglie i separatori in coda al nome, ma non il punto di "S.W.A.T.".
    private static func trim(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while let c = t.last, " -–—:|_,•([".contains(c) { t.removeLast() }
        return t
    }
    private static func rest(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: edges)
        return t.count < 2 ? nil : t
    }
}

/// Le serie di una lista M3U, nel formato di player_api.php.
public struct M3USeriesData: Sendable {
    public let categories: Data     // come get_series_categories
    public let series: Data         // come get_series
    /// Archivio delle puntate (`M3UEpisodeStore`). nil = le schede si chiedono al server.
    public let episodes: Data?
}

/// Raccoglie le puntate della playlist sotto la loro serie, nell'ordine in cui compaiono.
struct M3USeriesBuilder {
    private struct Episode { let id: String, season: Int, number: Int, title: String?, ext: String?, url: String, logo: String? }
    private struct Series { let id: String, name: String, categoryId: String; var cover: String?; var episodes: [Episode] }

    private var list: [Series] = []
    private var byName: [String: Int] = [:]     // "gruppo|nome com'è scritto"
    private var byKey: [String: Int] = [:]      // "gruppo|nome senza maiuscole e accenti"
    private struct Slot: Hashable { let series: Int, season: Int, number: Int }
    private var seen = Set<String>()            // "serie|link"
    private var slots = Set<Slot>()

    mutating func add(_ e: M3UEntry, id: String, ext: String?, code: M3UEpisodeName?, group: String, categoryId: String) {
        // Il codice da solo ("S01E02"): il nome della serie è quello del gruppo.
        var name = code?.series ?? e.name
        if name.isEmpty { name = group }
        let raw = group + "|" + name
        let i: Int
        if let known = byName[raw] { i = known } else {
            let key = group + "|" + M3UParser.seriesKey(name)
            if let same = byKey[key] { i = same } else {
                i = list.count
                list.append(Series(id: "s" + M3UParser.stableHash(key), name: name, categoryId: categoryId, cover: e.logo, episodes: []))
                byKey[key] = i
            }
            byName[raw] = i
        }
        if list[i].cover == nil { list[i].cover = e.logo }
        guard seen.insert("\(i)|\(id)").inserted else { return }      // link doppio nella stessa serie
        // La serie è due volte nella stessa cartella: di ogni puntata resta la prima copia.
        if let c = code, !slots.insert(Slot(series: i, season: c.season, number: c.number)).inserted { return }
        let n = code?.number ?? list[i].episodes.count + 1
        list[i].episodes.append(Episode(id: id, season: code?.season ?? 1, number: n, title: code?.title, ext: ext, url: e.url, logo: e.logo))
    }

    func rows() -> [SeriesRow] {
        list.map { SeriesRow(id: $0.id, name: $0.name, cover: $0.cover, categoryId: $0.categoryId) }
    }

    /// Archivio: indice [id serie: [inizio, lunghezza]] su una riga, poi le schede una dietro l'altra.
    func archive() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = .withoutEscapingSlashes
        var index: [String: [Int]] = [:], body = Data()
        for s in list {
            var seasons: [String: [EpisodeRow]] = [:]
            for e in s.episodes {
                let code = "S\(e.season < 10 ? "0" : "")\(e.season)E\(e.number < 10 ? "0" : "")\(e.number)"
                let title = [s.name, code, e.title].compactMap { $0 }.joined(separator: " - ")
                // La stessa immagine su tutte le puntate è la locandina della serie.
                let image = e.logo == s.cover ? nil : e.logo
                seasons[String(e.season), default: []].append(
                    EpisodeRow(id: e.id, title: title, number: e.number, season: e.season, ext: e.ext, url: e.url,
                               info: image.map { EpisodeRow.Info(image: $0) }))
            }
            let blob = try enc.encode(InfoRow(episodes: seasons))
            index[s.id] = [body.count, blob.count]
            body.append(blob)
        }
        var out = try enc.encode(index)
        out.append(0x0A)
        out.append(body)
        return out
    }

    struct SeriesRow: Encodable {
        let id: String, name: String, cover: String?, categoryId: String
        enum CodingKeys: String, CodingKey { case name, cover, id = "series_id", categoryId = "category_id" }
    }
    private struct InfoRow: Encodable { let episodes: [String: [EpisodeRow]] }
    private struct EpisodeRow: Encodable {
        struct Info: Encodable {
            let image: String
            enum CodingKeys: String, CodingKey { case image = "movie_image" }
        }
        let id: String, title: String, number: Int, season: Int, ext: String?, url: String, info: Info?
        enum CodingKeys: String, CodingKey {
            case id, title, season, info
            case number = "episode_num"
            case ext = "container_extension"
            case url = "direct_source"
        }
    }
}

// MARK: - Archivio delle puntate

/// Le puntate delle liste M3U restano su disco: in memoria c'è solo l'indice delle serie.
public final class M3UEpisodeStore: @unchecked Sendable {
    public static let shared = M3UEpisodeStore()

    private let lock = NSLock()
    private var data = Data()
    private var start = 0
    private var index: [String: [Int]] = [:]

    public init() {}

    /// Apre l'archivio dell'account attivo; nil o file assente = nessuna puntata.
    public func open(_ file: URL?) {
        var d = Data(), s = 0, i: [String: [Int]] = [:]
        if let file, let raw = try? Data(contentsOf: file, options: .alwaysMapped), let nl = raw.firstIndex(of: 0x0A),
           let map = try? JSONDecoder().decode([String: [Int]].self, from: raw[..<nl]) {
            d = raw; s = nl + 1; i = map
        }
        lock.lock(); data = d; start = s; index = i; lock.unlock()
    }

    private func snapshot() -> (Data, Int, [String: [Int]]) {
        lock.lock(); defer { lock.unlock() }
        return (data, start, index)
    }
    private static func slice(_ d: Data, _ start: Int, _ r: [Int]?) -> Data? {
        guard let r, r.count == 2, r[0] >= 0, r[1] > 0, start + r[0] + r[1] <= d.count else { return nil }
        return d.subdata(in: (start + r[0])..<(start + r[0] + r[1]))
    }

    /// La scheda della serie, come get_series_info.
    public func info(_ seriesId: String) -> Data? {
        let (d, s, i) = snapshot()
        return Self.slice(d, s, i[seriesId])
    }

    /// Il link di una puntata di cui si conosce solo l'id ("Continua a guardare" dopo un riavvio).
    public func url(for episodeId: String) -> URL? {
        let (d, s, i) = snapshot()
        guard !i.isEmpty, let hit = d.range(of: Data("\"id\":\"\(episodeId)\"".utf8), in: s..<d.count) else { return nil }
        let at = hit.lowerBound - s
        guard let r = i.values.first(where: { $0.count == 2 && $0[0] <= at && at < $0[0] + $0[1] }),
              let blob = Self.slice(d, s, r), let info = try? JSONDecoder().decode(XtreamSeriesInfo.self, from: blob),
              let u = info.allEpisodes.first(where: { $0.id == episodeId })?.directSource else { return nil }
        return URL(string: u)
    }
}
