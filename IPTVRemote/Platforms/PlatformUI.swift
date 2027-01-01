import SwiftUI
import UIKit
import ImageIO
import XtreamKit

// Pezzi comuni alle schermate delle piattaforme. Ogni piattaforma decide misure, colori e
// disposizione; qui ci sono solo immagini, file orizzontali, barre e comportamenti condivisi.

extension Color {
    /// Color(hex: 0x0f79af), Color(hex: 0xffffff, 0.6)
    init(hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}

// MARK: - immagini

/// Scarica, riduce alla misura che serve e tiene in memoria. AsyncImage nelle file che
/// scorrono annulla le richieste e lascia riquadri vuoti: qui la richiesta si ripete da sola.
final class PImageCache {
    static let shared = PImageCache()
    private let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 96 * 1024 * 1024; return c
    }()

    func cached(_ url: URL, _ px: CGFloat) -> UIImage? { memory.object(forKey: key(url, px)) }
    private func key(_ url: URL, _ px: CGFloat) -> NSString { "\(Int(px))|\(url.absoluteString)" as NSString }

    func load(_ url: URL, _ px: CGFloat) async -> UIImage? {
        if let i = cached(url, px) { return i }
        var req = URLRequest(url: url)
        req.cachePolicy = .returnCacheDataElseLoad
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
        if let h = resp as? HTTPURLResponse, !(200...299).contains(h.statusCode) { return nil }
        let img = await Task.detached(priority: .utility) { Self.downsample(data, px) }.value
        if let img { memory.setObject(img, forKey: key(url, px), cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }

    private static func downsample(_ data: Data, _ px: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opt: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opt as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Immagine da Internet che riempie il riquadro che le si dà (il ritaglio lo fa chi la usa).
/// `size` è la misura TMDB: "w342" locandine, "w500" locandine grandi, "w780" sfondi.
struct PImage<Fallback: View>: View {
    let url: String?
    var size = "w342"
    var mode: ContentMode = .fill
    @ViewBuilder var fallback: () -> Fallback
    @State private var image: UIImage?
    @State private var shown: URL?

    private var link: URL? { ImageSizing.url(url, tmdb: size) }
    private var pixels: CGFloat {
        switch size { case "w185": return 420; case "w342": return 640; case "w500": return 900; default: return 1300 }
    }

    var body: some View {
        // Color.clear dà la misura: l'immagine non allarga mai il riquadro.
        Color.clear
            .overlay {
                if let i = current {
                    Image(uiImage: i).resizable().interpolation(.high).aspectRatio(contentMode: mode)
                } else {
                    fallback()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: link) { await load() }
            .accessibilityHidden(true)
    }
    private var current: UIImage? {
        if let image, shown == link { return image }
        return link.flatMap { PImageCache.shared.cached($0, pixels) }
    }
    private func load() async {
        guard let link else { image = nil; shown = nil; return }
        for attempt in 0..<2 {
            if let i = await PImageCache.shared.load(link, pixels) {
                if !Task.isCancelled { image = i; shown = link }
                return
            }
            if Task.isCancelled || attempt == 1 { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
        }
    }
}

/// Colore di fondo stabile per i titoli senza immagine.
enum PTone {
    static func color(_ s: String) -> Color {
        let h = s.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Color(hue: Double(h % 360) / 360, saturation: 0.42, brightness: 0.34)
    }
}

/// Immagine di un titolo: `.poster` 2:3, `.wide` 16:9. Non ha misura propria: usare
/// `.frame(...)` o `.aspectRatio(...)`, poi `.clipShape(...)`.
struct PArt: View {
    enum Shape { case poster, wide }
    let title: PTitle
    var shape: Shape = .poster
    /// Nome scritto sopra: le immagini orizzontali del fornitore non lo contengono.
    var showName: Bool?
    var nameFont: Font = .system(size: 15, weight: .bold)
    var size: String?

    private var link: String? { shape == .poster ? title.poster : (title.backdrop ?? title.poster) }
    private var named: Bool { showName ?? (shape == .wide) }

    var body: some View {
        PImage(url: link, size: size ?? (shape == .poster ? "w342" : "w780")) {
            ZStack {
                PTone.color(title.name)
                if !named {
                    Text(title.name).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7).foregroundStyle(.white).padding(8)
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if named {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    Text(title.name).font(nameFont).lineLimit(2).minimumScaleFactor(0.8).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 3).padding(.horizontal, 10).padding(.vertical, 9)
                }
            }
        }
        // Titolo ufficiale: la data di arrivo o di uscita, e il segno se si può guardare dalle liste.
        .overlay(alignment: named ? .topLeading : .bottom) { if let n = title.note, !n.isEmpty { PNote(text: n, band: !named) } }
        .overlay(alignment: .topTrailing) {
            if title.real?.mine == true {
                PIcon("play", 10).padding(.leading, 1).frame(width: 20, height: 20).background(.black.opacity(0.65), in: Circle()).padding(5)
                    .accessibilityLabel("Nelle tue liste")
            }
        }
        .task(id: title.id) { if let r = title.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
}

/// Riga breve sull'immagine: "5 gennaio".
private struct PNote: View {
    let text: String
    let band: Bool
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .frame(maxWidth: band ? .infinity : nil)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: band ? 0 : 5))
            .padding(band ? 0 : 7)
    }
}

/// Il disegno della piattaforma (nostro, non il marchio ufficiale).
struct PMark: View {
    let id: PlatformID
    var size: CGFloat = 58
    var radius: CGFloat?
    var body: some View {
        Image(id.markAsset).resizable().interpolation(.high).frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius ?? size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icona a linea del prototipo ("ic-<nome>" in Assets.xcassets), colorata dal testo intorno.
struct PIcon: View {
    let name: String
    var size: CGFloat = 24
    init(_ name: String, _ size: CGFloat = 24) { self.name = name; self.size = size }
    var body: some View {
        Image("ic-\(name)").renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Logo di un canale; senza immagine, il nome.
struct PLogo: View {
    let channel: PChannel
    var body: some View {
        PImage(url: channel.logo, size: "w185", mode: .fit) {
            Text(channel.name).font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center)
                .minimumScaleFactor(0.6).lineLimit(2).foregroundStyle(.white)
        }
    }
}

// MARK: - tocco

/// Il riquadro si stringe un poco mentre lo si preme.
struct PPress: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var calm
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !calm ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// Pulsante con la sola icona, area di tocco 44x44.
struct PIconButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 24
    let action: () -> Void
    init(_ icon: String, _ label: String, size: CGFloat = 24, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.size = size; self.action = action
    }
    var body: some View {
        Button(action: action) { PIcon(icon, size).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PPress()).accessibilityLabel(label)
    }
}

// MARK: - file, caroselli, barre

/// Fila orizzontale. `inset` = margine ai lati.
struct PLine<Content: View>: View {
    var spacing: CGFloat = 10
    var inset: CGFloat = 16
    var alignment: VerticalAlignment = .top
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: alignment, spacing: spacing) { content() }.padding(.horizontal, inset)
        }
        // LazyHStack prende l'altezza del primo elemento: tutti gli elementi di una fila devono averla uguale.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Titoli in evidenza a pagine, trascinando a destra e sinistra. `height` è obbligatoria.
struct PCarousel<Item: Identifiable, Card: View>: View {
    let items: [Item]
    let height: CGFloat
    @Binding var page: Int
    /// Secondi fra una pagina e l'altra; nil (di solito) = solo col dito.
    var autoplay: Double?
    @ViewBuilder var card: (Item) -> Card
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.pActive) private var active

    var body: some View {
        TabView(selection: $page) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, x in card(x).tag(i) }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: height)
        // Riparte dopo ogni cambio di pagina, anche fatto col dito.
        .task(id: active ? page : -1) {
            guard let autoplay, active, !calm, items.count > 1 else { return }
            try? await Task.sleep(nanoseconds: UInt64(autoplay * 1_000_000_000))
            if !Task.isCancelled { withAnimation { page = (page + 1) % items.count } }
        }
    }
}

struct PDots: View {
    let count: Int
    let page: Int
    var on: Color = .white
    var off: Color = .white.opacity(0.35)
    var size: CGFloat = 7
    var body: some View {
        HStack(spacing: size) {
            ForEach(0..<max(count, 0), id: \.self) { i in Circle().fill(i == page ? on : off).frame(width: size, height: size) }
        }
        .accessibilityHidden(true)
    }
}

/// Barra sottile di quanto si è visto.
struct PBar: View {
    let value: Double
    var tint: Color = .white
    var track: Color = .white.opacity(0.3)
    var height: CGFloat = 4
    var rounded = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                track
                tint.frame(width: g.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: rounded ? height / 2 : 0))
        .accessibilityHidden(true)
    }
}

