import SwiftUI
import XtreamKit

// Cornice comune: schede, barra in basso, pagine, fogli, avvisi e lettore di una piattaforma.
// L'aspetto lo decide ogni piattaforma in Platforms/Apps/<Nome>.swift.

struct PTab: Identifiable {
    let id: String
    let label: String
    /// Icona "ic-<nome>" (e quella della scheda attiva, se diversa).
    let icon: String
    var iconOn: String?
}

/// Quello che ogni piattaforma deve fornire.
@MainActor
protocol PlatformApp {
    static var tabs: [PTab] { get }
    static var background: Color { get }
    /// Colore delle barre di avanzamento del lettore e dei controlli di sistema.
    static var tint: Color { get }
    /// Altezza occupata dalla barra sopra l'area sicura in basso (lo spazio che le pagine lasciano in fondo).
    static var barHeight: CGFloat { get }
    /// Spazio occupato adesso dalla barra: di norma `barHeight`; 0 nelle pagine che la nascondono.
    static func barSpace(_ s: PlatformSession) -> CGFloat
    /// La barra in basso, già a tutta larghezza (di solito un `PTabBar`).
    static func bar(_ s: PlatformSession) -> AnyView
    /// Contenuto di una scheda.
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView
    /// Pagina aperta sopra le schede.
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView
    /// Comandi del lettore.
    static func controls(_ c: PlayerSkinContext) -> AnyView
}

extension PlatformApp {
    @MainActor static func barSpace(_ s: PlatformSession) -> CGFloat { barHeight }
}

extension PlatformID {
    /// Le altre hanno la pagina comune (NewsApp).
    @MainActor var app: PlatformApp.Type { native ?? NewsApp.self }
    @MainActor var native: PlatformApp.Type? {
        switch self {
        case .netflix: return NetflixApp.self
        case .prime: return PrimeApp.self
        case .disney: return DisneyApp.self
        case .sky: return SkyApp.self
        case .apple: return AppleApp.self
        case .paramount: return ParamountApp.self
        case .discovery: return DiscoveryApp.self
        case .mediaset: return MediasetApp.self
        case .rai: return RaiApp.self
        case .tim: return TimApp.self
        default: return nil
        }
    }
}

struct PlatformHost: View {
    @EnvironmentObject private var app: AppState
    let id: PlatformID
    @ObservedObject var mini: MiniPlayerCenter
    @StateObject private var box = Box()

    /// La sessione nasce al primo disegno, quando `app` è disponibile.
    @MainActor private final class Box: ObservableObject {
        var session: PlatformSession?
        func get(_ id: PlatformID, _ app: AppState) -> PlatformSession {
            if let session, session.id == id { return session }
            let n = PlatformSession(id: id, app: app, firstTab: "")
            session = n
            return n
        }
    }

    var body: some View { PlatformStage(s: box.get(id, app), mini: mini).id(id) }
}

private struct PlatformStage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var mini: MiniPlayerCenter
    private var look: PlatformApp.Type { s.look }
    private var miniSpace: CGFloat { mini.isActive ? 104 : 0 }
    /// Niente pagine, fogli o lettore sopra le schede.
    private var tabsVisible: Bool { s.path.isEmpty && s.sheet == nil && s.playing == nil }

    var body: some View {
        ZStack(alignment: .bottom) {
            look.background.ignoresSafeArea()
            NavigationStack(path: $s.path) {
                ZStack {
                    look.background.ignoresSafeArea()
                    ForEach(look.tabs) { t in
                        if s.visited.contains(t.id) {
                            look.tab(t.id, s)
                                .opacity(t.id == s.tab ? 1 : 0)
                                .allowsHitTesting(t.id == s.tab)
                                .accessibilityHidden(t.id != s.tab)
                                .environment(\.pActive, t.id == s.tab && tabsVisible)
                        }
                    }
                }
                .environment(\.pBarSpace, look.barHeight + miniSpace)     // qui la barra c'è sempre
                .modifier(PlainPage(background: look.background))
                .navigationDestination(for: PRoute.self) { r in
                    look.page(r, s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(PlainPage(background: look.background))
                }
            }
            .environment(\.pBarSpace, look.barSpace(s) + miniSpace)
            look.bar(s)
        }
        // La tastiera copre la barra invece di spingerla in alto.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .foregroundStyle(.white)
        .tint(look.tint)
        // Rotazione (anche quella del lettore che si chiude): le misure di PScreen si rileggono.
        .background {
            GeometryReader { g in
                Color.clear.onChange(of: g.size) { _ in Task { @MainActor in s.objectWillChange.send() } }
            }
            .ignoresSafeArea()
        }
        .overlay { opening }
        .overlay(alignment: .bottom) { PToast(text: s.toast).padding(.bottom, look.barSpace(s) + 18) }
        .environment(\.colorScheme, .dark)
        .sheet(item: $s.sheet, onDismiss: { s.sheetClosed() }) { sheet in
            PSheetFrame(s: s, sheet: sheet)
        }
        .alert(s.ask?.title ?? "", isPresented: Binding(get: { s.ask != nil }, set: { if !$0 { s.ask = nil } }), presenting: s.ask) { a in
            Button("Annulla", role: .cancel) {}
            Button(a.button, role: a.destructive ? .destructive : nil) { a.action() }
        } message: { a in Text(a.message) }
        .fullScreenCover(item: $s.playing, onDismiss: { s.playerClosed() }) { p in
            PPlayerCover(play: p, skin: s.look == NewsApp.self ? nil : s.id).environmentObject(s.app)
        }
        // Video ridotto partendo da un foglio (Download): il foglio coprirebbe il mini-lettore.
        .onChange(of: mini.isActive) { on in if on { s.sheet = nil } }
        // Piattaforma chiusa da fuori (promemoria, widget, Siri): niente fogli rimasti sopra Tecno.
        .onReceive(s.store.$open) { o in
            guard o == nil else { return }
            s.cancelOpening()
            if s.sheet != nil { s.sheet = nil }
            if s.ask != nil { s.ask = nil }
        }
    }

    @ViewBuilder private var opening: some View {
        if s.opening != nil {
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 16) {
                    ProgressView().tint(.white).scaleEffect(1.3)
                    Button("Annulla") { s.cancelOpening() }.font(.system(size: 16, weight: .semibold)).frame(minHeight: 44)
                }
            }
            .transition(.opacity)
        }
    }
}

