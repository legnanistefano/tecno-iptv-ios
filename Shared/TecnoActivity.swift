import Foundation
#if canImport(ActivityKit)
import ActivityKit

// >>> onda5-system
/// Live Activity / Dynamic Island del canale in riproduzione (app e widget).
///
/// Le immagini remote (loghi) non si caricano nelle Live Activity: il widget mostra
/// le iniziali del canale o un simbolo.
@available(iOS 16.1, *)
struct TecnoActivityAttributes: ActivityAttributes {

    struct ContentState: Codable, Hashable {
        /// Nome del canale (es. "Rai 1").
        var channelName: String
        /// Numero del canale nella lista, se noto.
        var channelNumber: Int?
        /// Programma in onda (dalla guida TV), nil se la guida non lo copre.
        var programTitle: String?
        /// Inizio e fine del programma. In differita sono spostati del ritardo,
        /// così la barra segue quello che si sta guardando.
        var programStart: Date?
        var programEnd: Date?
        /// Diretta in pausa.
        var paused: Bool
        /// Avanzamento del programma (0...1) fermo al momento della pausa.
        var pausedProgress: Double?
        /// Registrazione in corso del canale guardato.
        var recording: Bool
        /// Si guarda in ritardo (differita o archivio).
        var timeshifted: Bool
        /// Logo del canale: solo informativo (non caricabile nella Live Activity).
        var logoURL: String?

        /// Intervallo valido del programma (fine dopo l'inizio).
        var programInterval: ClosedRange<Date>? {
            guard let s = programStart, let e = programEnd, e > s else { return nil }
            return s...e
        }

        /// Iniziali del canale ("Rai 1" -> "R1", "Canale 5" -> "C5").
        var initials: String {
            let words = channelName
                .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "|" })
                .filter { !$0.isEmpty }
            let letters = words.prefix(2).compactMap { $0.first }.map { String($0) }
            let s = letters.joined().uppercased()
            return s.isEmpty ? "TV" : s
        }

        /// Stato in breve per l'interfaccia.
        var statusLabel: String {
            if paused { return "In pausa" }
            if timeshifted { return "In differita" }
            return "In diretta"
        }
    }

    /// Nome dell'app (le attività non hanno dati fissi da mostrare).
    var appName: String = "Tecno"
}
// <<< onda5-system
#endif
