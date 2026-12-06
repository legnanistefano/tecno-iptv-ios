import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Un programma della guida TV (da XMLTV).
public struct EPGProgram: Codable, Hashable, Sendable, Identifiable {
    public let channelId: String
    public let title: String
    public let desc: String
    public let start: Date
    public let stop: Date

    public var id: String { channelId + "|" + String(Int(start.timeIntervalSince1970)) }

    public init(channelId: String, title: String, desc: String, start: Date, stop: Date) {
        self.channelId = channelId; self.title = title; self.desc = desc
        self.start = start; self.stop = stop
    }

    /// Avanzamento 0...1 del programma all'istante `now`.
    public func progress(at now: Date = Date()) -> Double {
        let total = stop.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(max(now.timeIntervalSince(start) / total, 0), 1)
    }
}

/// Guida TV indicizzata per `epg_channel_id` (minuscolo), programmi ordinati per inizio.
/// Le ricerche "in onda adesso" sono binarie: la lista canali le chiama per ogni riga.
public struct EPGIndex: Codable, Sendable {
    public var byChannel: [String: [EPGProgram]]
    public var builtAt: Date

    public init(byChannel: [String: [EPGProgram]] = [:], builtAt: Date = Date(timeIntervalSince1970: 0)) {
        self.byChannel = byChannel; self.builtAt = builtAt
    }

    public var isEmpty: Bool { byChannel.isEmpty }

    public func programs(for channelId: String?) -> [EPGProgram] {
        guard let id = channelId?.lowercased(), !id.isEmpty else { return [] }
        return byChannel[id] ?? []
    }

    /// Programma in onda all'istante `at` (nil se la guida non lo copre).
    public func current(for channelId: String?, at now: Date = Date()) -> EPGProgram? {
        let list = programs(for: channelId)
        guard !list.isEmpty else { return nil }
        var lo = 0, hi = list.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if list[mid].start <= now { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard found >= 0, list[found].stop > now else { return nil }
        return list[found]
    }

    /// Programma successivo a quello in onda.
    public func next(for channelId: String?, at now: Date = Date()) -> EPGProgram? {
        programs(for: channelId).first { $0.start > now }
    }

    /// Programmi che si sovrappongono all'intervallo.
    public func programs(for channelId: String?, from: Date, to: Date) -> [EPGProgram] {
        programs(for: channelId).filter { $0.stop > from && $0.start < to }
    }
}

// MARK: - Guida a griglia e ricerca nella guida

extension EPGIndex {

    /// Programmi di un canale che si sovrappongono a [from, to), ordinati per inizio.
    /// Ricerca binaria: la griglia la chiama per ogni riga visibile a ogni scorrimento.
    public func programsInWindow(for channelId: String?, from: Date, to: Date) -> [EPGProgram] {
        let list = programs(for: channelId)
        guard !list.isEmpty, from < to else { return [] }
        // ultimo programma iniziato entro `from`
        var lo = 0, hi = list.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if list[mid].start <= from { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        var first = max(found, 0)
        // guide con programmi sovrapposti: torna indietro finché ce n'è ancora uno in onda
        var back = 0
        while first > 0, back < 8, list[first - 1].stop > from {
            first -= 1
            back += 1
        }
        var out: [EPGProgram] = []
        var i = first
        while i < list.count, list[i].start < to {
            if list[i].stop > from { out.append(list[i]) }
            i += 1
        }
        return out
    }

    /// Programmi nella finestra [from, to) per più canali, per id XMLTV (minuscolo).
    public func programsInWindow(for channelIds: [String?], from: Date, to: Date) -> [String: [EPGProgram]] {
        var out: [String: [EPGProgram]] = [:]
        for raw in channelIds {
            guard let id = raw?.lowercased(), !id.isEmpty, out[id] == nil else { continue }
            let list = programsInWindow(for: id, from: from, to: to)
            if !list.isEmpty { out[id] = list }
        }
        return out
    }

    /// Intervallo coperto dalla guida per i canali indicati: inizio del primo programma
    /// e fine dell'ultimo. nil se nessuno dei canali ha programmi.
    public func coveredRange(for channelIds: [String?]) -> ClosedRange<Date>? {
        var lo: Date?
        var hi: Date?
        var seen = Set<String>()
        for raw in channelIds {
            guard let id = raw?.lowercased(), !id.isEmpty, seen.insert(id).inserted,
                  let list = byChannel[id], let first = list.first, let last = list.last else { continue }
            if lo == nil || first.start < lo! { lo = first.start }
            if hi == nil || last.stop > hi! { hi = last.stop }
        }
        guard let a = lo, let b = hi, a < b else { return nil }
        return a...b
    }
}

/// Indice per cercare i programmi per titolo, senza distinzione di maiuscole e accenti.
/// I titoli vengono normalizzati una volta sola (costruirlo fuori dal thread principale:
/// con guide grandi sono centinaia di migliaia di programmi); ogni ricerca è poi un
/// semplice confronto di stringhe.
public struct EPGSearchIndex: Sendable {

