import Foundation

// MARK: - Liste M3U (in alternativa all'account Xtream Codes)
//
// La playlist viene letta riga per riga (anche 100.000+ righe) e convertita nello
// stesso JSON che restituisce player_api.php: l'app la salva su disco e la decodifica
// con i modelli di sempre (XtreamCategory / XtreamLiveStream / XtreamVODStream).
// Il link di ogni voce viaggia nella chiave "m3u_url", che i server Xtream non mandano mai.

/// Una voce della playlist (#EXTINF + riga con il link).
public struct M3UEntry: Sendable {
    public var name: String
    public var url: String
    public var tvgId: String?
    public var tvgName: String?
    public var logo: String?
    public var group: String?
    public var channelNumber: Int?
}

/// Playlist letta: voci nell'ordine del file e guida indicata nell'intestazione.
public struct M3UPlaylist: Sendable {
    public var entries: [M3UEntry] = []
    /// Da `url-tvg` / `x-tvg-url` di #EXTM3U (solo il primo, se sono più d'uno).
    public var epgURL: URL?
    public init() {}
}

/// Catalogo ricavato dalla playlist, già nel formato JSON di player_api.php.
public struct M3UCatalog: Sendable {
    public let liveCategories: Data   // come get_live_categories
    public let liveStreams: Data      // come get_live_streams (+ "m3u_url")
    public let vodCategories: Data    // come get_vod_categories
    public let vodStreams: Data       // come get_vod_streams (+ "m3u_url")
    public let epgURL: URL?
    public let liveCount: Int
    public let vodCount: Int
    /// Le serie ricostruite dalle puntate (nil se non sono state chieste).
    public let series: M3USeriesData?
}

public enum M3UParser {

