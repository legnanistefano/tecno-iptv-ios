import Foundation
import Combine

/// Una registrazione di una diretta salvata su disco (Documents/Recordings).
struct Recording: Identifiable, Hashable {
    let url: URL
    let date: Date
    let size: Int64

    var id: String { url.path }
    /// Nome leggibile, es. "Rai 1 2026-12-04 21.15".
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Percorsi delle registrazioni. Funzioni pure (nessun attore): si possono usare ovunque.
enum RecordingPaths {

    /// Cartella finale, visibile anche nell'app "File": Documents/Recordings.
    static let dir: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = docs.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Cartella nascosta dove VLC scrive mentre registra (una sottocartella per
    /// registrazione): il file compare fra le registrazioni solo quando è chiuso.
    static let staging: URL = {
        let d = dir.appendingPathComponent(".in-corso", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Nuova cartella di lavoro per una registrazione.
    static func newSession() -> URL {
        let d = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return f
    }()

    /// Nome di file sicuro a partire dal nome del canale.
    static func clean(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let mapped = String(s.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) })
        let t = mapped.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return t.isEmpty ? "Registrazione" : String(t.prefix(60))
    }
}

/// Elenco, salvataggio ed eliminazione delle registrazioni delle dirette.
@MainActor
final class RecordingStore: ObservableObject {

    static let shared = RecordingStore()

    @Published private(set) var items: [Recording] = []

    private init() { reload() }

    func reload() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: RecordingPaths.dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        items = urls.compactMap { u -> Recording? in
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            return Recording(url: u,
                             date: v.creationDate ?? v.contentModificationDate ?? Date(),
                             size: Int64(v.fileSize ?? 0))
        }
        .sorted { $0.date > $1.date }
    }

    func delete(_ r: Recording) {
        try? FileManager.default.removeItem(at: r.url)
        reload()
    }

    /// Chiude una registrazione: sposta il file scritto da VLC (in `session`) nella
    /// cartella finale come "<Canale> <yyyy-MM-dd HH.mm>.<ext>". Restituisce nil se
    /// non c'è nulla da salvare (file assente o vuoto).
    @discardableResult
    func finalize(session: URL, producedPath: String?, channel: String, start: Date) -> URL? {
        let fm = FileManager.default
        defer {
            try? fm.removeItem(at: session)
            reload()
        }
        var candidates = files(in: session)
        if let p = producedPath, fm.fileExists(atPath: p) {
            let u = URL(fileURLWithPath: p)
            if !candidates.contains(where: { $0.standardizedFileURL == u.standardizedFileURL }) {
                candidates.insert(u, at: 0)
            }
        }
        // Il file più grande è la registrazione (VLC ne crea uno solo).
        guard let main = candidates.max(by: { size(of: $0) < size(of: $1) }) else { return nil }
        guard size(of: main) > 0 else {
            try? fm.removeItem(at: main)
            return nil
        }
        let ext = main.pathExtension.isEmpty ? "ts" : main.pathExtension
        let base = "\(RecordingPaths.clean(channel)) \(RecordingPaths.stamp.string(from: start))"
        let dest = uniqueURL(base: base, ext: ext)
        do {
            try fm.moveItem(at: main, to: dest)
        } catch {
            return nil
        }
        return dest
    }

    /// Registrazioni rimaste a metà (app chiusa di colpo mentre registrava):
    /// le recupera come "Registrazione <data>". Da chiamare quando nessun player è aperto.
    func recoverInterrupted() {
        let fm = FileManager.default
        let sessions = (try? fm.contentsOfDirectory(at: RecordingPaths.staging,
                                                    includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])) ?? []
        for s in sessions {
            // Toccata da poco: probabilmente una registrazione appena fermata che si sta
            // ancora salvando (finalize la sistemerà lei).
            let recent = ([s] + files(in: s)).contains { u in
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return Date().timeIntervalSince(d) < 15
            }
            if recent { continue }
            for f in files(in: s) where size(of: f) > 0 {
                let date = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                let ext = f.pathExtension.isEmpty ? "ts" : f.pathExtension
                let dest = uniqueURL(base: "Registrazione \(RecordingPaths.stamp.string(from: date))", ext: ext)
                try? fm.moveItem(at: f, to: dest)
            }
            try? fm.removeItem(at: s)
        }
        reload()
    }

    // MARK: - supporto

    private func files(in dir: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    private func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// "<base>.<ext>", oppure "<base> (2).<ext>" se esiste già.
    private func uniqueURL(base: String, ext: String) -> URL {
        let fm = FileManager.default
        var url = RecordingPaths.dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = RecordingPaths.dir.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
