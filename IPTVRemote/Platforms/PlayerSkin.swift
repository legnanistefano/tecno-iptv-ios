import SwiftUI
import XtreamKit

// Comandi del lettore con l'aspetto della piattaforma. PlayerView resta lo stesso (VLC, ripresa,
// episodio successivo, gesti): qui cambia solo quello che si vede sopra il video.

/// Presente nell'ambiente quando il lettore si apre da una piattaforma: parte in orizzontale
/// e usa i comandi di `platform.app.controls`.
struct PlayerSkin {
    let platform: PlatformID
    var title: PTitle?
    /// Nome della serie.
    var heading: String?
}

private struct PlayerSkinKey: EnvironmentKey { static let defaultValue: PlayerSkin? = nil }
extension EnvironmentValues {
    var playerSkin: PlayerSkin? {
        get { self[PlayerSkinKey.self] }
        set { self[PlayerSkinKey.self] = newValue }
    }
}

/// Tutto quello che i comandi possono mostrare o fare. Creato da PlayerView a ogni disegno.
@MainActor
struct PlayerSkinContext {
    let platform: PlatformID
    let app: AppState
    let title: PTitle?
    /// Film: titolo. Serie: nome della serie. Diretta: programma in onda (o canale).
    let name: String
    /// Serie: "S1 E3 · Titolo". Diretta: nome del canale. Film: nil.
    let detail: String?
    let live: Bool
    let playing: Bool
    /// Sta caricando o non è riuscito a partire: niente pulsanti al centro.
    let waiting: Bool
    /// Comandi visibili. Falso solo con `videoOnTop` in verticale: la pagina sotto il video resta sempre.
    let shown: Bool
    /// 0...1. In diretta è l'avanzamento del programma (nil senza guida).
    let position: Double?
    /// "12:04" / "-31:20" / "43:24". In diretta: inizio e fine del programma, "20:30" / "" / "22:15".
    let elapsed: String
    let remaining: String
    let total: String
    /// Secondi totali (0 = non noti o diretta).
    let duration: Double
    let seekable: Bool
    let hasNext: Bool
    let hasPrevious: Bool
    let episodes: [EpisodeQueueItem]
    let episodeIndex: Int
    let channels: [XtreamLiveStream]
    let channelIndex: Int
    /// Programma dopo quello in onda.
    let nextProgram: EPGProgram?
    /// Si può ripartire dall'inizio del programma (canali con archivio).
    let canRestartLive: Bool
    /// In ritardo sulla diretta.
    let behindLive: Bool
    let rate: Float
    let recording: Bool
    let canMinimize: Bool
    /// Margini dell'area sicura, già con un minimo.
    let insets: EdgeInsets

    let close: () -> Void
    let toggle: () -> Void
    /// Secondi, anche negativi.
    let skip: (Int32) -> Void
    /// Mentre si trascina la barra: posizione 0...1; nil = dito alzato.
    let scrub: (Double?) -> Void
    let next: () -> Void
    let previous: () -> Void
    let playEpisode: (Int) -> Void
    /// On demand: dall'inizio. Diretta con archivio: dall'inizio del programma.
    let restart: () -> Void
    let goLive: () -> Void
    /// Canale dopo (1) o prima (-1).
    let zap: (Int) -> Void
    let showChannels: () -> Void
    let record: () -> Void
    /// Foglio audio e sottotitoli.
    let tracks: () -> Void
    /// Foglio velocità e sincronia.
    let tuning: () -> Void
    let setRate: (Float) -> Void
    let airPlay: () -> Void
    let chromecast: () -> Void
    let pip: () -> Void
    let minimize: () -> Void
    /// Adatta / Riempi.
    let fit: () -> Void
    /// true = i comandi restano a schermo (un pannello è aperto); false = tornano a sparire da soli.
    let hold: (Bool) -> Void
    let say: (String) -> Void
    /// In verticale: video in alto, largo quanto lo schermo (16:9), a `insets.top` dal bordo.
    let videoOnTop: (Bool) -> Void
    /// Chiude il lettore e apre una pagina della piattaforma.
    let leave: (PRoute) -> Void

    /// "0:45" di un punto della barra.
    func clock(at p: Double) -> String { Self.clock(duration * p) }
    static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]
    static func label(_ r: Float) -> String {
        r == r.rounded() ? "\(Int(r))x" : (String(format: "%.2f", r).replacingOccurrences(of: ".", with: ",") + "x").replacingOccurrences(of: "0x", with: "x")
    }
}

