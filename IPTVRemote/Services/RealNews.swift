import Foundation
import Combine
import JavaScriptCore
import XtreamKit

// I dati veri delle piattaforme: novità, Top 10, uscite, partite. Li legge Novita/novita.js, lo stesso
// file della TV: qui c'è solo quello che a una pagina web dà il browser (rete, orologio, archivio).
// Nessun titolo è scritto nell'app; ogni sezione dice da dove viene e quando è stata letta.

/// Un titolo o una partita dalla fonte.
struct RealItem: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let t: String
    var k: String?
    /// Posto in classifica (0 = non è una classifica).
    var n: Int?
    /// Riga sotto la locandina: "Stagione 2, 5 gennaio".
    var sub: String?
    var tall: String?
    var back: String?
    var plot: String?
    var genre: String?
    var y: String?
    var len: String?
    var names: [String]?
    /// "Arrivato il 1º gennaio"
    var dice: String?
    var futuro: Bool?
    /// Falso = la locandina e la trama si possono ancora chiedere a TMDB.
    var pronto: Bool?
    var ev: RealEvent?

    var picture: Bool { !(tall ?? "").isEmpty || !(back ?? "").isEmpty }
}

struct RealEvent: Decodable, Equatable, Sendable {
    /// Inizio, in millisecondi.
    let at: Double
    /// ora, poi, fine, off
    let stato: String
    /// "Domani alle 12:30", "Finita: 2 - 1"
    let dice: String
    let c: String
    let g: String
    let h: String
    let a: String
    let im: String
    let v: String
    var start: Date { Date(timeIntervalSince1970: at / 1000) }
    var live: Bool { stato == "ora" }
}

struct RealRow: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let src: String
    /// Perché non c'è niente.
    let why: String
    let top: Bool
    let items: [RealItem]
}

struct RealPage: Decodable, Equatable, Sendable {
    let nome: String
    let web: String
    let nota: String
    let canali: String
    let sport: Bool
    let occupata: Bool
    let senzaChiavi: Bool
    let righe: [RealRow]
    func row(_ id: String) -> RealRow? { righe.first { $0.id == id } }
}

/// La scheda di un titolo.
struct RealSheet: Decodable, Equatable, Sendable {
    let t: String
    let back: String
    let tall: String
    let plot: String
    let cast: String
    let yt: String
    let url: String
    let meta: [String]
    let when: String
    let why: String
    let src: String
    let noKey: Bool
}

/// Le due chiavi gratuite. Stanno nel Portachiavi e non entrano nel backup.
enum RealKey: String, CaseIterable, Identifiable {
    case sa, tm
    var id: String { rawValue }
    var name: String { self == .sa ? "Streaming Availability" : "TMDB" }
    var use: String {
        self == .sa ? "Novità, uscite, scadenze e Top 10 di quasi tutte le piattaforme in abbonamento." : "Locandine, trame italiane, cast, trailer e catalogo."
    }
    var page: String { self == .sa ? "https://developers.movieofthenight.com/" : "https://www.themoviedb.org/settings/api" }
    fileprivate static let prefix = "novita.key."
}

@MainActor
final class RealNews: ObservableObject {
    static let shared = RealNews()

    @Published private(set) var pages: [String: RealPage] = [:]
    @Published private(set) var keys: Set<RealKey> = []

    private let engine = RealEngine()
    /// Piattaforme aperte da quando l'app è accesa: solo queste si rileggono quando cambia qualcosa.
    private var open: Set<String> = []
    private var wanted: [String: Set<String>] = [:]
    private var asked: Set<String> = []

    private init() {
        engine.changed = { [weak self] in Task { @MainActor in self?.reread() } }
        keys = Set(RealKey.allCases.filter { Keychain.load(key: RealKey.prefix + $0.rawValue) != nil })
    }

