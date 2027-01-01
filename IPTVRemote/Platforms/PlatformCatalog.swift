import Foundation
import XtreamKit

// Riconosce le piattaforme dai nomi delle cartelle del fornitore e prepara titoli, generi,
// classifica e canali di ognuna. Stesse regole della versione TV. Tutto fuori dal main thread.

enum PlatformID: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    // L'ordine è quello della Home e delle regole qui sotto: la prima che riconosce una cartella se la prende.
    case netflix, prime, disney, sky, apple, paramount, hbomax, dazn, discovery, mediaset, infinity, rai, tim
    case crunchyroll, mubi, la7, pluto, rakuten, samsung

    var id: String { rawValue }
    var name: String {
        switch self {
        case .netflix: return "Netflix"
        case .prime: return "Prime Video"
        case .disney: return "Disney+"
        case .sky: return "Sky"
        case .apple: return "Apple TV"
        case .paramount: return "Paramount+"
        case .discovery: return "Discovery+"
        case .mediaset: return "Mediaset Infinity"
        case .rai: return "Rai"
        case .tim: return "TIM Vision"
        case .hbomax: return "HBO Max"
        case .dazn: return "DAZN"
        case .infinity: return "Infinity+"
        case .crunchyroll: return "Crunchyroll"
        case .mubi: return "MUBI"
        case .la7: return "La7"
        case .pluto: return "Pluto TV"
        case .rakuten: return "Rakuten TV"
        case .samsung: return "Samsung TV Plus"
        }
    }
    /// Disegno nostro (non il marchio ufficiale), in Assets.xcassets.
    var markAsset: String { "pf-\(rawValue)" }

    /// Nome della cartella di film/serie.
    fileprivate var folderPattern: String {
        switch self {
        case .netflix: return #"netflix"#
        case .prime: return #"amazon|\bprime\b(?!\s*vision)"#
        case .disney: return #"disney"#
        case .sky: return #"\bsky\b|\bnow\s*tv\b"#
        case .apple: return #"apple\s*(tv|\+)"#
        case .paramount: return #"paramount"#
        case .discovery: return #"discovery"#
        case .mediaset: return #"mediaset"#
        case .rai: return #"\brai(\s*play)?\b"#
        case .tim: return #"\btim\s*vision"#
        case .hbomax: return #"\bhbo"#
        case .dazn: return #"\bdazn\b"#
        case .infinity: return #"\binfinity\b(?!\s*(war|saga))"#
        case .crunchyroll: return #"crunchyroll"#
        case .mubi: return #"\bmubi\b"#
        case .la7: return #"\bla\s?7\b"#
        case .pluto: return #"\bpluto\s*tv\b"#
        case .rakuten: return #"\brakuten\b"#
        case .samsung: return #"\bsamsung\s*tv\b"#
        }
    }

    /// Nome (ripulito) dei canali in diretta. nil = la piattaforma non ha canali.
    fileprivate var channelPattern: String? {
        switch self {
        case .sky: return #"^sky\b(?!.*(primafila|\bbar\b|business|\bsat$|weater|meteo))"#
        case .rai: return #"^rai(?!.*(radio|america|australia|europa))(\s+[a-z0-9]|\d)"#
        case .mediaset: return #"^(rete\s*4|canale\s*5|italia\s*[12]\b|20\s*mediaset|mediaset|la\s*5|cine\s*34|iris|focus|top\s*crime|boing|cartoonito|tg\s*com)"#
        case .discovery: return #"^(nove|real\s*time|dmax|giallo|food\s*network|motor\s*trend|k2|frisbee|hgtv|warner\s*tv|discovery)\b"#
        case .prime: return #"^(amazon\s*prime|prime\s*video)"#
        case .dazn: return #"^(dazn\b|event\s+\d)"#
        case .la7: return #"^la\s*7(?!\d)"#
        default: return nil
        }
    }
    /// Canali riconosciuti dal nome intero, con la parentesi: "Cinema (Samsung)".
    fileprivate var rawChannelPattern: String? {
        switch self {
        case .pluto: return #"pluto\s*tv"#
        case .rakuten: return #"\(\s*rakuten"#
        case .samsung: return #"\(\s*samsung"#
        default: return nil
        }
    }
    /// Aggiunte insieme alle fonti ufficiali: niente canali stranieri.
    fileprivate var onlyItalian: Bool { self == .dazn || self == .la7 || rawChannelPattern != nil }
}