// MARK: - pezzi per comporre i comandi

/// Pulsante con icona "ic-<nome>", area di tocco 46x46.
struct PCtl: View {
    let icon: String
    let label: String
    var size: CGFloat = 26
    var area: CGFloat = 46
    let action: () -> Void
    init(_ icon: String, _ label: String, size: CGFloat = 26, area: CGFloat = 46, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.size = size; self.area = area; self.action = action
    }
    var body: some View {
        Button(action: action) { PIcon(icon, size).frame(width: area, height: area).contentShape(Rectangle()) }
            .buttonStyle(PPress(scale: 0.9)).accessibilityLabel(label)
    }
}

/// Freccia circolare con il 10 dentro.
struct PSkip: View {
    let c: PlayerSkinContext
    let back: Bool
    var size: CGFloat = 42
    var body: some View {
        Button { c.skip(back ? -10 : 10) } label: {
            PIcon(back ? "back10" : "fwd10", size)
                .overlay { Text("10").font(.system(size: size * 0.3, weight: .bold)).offset(y: size * 0.04) }
                .frame(width: max(60, size + 14), height: max(60, size + 14)).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.88))
        .shadow(color: .black.opacity(0.7), radius: 4)
        .accessibilityLabel(back ? "Indietro di 10 secondi" : "Avanti di 10 secondi")
    }
}

/// Play/pausa grande. `fill` = cerchio pieno dietro, `ring` = bordo.
struct PPlayPause: View {
    let c: PlayerSkinContext
    var size: CGFloat = 38
    var area: CGFloat = 70
    var fill: Color = .clear
    var ring: Color = .clear
    var body: some View {
        Button(action: c.toggle) {
            PIcon(c.playing ? "pause" : "play", size).frame(width: area, height: area)
                .background(fill, in: Circle()).overlay(Circle().strokeBorder(ring, lineWidth: 2)).contentShape(Circle())
        }
        .buttonStyle(PPress(scale: 0.9))
        .shadow(color: .black.opacity(0.55), radius: 4)
        .accessibilityLabel(c.playing ? "Pausa" : "Riproduci")
    }
}

/// Icona e scritta affiancate: "Prossimo episodio", "Torna alla diretta".
struct PText2: View {
    let text: String
    let icon: String
    let font: Font
    let action: () -> Void
    init(_ text: String, icon: String, font: Font = .system(size: 15, weight: .semibold), action: @escaping () -> Void) {
        self.text = text; self.icon = icon; self.font = font; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { PIcon(icon, 20); Text(text).font(font).lineLimit(1) }
                .padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).shadow(color: .black.opacity(0.7), radius: 3)
    }
}

/// Barra di avanzamento da trascinare, con il tempo sopra il dito. In diretta è solo da guardare.
struct PSeek: View {
    let c: PlayerSkinContext
    var tint: Color = .white
    var track: Color = .white.opacity(0.34)
    var height: CGFloat = 4
    var knob: CGFloat = 16
    var knobColor: Color?
    /// Bordo attorno al pallino.
    var ring: Color?
    @State private var drag: Double?

    private var value: Double { drag ?? c.position ?? 0 }
    private var active: Bool { c.seekable && !c.live }

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(track).frame(height: height)
                Capsule().fill(tint).frame(width: w * CGFloat(min(max(value, 0), 1)), height: height)
                if active, knob > 0 {
                    Circle().fill(knobColor ?? tint)
                        .overlay { if let ring { Circle().strokeBorder(ring, lineWidth: 2) } }
                        .frame(width: knob, height: knob)
                        .scaleEffect(drag == nil ? 1 : 1.35)
                        .offset(x: w * CGFloat(min(max(value, 0), 1)) - knob / 2)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                if let drag {
                    Text(c.clock(at: drag)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color(hex: 0x20242e, 0.95), in: Capsule())
                        .fixedSize()
                        .frame(width: 80).offset(x: w * CGFloat(drag) - 40, y: -26)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard active else { return }
                        let p = min(max(Double(v.location.x / w), 0), 1)
                        drag = p
                        c.scrub(p)
                    }
                    .onEnded { _ in
                        guard drag != nil else { return }
                        c.scrub(nil)
                        // Un attimo prima di seguire di nuovo il video, se no la barra salta indietro.
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            drag = nil
                        }
                    },
                including: active ? .all : .none
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(c.live ? "Avanzamento del programma" : "Avanzamento")
        .accessibilityValue(c.live ? "" : "\(c.elapsed) di \(c.total)")
        .accessibilityAdjustableAction { d in
            guard active else { return }
            c.skip(d == .increment ? 10 : -10)
        }
    }
}

