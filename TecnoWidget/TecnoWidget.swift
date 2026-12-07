import SwiftUI
import WidgetKit

// Widget di Tecno: scorciatoie fisse che aprono l'app con un link tecno://
//
//   piccolo           -> Ultimo canale
//   medio             -> Ultimo canale, Guida, Preferiti, Cerca
//   schermo bloccato  -> Ultimo canale (rotondo e rettangolare)
//
// >>> onda5-system
// Dati condivisi con l'app tramite App Group (Shared/AppGroup.swift: il nome reale,
// "group.it.iptvremote.app.<TEAMID>" con Impactor, si legge dal profilo incorporato):
//   - "Ora in onda" (TecnoOnAirWidget.swift): programmi dei preferiti da
//     widget-snapshot.json; senza App Group mostra queste scorciatoie fisse.
//   - Live Activity / Dynamic Island del canale in diretta (TecnoLiveActivity.swift, iOS 16.1+).
//   - Pulsanti del Centro di Controllo "Ultimo canale" e "Guida TV" (TecnoControls.swift, iOS 18+).
// <<< onda5-system

// MARK: - link e colori

enum TecnoLink {
    static let lastChannel = URL(string: "tecno://live/last")!
    static let guide = URL(string: "tecno://tab/guida")!
    static let favorites = URL(string: "tecno://tab/live")!
    static let search = URL(string: "tecno://tab/cerca")!
}

enum TecnoPalette {
    /// Colore di accento dell'app (AccentColor dell'app: 0.075 / 0.310 / 0.616).
    static let accent = Color(red: 0.075, green: 0.310, blue: 0.616)
    /// Variante chiara, leggibile sul fondo scuro.
    static let accentLight = Color(red: 0.42, green: 0.66, blue: 1.0)
    static let backgroundTop = Color(red: 0.06, green: 0.09, blue: 0.16)
    static let backgroundBottom = Color(red: 0.02, green: 0.03, blue: 0.06)

    static var background: some View {
        ZStack {
            LinearGradient(colors: [backgroundTop, backgroundBottom],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Alone di accento in alto a destra.
            RadialGradient(colors: [accent.opacity(0.55), .clear],
                           center: .topTrailing, startRadius: 4, endRadius: 170)
        }
    }
}

// MARK: - timeline (contenuto fisso)

struct TecnoEntry: TimelineEntry {
    let date: Date
}

struct TecnoProvider: TimelineProvider {
    func placeholder(in context: Context) -> TecnoEntry { TecnoEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (TecnoEntry) -> Void) {
        completion(TecnoEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TecnoEntry>) -> Void) {
        // Solo azioni fisse: nessun aggiornamento necessario.
        completion(Timeline(entries: [TecnoEntry(date: Date())], policy: .never))
    }
}

// MARK: - sfondo compatibile iOS 16 / 17+

extension View {
    /// iOS 17+ vuole containerBackground (e aggiunge da sé i margini);
    /// su iOS 16 lo sfondo e i margini li mette il widget.
    @ViewBuilder
    func tecnoWidgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget) { TecnoPalette.background }
        } else {
            self.padding(14).background(TecnoPalette.background)
        }
    }

    /// Fondo per i widget dello schermo bloccato (il sistema li colora da sé).
    @ViewBuilder
    func tecnoAccessoryBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(for: .widget) { Color.clear }
        } else {
            self
        }
    }
}

// MARK: - viste

/// Marchio in alto: icona TV + "Tecno".
struct TecnoBrand: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "tv.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(TecnoPalette.accent))
                .widgetAccentable()
            Text("Tecno")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}

/// Piccolo: un solo grande tasto "Ultimo canale".
struct SmallTecnoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TecnoBrand()
            Spacer(minLength: 6)
            ZStack {
                Circle()
                    .fill(TecnoPalette.accent)
                    .frame(width: 46, height: 46)
                    .shadow(color: TecnoPalette.accent.opacity(0.6), radius: 8)
                Image(systemName: "play.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 2)
            }
            .widgetAccentable()
            Spacer(minLength: 6)
            Text("Ultimo canale")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text("Riprendi la diretta")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(TecnoPalette.accentLight)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(TecnoLink.lastChannel)
    }
}