// MARK: - modelli

/// Un film o una serie. `id` coincide con la chiave dei preferiti ("movie:12", "series:34").
struct PTitle: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case movie, series }
    let id: String
    let kind: Kind
    /// Id del fornitore, senza prefisso.
    let rawID: String
    let name: String
    let year: String?
    let poster: String?
    /// Immagine orizzontale (solo serie: per i film arriva con la scheda).
    let backdrop: String?
    let plot: String?
    let cast: String?
    let director: String?
    let genres: [String]
    /// Voto su 10; 0 = non disponibile.
    let rating: Double
    let added: Int
    /// Fra gli ultimi aggiunti della piattaforma.
    var isNew = false
    let series: XtreamSeries?
    let movie: XtreamVODStream?
    /// Testo per la ricerca, minuscolo e senza accenti.
    let searchKey: String
    /// Altre copie della stessa serie nella piattaforma: il fornitore a volte ci mette stagioni diverse.
    var otherIDs: [String] = []
    /// Serie con lo stesso nome in altre cartelle: da lì si prendono solo le stagioni che mancano del tutto.
    var elsewhere: [String] = []
    /// Titolo che viene dalla fonte ufficiale e non dalle liste: dice dove trovarne la scheda in `RealNews`.
    var real: RealRef?
    /// Riga breve sull'immagine: "5 gennaio", "Stagione 2, 5 gennaio".
    var note: String?
    /// Posto in classifica, solo se lo dà la fonte.
    var rank: Int?
    /// "Film" o "Serie"; vuoto se la fonte non lo dice.
    var kindLabel: String { real?.unsure == true ? "" : isSeries ? "Serie" : "Film" }
    /// Tutti gli id di questa piattaforma, il principale per primo.
    var rawIDs: [String] { [rawID] + otherIDs }

    var isSeries: Bool { kind == .series }
    static func == (a: PTitle, b: PTitle) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Da dove viene un titolo ufficiale.
struct RealRef: Hashable, Sendable {
    let platform: String
    let key: String
    /// "Arrivato il 1º gennaio"
    var says = ""
    /// Non ancora uscito.
    var future = false
    /// La fonte non dice se è un film o una serie.
    var unsure = false
    /// C'è anche nelle liste dell'utente: si può guardare subito.
    var mine = false
    /// Locandina e trama già complete.
    var ready = true
}

struct PGenre: Identifiable, Hashable, Sendable {
    let name: String
    let titles: [PTitle]
    var id: String { name }
}

enum PChannelGroup: String, CaseIterable, Identifiable, Sendable {
    case intrattenimento = "Intrattenimento", sport = "Sport", cinema = "Cinema"
    case bambini = "Bambini", documentari = "Documentari", news = "News"
    var id: String { rawValue }
}

