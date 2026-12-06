import Foundation
import XtreamKit

/// Trova il canale che corrisponde meglio a un nome detto a Siri o scritto in un
/// Comando Rapido ("Rai 1", "canale cinque", "sky sport uno"...).
/// Confronto senza maiuscole/accenti; prima l'uguaglianza, poi l'inizio del nome,
/// poi il contenuto. I prefissi di paese ("IT:", "IT |") e le sigle di qualità
/// ("HD", "FHD", "4K"...) delle liste IPTV non contano.
enum ChannelMatcher {

    /// Il canale migliore, o nil se nessun nome somiglia al testo.
    /// `preferred`: id da preferire a parità di punteggio (preferiti, visti di recente).
    static func bestMatch(_ query: String, in channels: [XtreamLiveStream],
                          preferred: [String: Int] = [:]) -> XtreamLiveStream? {
        let q = clean(query, dropPrefix: false)
        let qRaw = fold(query)
        guard !q.isEmpty || !qRaw.isEmpty else { return nil }

        var best: (score: Int, bonus: Int, length: Int, channel: XtreamLiveStream)?
        for ch in channels where !ch.name.isEmpty {
            let raw = fold(ch.name)
            // Con e senza il presunto prefisso di paese ("RAI: News" non perde "rai").
            let score = max(rank(query: q, queryRaw: qRaw, name: clean(ch.name), raw: raw),
                            rank(query: q, queryRaw: qRaw, name: clean(ch.name, dropPrefix: false), raw: raw))
            guard score > 0 else { continue }
            let bonus = preferred[ch.streamId] ?? 0
            let length = raw.count
            if let b = best {
                // Punteggio più alto; a parità i preferiti/recenti, poi il nome più corto
                // ("Rai 1" prima di "Rai 1 Sport"), poi l'ordine del fornitore.
                if score > b.score
                    || (score == b.score && bonus > b.bonus)
                    || (score == b.score && bonus == b.bonus && length < b.length) {
                    best = (score, bonus, length, ch)
                }
            } else {
                best = (score, bonus, length, ch)
            }
        }
        return best?.channel
    }

    /// 0 = nessuna corrispondenza; più alto = migliore.
    private static func rank(query q: String, queryRaw: String, name: String, raw: String) -> Int {
        if !q.isEmpty && name == q { return 100 }
        if !queryRaw.isEmpty && raw == queryRaw { return 95 }
        if !q.isEmpty {
            if name.hasPrefix(q + " ") { return 80 }        // "rai 1" -> "rai 1 sport"
            if name.hasPrefix(q) { return 70 }              // "rai" -> "rai1"
            if (" " + name + " ").contains(" " + q + " ") { return 60 }   // parola intera
            if name.contains(q) { return 40 }
            // Nomi scritti attaccati ("rai1" detto "rai 1"): senza spazi.
            let nq = q.replacingOccurrences(of: " ", with: "")
            let nn = name.replacingOccurrences(of: " ", with: "")
            if nq.count >= 2 {
                if nn == nq { return 90 }
                if nn.hasPrefix(nq) { return 50 }
                if nn.contains(nq) { return 30 }
            }
        }
        if !queryRaw.isEmpty && raw.contains(queryRaw) { return 20 }
        return 0
    }

    // MARK: - normalizzazione

    /// Minuscolo, senza accenti, solo lettere/cifre separate da un singolo spazio.
    static func fold(_ s: String) -> String {
        let f = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                          locale: Locale(identifier: "it_IT"))
        var out = ""
        var lastSpace = true
        for ch in f {
            if ch.isLetter || ch.isNumber || ch == "+" {
                out.append(ch)
                lastSpace = false
            } else if !lastSpace {
                out.append(" ")
                lastSpace = true
            }
        }
        if out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    private static let numberWords: [String: String] = [
        "zero": "0", "uno": "1", "due": "2", "tre": "3", "quattro": "4", "cinque": "5",
        "sei": "6", "sette": "7", "otto": "8", "nove": "9", "dieci": "10",
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5"
    ]

    private static let qualityWords: Set<String> = [
        "hd", "fhd", "uhd", "sd", "hq", "4k", "8k", "hevc", "h264", "h265", "x265",
        "1080", "1080p", "720", "720p", "2160p", "50fps", "60fps", "backup", "bk", "vip"
    ]

    /// Due/tre lettere iniziali seguite da ":" o "|" nel nome originale (es. "IT: Rai 1").
    private static func dropCountryPrefix(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard let sep = trimmed.firstIndex(where: { $0 == ":" || $0 == "|" }) else { return trimmed }
        let head = trimmed[..<sep].trimmingCharacters(in: .whitespaces)
        guard (2...3).contains(head.count), head.allSatisfy({ $0.isLetter }) else { return trimmed }
        return String(trimmed[trimmed.index(after: sep)...])
    }

    /// Forma "pulita" per il confronto: senza prefisso di paese né sigle di qualità,
    /// numeri in cifre ("canale cinque" = "canale 5").
    static func clean(_ s: String, dropPrefix: Bool = true) -> String {
        let words = fold(dropPrefix ? dropCountryPrefix(s) : s).split(separator: " ").map(String.init)
        let mapped = words.map { numberWords[$0] ?? $0 }
        let kept = mapped.filter { !qualityWords.contains($0) }
        // Un nome fatto solo di sigle (es. "HD"): meglio tenerlo com'è.
        return (kept.isEmpty ? mapped : kept).joined(separator: " ")
    }
}