/// Va a capo da sola: pulsanti ed etichette di larghezza diversa.
struct PFlow: Layout {
    var spacing: CGFloat = 8
    var line: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        let r = place(subviews, w)
        return CGSize(width: proposal.width ?? r.width, height: r.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in place(subviews, bounds.width).points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
    private func place(_ v: Subviews, _ width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, most: CGFloat = 0, out: [CGPoint] = []
        for s in v {
            let z = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + z.width > width { x = 0; y += row + line; row = 0 }
            out.append(CGPoint(x: x, y: y))
            x += z.width + spacing
            row = max(row, z.height)
            most = max(most, x - spacing)
        }
        return (out, most, y + row)
    }
}

// MARK: - pagine che scorrono

private struct POffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct PBarSpaceKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct PActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// false nelle schede nascoste o coperte: non tornano in cima e non girano da sole.
    var pActive: Bool {
        get { self[PActiveKey.self] }
        set { self[PActiveKey.self] = newValue }
    }
    /// Spazio da lasciare in fondo per la barra della piattaforma (lo imposta PShell).
    var pBarSpace: CGFloat {
        get { self[PBarSpaceKey.self] }
        set { self[PBarSpaceKey.self] = newValue }
    }
}

/// Pagina verticale: lascia lo spazio per la barra in basso, torna in cima quando si ritocca
/// la scheda attiva e dice di quanto si è scesi (`offset`, 0 = in cima).
struct PScroll<Content: View>: View {
    var offset: Binding<CGFloat>?
    /// Cambia valore = torna in cima (di solito `s.scrollTop`).
    var top: Int = 0
    @ViewBuilder var content: () -> Content
    @Environment(\.pBarSpace) private var space
    @Environment(\.pActive) private var active
    @State private var space0 = UUID().uuidString

