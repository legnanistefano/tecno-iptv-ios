import Foundation
import XtreamKit

// MARK: - Impostazioni

/// Preferenze dei sottotitoli online. La chiave API sta nel Portachiavi,
/// lingua e ricerca automatica in UserDefaults (finiscono nel backup).
enum OpenSubtitlesSettings {
    static let keychainKey = "opensubtitles.apiKey"
    static let languageKey = "subtitleLanguage"
    static let autoSearchKey = "subtitleAutoSearch"

    /// Lingue proposte (codici ISO 639-1 usati da OpenSubtitles).
    struct Language: Hashable {
        let code: String
        let name: String
    }
    static let languages: [Language] = [
        Language(code: "it", name: "Italiano"), Language(code: "en", name: "Inglese"),
        Language(code: "es", name: "Spagnolo"), Language(code: "fr", name: "Francese"),
        Language(code: "de", name: "Tedesco")
    ]

    static var apiKey: String {
        get {
            guard let d = Keychain.load(key: keychainKey), let s = String(data: d, encoding: .utf8) else { return "" }
            return s
        }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty {
                Keychain.delete(key: keychainKey)
            } else {
                Keychain.save(Data(v.utf8), key: keychainKey)
            }
        }
    }

    static var hasKey: Bool { !apiKey.isEmpty }

    static var language: String {
        let l = UserDefaults.standard.string(forKey: languageKey) ?? "it"
        return l.isEmpty ? "it" : l
    }

    /// Predefinito acceso (vale solo se c'è la chiave).
    static var autoSearch: Bool {
        UserDefaults.standard.object(forKey: autoSearchKey) as? Bool ?? true
    }

    static func languageName(_ code: String) -> String {
        languages.first { $0.code == code.lowercased() }?.name ?? code.uppercased()
    }
}

// MARK: - Contesto di ricerca (cosa si sta guardando)

/// Dati per trovare i sottotitoli di un film o di un episodio.
struct SubtitleSearchContext {
    var title: String
    var year: String?
    /// Film: id TMDB del film.
    var tmdbId: String?
    /// Episodio: id TMDB della serie + stagione + numero.
    var parentTmdbId: String?
    var season: Int?
    var episode: Int?

    var isEpisode: Bool { season != nil && episode != nil }
}

/// Contesti registrati da Film/Serie quando aprono il lettore (chiave = chiave di ripresa,
/// "movie:<id>" / "ep:<id>"). Solo in memoria.
final class SubtitleContextStore {
    static let shared = SubtitleContextStore()
    private var map: [String: SubtitleSearchContext] = [:]
    private let lock = NSLock()

    func set(_ ctx: SubtitleSearchContext, for key: String) {
        lock.lock(); defer { lock.unlock() }
        map[key] = ctx
    }

    func get(_ key: String) -> SubtitleSearchContext? {
        lock.lock(); defer { lock.unlock() }
        return map[key]
    }
}

/// Richiesta di ricerca dal lettore: cosa si guarda e come completarne i dati.
struct OnlineSubtitleRequest {
    let resumeKey: String?
    let title: String
    let client: XtreamClient?

    /// Contesto registrato, altrimenti (film) scheda Xtream, altrimenti solo il titolo pulito.
    func resolve() async -> SubtitleSearchContext {
        if let k = resumeKey, let ctx = SubtitleContextStore.shared.get(k) { return ctx }
        let cleaned = OpenSubtitlesService.cleanTitle(title)
        var ctx = SubtitleSearchContext(title: cleaned.title, year: cleaned.year)
        if let k = resumeKey, k.hasPrefix("movie:"), let c = client {
            let id = String(k.dropFirst("movie:".count))
            if let info = try? await c.vodInfo(streamId: id) {
                if let t = info.details?.tmdbId, !t.isEmpty, t != "0" { ctx.tmdbId = t }
                if ctx.year == nil { ctx.year = info.details?.year }
            }
        }
        if let k = resumeKey { SubtitleContextStore.shared.set(ctx, for: k) }
        return ctx
    }
}

// MARK: - Modelli API

struct OpenSubtitleResult: Identifiable, Hashable {
    let id: Int              // file_id
    let fileName: String
    let language: String
    let downloadCount: Int
    let release: String
}

private struct OSSearchResponse: Decodable {
    let data: [OSItem]?
}

private struct OSItem: Decodable {
    let attributes: OSAttributes?
}

private struct OSAttributes: Decodable {
    let language: String?
    let download_count: Int?
    let release: String?
    let files: [OSFile]?
}