/// Struttura tipica: riga in alto, pulsanti al centro, righe in basso. Le sfumature non prendono i tocchi.
struct PControls<Top: View, Middle: View, Bottom: View>: View {
    let c: PlayerSkinContext
    var shade: Double = 0.7
    @ViewBuilder var top: () -> Top
    @ViewBuilder var middle: () -> Middle
    @ViewBuilder var bottom: () -> Bottom
    var body: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(shade), .black.opacity(0.15), .black.opacity(0.15), .black.opacity(shade)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            if !c.waiting { middle() }
            VStack(spacing: 0) {
                top()
                Spacer(minLength: 0)
                bottom()
            }
            .padding(.top, c.insets.top).padding(.bottom, c.insets.bottom)
            .padding(.leading, c.insets.leading).padding(.trailing, c.insets.trailing)
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
    }
}

/// Pulsanti al centro uguali per quasi tutte: −10, play, +10. In diretta canale prima / dopo.
struct PCenter: View {
    let c: PlayerSkinContext
    var spacing: CGFloat = 62
    var skip: CGFloat = 42
    var size: CGFloat = 38
    var fill: Color = .clear
    var ring: Color = .clear
    var body: some View {
        HStack(spacing: spacing) {
            if c.live {
                if c.channels.count > 1 { PCtl("back", "Canale precedente", size: 30, area: 60) { c.zap(-1) } }
            } else if c.seekable { PSkip(c: c, back: true, size: skip) }
            PPlayPause(c: c, size: size, fill: fill, ring: ring)
            if c.live {
                if c.channels.count > 1 { PCtl("next", "Canale successivo", size: 30, area: 60) { c.zap(1) } }
            } else if c.seekable { PSkip(c: c, back: false, size: skip) }
        }
    }
}

/// Velocità: menu di iOS sopra il pulsante che gli si dà.
struct PSpeed<L: View>: View {
    let c: PlayerSkinContext
    @ViewBuilder var label: () -> L
    var body: some View {
        Menu {
            ForEach(PlayerSkinContext.rates, id: \.self) { r in
                Button { c.setRate(r) } label: {
                    if abs(r - c.rate) < 0.01 { Label(PlayerSkinContext.label(r), systemImage: "checkmark") } else { Text(PlayerSkinContext.label(r)) }
                }
            }
            Button { c.tuning() } label: { Label("Sincronia audio e sottotitoli", systemImage: "slider.horizontal.3") }
        } label: { label().frame(minWidth: 46, minHeight: 46).contentShape(Rectangle()) }
        .accessibilityLabel("Velocità, \(PlayerSkinContext.label(c.rate))")
    }
}

/// Funzioni di Tecno senza un posto nei comandi originali: formato, finestra piccola, Chromecast…
struct PMore<L: View>: View {
    let c: PlayerSkinContext
    @ViewBuilder var label: () -> L
    var body: some View {
        Menu {
            Button { c.fit() } label: { Label("Adatta o riempi lo schermo", systemImage: "arrow.up.left.and.arrow.down.right") }
            Button { c.pip() } label: { Label("Finestra piccola", systemImage: "pip.enter") }
            Button { c.chromecast() } label: { Label("Trasmetti a Chromecast", systemImage: "tv.and.mediabox") }
            Button { c.airPlay() } label: { Label("AirPlay", systemImage: "airplayvideo") }
            if c.canMinimize { Button { c.minimize() } label: { Label("Riduci", systemImage: "chevron.down") } }
            if c.live {
                Button { c.record() } label: {
                    Label(c.recording ? "Ferma registrazione" : "Registra", systemImage: c.recording ? "stop.circle" : "record.circle")
                }
                if c.channels.count > 1 { Button { c.showChannels() } label: { Label("Lista canali", systemImage: "list.bullet") } }
            } else {
                Button { c.restart() } label: { Label("Dall'inizio", systemImage: "arrow.counterclockwise") }
            }
        } label: { label().frame(width: 46, height: 46).contentShape(Rectangle()) }
        .accessibilityLabel("Altre opzioni")
    }
}