    /// Link della lista pronto per il download: aggiunge http:// se manca,
    /// accetta solo http/https. nil se non è un indirizzo valido.
    public static func normalizedURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let low = s.lowercased()
        if !(low.hasPrefix("http://") || low.hasPrefix("https://")) {
            if low.contains("://") { return nil }   // rtmp://, ftp://… non supportati
            s = "http://" + s
        }
        s = s.replacingOccurrences(of: " ", with: "%20")
        guard let u = URL(string: s), let host = u.host, !host.isEmpty else { return nil }
        return u
    }

    // MARK: lettura riga per riga

    /// Legge la playlist. Tollerante: BOM, CRLF/CR, attributi mancanti o con apici,
    /// #EXTGRP, righe sconosciute (#EXTVLCOPT, #KODIPROP…) ignorate, link con
    /// "|User-Agent=…" in coda. Diventano voci solo le righe che iniziano con uno schema
    /// (http://, rtmp://…): le righe di una pagina HTML d'errore vengono scartate.
    public static func parse(_ data: Data) -> M3UPlaylist {
        var b = Builder()
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var start = 0
            if n >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { start = 3 }   // BOM UTF-8
            while start < n {
                var end = start
                while end < n, bytes[end] != 0x0A, bytes[end] != 0x0D { end += 1 }
                if end > start {
                    b.line(UnsafeBufferPointer(rebasing: bytes[start..<end]))
                }
                start = end
                while start < n, bytes[start] == 0x0A || bytes[start] == 0x0D { start += 1 }
            }
        }
        return b.playlist
    }

    /// Stato della lettura: l'#EXTINF in attesa del suo link.
    private struct Builder {
        var playlist = M3UPlaylist()
        var pending: [String: String]?    // attributi dell'ultimo #EXTINF (+ "#title")
        var stickyGroup: String?          // da #EXTGRP: vale fino al prossimo #EXTGRP

        mutating func line(_ full: UnsafeBufferPointer<UInt8>) {
            // toglie spazi e tab ai bordi
            var lo = 0, hi = full.count
            while lo < hi, full[lo] == 0x20 || full[lo] == 0x09 { lo += 1 }
            while hi > lo, full[hi - 1] == 0x20 || full[hi - 1] == 0x09 { hi -= 1 }
            guard hi > lo else { return }
            let l = UnsafeBufferPointer(rebasing: full[lo..<hi])

            if l[0] == UInt8(ascii: "#") {
                if M3UParser.hasPrefix(l, M3UParser.extinf) {
                    pending = M3UParser.parseExtinf(UnsafeBufferPointer(rebasing: l[M3UParser.extinf.count...]))
                } else if M3UParser.hasPrefix(l, M3UParser.extgrp) {
                    let g = M3UParser.string(UnsafeBufferPointer(rebasing: l[M3UParser.extgrp.count...]))
                        .trimmingCharacters(in: .whitespaces)
                    stickyGroup = g.isEmpty ? nil : g
                } else if M3UParser.hasPrefix(l, M3UParser.extm3u) {
                    let attrs = M3UParser.attributes(UnsafeBufferPointer(rebasing: l[M3UParser.extm3u.count...]))
                    if playlist.epgURL == nil,
                       let v = attrs["url-tvg"] ?? attrs["x-tvg-url"] ?? attrs["tvg-url"] {
                        let first = v.split(separator: ",").first.map { String($0) } ?? v
                        if let u = M3UParser.normalizedURL(first) { playlist.epgURL = u }
                    }
                }
                return   // altre direttive: ignorate
            }

            // Riga con il link.
            var url = M3UParser.string(l)
            if let bar = url.firstIndex(of: "|") { url = String(url[..<bar]) }   // header in stile Kodi
            url = url.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "%20")
            // Solo link veri: prima di "://" ci deve essere uno schema (http, https, rtmp, udp…),
            // così le righe di una pagina HTML (<a href="https://…">, DOCTYPE…) non diventano voci.
            guard let sep = url.range(of: "://"), let first = url.first, first.isASCII, first.isLetter,
                  url[..<sep.lowerBound].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) })
            else { pending = nil; return }

            let a = pending ?? [:]
            pending = nil
            let tvgName = M3UParser.nonEmpty(a["tvg-name"])
            var name = M3UParser.nonEmpty(a["#title"]) ?? tvgName ?? ""
            if name.isEmpty {
                let last = M3UParser.pathOf(url).split(separator: "/").last.map { String($0) } ?? url
                name = last.removingPercentEncoding ?? last
            }
            let group = M3UParser.nonEmpty(a["group-title"]) ?? stickyGroup
            playlist.entries.append(M3UEntry(
                name: name,
                url: url,
                tvgId: M3UParser.nonEmpty(a["tvg-id"]),
                tvgName: tvgName,
                logo: M3UParser.nonEmpty(a["tvg-logo"]) ?? M3UParser.nonEmpty(a["logo"]),
                group: group,
                channelNumber: M3UParser.nonEmpty(a["tvg-chno"]).flatMap { Int($0) }
            ))
        }
    }

    private static let extinf = Array("#extinf:".utf8)
    private static let extgrp = Array("#extgrp:".utf8)
    private static let extm3u = Array("#extm3u".utf8)

    /// Prefisso ASCII senza distinzione maiuscole/minuscole (`p` è già minuscolo).
    private static func hasPrefix(_ l: UnsafeBufferPointer<UInt8>, _ p: [UInt8]) -> Bool {
        guard l.count >= p.count else { return false }
        for i in 0..<p.count {
            var c = l[i]
            if c >= 0x41 && c <= 0x5A { c += 0x20 }
            if c != p[i] { return false }
        }
        return true
    }

    private static func string(_ b: UnsafeBufferPointer<UInt8>) -> String {
        String(decoding: b, as: UTF8.self)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }

    /// `#EXTINF:-1 tvg-id="x" group-title="y",Titolo` → attributi + "#title".
    private static func parseExtinf(_ b: UnsafeBufferPointer<UInt8>) -> [String: String] {
        // Il titolo comincia dopo la prima virgola fuori dagli apici.
        var comma = -1
        var quote: UInt8 = 0
        for i in 0..<b.count {
            let c = b[i]
            if quote != 0 {
                if c == quote { quote = 0 }
            } else if c == 0x22 || c == 0x27 {          // " oppure '
                // un apice conta solo se apre un valore (subito dopo '=')
                if i > 0 && b[i - 1] == UInt8(ascii: "=") { quote = c }
            } else if c == UInt8(ascii: ",") {
                comma = i; break
            }
        }
        if comma < 0 {
            // apici non chiusi: ripiega sull'ultima virgola della riga
            for i in stride(from: b.count - 1, through: 0, by: -1) where b[i] == UInt8(ascii: ",") {
                comma = i; break
            }
        }
        let attrEnd = comma >= 0 ? comma : b.count
        var attrs = attributes(UnsafeBufferPointer(rebasing: b[0..<attrEnd]))
        if comma >= 0 {
            let title = string(UnsafeBufferPointer(rebasing: b[(comma + 1)...]))
                .trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { attrs["#title"] = title }
        }
        return attrs
    }

    /// Attributi `chiave="valore"` (anche con apici singoli o senza apici); chiavi in minuscolo.
    private static func attributes(_ b: UnsafeBufferPointer<UInt8>) -> [String: String] {
        var out: [String: String] = [:]
        let n = b.count
        var i = 0
        func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 }
        while i < n {
            while i < n, isSpace(b[i]) { i += 1 }
            let keyStart = i
            while i < n, !isSpace(b[i]), b[i] != UInt8(ascii: "=") { i += 1 }
            let keyEnd = i
            guard i < n, b[i] == UInt8(ascii: "="), keyEnd > keyStart else {
                // parola senza "=" (es. la durata "-1"): salta
                i += 1
                continue
            }
            i += 1   // "="
            var valStart = i, valEnd = i
            if i < n, b[i] == 0x22 || b[i] == 0x27 {
                let q = b[i]
                i += 1; valStart = i
                while i < n, b[i] != q { i += 1 }
                valEnd = i
                if i < n { i += 1 }   // apice di chiusura
            } else {
                while i < n, !isSpace(b[i]) { i += 1 }
                valEnd = i
            }
            let key = string(UnsafeBufferPointer(rebasing: b[keyStart..<keyEnd])).lowercased()
            out[key] = string(UnsafeBufferPointer(rebasing: b[valStart..<valEnd]))
        }
        return out
    }

    // MARK: classificazione e conversione

    /// Percorso della URL (senza schema, host, query e frammento).
    static func pathOf(_ url: String) -> Substring {
        var s = Substring(url)
        if let r = s.range(of: "://") { s = s[r.upperBound...] }
        guard let slash = s.firstIndex(of: "/") else { return "" }
        s = s[slash...]
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = s[..<q] }
        return s
    }

    private static let movieExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "m4v", "wmv"]

    /// Estensione del file (mkv, mp4…) se plausibile.
    private static func fileExtension(_ path: Substring) -> String? {
        guard let last = path.split(separator: "/").last, let dot = last.lastIndex(of: ".") else { return nil }
        let ext = last[last.index(after: dot)...].lowercased()
        guard (2...5).contains(ext.count), ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return ext
    }

    private enum Kind { case live, movie, series }

    /// "/movie/" → Film; "/series/" → puntata di una serie; file video (.mp4, .mkv…) → Film
    /// (o puntata, se il nome ha il codice "S01E02"); tutto il resto → canale live.
    private static func classify(_ path: String, ext: String?) -> Kind {
        if path.contains("/movie/") || path.contains("/movies/") { return .movie }
        if path.contains("/series/") { return .series }
        if let ext, movieExtensions.contains(ext) { return .movie }
        return .live
    }

    /// Hash FNV-1a a 64 bit: stabile fra un avvio e l'altro (a differenza di `hashValue`).
    public static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }

    /// Puntata di una serie? Vero per i link "/series/" e per i file video con "S01E02" nel nome.
    public static func isEpisode(name: String, url: String) -> Bool {
        let path = pathOf(url)
        switch classify(path.lowercased(), ext: fileExtension(path)) {
        case .live: return false
        case .series: return true
        case .movie: return M3UEpisodeName.parse(name, loose: false) != nil
        }
    }

    /// Nome di una serie per i confronti: senza maiuscole, accenti e spazi doppi.
    public static func seriesKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "it_IT"))
            .lowercased().split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    /// Id del pannello nel link di un film o di una puntata (".../series/utente/pass/123.mkv" → "123").
    public static func panelID(_ url: String, kind: String) -> String? {
        let parts = pathOf(url).split(separator: "/")
        guard parts.count >= 4, parts[parts.count - 4].lowercased() == kind, let last = parts.last else { return nil }
        let id = last.prefix { $0 != "." }
        return !id.isEmpty && id.allSatisfy { $0.isASCII && $0.isNumber } ? String(id) : nil
    }

    /// Converte la playlist nel JSON di player_api.php (categorie + liste di Canali, Film e Serie).
    /// Id stabili: stream = hash del link, categoria = hash del nome del gruppo.
    /// `withSeries` falso: le puntate si saltano (le serie arrivano dal server).
    public static func catalog(from p: M3UPlaylist, withSeries: Bool = true) throws -> M3UCatalog {
        var liveCats = CategoryBuilder(), vodCats = CategoryBuilder(), seriesCats = CategoryBuilder()
        var series = M3USeriesBuilder()
        var live: [LiveRow] = [], vod: [VODRow] = []
        var seenLive = Set<String>(), seenVOD = Set<String>()
        let noGroup = "Senza categoria"

        for e in p.entries {
            let id = "m" + stableHash(e.url)
            let path = pathOf(e.url)
            let ext = fileExtension(path)
            let kind = classify(path.lowercased(), ext: ext)
            switch kind {
            case .live:
                guard seenLive.insert(id).inserted else { continue }   // link doppio
                live.append(LiveRow(streamId: id, name: e.name, icon: e.logo, epgChannelId: e.tvgId,
                                    categoryId: liveCats.id(for: e.group ?? noGroup),
                                    num: e.channelNumber ?? live.count + 1, url: e.url))
            case .movie, .series:
                let code = M3UEpisodeName.parse(e.name, loose: kind == .series)
                let group = e.group ?? noGroup
                // Serie dal pannello: una "puntata" che lui tiene fra i film non è nelle sue serie, resta un film.
                if kind == .series || (code != nil && (withSeries || !path.lowercased().contains("/movie/"))) {
                    if withSeries {
                        series.add(e, id: id, ext: ext, code: code, group: group, categoryId: seriesCats.id(for: group))
                    }
                    continue
                }
                guard seenVOD.insert(id).inserted else { continue }
                vod.append(VODRow(streamId: id, name: e.name, icon: e.logo,
                                  categoryId: vodCats.id(for: group),
                                  containerExtension: ext, num: vod.count + 1, url: e.url))
            }
        }
        let enc = JSONEncoder()
        do {
            return M3UCatalog(liveCategories: try enc.encode(liveCats.rows),
                              liveStreams: try enc.encode(live),
                              vodCategories: try enc.encode(vodCats.rows),
                              vodStreams: try enc.encode(vod),
                              epgURL: p.epgURL,
                              liveCount: live.count,
                              vodCount: vod.count,
                              series: withSeries ? M3USeriesData(categories: try enc.encode(seriesCats.rows),
                                                                 series: try enc.encode(series.rows()),
                                                                 episodes: try series.archive()) : nil)
        } catch {
            throw XtreamError.playlist("Impossibile leggere la lista M3U")
        }
    }

    /// Categorie nell'ordine in cui compaiono, con id stabile per nome.
    private struct CategoryBuilder {
        var rows: [CategoryRow] = []
        var ids: [String: String] = [:]
        var used = Set<String>()

        mutating func id(for name: String) -> String {
            if let id = ids[name] { return id }
            var id = "g" + M3UParser.stableHash(name)
            while used.contains(id) { id += "x" }   // collisione (praticamente impossibile)
            used.insert(id)
            ids[name] = id
            rows.append(CategoryRow(id: id, name: name))
            return id
        }
    }

    // Righe JSON con le stesse chiavi di player_api.php.
    private struct CategoryRow: Encodable {
        let id: String
        let name: String
        enum CodingKeys: String, CodingKey { case id = "category_id", name = "category_name" }
    }

    private struct LiveRow: Encodable {
        let streamId: String
        let name: String
        let icon: String?
        let epgChannelId: String?
        let categoryId: String
        let num: Int
        let url: String
        enum CodingKeys: String, CodingKey {
            case name, num
            case streamId = "stream_id"
            case icon = "stream_icon"
            case epgChannelId = "epg_channel_id"
            case categoryId = "category_id"
            case url = "m3u_url"
        }
    }

    private struct VODRow: Encodable {
        let streamId: String
        let name: String
        let icon: String?
        let categoryId: String
        let containerExtension: String?
        let num: Int
        let url: String
        enum CodingKeys: String, CodingKey {
            case name, num
            case streamId = "stream_id"
            case icon = "stream_icon"
            case categoryId = "category_id"
            case containerExtension = "container_extension"
            case url = "m3u_url"
        }
    }
}