private struct OSFile: Decodable {
    let file_id: Int?
    let file_name: String?
}

private struct OSDownloadRequest: Encodable {
    let file_id: Int
}

private struct OSDownloadResponse: Decodable {
    let link: String?
    let file_name: String?
    let remaining: Int?
    let message: String?
}

private struct OSErrorResponse: Decodable {
    let message: String?
    let errors: [String]?
}

enum OpenSubtitlesError: LocalizedError {
    case missingKey
    case invalidKey
    case downloadLimit(String?)
    case tooManyRequests
    case noResults
    case server(Int, String?)
    case network(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "Manca la chiave API di OpenSubtitles: aggiungila in Impostazioni › Sottotitoli."
        case .invalidKey:
            return "Chiave API di OpenSubtitles non valida: controllala in Impostazioni › Sottotitoli."
        case .downloadLimit(let m):
            let base = "Hai raggiunto il limite di download giornalieri di OpenSubtitles. Riprova domani."
            if let m, !m.isEmpty { return base + " (\(m))" }
            return base
        case .tooManyRequests:
            return "Troppe richieste a OpenSubtitles: riprova tra qualche secondo."
        case .noResults:
            return "Nessun sottotitolo trovato."
        case .server(let code, let m):
            if let m, !m.isEmpty { return "OpenSubtitles ha risposto con un errore (\(code)): \(m)" }
            return "OpenSubtitles ha risposto con un errore (\(code))."
        case .network(let m):
            return "Connessione a OpenSubtitles non riuscita: \(m)"
        case .badResponse:
            return "Risposta di OpenSubtitles non leggibile."
        }
    }
}

// MARK: - Servizio

/// Ricerca e download di sottotitoli da OpenSubtitles (API REST v1).
enum OpenSubtitlesService {
    private static let base = "https://api.opensubtitles.com/api/v1"
    private static let userAgent = "Tecno v1.0"