    var body: some View {
        ScrollViewReader { r in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    GeometryReader { g in
                        Color.clear.preference(key: POffsetKey.self, value: -g.frame(in: .named(space0)).minY)
                    }
                    .frame(height: 0).id("pcima")
                    content()
                    Color.clear.frame(height: space + 16)
                }
                .frame(maxWidth: .infinity)
            }
            .coordinateSpace(name: space0)
            .onPreferenceChange(POffsetKey.self) { [offset] v in
                if let offset, abs(offset.wrappedValue - v) > 0.5 { offset.wrappedValue = v }
            }
            .onChange(of: top) { _ in if active { withAnimation { r.scrollTo("pcima", anchor: .top) } } }
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

/// Altezza dell'area sotto l'orologio: le testate con immagine ci passano sotto.
enum PScreen {
    @MainActor static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first { $0.isKeyWindow }
    }
    @MainActor static var top: CGFloat { max(window?.safeAreaInsets.top ?? 0, 20) }
    @MainActor static var bottom: CGFloat { window?.safeAreaInsets.bottom ?? 0 }
    @MainActor static var width: CGFloat { window?.bounds.width ?? UIScreen.main.bounds.width }
}

/// Con la barra di sistema nascosta iOS spegne il gesto "scorri dal bordo per tornare": lo riaccende.
struct PSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ vc: Holder, context: Context) {}
    final class Holder: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

// MARK: - testi e avvisi

/// Trama che si apre e si chiude toccandola.
struct PPlot: View {
    let text: String
    var lines = 3
    var font: Font = .system(size: 15)
    var color: Color = .white
    @State private var open = false
    var body: some View {
        Text(text).font(font).foregroundStyle(color).lineSpacing(2)
            .lineLimit(open ? nil : lines).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }
            .accessibilityHint(open ? "Tocca per chiudere" : "Tocca per leggere tutto")
    }
}

struct PEmpty: View {
    let title: String
    var text: String?
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
            if let text { Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.vertical, 56)
    }
}