// MARK: - Link delle voci M3U per id

/// Link delle voci delle liste M3U, cercati per id. Servono alle funzioni che
/// ricevono solo l'id (`movieURL(streamId:ext:)`, `liveURL(streamId:)`…), per
/// esempio "Continua a guardare" e i download. L'app li registra ogni volta che
/// legge le liste (da rete o da disco).
public final class M3ULinkStore: @unchecked Sendable {
    public static let shared = M3ULinkStore()

    private let lock = NSLock()
    private var links: [String: String] = [:]

    public init() {}

    /// Registra i link di una lista di canali o film (le voci Xtream non ne hanno: ignorate).
    public func register<T>(_ items: [T]) {
        var pairs: [(String, String)] = []
        if let live = items as? [XtreamLiveStream] {
            for s in live { if let u = s.m3uURL, !u.isEmpty { pairs.append((s.streamId, u)) } }
        } else if let vod = items as? [XtreamVODStream] {
            for s in vod { if let u = s.m3uURL, !u.isEmpty { pairs.append((s.streamId, u)) } }
        }
        guard !pairs.isEmpty else { return }
        lock.lock()
        for (k, v) in pairs { links[k] = v }
        lock.unlock()
    }

    public func url(for id: String) -> URL? {
        lock.lock()
        let s = links[id]
        lock.unlock()
        // Le puntate non si registrano (sono centinaia di migliaia): si cercano nel loro archivio.
        guard let s else { return M3UEpisodeStore.shared.url(for: id) }
        return URL(string: s)
    }
}
