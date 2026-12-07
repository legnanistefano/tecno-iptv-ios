import Foundation

// >>> onda5-system
/// Fotografia per i widget "Ora in onda": la scrive l'app nell'App Group
/// (widget-snapshot.json), il widget la legge e costruisce da sé la timeline
/// ai cambi programma, così "in onda ora" avanza anche ad app chiusa.
///
/// Contiene solo canali permessi dal controllo genitori.
struct WidgetSnapshot: Codable, Equatable {

    struct Program: Codable, Hashable {
        let title: String
        let start: Date
        let end: Date
    }

    struct Channel: Codable, Hashable, Identifiable {
        let streamID: String
        let name: String
        let number: Int?
        /// Programmi della guida per le prossime ore (ordinati per inizio).
        let programs: [Program]

        var id: String { streamID }

        /// Link che avvia il canale (vedi DeepLinkRouter: tecno://live/<streamId>).
        var url: URL? { URL(string: "tecno://live/\(streamID)") }

        /// Programma in onda all'istante `date`.
        func program(at date: Date) -> Program? {
            programs.first { $0.start <= date && $0.end > date }
        }

        /// Programma successivo a `date`.
        func nextProgram(after date: Date) -> Program? {
            programs.first { $0.start > date }
        }
    }

    /// Quando l'app l'ha scritta.
    var generatedAt: Date
    /// "preferiti" oppure "recenti" (se non ci sono preferiti).
    var source: String
    /// Canali (max 8) con i programmi delle prossime ore.
    var channels: [Channel]
    /// Ultimo canale guardato.
    var lastChannel: Channel?

    static let fileName = "widget-snapshot.json"

    var isFromFavorites: Bool { source == "preferiti" }

    /// Istanti in cui cambia qualcosa (inizio/fine programmi) dopo `date`, ordinati.
    func changeDates(after date: Date, limit: Int) -> [Date] {
        var set = Set<Date>()
        var all = channels
        if let l = lastChannel { all.append(l) }
        for c in all {
            for p in c.programs {
                if p.start > date { set.insert(p.start) }
                if p.end > date { set.insert(p.end) }
            }
        }
        return Array(set.sorted().prefix(limit))
    }

    // MARK: - lettura / scrittura nell'App Group

    static var fileURL: URL? { AppGroup.fileURL(fileName) }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    @discardableResult
    func save() -> Bool {
        guard let url = WidgetSnapshot.fileURL, let data = try? JSONEncoder().encode(self) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func remove() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
// <<< onda5-system