    /// Cartella dei sottotitoli scaricati (cache: iOS può svuotarla).
    static var cacheDirectory: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Subtitles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func request(_ url: URL, key: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "Api-Key")
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = body
        return r
    }

    private static func perform(_ r: URLRequest) async throws -> Data {
        let pair: (Data, URLResponse)
        do {
            pair = try await URLSession.shared.data(for: r)
        } catch {
            throw OpenSubtitlesError.network(error.localizedDescription)
        }
        let data = pair.0
        let response = pair.1
        guard let http = response as? HTTPURLResponse else { throw OpenSubtitlesError.badResponse }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401, 403:
            throw OpenSubtitlesError.invalidKey
        case 406:
            let m = (try? JSONDecoder().decode(OSErrorResponse.self, from: data))?.message
            throw OpenSubtitlesError.downloadLimit(m)
        case 429:
            throw OpenSubtitlesError.tooManyRequests
        default:
            let e = try? JSONDecoder().decode(OSErrorResponse.self, from: data)
            throw OpenSubtitlesError.server(http.statusCode, e?.message ?? e?.errors?.first)
        }
    }

    /// Cerca i sottotitoli (ordinati dal più scaricato).
    static func search(_ ctx: SubtitleSearchContext, language: String) async throws -> [OpenSubtitleResult] {
        let key = OpenSubtitlesSettings.apiKey
        guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }

        // Parametri in ordine alfabetico e minuscoli: l'API altrimenti risponde con un redirect.
        var params: [(String, String)] = [("languages", language.lowercased())]
        if ctx.isEpisode, let p = ctx.parentTmdbId, let s = ctx.season, let e = ctx.episode {
            params += [("episode_number", "\(e)"), ("parent_tmdb_id", p), ("season_number", "\(s)")]
        } else if !ctx.isEpisode, let t = ctx.tmdbId {
            params.append(("tmdb_id", t))
        } else {
            params.append(("query", ctx.title.lowercased()))
            if ctx.isEpisode, let s = ctx.season, let e = ctx.episode {
                params += [("episode_number", "\(e)"), ("season_number", "\(s)")]
            } else if let y = ctx.year {
                params.append(("year", y))
            }
        }
        params.sort { $0.0 < $1.0 }

        var comps = URLComponents(string: base + "/subtitles")!
        comps.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = comps.url else { throw OpenSubtitlesError.badResponse }

        let data = try await perform(request(url, key: key))
        guard let decoded = try? JSONDecoder().decode(OSSearchResponse.self, from: data) else {
            throw OpenSubtitlesError.badResponse
        }
        var out: [OpenSubtitleResult] = []
        var seen = Set<Int>()
        for item in decoded.data ?? [] {
            guard let a = item.attributes else { continue }
            for f in a.files ?? [] {
                guard let id = f.file_id, !seen.contains(id) else { continue }
                seen.insert(id)
                out.append(OpenSubtitleResult(
                    id: id,
                    fileName: f.file_name ?? a.release ?? "Sottotitolo \(id)",
                    language: a.language ?? language,
                    downloadCount: a.download_count ?? 0,
                    release: a.release ?? ""))
            }
        }
        return out.sorted { $0.downloadCount > $1.downloadCount }
    }

    /// Scarica il file (consuma un download del limite giornaliero) e restituisce il percorso locale.
    static func download(_ result: OpenSubtitleResult) async throws -> URL {
        let key = OpenSubtitlesSettings.apiKey
        guard !key.isEmpty else { throw OpenSubtitlesError.missingKey }

        // Già scaricato in precedenza: nessun download consumato.
        let fm = FileManager.default
        if let cached = (try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil))?
            .first(where: { $0.lastPathComponent.hasPrefix("os-\(result.id).") }) {
            return cached
        }

        guard let url = URL(string: base + "/download") else { throw OpenSubtitlesError.badResponse }
        let body = try? JSONEncoder().encode(OSDownloadRequest(file_id: result.id))
        let data = try await perform(request(url, key: key, method: "POST", body: body))
        guard let d = try? JSONDecoder().decode(OSDownloadResponse.self, from: data) else {
            throw OpenSubtitlesError.badResponse
        }
        guard let linkString = d.link, let link = URL(string: linkString) else {
            if let r = d.remaining, r <= 0 { throw OpenSubtitlesError.downloadLimit(d.message) }
            throw OpenSubtitlesError.server(200, d.message)
        }

        let fileData: Data
        do {
            var r = URLRequest(url: link, timeoutInterval: 30)
            r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let (fd, resp) = try await URLSession.shared.data(for: r)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                throw OpenSubtitlesError.server(h.statusCode, nil)
            }
            fileData = fd
        } catch let e as OpenSubtitlesError {
            throw e
        } catch {
            throw OpenSubtitlesError.network(error.localizedDescription)
        }

        var ext = ((d.file_name ?? result.fileName) as NSString).pathExtension.lowercased()
        if ext.isEmpty || ext.count > 4 { ext = "srt" }
        let dest = cacheDirectory.appendingPathComponent("os-\(result.id).\(ext)")
        do {
            try fileData.write(to: dest, options: .atomic)
        } catch {
            throw OpenSubtitlesError.network(error.localizedDescription)
        }
        return dest
    }

    // MARK: pulizia del titolo

    /// "IT - Il film (2021) [4K]" → ("Il film", "2021"). Toglie prefissi di lingua/paese
    /// ("IT -", "|IT|", "IT:"), tag tra parentesi quadre e l'anno tra parentesi tonde.
    static func cleanTitle(_ raw: String) -> (title: String, year: String?) {
        var t = raw
        // "S1 E3 · Titolo" (code episodi del lettore): resta il titolo.
        if let r = t.range(of: "^S[0-9]+ E[0-9]+ · ", options: .regularExpression) {
            t.removeSubrange(r)
        }
        // Tag tra parentesi quadre o graffe: [4K], [MULTI-SUB], {HD}…
        t = t.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\{[^\\}]*\\}", with: " ", options: .regularExpression)
        // Prefissi "|IT|", "|EN|"…
        t = t.replacingOccurrences(of: "^\\s*\\|[A-Za-z0-9 ]{1,6}\\|\\s*", with: "", options: .regularExpression)
        // Prefissi "IT -", "IT:", "ITA -", "4K-IT -"…
        t = t.replacingOccurrences(of: "^\\s*([A-Z0-9]{2}-)?[A-Z]{2,3}\\s*[-:|]\\s+", with: "",
                                   options: .regularExpression)
        // Anno tra parentesi.
        var year: String?
        if let r = t.range(of: "\\((19|20)[0-9]{2}\\)", options: .regularExpression) {
            year = String(t[r]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            t.removeSubrange(r)
        }
        // Qualità rimaste nel nome.
        t = t.replacingOccurrences(of: "\\b(4K|UHD|FHD|HD|SD|HEVC|H265|MULTI|SUB ITA|ITA)\\b", with: " ",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -|:·"))
        return (t.isEmpty ? raw : t, year)
    }
}