    struct Entry: Sendable {
        let key: String
        let program: EPGProgram
    }

    private let entries: [Entry]

    /// Numero di programmi indicizzati.
    public var count: Int { entries.count }

    /// - Parameters:
    ///   - channelIds: id XMLTV (minuscoli) dei canali in cui cercare. nil = tutti.
    ///   - from/to: tiene solo i programmi che si sovrappongono a questa finestra (nil = tutti).
    public init(index: EPGIndex, channelIds: Set<String>?, from: Date? = nil, to: Date? = nil) {
        var out: [Entry] = []
        for (id, list) in index.byChannel {
            if let w = channelIds, !w.contains(id) { continue }
            for p in list {
                if let from, p.stop <= from { continue }
                if let to, p.start >= to { continue }
                out.append(Entry(key: Self.normalize(p.title), program: p))
            }
        }
        entries = out
    }

    /// Minuscolo, senza accenti e senza differenze di larghezza ("Città" -> "citta").
    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                  locale: Locale(identifier: "it_IT"))
    }

    /// Programmi il cui titolo contiene tutte le parole cercate, ordinati per inizio.
    /// - Parameter limit: numero massimo di risultati (0 = nessun limite).
    public func search(_ query: String, limit: Int = 0) -> [EPGProgram] {
        let words = Self.normalize(query)
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            .map(String.init)
        guard !words.isEmpty else { return [] }
        var out: [EPGProgram] = []
        for (n, e) in entries.enumerated() {
            if n % 4096 == 0, Task.isCancelled { return [] }
            var ok = true
            for w in words where !e.key.contains(w) { ok = false; break }
            if ok { out.append(e.program) }
        }
        out.sort { $0.start == $1.start ? $0.channelId < $1.channelId : $0.start < $1.start }
        if limit > 0, out.count > limit { return Array(out.prefix(limit)) }
        return out
    }
}

/// Parser XMLTV "a flusso" (SAX): legge il file da disco senza caricarlo tutto in
/// memoria — le guide dei provider IPTV pesano anche centinaia di MB.
/// Tiene solo i canali richiesti e solo la finestra di tempo indicata.
public final class XMLTVParser: NSObject, XMLParserDelegate {

    private let wanted: Set<String>?
    private let windowStart: Date
    private let windowEnd: Date
    private let fallbackTZ: TimeZone

    private var byChannel: [String: [EPGProgram]] = [:]
    private var curChannel: String?
    private var curStart: Date?
    private var curStop: Date?
    private var curTitle = ""
    private var curDesc = ""
    private var text = ""
    private var inTitle = false
    private var inDesc = false

    private init(wanted: Set<String>?, windowStart: Date, windowEnd: Date, fallbackTZ: TimeZone) {
        self.wanted = wanted
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.fallbackTZ = fallbackTZ
    }