    /// Subito i dati salvati, con la loro data; poi si rileggono le fonti scadute.
    func show(_ id: String) {
        open.insert(id)
        retry(id)
        // Prima parte la lettura, poi si compone la pagina: così dice "Leggo…" e non "Non ancora letto". I dati salvati ci sono subito lo stesso.
        engine.call("carica", [id, false])
        read(id)
    }
    func refresh(_ id: String) {
        retry(id)
        engine.call("carica", [id, true])
        read(id)
    }
    /// Locandine e trame chieste ma mai arrivate (rete assente, troppe richieste): si richiedono.
    private func retry(_ id: String) {
        let pre = "\(id)|", old = asked.filter { $0.hasPrefix(pre) }
        guard !old.isEmpty else { return }
        asked.subtract(old)
        for x in pages[id]?.righe.flatMap({ $0.items }) ?? [] where x.pronto == false && old.contains(pre + x.id) { fill(id, x.id) }
    }
    /// Rilegge dall'archivio: per le partite "in corso" e "finita" cambiano con l'ora.
    func read(_ id: String) {
        engine.page(id) { p in
            Task { @MainActor in if let p, self.pages[id] != p { self.pages[id] = p } }
        }
    }
    private func reread() { for id in open { read(id) } }

    /// Completa locandina e trama delle schede che si vedono, a gruppi.
    func fill(_ id: String, _ item: String) {
        guard keys.contains(.tm), asked.insert("\(id)|\(item)").inserted else { return }
        let first = wanted.isEmpty
        wanted[id, default: []].insert(item)
        guard first else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            let all = wanted
            wanted = [:]
            for (k, v) in all { engine.call("completa", [k, Array(v)]) }
        }
    }

    func sheet(_ id: String, _ item: String) async -> RealSheet? {
        guard let j = await engine.ask("scheda", [id, item]) else { return nil }
        return try? JSONDecoder().decode(RealSheet.self, from: Data(j.utf8))
    }

    /// Prova la chiave e la salva solo se funziona. Restituisce la frase da mostrare.
    func set(_ k: RealKey, _ value: String) async -> String {
        let j = await engine.ask("chiave", [k.rawValue, value.trimmingCharacters(in: .whitespacesAndNewlines)]) ?? "\"\""
        let said = (try? JSONDecoder().decode([String].self, from: Data("[\(j)]".utf8)))?.first ?? ""
        keys = Set(RealKey.allCases.filter { Keychain.load(key: RealKey.prefix + $0.rawValue) != nil })
        asked = []
        for id in open { show(id) }
        return PFmt.capital(said)
    }
}