/// Caricamento o errore delle puntate, con Riprova. Non mostra niente quando è tutto pronto.
struct PLoadState: View {
    @ObservedObject var model: PTitleModel
    let app: AppState
    var body: some View {
        if model.loading {
            ProgressView().tint(.white).frame(maxWidth: .infinity).padding(28)
        } else if let e = model.errorMessage {
            VStack(spacing: 12) {
                Text(e).font(.system(size: 15)).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
                Button("Riprova") { Task { await model.load(app: app, force: true) } }.buttonStyle(.bordered).tint(.white)
            }
            .frame(maxWidth: .infinity).padding(24)
        }
    }
}

/// Icona di download con il suo stato: da scaricare, percentuale, in pausa, pronto.
struct PDownloadIcon: View {
    let item: DownloadItem?
    var icon = "tray"
    var size: CGFloat = 24
    var tint: Color = .white
    var body: some View {
        Group {
            switch item?.state {
            case .completed?: PIcon("check", size)
            case .downloading?, .queued?:
                ZStack {
                    Circle().stroke(tint.opacity(0.3), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(max(item?.fractionCompleted ?? 0, 0.03))).stroke(tint, lineWidth: 2).rotationEffect(.degrees(-90))
                    RoundedRectangle(cornerRadius: 1).fill(tint).frame(width: size * 0.3, height: size * 0.3)
                }
                .frame(width: size * 0.9, height: size * 0.9)
            case .paused?: Image(systemName: "pause.circle").font(.system(size: size * 0.85))
            case .failed?: Image(systemName: "exclamationmark.circle").font(.system(size: size * 0.85))
            case nil: PIcon(icon, size)
            }
        }
        .foregroundStyle(tint).frame(width: size, height: size)
    }
    static func label(_ item: DownloadItem?) -> String {
        switch item?.state {
        case .completed?: return "Scaricato, tocca per eliminare"
        case .downloading?, .queued?: return "Metti in pausa il download"
        case .paused?, .failed?: return "Riprendi il download"
        case nil: return "Scarica"
        }
    }
}

/// Condividi: apre il menu di iOS con il nome del titolo.
struct PShare<L: View>: View {
    let title: PTitle
    @ViewBuilder var label: () -> L
    var body: some View {
        ShareLink(item: title.year.map { "\(title.name) (\($0))" } ?? title.name) { label() }.buttonStyle(PPress())
    }
}

// MARK: - formati

enum PFmt {
    /// "1 h 52 min", "45 min"
    static func minutes(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) h" + (m % 60 > 0 ? " \(m % 60) min" : "") : "\(m) min"
    }
    /// "7,4"
    static func rating(_ r: Double) -> String? {
        r > 0 ? String(format: "%.1f", r).replacingOccurrences(of: ".", with: ",") : nil
    }
    /// "restano 12 min" → "Restano 12 min"
    static func capital(_ s: String) -> String { String(s.prefix(1)).uppercased() + String(s.dropFirst()) }
    static func seasons(_ n: Int) -> String { n == 1 ? "1 stagione" : "\(n) stagioni" }
    static func episodes(_ n: Int) -> String { n == 1 ? "1 episodio" : "\(n) episodi" }
    /// Pezzi non vuoti uniti: join(["2024", nil, "Dramma"], " • ")
    static func join(_ parts: [String?], _ sep: String = "  ") -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: sep)
    }
}

// MARK: - menu e scelte comuni

extension View {
    /// Tenendo premuto una locandina: il menu di Tecno.
    @MainActor func pMenu(_ t: PTitle, _ s: PlatformSession, resume r: PResume? = nil, listName: String = "La mia lista") -> some View {
        contextMenu { PTitleMenu(s: s, t: t, resume: r, listName: listName) }
    }
    /// Tenendo premuto un canale: le altre versioni dello stesso canale.
    @MainActor func pMenu(_ c: PChannel, _ s: PlatformSession, in list: [PChannel] = []) -> some View {
        contextMenu {
            ForEach(Array(c.variants.prefix(8).enumerated()), id: \.offset) { i, v in
                Button(v.name) { s.play(c, in: list, variant: i) }
            }
        }
    }
}