/// Lettore con i comandi della piattaforma.
struct PPlayerCover: View {
    let play: PPlay
    /// nil = comandi normali di Tecno.
    let skin: PlatformID?
    var body: some View {
        PlayerView(url: play.url, title: play.name, live: play.live, resumeKey: play.resumeKey,
                   channels: play.channels, channelIndex: play.channelIndex,
                   episodes: play.episodes, episodeIndex: play.episodeIndex)
            .environment(\.playerSkin, skin.flatMap { $0.native == nil ? nil : $0 }.map { PlayerSkin(platform: $0, title: play.title, heading: play.heading) })
    }
}

/// Barra di sistema nascosta, gesto per tornare indietro acceso, sfondo della piattaforma.
private struct PlainPage: ViewModifier {
    let background: Color
    func body(content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .background(background.ignoresSafeArea())
            .background(PSwipeBack())
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
    }
}

/// Foglio dal basso, con gli avvisi visibili anche qui sopra.
private struct PSheetFrame: View {
    @ObservedObject var s: PlatformSession
    let sheet: PSheet
    var body: some View {
        sheet.view
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) { PToast(text: s.toast).padding(.bottom, 24) }
            .presentationDetents(sheet.detents)
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
    }
}

struct PToast: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.system(size: 15, weight: .medium)).multilineTextAlignment(.center).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 11)
                .background(Color(hex: 0x2a303c, 0.97), in: Capsule())
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .padding(.horizontal, 24)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isStaticText)
        }
    }
}

// MARK: - barra in basso

/// Barra delle schede: piatta a tutta larghezza oppure a capsula sospesa.
struct PTabBar: View {
    @ObservedObject var s: PlatformSession
    let tabs: [PTab]
    /// nil = piatta; altrimenti margine ai lati della capsula.
    var floating: CGFloat?
    /// Altezza dei pulsanti (senza l'area sicura).
    var height: CGFloat = 50
    var background: Color = Color(hex: 0x1b1b1b)
    /// Sfocatura sotto il colore: `background` deve avere un po' di trasparenza.
    var blur = false
    /// Riga sottile sopra la barra piatta.
    var line: Color?
    var on: Color = .white
    var off: Color = .white.opacity(0.6)
    /// Sfondo del pulsante attivo (barra a capsula).
    var onFill: Color = .clear
    var iconSize: CGFloat = 25
    var spacing: CGFloat = 3
    var font: Font = .system(size: 10, weight: .medium)
    var fontOn: Font?
    var tracking: CGFloat = 0
    var showLabels = true
    /// Icona speciale per una scheda (per esempio il profilo); nil = quella normale.
    var special: ((PTab, Bool) -> AnyView?)?

    var body: some View {
        if let floating {
            row.padding(4).frame(height: height)
                .background { if blur { Capsule().fill(.ultraThinMaterial) } }
                .background(background, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.45), radius: 13, y: 8)
                .padding(.horizontal, floating)
        } else {
            row.frame(height: height)
                .background {
                    ZStack {
                        if blur { Rectangle().fill(.ultraThinMaterial) }
                        background
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
                .overlay(alignment: .top) { if let line { line.frame(height: 1) } }
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                let sel = t.id == s.tab
                Button { s.go(t.id) } label: {
                    VStack(spacing: spacing) {
                        if let v = special?(t, sel) { v.frame(width: iconSize, height: iconSize) } else {
                            PIcon(sel ? (t.iconOn ?? t.icon) : t.icon, iconSize)
                        }
                        if showLabels {
                            Text(t.label).font(sel ? (fontOn ?? font) : font).tracking(tracking).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .foregroundStyle(sel ? on : off)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { if floating != nil, sel { Capsule().fill(onFill) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.label)
                .accessibilityAddTraits(sel ? [.isSelected] : [])
            }
        }
    }
}