/// Medio: quattro tasti (ogni tasto è un Link diverso).
struct MediumTecnoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TecnoBrand()
            HStack(spacing: 8) {
                tile("Ultimo canale", "play.fill", TecnoLink.lastChannel, highlighted: true)
                tile("Guida", "list.bullet.rectangle", TecnoLink.guide)
            }
            HStack(spacing: 8) {
                tile("Preferiti", "star.fill", TecnoLink.favorites)
                tile("Cerca", "magnifyingglass", TecnoLink.search)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(TecnoLink.favorites)
    }

    private func tile(_ title: String, _ icon: String, _ url: URL, highlighted: Bool = false) -> some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(highlighted ? Color.white : TecnoPalette.accentLight)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle().fill(highlighted ? TecnoPalette.accent : Color.white.opacity(0.08))
                    )
                    .widgetAccentable()
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(highlighted ? TecnoPalette.accent.opacity(0.35) : Color.white.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(highlighted ? TecnoPalette.accentLight.opacity(0.45) : Color.white.opacity(0.08),
                                  lineWidth: 1)
            )
        }
    }
}

/// Schermo bloccato, rotondo: tasto play.
struct CircularTecnoView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .widgetAccentable()
                Text("Tecno")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
            }
        }
        .widgetURL(TecnoLink.lastChannel)
        .accessibilityLabel("Tecno, ultimo canale")
    }
}

/// Schermo bloccato, rettangolare: "Ultimo canale".
struct RectangularTecnoView: View {
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(Color.white.opacity(0.2))
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .widgetAccentable()
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Tecno")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .widgetAccentable()
                Text("Ultimo canale")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .widgetURL(TecnoLink.lastChannel)
    }
}

struct TecnoWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TecnoEntry

    var body: some View {
        switch family {
        case .systemMedium:
            MediumTecnoView().tecnoWidgetBackground()
        case .accessoryCircular:
            CircularTecnoView().tecnoAccessoryBackground()
        case .accessoryRectangular:
            RectangularTecnoView().tecnoAccessoryBackground()
        default:
            SmallTecnoView().tecnoWidgetBackground()
        }
    }
}

// MARK: - widget

struct TecnoWidget: Widget {
    let kind = "TecnoWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TecnoProvider()) { entry in
            TecnoWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Tecno")
        .description("Riprendi l'ultimo canale, apri la guida, i preferiti o la ricerca.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct TecnoWidgetBundle: WidgetBundle {
    // >>> onda5-system: widget in base alla versione di iOS (deployment target 16.0).
    // Scelta in cima, fuori dal result builder (tipi opachi con disponibilità limitata,
    // SE-0360): Live Activity da iOS 16.1, controlli del Centro di Controllo da iOS 18.
    var body: some Widget {
        if #available(iOS 16.1, *) {
            return widgetsFrom16_1
        } else {
            return baseWidgets
        }
    }

    @WidgetBundleBuilder
    private var baseWidgets: some Widget {
        TecnoWidget()
        TecnoOnAirWidget()
    }

    @available(iOS 16.1, *)
    private var widgetsFrom16_1: some Widget {
        if #available(iOS 18.0, *) {
            return widgetsFrom18
        } else {
            return liveActivityWidgets
        }
    }

    @available(iOS 16.1, *)
    @WidgetBundleBuilder
    private var liveActivityWidgets: some Widget {
        TecnoWidget()
        TecnoOnAirWidget()
        TecnoLiveActivityWidget()
    }

    @available(iOS 18.0, *)
    @WidgetBundleBuilder
    private var widgetsFrom18: some Widget {
        TecnoWidget()
        TecnoOnAirWidget()
        TecnoLiveActivityWidget()
        UltimoCanaleControl()
        GuidaTVControl()
    }
    // <<< onda5-system
}