/// Un canale in diretta, una volta sola: il fornitore lo ripete in molte versioni.
struct PChannel: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let group: PChannelGroup
    /// Tutte le versioni, la migliore per prima.
    let variants: [XtreamLiveStream]
    /// Id della guida TV (la prima versione che ce l'ha).
    let epgID: String?
    var stream: XtreamLiveStream { variants[0] }
    var logo: String? { variants.lazy.compactMap { $0.icon }.first { !$0.isEmpty } }
    static func == (a: PChannel, b: PChannel) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct PlatformData: Identifiable, Sendable {
    let id: PlatformID
    /// Dal più recente.
    var titles: [PTitle]
    /// Almeno 6 titoli l'uno, i più ricchi per primi.
    var genres: [PGenre]
    /// I 10 voti più alti (fra i titoli con immagini e trama).
    var top10: [PTitle]
    var channels: [PChannel]
    /// Falso se il fornitore non dà nessun voto: allora non si può parlare di classifica.
    var ranked: Bool { top10.contains { $0.rating > 0 } }

    var series: [PTitle] { titles.filter { $0.isSeries } }
    var movies: [PTitle] { titles.filter { !$0.isSeries } }
    /// Aggiunti di recente.
    var recent: [PTitle] { Array(titles.prefix(20)) }

    func titles(in genre: String) -> [PTitle] {
        genres.first { $0.name == genre }?.titles ?? titles.filter { $0.genres.contains(genre) }
    }
    /// Titoli di uno qualunque dei generi indicati.
    func titles(inAny list: [String]) -> [PTitle] {
        titles.filter { t in t.genres.contains { list.contains($0) } }
    }
    /// Titoli che condividono almeno un genere, i più simili per primi.
    func similar(to t: PTitle, limit: Int = 12) -> [PTitle] {
        let g = Set(t.genres)
        guard !g.isEmpty else { return Array(titles.lazy.filter { $0 != t }.prefix(limit)) }
        return titles.enumerated()
            .compactMap { i, x -> (PTitle, Int, Int)? in
                let n = x == t ? 0 : g.intersection(x.genres).count
                return n > 0 ? (x, n, i) : nil
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .prefix(limit).map { $0.0 }
    }
    func search(_ q: String, limit: Int = 60) -> [PTitle] {
        let words = PText.key(q).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return Array(titles.lazy.filter { t in words.allSatisfy { t.searchKey.contains($0) } }.prefix(limit))
    }
    func channels(_ g: PChannelGroup) -> [PChannel] { channels.filter { $0.group == g } }

    /// La stessa piattaforma senza alcuni titoli ("Nascondi").
    func without(_ ids: Set<String>) -> PlatformData {
        guard !ids.isEmpty else { return self }
        func keep(_ l: [PTitle]) -> [PTitle] { l.filter { !ids.contains($0.id) } }
        return PlatformData(id: id, titles: keep(titles),
                            genres: genres.map { PGenre(name: $0.name, titles: keep($0.titles)) }.filter { !$0.titles.isEmpty },
                            top10: keep(top10), channels: channels)
    }
}

// MARK: - testi

enum PText {
    /// Minuscolo, senza accenti e con l'apostrofo dritto: per cercare e confrontare.
    static func key(_ s: String) -> String {
        s.replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "it_IT"))
            .lowercased()
    }
    static func regex(_ p: String) -> NSRegularExpression {
        // I modelli sono costanti di questo file: un errore è un errore di scrittura nostro.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }
    static func matches(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    static func remove(_ r: NSRegularExpression, _ s: String, with t: String = "") -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }

    private static let yearInName = regex(#"\s*[\(\[]((?:19|20)\d{2})[\)\]]"#)
    private static let tags = regex(#"\s*\[[^\]]*\]"#)
    private static let spaces = regex(#"\s+"#)

    /// "Enola Holmes 2 (2022)" → ("Enola Holmes 2", "2022").
    static func title(_ raw: String) -> (name: String, year: String?) {
        var year: String?
        if let m = yearInName.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
           let r = Range(m.range(at: 1), in: raw) { year = String(raw[r]) }
        var s = remove(yearInName, raw)
        s = remove(tags, s)
        s = remove(spaces, s, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return (s.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : s, year)
    }
    private static let anyYear = regex(#"(19|20)\d{2}"#)
    static func year(in s: String?) -> String? {
        guard let s, let m = anyYear.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }

    private static let episodeCode = regex(#"S\d{1,4}\s*E\d{1,4}\s*(?:[-:–.]\s*)?"#)
    /// "12 Monkeys - S01E01 - Frammentazione" → "Frammentazione" (nil se resta solo il codice).
    static func episode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let all = episodeCode.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        var s = raw
        if let last = all.last, let r = Range(last.range, in: raw) { s = String(raw[r.upperBound...]) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–:.").union(.whitespacesAndNewlines))
        return s.isEmpty ? nil : s
    }

    private static let genreNames: [String: String] = [
        "sci-fi & fantasy": "Fantascienza e fantasy", "fantascienza": "Fantascienza", "sci-fi": "Fantascienza",
        "action & adventure": "Azione e avventura", "azione": "Azione", "action": "Azione",
        "avventura": "Avventura", "adventure": "Avventura", "war & politics": "Guerra e politica", "guerra": "Guerra",
        "kids": "Bambini", "documentario": "Documentari", "documentary": "Documentari", "dokumentarfilm": "Documentari",
        "docuserie": "Documentari", "commedia": "Commedie", "comedy": "Commedie", "mistero": "Misteri",
        "mystery": "Misteri", "famiglia": "Per la famiglia", "family": "Per la famiglia", "familie": "Per la famiglia",
        "dramma": "Dramma", "drammatico": "Dramma", "drama": "Dramma", "romance": "Romantico", "romantici": "Romantico",
        "romantico": "Romantico", "krimi": "Crime", "crime": "Crime", "animation": "Animazione", "animazione": "Animazione",
        "history": "Storia", "music": "Musica", "talk": "Talk show", "soap": "Soap"
    ]
    static func genres(_ s: String?) -> [String] {
        guard let s, !s.isEmpty else { return [] }
        var out: [String] = []
        for part in s.components(separatedBy: CharacterSet(charactersIn: ",/|")) {
            let t = part.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, t.lowercased() != "null" else { continue }
            let n = genreNames[t.lowercased()] ?? (t.prefix(1).uppercased() + t.dropFirst())
            if !out.contains(n) { out.append(n) }
        }
        return out
    }
    static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.lowercased() != "null" else { return nil }
        return t
    }
}

// MARK: - costruzione

struct PlatformInput: Sendable {
    var seriesCats: [XtreamCategory] = []
    var series: [XtreamSeries] = []
    var movieCats: [XtreamCategory] = []
    var movies: [XtreamVODStream] = []
    var liveCats: [XtreamCategory] = []
    var live: [XtreamLiveStream] = []
    /// Cartelle da non usare mai: per adulti, nascoste a mano, controllo genitori.
    var skipSeries: Set<String> = []
    var skipMovies: Set<String> = []
    var skipLive: Set<String> = []
    /// Titoli preferiti o iniziati ("movie:12", "series:34"): fra due copie uguali restano loro.
    var keep: Set<String> = []
}

enum PlatformBuilder {
    // Lingua dal nome della cartella ("[TR] DISNEY PLUS", "NETFLIX (DE)"): 0 italiana o non indicata, 1 inglese, 2 altra.
    private static let codes = "(en|eng|uk|us|usa|tr|tur|de|deu|ger|at|ch|fr|fra|be|es|esp|spa|lat|pt|por|br|nl|nld|pl|pol|al|alb|ro|rom|ar|ara|gr|gre|ru|rus|se|swe|dk|dan|no|nor|fi|fin|hu|cz|bg|rs|hr|ex|in|hindi)"
    private static let sep = #"[\]\)|:\-–▎┃│★•*#]"#
    private static let lead = PText.regex(#"^[\s\[\(|:\-–▎┃│★•*#\]\)]+"#)
    private static let kindTag = PText.regex(#"^(srs|series|vod|movies?|film|4k|uhd|fhd|hd)\s*"# + sep + "+")
    private static let langStart = PText.regex("^" + codes + #"\s*"# + sep)
    private static let langEnd = PText.regex(#"[\[\(|]\s*"# + codes + #"\s*[\]\)]?\s*$"#)
    private static let folderRules = PlatformID.allCases.map { ($0, PText.regex($0.folderPattern)) }
    private static let rawChannelRules = PlatformID.allCases.compactMap { p in p.rawChannelPattern.map { (p, PText.regex($0)) } }
    private static let foreign = PText.regex(#"\s(ru|pl|de|es|fr|tr|uk|ro|pt|nl|gr|al|ar)$"#)
    private static let daznFolder = PText.regex(#"\bdazn\b"#)
    private static let channelRules = PlatformID.allCases.compactMap { p in p.channelPattern.map { (p, PText.regex($0)) } }

    static func folderLanguage(_ raw: String) -> Int {
        var n = raw, old = ""
        repeat { old = n; n = PText.remove(kindTag, PText.remove(lead, n)) } while n != old
        for r in [langStart, langEnd] {
            if let m = r.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), let g = Range(m.range(at: 1), in: n) {
                return ["en", "eng", "uk", "us", "usa"].contains(n[g].lowercased()) ? 1 : 2
            }
        }
        return 0
    }

    static func build(_ input: PlatformInput) -> [PlatformData] {
        // lingua -> piattaforma -> cartelle
        var series = [[PlatformID: Set<String>]](repeating: [:], count: 3)
        var movies = series
        func sort(_ cats: [XtreamCategory], skip: Set<String>, into out: inout [[PlatformID: Set<String>]]) {
            for c in cats where !skip.contains(c.id) {
                guard let p = folderRules.first(where: { PText.matches($0.1, c.name) })?.0 else { continue }
                out[folderLanguage(c.name)][p, default: []].insert(c.id)
            }
        }
        sort(input.seriesCats, skip: input.skipSeries, into: &series)
        sort(input.movieCats, skip: input.skipMovies, into: &movies)

        // Prima le cartelle italiane, poi le inglesi; le altre lingue solo se non c'è nient'altro.
        func pick(_ langs: [Int]) -> [(PlatformID, Set<String>, Set<String>)] {
            PlatformID.allCases.compactMap { p in
                for l in langs {
                    let s = series[l][p] ?? [], m = movies[l][p] ?? []
                    if !s.isEmpty || !m.isEmpty { return (p, s, m) }
                }
                return nil
            }
        }
        var found = pick([0, 1])
        if found.isEmpty { found = pick([2]) }

        // Una sola passata sul catalogo: titoli raggruppati per cartella.
        let wantedS = found.reduce(into: Set<String>()) { $0.formUnion($1.1) }
        let wantedM = found.reduce(into: Set<String>()) { $0.formUnion($1.2) }
        var byCatS: [String: [PTitle]] = [:], byCatM: [String: [PTitle]] = [:]
        for s in input.series { if let c = s.categoryId, wantedS.contains(c), !s.seriesId.isEmpty { byCatS[c, default: []].append(title(s)) } }
        for m in input.movies { if let c = m.categoryId, wantedM.contains(c), !m.streamId.isEmpty { byCatM[c, default: []].append(title(m)) } }
        let live = channels(input)

        // Le serie con lo stesso nome, in qualunque cartella della stessa lingua.
        let langs = Dictionary(input.seriesCats.map { ($0.id, folderLanguage($0.name)) }, uniquingKeysWith: { a, _ in a })
        struct Copy { let id: String, year: String?, lang: Int }
        var sameName: [String: [Copy]] = [:]
        for s in input.series where !s.seriesId.isEmpty && !input.skipSeries.contains(s.categoryId ?? "") {
            let n = PText.title(s.name)
            sameName[PText.key(n.name), default: []].append(
                Copy(id: s.seriesId, year: PText.year(in: s.releaseDate) ?? n.year, lang: langs[s.categoryId ?? ""] ?? 0))
        }
        func copies(of t: PTitle) -> [String] {
            let l = sameName[PText.key(t.name)] ?? []
            guard l.count > 1, let me = l.first(where: { $0.id == t.rawID }) else { return [] }
            let own = Set(t.rawIDs)
            return Array(l.filter { c in
                // Anni diversi: un'altra serie con lo stesso nome.
                !own.contains(c.id) && c.lang == me.lang && (c.year == nil || me.year == nil || c.year == me.year)
            }.map { $0.id }.prefix(4))
        }

        let built = found.map { (p, s, m) -> PlatformData in
            // Cartelle e titoli nell'ordine del fornitore.
            let shows = input.seriesCats.filter { s.contains($0.id) }.flatMap { byCatS[$0.id] ?? [] }
            let films = input.movieCats.filter { m.contains($0.id) }.flatMap { byCatM[$0.id] ?? [] }
            var all = newest(mixed(shows, films), keep: input.keep)
            for i in all.indices.prefix(20) where all[i].added > 0 { all[i].isNew = true }
            for i in all.indices where all[i].isSeries { all[i].elsewhere = copies(of: all[i]) }
            return PlatformData(id: p, titles: all, genres: genreRows(all), top10: top(all), channels: live[p] ?? [])
        }
        // Ci sono sempre tutte: le novità ufficiali si vedono anche senza cartelle nelle liste.
        return PlatformID.allCases.map { p in
            built.first { $0.id == p } ?? PlatformData(id: p, titles: [], genres: [], top10: [], channels: live[p] ?? [])
        }
    }

    static func title(_ s: XtreamSeries) -> PTitle {
        let n = PText.title(s.name), g = PText.genres(s.genre)
        return PTitle(id: "series:\(s.seriesId)", kind: .series, rawID: s.seriesId, name: n.name,
                      year: PText.year(in: s.releaseDate) ?? n.year, poster: PText.clean(s.cover), backdrop: s.backdrop,
                      plot: PText.clean(s.plot), cast: PText.clean(s.cast), director: PText.clean(s.director), genres: g,
                      rating: DetailFormat.rating(s.rating) ?? 0, added: s.lastModified ?? 0, series: s, movie: nil,
                      searchKey: PText.key(([n.name] + g + [s.cast ?? ""]).joined(separator: " ")))
    }
    static func title(_ m: XtreamVODStream) -> PTitle {
        let n = PText.title(m.name)
        return PTitle(id: "movie:\(m.streamId)", kind: .movie, rawID: m.streamId, name: n.name, year: n.year,
                      poster: PText.clean(m.icon), backdrop: nil, plot: nil, cast: nil, director: nil, genres: [],
                      rating: DetailFormat.rating(m.rating) ?? 0, added: m.added ?? 0, series: nil, movie: m,
                      searchKey: PText.key(n.name))
    }

    /// Una serie e un film alternati: senza date né voti (liste M3U) nessuno dei due resta in fondo.
    private static func mixed(_ a: [PTitle], _ b: [PTitle]) -> [PTitle] {
        var out: [PTitle] = []
        out.reserveCapacity(a.count + b.count)
        for i in 0..<max(a.count, b.count) {
            if i < a.count { out.append(a[i]) }
            if i < b.count { out.append(b[i]) }
        }
        return out
    }
    /// Le novità per prime, senza doppioni.
    private static func newest(_ l: [PTitle], keep: Set<String>) -> [PTitle] {
        var pos: [String: Int] = [:], out: [PTitle] = []
        let order = l.enumerated().sorted { a, b in
            a.element.added != b.element.added ? a.element.added > b.element.added : a.offset < b.offset
        }
        for t in order.map({ $0.element }) {
            let k = "\(t.kind.rawValue)|\(PText.key(t.name))|\(t.year ?? "")"
            if let i = pos[k] {
                // Al posto della copia più nuova va quella che l'utente ha già salvato o iniziato.
                var one = out[i], other = t
                if keep.contains(t.id), !keep.contains(one.id) { swap(&one, &other) }
                if one.isSeries { one.otherIDs = (one.otherIDs + other.rawIDs).filter { $0 != one.rawID } }
                out[i] = one
            } else {
                pos[k] = out.count
                out.append(t)
            }
        }
        return out
    }
    private static func genreRows(_ l: [PTitle]) -> [PGenre] {
        var by: [String: [PTitle]] = [:], order: [String] = []
        for t in l { for g in t.genres { if by[g] == nil { order.append(g) }; by[g, default: []].append(t) } }
        return order.map { PGenre(name: $0, titles: by[$0] ?? []) }
            .filter { $0.titles.count >= 6 }
            .sorted { $0.titles.count != $1.titles.count ? $0.titles.count > $1.titles.count : $0.name < $1.name }
            .prefix(12).map { $0 }
    }
    /// Un 10 tondo viene quasi sempre da pochissimi voti: resta fuori se ci sono alternative.
    private static func top(_ l: [PTitle]) -> [PTitle] {
        func best(_ x: [PTitle]) -> [PTitle] {
            Array(x.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.added > $1.added }.prefix(10))
        }
        let good = l.filter { $0.rating >= 5 && $0.rating <= 9.4 && $0.poster != nil && ($0.movie != nil || ($0.backdrop != nil && $0.plot != nil)) }
        return good.count >= 10 ? best(good) : best(l)
    }

    // MARK: canali

    private static let brackets = PText.regex(#"\([^)]*\)|\[[^\]]*\]"#)
    private static let quality = PText.regex(#"\b(4k|uhd|fhd|full\s*hd|hd|sd|hevc|h\.?265|raw|hdr|50\s*fps)\b"#)
    private static let spaces = PText.regex(#"\s+"#)
    /// "+24", "+1": lo stesso canale in ritardo.
    private static let delayed = PText.regex(#"\+\s*\d"#)
    private static let prefix = PText.regex(#"^(it|ita)\s*[-|:]\s*"#)
    private static let niceNames = ["realtime": "Real Time", "warnertv": "Warner TV", "hgtv": "HGTV", "motortrend": "Motor Trend",
                                    "skytg24": "Sky TG24", "tgcom24": "TGCOM24", "skysportf1": "Sky Sport F1", "skysportmotogp": "Sky Sport MotoGP",
                                    "skysportnba": "Sky Sport NBA", "skymtv": "Sky MTV", "rainews24": "Rai News 24", "raiyoyo": "Rai Yoyo"]
    private static let firstOnes: [PlatformID: [String]] = [
        .rai: ["rai1", "rai2", "rai3", "rai4", "rai5", "raimovie", "raipremium", "raistoria", "rainews24", "raisport", "raigulp", "raiyoyo", "raiscuola"],
        .mediaset: ["canale5", "italia1", "rete4", "20mediaset", "iris", "la5", "cine34", "focus", "topcrime", "italia2mediaset", "mediasetextra", "tgcom24", "boing", "cartoonito"],
        .discovery: ["nove", "realtime", "dmax", "giallo", "foodnetwork", "motortrend", "hgtv", "warnertv", "k2", "frisbee"],
        .sky: ["skyuno", "skyatlantic", "skyserie", "skyinvestigation", "skycrime", "skytg24", "skysport24", "skysportuno", "skysportcalcio", "skycinemauno", "skycinemadue"]
    ]

    static func channelName(_ raw: String) -> String {
        var s = PText.remove(brackets, raw)
        s = PText.remove(prefix, s)
        s = PText.remove(quality, s)
        return PText.remove(spaces, s, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -|"))
    }
    private static func rank(_ raw: String) -> Int {
        let s = raw.lowercased()
        if s.contains("fhd") { return 0 }
        if s.contains("hevc") { return 2 }
        if s.contains("4k") || s.contains("uhd") { return 3 }
        if s.contains("raw") { return 5 }
        return s.contains("sd") && !s.contains("hd") ? 4 : 1
    }
    private static func group(_ name: String, _ cat: String) -> PChannelGroup {
        let n = name.lowercased(), c = cat.lowercased()
        func has(_ s: String, _ l: [String]) -> Bool { l.contains { s.contains($0) } }
        if has(n, ["tg24", "tg 24", "tgcom", "news"]) { return .news }
        if has(n, ["sport", "calcio", "eurosport", "prime"]) || has(c, ["sport", "calcio", "motori", "basket", "tennis", "volley"]) { return .sport }
        if has(n, ["cinema", "movie", "cine34", "cine 34", "iris"]) || c.contains("cinema") { return .cinema }
        if has(n, ["gulp", "yoyo", "boing", "cartoonito", "k2", "frisbee"]) || c.contains("bambini") { return .bambini }
        if has(n, ["documentar", "nature", "history", "discovery", "storia", "focus", "adventure", "arte", "scuola"]) { return .documentari }
        return .intrattenimento
    }

    private static func channels(_ input: PlatformInput) -> [PlatformID: [PChannel]] {
        let cats = Dictionary(input.liveCats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        struct Box { var name: String; var cat: String; var list: [XtreamLiveStream]; var order: Int }
        var out: [PlatformID: [String: Box]] = [:]
        for s in input.live where !s.streamId.isEmpty && !input.skipLive.contains(s.categoryId ?? "") {
            let cat = cats[s.categoryId ?? ""] ?? ""
            if cat.lowercased().contains("replay") { continue }
            let name = channelName(s.name)
            guard let p = (channelRules.first { PText.matches($0.1, name) } ?? rawChannelRules.first { PText.matches($0.1, s.name) })?.0,
                  !PText.matches(delayed, name) else { continue }
            if p.onlyItalian, folderLanguage(cat) != 0 || folderLanguage(s.name) != 0 || PText.matches(foreign, name) { continue }
            // "EVENT 1" è un canale di DAZN solo se sta nella sua cartella.
            if p == .dazn, name.lowercased().hasPrefix("event"), !PText.matches(daznFolder, cat) { continue }
            let key = PText.key(name).filter { $0.isLetter || $0.isNumber }
            let n = out[p]?.count ?? 0
            out[p, default: [:]][key, default: Box(name: niceNames[key] ?? name, cat: cat, list: [], order: n)].list.append(s)
        }
        return out.reduce(into: [PlatformID: [PChannel]]()) { res, e in
            let first = firstOnes[e.key] ?? []
            res[e.key] = e.value
                .map { key, b in (key: key, box: b, pos: first.firstIndex(of: key) ?? (1000 + b.order)) }
                .sorted { $0.pos < $1.pos }
                .map { x -> PChannel in
                    let list = x.box.list.enumerated().sorted {
                        let a = rank($0.element.name), b = rank($1.element.name)
                        return a != b ? a < b : $0.offset < $1.offset
                    }.map { $0.element }
                    return PChannel(id: "\(e.key.rawValue)|\(x.key)", name: x.box.name, group: group(x.box.name, x.box.cat), variants: list,
                                    epgID: list.compactMap { $0.epgChannelId }.first { !$0.isEmpty })
                }
        }
    }
}