/// Il motore JavaScript. Vive tutto sulla sua coda: l'app non aspetta mai.
private final class RealEngine: @unchecked Sendable {
    var changed: () -> Void = {}
    private let queue = DispatchQueue(label: "tecno.novita", qos: .userInitiated)
    private var context: JSContext?
    private var answers: [Int: (String?) -> Void] = [:]
    private var count = 0
    private var told = false

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"]
        return URLSession(configuration: c)
    }()
    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var f = base.appendingPathComponent("Novita", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        // Si riscarica da solo: non serve nel backup di iCloud.
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
        return f
    }()

    func call(_ name: String, _ args: [Any]) {
        queue.async { _ = self.js()?.objectForKeyedSubscript(name)?.call(withArguments: args) }
    }
    func page(_ id: String, _ done: @escaping (RealPage?) -> Void) {
        queue.async {
            let j = self.js()?.objectForKeyedSubscript("pagina")?.call(withArguments: [id])?.toString()
            do { done(try j.map { try JSONDecoder().decode(RealPage.self, from: Data($0.utf8)) }) } catch {
                #if DEBUG
                print("Novità, pagina \(id): \(error)")
                #endif
                done(nil)
            }
        }
    }
    /// Funzioni che rispondono più tardi con `__scheda(numero, testo)`.
    func ask(_ name: String, _ args: [Any]) async -> String? {
        await withCheckedContinuation { c in
            queue.async {
                guard let f = self.js()?.objectForKeyedSubscript(name) else { c.resume(returning: nil); return }
                self.count += 1
                let n = self.count
                self.answers[n] = { c.resume(returning: $0) }
                _ = f.call(withArguments: args + [n])
            }
        }
    }

    // MARK: quello che serve a novita.js (sempre sulla coda)

    private func js() -> JSContext? {
        if let context { return context }
        guard let c = JSContext() else { return nil }
        context = c
        c.exceptionHandler = { _, e in
            #if DEBUG
            print("Novità: \(e?.toString() ?? "errore")")
            #endif
        }
        let read: @convention(block) (String) -> String? = { [weak self] k in self?.saved(k) }
        let write: @convention(block) (String, String) -> Void = { [weak self] k, v in self?.save(k, v.isEmpty ? nil : v) }
        let http: @convention(block) (Int, String, String, String, Int) -> Void = { [weak self] i, u, n, v, gz in self?.get(i, u, n, v, gz == 1) }
        let timer: @convention(block) (Int, Double) -> Void = { [weak self] i, ms in
            self?.queue.asyncAfter(deadline: .now() + ms / 1000) { self?.run("ponteTimer", [i]) }
        }
        let news: @convention(block) () -> Void = { [weak self] in self?.tell() }
        let answer: @convention(block) (Int, String) -> Void = { [weak self] n, j in self?.answers.removeValue(forKey: n)?(j) }
        c.setObject(unsafeBitCast(read, to: AnyObject.self), forKeyedSubscript: "__leggi" as NSString)
        c.setObject(unsafeBitCast(write, to: AnyObject.self), forKeyedSubscript: "__scrivi" as NSString)
        c.setObject(unsafeBitCast(http, to: AnyObject.self), forKeyedSubscript: "__http" as NSString)
        c.setObject(unsafeBitCast(timer, to: AnyObject.self), forKeyedSubscript: "__timer" as NSString)
        c.setObject(unsafeBitCast(news, to: AnyObject.self), forKeyedSubscript: "__cambiato" as NSString)
        c.setObject(unsafeBitCast(answer, to: AnyObject.self), forKeyedSubscript: "__scheda" as NSString)
        for name in ["ponte", "servizi", "novita"] {
            guard let u = Bundle.main.url(forResource: name, withExtension: "js"), let s = try? String(contentsOf: u, encoding: .utf8) else { continue }
            _ = c.evaluateScript(s)
        }
        _ = c.objectForKeyedSubscript("avvia")?.call(withArguments: [])
        return c
    }
    private func run(_ name: String, _ args: [Any]) { _ = context?.objectForKeyedSubscript(name)?.call(withArguments: args) }

    /// Molte schede si completano insieme: si avvisa una volta sola.
    private func tell() {
        guard !told else { return }
        told = true
        queue.asyncAfter(deadline: .now() + 0.2) { self.told = false; self.changed() }
    }

    private func get(_ i: Int, _ url: String, _ name: String, _ value: String, _ gz: Bool) {
        func reply(_ status: Int, _ body: String) { queue.async { self.run("ponteRisposta", [i, status, body]) } }
        guard let u = URL(string: url) else { return reply(0, "") }
        var r = URLRequest(url: u)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        if !name.isEmpty { r.setValue(value, forHTTPHeaderField: name) }
        if !gz {
            session.dataTask(with: r) { d, resp, _ in
                reply((resp as? HTTPURLResponse)?.statusCode ?? 0, d.map { String(decoding: $0, as: UTF8.self) } ?? "")
            }.resume()
            return
        }
        // Elenco compresso da 20 MB: passa dal disco, mai intero in memoria da chiuso.
        session.downloadTask(with: r) { file, resp, _ in
            guard let file, let status = (resp as? HTTPURLResponse)?.statusCode else { return reply(0, "") }
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("novita-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: out) }
            let open = GzipFile.isGzip(file) ? (GzipFile.decompress(file, to: out) ? out : nil) : file
            reply(status, open.flatMap { try? Data(contentsOf: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? "")
        }.resume()
    }

    // MARK: archivio

    private func file(_ k: String) -> URL {
        folder.appendingPathComponent(String(k.map { $0.isLetter || $0.isNumber ? $0 : "-" }) + ".json")
    }
    private func saved(_ k: String) -> String? {
        if k.hasPrefix("key.") {
            guard let d = Keychain.load(key: RealKey.prefix + k.dropFirst(4)), let s = String(data: d, encoding: .utf8) else { return nil }
            return (try? JSONEncoder().encode([s])).map { String(String(decoding: $0, as: UTF8.self).dropFirst().dropLast()) }
        }
        return try? String(contentsOf: file(k), encoding: .utf8)
    }
    private func save(_ k: String, _ json: String?) {
        if k.hasPrefix("key.") {
            let key = RealKey.prefix + k.dropFirst(4)
            let v = json.flatMap { try? JSONDecoder().decode([String].self, from: Data("[\($0)]".utf8)) }?.first ?? ""
            if v.isEmpty { Keychain.delete(key: key) } else { Keychain.save(Data(v.utf8), key: key) }
            return
        }
        if let json { try? Data(json.utf8).write(to: file(k), options: .atomic) } else { try? FileManager.default.removeItem(at: file(k)) }
    }
}
