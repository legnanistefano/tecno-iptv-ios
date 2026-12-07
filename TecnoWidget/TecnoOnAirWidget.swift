import SwiftUI
import WidgetKit

// >>> onda5-system
// Widget "Ora in onda": programmi dei canali preferiti letti dalla fotografia che
// l'app scrive nell'App Group (Shared/WidgetSnapshot.swift). La timeline ha una voce
// a ogni cambio programma, così "in onda ora" avanza da solo anche ad app chiusa.
//
//   schermo bloccato, rettangolare -> primo preferito: nome, programma, barra/orario
//   schermo bloccato, in linea     -> "Rai 1 · Tg1"
//   medio                          -> "Ora in onda sui preferiti": 4 righe canale/programma/orario
//
// Senza fotografia (niente App Group o nessun account) mostra le scorciatoie fisse.

struct OnAirEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct OnAirProvider: TimelineProvider {
    func placeholder(in context: Context) -> OnAirEntry {
        OnAirEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (OnAirEntry) -> Void) {
        completion(OnAirEntry(date: Date(), snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<OnAirEntry>) -> Void) {
        let now = Date()
        guard let snap = WidgetSnapshot.load() else {
            // Contenuto fisso: si ricontrolla ogni tanto (l'app ricarica comunque i widget).
            completion(Timeline(entries: [OnAirEntry(date: now, snapshot: nil)],
                                policy: .after(now.addingTimeInterval(6 * 3600))))
            return
        }
        var entries = [OnAirEntry(date: now, snapshot: snap)]
        let limit = 60
        let changes = snap.changeDates(after: now, limit: limit)
        for d in changes {
            entries.append(OnAirEntry(date: d, snapshot: snap))
        }
        // onda5-fix: elenco tagliato → si ricarica proprio all'ultima voce (oltre ci sono
        // altri cambi di programma). Guida salvata esaurita → si riprova di rado: l'app
        // ricarica comunque i widget quando riscrive la fotografia.
        let next: Date
        if let last = changes.last {
            next = changes.count >= limit ? last : last.addingTimeInterval(30 * 60)
        } else {
            next = now.addingTimeInterval(3 * 3600)
        }
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

// MARK: - formati

enum OnAirFormat {
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func range(_ p: WidgetSnapshot.Program) -> String {
        "\(clock.string(from: p.start))–\(clock.string(from: p.end))"
    }
}

// MARK: - viste

/// Schermo bloccato, rettangolare: primo canale con programma in onda e barra.
struct OnAirRectangularView: View {
    let channel: WidgetSnapshot.Channel
    let date: Date

    var body: some View {
        let now = channel.program(at: date)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "tv")
                    .font(.system(size: 11, weight: .bold))
                    .widgetAccentable()
                Text(channel.name)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .widgetAccentable()
            }
            Text(now?.title ?? "Guida non disponibile")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let p = now, p.end > p.start {
                ProgressView(timerInterval: p.start...p.end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                Text(OnAirFormat.range(p))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            } else if let n = channel.nextProgram(after: date) {
                Text("\(OnAirFormat.clock.string(from: n.start)) \(n.title)")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(channel.url)
    }
}

/// Schermo bloccato, in linea: "Rai 1 · Tg1".
struct OnAirInlineView: View {
    let channel: WidgetSnapshot.Channel
    let date: Date

    var body: some View {
        let title = channel.program(at: date)?.title
        Text(title.map { "\(channel.name) · \($0)" } ?? channel.name)
            .widgetURL(channel.url)
    }
}

/// Medio: "Ora in onda sui preferiti", una riga per canale (ognuna è un Link).
struct OnAirMediumView: View {
    let snapshot: WidgetSnapshot
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                TecnoBrand()
                Spacer(minLength: 4)
                Text(snapshot.isFromFavorites ? "Ora in onda sui preferiti" : "Ora in onda sui recenti")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TecnoPalette.accentLight)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            ForEach(Array(snapshot.channels.prefix(4))) { ch in
                row(ch)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(snapshot.isFromFavorites ? TecnoLink.favorites : TecnoLink.lastChannel)
    }

    @ViewBuilder
    private func row(_ ch: WidgetSnapshot.Channel) -> some View {
        let p = ch.program(at: date)
        if let url = ch.url {
            Link(destination: url) { rowContent(ch, p) }
        } else {
            rowContent(ch, p)
        }
    }

    private func rowContent(_ ch: WidgetSnapshot.Channel, _ p: WidgetSnapshot.Program?) -> some View {
        HStack(spacing: 6) {
            Text(ch.name)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .frame(width: 78, alignment: .leading)
            Text(p?.title ?? "—")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let p {
                Text(OnAirFormat.range(p))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(TecnoPalette.accentLight)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 22)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
    }
}

struct OnAirEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OnAirEntry

    /// Canale da mostrare sullo schermo bloccato: il primo preferito, se no l'ultimo visto.
    private var firstChannel: WidgetSnapshot.Channel? {
        entry.snapshot?.channels.first ?? entry.snapshot?.lastChannel
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            if let ch = firstChannel {
                OnAirInlineView(channel: ch, date: entry.date).tecnoAccessoryBackground()
            } else {
                Text("Tecno · Ultimo canale")
                    .widgetURL(TecnoLink.lastChannel)
                    .tecnoAccessoryBackground()
            }
        case .accessoryRectangular:
            if let ch = firstChannel {
                OnAirRectangularView(channel: ch, date: entry.date).tecnoAccessoryBackground()
            } else {
                RectangularTecnoView().tecnoAccessoryBackground()
            }
        default:
            if let snap = entry.snapshot, !snap.channels.isEmpty {
                OnAirMediumView(snapshot: snap, date: entry.date).tecnoWidgetBackground()
            } else {
                MediumTecnoView().tecnoWidgetBackground()
            }
        }
    }
}

// MARK: - widget

struct TecnoOnAirWidget: Widget {
    let kind = "TecnoOnAirWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: OnAirProvider()) { entry in
            OnAirEntryView(entry: entry)
        }
        .configurationDisplayName("Ora in onda")
        .description("Cosa c'è adesso sui tuoi canali preferiti. Tocca un canale per guardarlo.")
        .supportedFamilies([.systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
// <<< onda5-system