/// Voci del menu di una locandina. Osserva `s`: resta giusto anche se la locandina non si ridisegna.
private struct PTitleMenu: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let resume: PResume?
    let listName: String
    var body: some View {
        if t.real != nil, s.own(t) == nil { Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") } } else { mine }
    }
    @ViewBuilder private var mine: some View {
        let t = s.own(self.t) ?? self.t, saved = s.inList(t)
        Button { s.play(t) } label: { Label(s.resume(of: t) == nil ? "Riproduci" : "Riprendi", systemImage: "play.fill") }
        Button { s.toggleList(t, name: listName) } label: {
            Label(saved ? "Togli da \(listName)" : "Aggiungi a \(listName)", systemImage: saved ? "minus.circle" : "plus.circle")
        }
        if !t.isSeries {
            Button { s.toggleDownload(t) } label: { Label(PDownloadIcon.label(s.download(t.id)), systemImage: "arrow.down.circle") }
        } else {
            Button { s.toggleMenuSeason(t) } label: { Label(s.seasonMenuLabel(t), systemImage: "arrow.down.circle") }
        }
        Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
        if let resume {
            Button(role: .destructive) { s.removeResume(resume) } label: { Label("Togli da Continua a guardare", systemImage: "xmark.circle") }
        }
    }
}

/// Elenco di scelte in un foglio dal basso, con la spunta su quella attuale.
struct PChoices: View {
    let title: String
    let options: [(label: String, note: String?)]
    let selected: Int?
    var tint: Color = .white
    /// Pulsante di chiusura: "Fine", oppure la X.
    var cross = false
    var close: (() -> Void)?
    let pick: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 20, weight: .bold))
                Spacer(minLength: 0)
                if let close {
                    Button(action: close) {
                        Group { if cross { PIcon("x", 24) } else { Text("Fine").font(.system(size: 17, weight: .semibold)) } }
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress()).accessibilityLabel("Chiudi")
                }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 2)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { i in
                        Button { pick(i) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(options[i].label).font(.system(size: 17, weight: i == selected ? .semibold : .regular))
                                    if let n = options[i].note { Text(n).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)) }
                                }
                                Spacer(minLength: 0)
                                if i == selected { PIcon("check", 22).foregroundStyle(tint) }
                            }
                            .padding(.horizontal, 20).frame(minHeight: 52).contentShape(Rectangle())
                        }
                        .buttonStyle(PPress(scale: 0.99))
                        .accessibilityAddTraits(i == selected ? .isSelected : [])
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PlatformSession {
    /// Foglio con un elenco di scelte: si chiude da solo.
    func choose(_ title: String, _ options: [String], selected: String? = nil, tint: Color = .white,
                background: Color = Color(hex: 0x1c1f26), pick: @escaping (String) -> Void) {
        present(options.count > 7 ? [.medium, .large] : [.medium]) {
            PChoices(title: title, options: options.map { o -> (label: String, note: String?) in (label: o, note: nil) },
                     selected: selected.flatMap { options.firstIndex(of: $0) }, tint: tint,
                     cross: id == .netflix, close: { self.closeSheet() }) { i in
                self.closeSheet(); pick(options[i])
            }
            .background(background.ignoresSafeArea())
        }
    }
    /// Foglio con le stagioni: aggiorna `m.season`.
    func chooseSeason(_ m: PTitleModel, tint: Color = .white, background: Color = Color(hex: 0x1c1f26),
                      picked: @escaping () -> Void = {}) {
        // Se la scheda si aggiorna a foglio aperto, il tocco vale per la stagione che si leggeva.
        let shown = m.seasons
        present(m.seasons.count > 6 ? [.medium, .large] : [.medium]) {
            PChoices(title: "Stagioni", options: shown.map { x -> (label: String, note: String?) in (label: x.label, note: PFmt.episodes(x.episodes.count)) },
                     selected: shown.firstIndex(where: { $0.number == m.season }), tint: tint,
                     cross: id == .netflix, close: { self.closeSheet() }) { i in
                self.closeSheet()
                guard m.seasons.contains(where: { $0.number == shown[i].number }) else { return }
                m.season = shown[i].number; picked()
            }
            .background(background.ignoresSafeArea())
        }
    }
}