    /// - Parameters:
    ///   - channelIds: id XMLTV da tenere (minuscoli). nil = tutti.
    ///   - from/to: finestra temporale da conservare.
    ///   - serverTimeZone: fuso da usare se l'orario XMLTV non ha l'offset.
    public static func parse(fileURL: URL, channelIds: Set<String>?, from: Date, to: Date,
                             serverTimeZone: TimeZone?) -> EPGIndex {
        guard let stream = InputStream(url: fileURL) else { return EPGIndex() }
        let delegate = XMLTVParser(wanted: channelIds, windowStart: from, windowEnd: to,
                                   fallbackTZ: serverTimeZone ?? .current)
        let parser = XMLParser(stream: stream)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()      // in caso di XML troncato si tiene quanto letto finora
        var out = delegate.byChannel
        for k in out.keys { out[k]?.sort { $0.start < $1.start } }
        return EPGIndex(byChannel: out, builtAt: Date())
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String,
                       namespaceURI: String?, qualifiedName qName: String?,
                       attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "programme":
            curChannel = nil
            let ch = (attributeDict["channel"] ?? "").lowercased()
            if ch.isEmpty { return }
            if let w = wanted, !w.contains(ch) { return }
            guard let s = Self.parseDate(attributeDict["start"], fallback: fallbackTZ),
                  let e = Self.parseDate(attributeDict["stop"], fallback: fallbackTZ),
                  e > windowStart, s < windowEnd, e > s else { return }
            curChannel = ch; curStart = s; curStop = e
            curTitle = ""; curDesc = ""
        case "title":
            if curChannel != nil, curTitle.isEmpty { inTitle = true; text = "" }
        case "desc":
            if curChannel != nil, curDesc.isEmpty { inDesc = true; text = "" }
        default:
            break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitle || inDesc { text += string }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String,
                       namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "title":
            if inTitle { curTitle = Self.clean(text); inTitle = false }
        case "desc":
            if inDesc { curDesc = String(Self.clean(text).prefix(500)); inDesc = false }
        case "programme":
            if let ch = curChannel, let s = curStart, let e = curStop {
                byChannel[ch, default: []].append(
                    EPGProgram(channelId: ch, title: curTitle.isEmpty ? "—" : curTitle,
                               desc: curDesc, start: s, stop: e))
            }
            curChannel = nil
        default:
            break
        }
    }

    /// Alcuni pannelli mettono titoli in Base64 anche nell'XMLTV: decodifica solo se
    /// "sembra" Base64 (niente spazi, lunghezza multipla di 4, risultato leggibile).
    static func clean(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 8, s.count % 4 == 0, !s.contains(" "),
              s.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "+/=".unicodeScalars.contains($0) }),
              let data = Data(base64Encoded: s),
              let txt = String(data: data, encoding: .utf8),
              !txt.isEmpty,
              txt.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\n" })
        else { return s }
        return txt
    }

    /// "20241204193000 +0100" -> Date, senza DateFormatter (molto più veloce su
    /// decine di migliaia di programmi).
    static func parseDate(_ str: String?, fallback: TimeZone) -> Date? {
        guard let str else { return nil }
        let u = Array(str.utf8)
        guard u.count >= 14 else { return nil }
        func num(_ a: Int, _ n: Int) -> Int? {
            var v = 0
            for i in a..<(a + n) {
                let c = Int(u[i]) - 48
                guard c >= 0 && c <= 9 else { return nil }
                v = v * 10 + c
            }
            return v
        }
        guard let y = num(0, 4), let mo = num(4, 2), let d = num(6, 2),
              let h = num(8, 2), let mi = num(10, 2), let se = num(12, 2),
              (1...12).contains(mo), (1...31).contains(d) else { return nil }
        // giorni dall'epoca (algoritmo "days from civil")
        let yy = mo <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let mp = (mo + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        var secs = days * 86400 + h * 3600 + mi * 60 + se

        var i = 14
        while i < u.count && u[i] == 32 { i += 1 }
        if i + 4 < u.count, u[i] == 43 || u[i] == 45, let oh = num(i + 1, 2), let om = num(i + 3, 2) {
            let off = (oh * 3600 + om * 60) * (u[i] == 45 ? -1 : 1)
            secs -= off
        } else {
            secs -= fallback.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(secs)))
        }
        return Date(timeIntervalSince1970: TimeInterval(secs))
    }
}
