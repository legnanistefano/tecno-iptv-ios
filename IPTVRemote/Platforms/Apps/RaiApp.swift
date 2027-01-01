import SwiftUI
import UIKit
import XtreamKit

// Rai per iPhone. Schede: Home, Dirette, Catalogo, Cerca, Altro.
// Pagine interne (PRoute.page): "guide", "lists", "dl", "dl|<id titolo>", "apps", "cat|<nome>", "real|<sezione ufficiale>".

private enum Look {
    static let bg = Color(hex: 0x05051d)
    static let box = Color(hex: 0x202133)
    static let cyan = Color(hex: 0x2cc4ea)
    static let badge = Color(hex: 0x22c0ec)
    static let prog = Color(hex: 0x1cc3e6)
    static let mute = Color(hex: 0xb4b5c4)
    static let soft = Color(hex: 0xd3d4de)
    static let green = Color(hex: 0x35d07f)
    static let red = Color(hex: 0xc3202a)
    static let go = LinearGradient(colors: [Color(hex: 0x17cbe2), Color(hex: 0x21b1ed)], startPoint: .leading, endPoint: .trailing)
    static let radius: CGFloat = 4
    /// "Non mostrare più" nel foglio che spiega i download.
    static let skipKey = "pf.rai.skipDownloadInfo"
}

private enum W: String {
    case medium = "AvenirNext-Medium", demi = "AvenirNext-DemiBold", bold = "AvenirNext-Bold", heavy = "AvenirNext-Heavy"
}
private func rf(_ size: CGFloat, _ w: W = .medium) -> Font { .custom(w.rawValue, fixedSize: size) }

/// Percentuale della larghezza del telefono in verticale (anche se il lettore è ancora girato).
@MainActor private func cq(_ percent: CGFloat) -> CGFloat {
    let b = PScreen.window?.bounds.size ?? UIScreen.main.bounds.size
    return min(b.width, b.height) * percent / 100
}
private func st(_ season: Int, _ episode: Int) -> String { "St \(season) Ep \(episode)" }

enum RaiApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "rai-house", iconOn: "rai-house-on"),
        PTab(id: "dir", label: "Dirette", icon: "rai-waves"),
        PTab(id: "cat", label: "Catalogo", icon: "rai-stack", iconOn: "rai-stack-on"),
        PTab(id: "find", label: "Cerca", icon: "rai-lens", iconOn: "rai-lens-on"),
        PTab(id: "more", label: "Altro", icon: "rai-menu")
    ]
    static let background = Look.bg
    static let tint = Look.cyan
    static let barHeight: CGFloat = 48

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: 48, background: Look.box, off: Color(hex: 0xb1b2bf),
                        iconSize: 23, font: rf(10), fontOn: rf(10, .bold)))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "dir": return AnyView(LiveTab(s: s))
        case "cat": return AnyView(CatalogTab(s: s))
        case "find": return AnyView(FindTab(s: s))
        case "more": return AnyView(MoreTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(GridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(CategoryPage(s: s, cat: Cat.named(g, s.data)))
        case .page(let p): return inner(p, s)
        }
    }
    private static func inner(_ p: String, _ s: PlatformSession) -> AnyView {
        if p.hasPrefix("cat|") { return AnyView(CategoryPage(s: s, cat: Cat.named(String(p.dropFirst(4)), s.data))) }
        if p.hasPrefix("real|") { return AnyView(ShowPage(s: s, id: String(p.dropFirst(5)))) }
        if p.hasPrefix("dl|"), let t = s.store.find(String(p.dropFirst(3))) {
            return AnyView(DownloadTitlePage(s: s, m: s.store.model(for: t)))
        }
        switch p {
        case "guide": return AnyView(GuidePage(s: s))
        case "lists": return AnyView(ListsPage(s: s))
        case "apps": return AnyView(AppsPage(s: s))
        default: return AnyView(DownloadPage(s: s))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

// MARK: - catalogo: riquadri colorati

private struct Cat: Identifiable {
    enum Texture { case bubbles, beams, curtain, waves, soft }
    enum Source { case all, fresh, best, genres([String]) }
    let name: String
    let color: UInt32
    let texture: Texture
    let source: Source
    var id: String { name }

    var genres: [String] { if case .genres(let g) = source { return g } else { return [] } }

    func titles(_ d: PlatformData) -> [PTitle] {
        switch source {
        case .all: return d.titles
        case .fresh: return d.recent
        case .best: return d.top10
        case .genres(let g): return d.titles(inAny: g)
        }
    }
    func isEmpty(_ d: PlatformData) -> Bool {
        if case .best = source, !d.ranked { return true }
        guard case .genres(let g) = source else { return d.titles.isEmpty }
        return !d.titles.contains { t in t.genres.contains { g.contains($0) } }
    }

    static let crime = ["Crime", "Giallo", "Thriller"]
    private static let base: [Cat] = [
        Cat(name: "Tutte le serie", color: 0x3b2c86, texture: .bubbles, source: .all),
        Cat(name: "Commedie", color: 0x8d1390, texture: .bubbles, source: .genres(["Commedie"])),
        Cat(name: "Ultimi arrivi nelle tue liste", color: 0x087c88, texture: .beams, source: .fresh),
        Cat(name: "Dramma", color: 0xa81f56, texture: .bubbles, source: .genres(["Dramma"])),
        Cat(name: "Azione e avventura", color: 0x123c99, texture: .beams, source: .genres(["Azione e avventura", "Azione", "Avventura"])),
        Cat(name: "Crime", color: 0x6a130c, texture: .soft, source: .genres(crime)),
        Cat(name: "Misteri", color: 0xc31a34, texture: .waves, source: .genres(["Misteri"])),
        Cat(name: "Bambini", color: 0x0f7440, texture: .bubbles, source: .genres(["Bambini", "Animazione", "Per la famiglia"])),
        Cat(name: "Documentari", color: 0x5f7030, texture: .curtain, source: .genres(["Documentari"])),
        Cat(name: "Romantico", color: 0xa94d16, texture: .beams, source: .genres(["Romantico"])),
        Cat(name: "Fantascienza e fantasy", color: 0x3c6a90, texture: .soft, source: .genres(["Fantascienza e fantasy", "Fantascienza", "Fantasy"])),
        Cat(name: "I più votati nelle tue liste", color: 0x1c7a6c, texture: .bubbles, source: .best)
    ]
    private static let spare: [(UInt32, Texture)] = [(0x6b5526, .soft), (0x4343c7, .beams), (0x8c1d4f, .waves), (0x0d6f86, .bubbles)]

    /// I riquadri fissi più gli altri generi che il fornitore ha davvero.
    static func list(_ d: PlatformData) -> [Cat] {
        let known = Set(base.flatMap { $0.genres })
        let extra: [Cat] = d.genres.filter { !known.contains($0.name) }.enumerated().map { i, g in
            let look = spare[i % spare.count]
            return Cat(name: g.name, color: look.0, texture: look.1, source: .genres([g.name]))
        }
        return (base + extra).filter { !$0.isEmpty(d) }
    }
    static func named(_ n: String, _ d: PlatformData) -> Cat {
        list(d).first { $0.name == n } ?? Cat(name: n, color: 0x3c6a90, texture: .soft, source: .genres([n]))
    }
}

/// Disegno leggero sopra il colore del riquadro.
private struct TextureView: View {
    let kind: Cat.Texture
    var body: some View {
        Canvas { ctx, size in
            let all = Path(CGRect(origin: .zero, size: size))
            switch kind {
            case .bubbles:
                Self.glow(ctx, size, 0.18, 0.78, 0.15, .white.opacity(0.15))
                Self.glow(ctx, size, 0.78, 0.24, 0.2, .white.opacity(0.13))
                Self.glow(ctx, size, 0.62, 0.86, 0.08, .white.opacity(0.16))
                ctx.fill(all, with: Self.shade(size, 150, [(0, .black.opacity(0.3)), (0.6, .clear)]))
            case .beams:
                ctx.fill(all, with: Self.shade(size, 74, [(0.38, .clear), (0.48, .white.opacity(0.13)), (0.5, .clear)]))
                ctx.fill(all, with: Self.shade(size, 106, [(0.5, .clear), (0.52, .white.opacity(0.13)), (0.62, .clear)]))
                ctx.fill(all, with: Self.shade(size, 180, [(0, .clear), (1, .black.opacity(0.25))]))
            case .curtain:
                let g = Gradient(stops: [.init(color: .black.opacity(0.2), location: 0), .init(color: .black.opacity(0.2), location: 0.3),
                                         .init(color: .white.opacity(0.07), location: 0.53), .init(color: .white.opacity(0.07), location: 0.7),
                                         .init(color: .black.opacity(0.1), location: 1)])
                ctx.fill(all, with: .linearGradient(g, startPoint: .zero, endPoint: CGPoint(x: size.width * 0.17, y: 0), options: .repeat))
            case .waves:
                let g = Gradient(stops: [.init(color: .black.opacity(0.16), location: 0), .init(color: .black.opacity(0.16), location: 0.37),
                                         .init(color: Color(hex: 0xffc85a, 0.14), location: 0.58), .init(color: .black.opacity(0.08), location: 1)])
                ctx.fill(all, with: .linearGradient(g, startPoint: CGPoint(x: 0, y: size.height),
                                                    endPoint: CGPoint(x: size.height * 0.007, y: size.height * 0.81), options: .repeat))
            case .soft:
                Self.glow(ctx, size, 0.24, 0.2, 0.8, .white.opacity(0.13))
                Self.glow(ctx, size, 0.8, 0.9, 0.75, .black.opacity(0.34))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private static func glow(_ ctx: GraphicsContext, _ size: CGSize, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
        let c = CGPoint(x: size.width * x, y: size.height * y), radius = size.width * r
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: c, startRadius: 0, endRadius: radius))
    }
    /// Sfumatura con l'angolo dei CSS: 0 = verso l'alto, 90 = verso destra.
    private static func shade(_ size: CGSize, _ degrees: Double, _ stops: [(CGFloat, Color)]) -> GraphicsContext.Shading {
        let a = degrees * Double.pi / 180
        let dx = CGFloat(sin(a)), dy = CGFloat(-cos(a))
        let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        return .linearGradient(Gradient(stops: stops.map { Gradient.Stop(color: $0.1, location: $0.0) }),
                               startPoint: CGPoint(x: mid.x - dx * half, y: mid.y - dy * half),
                               endPoint: CGPoint(x: mid.x + dx * half, y: mid.y + dy * half))
    }
}

private struct Tile: View {
    let s: PlatformSession
    let cat: Cat
    var width: CGFloat?
    var body: some View {
        Button { s.push(.page("cat|\(cat.name)")) } label: {
            ZStack {
                Color(hex: cat.color)
                TextureView(kind: cat.texture)
                Text(cat.name).font(rf(15, .demi)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8).padding(.horizontal, 8)
            }
            .aspectRatio(1.84, contentMode: .fit).frame(width: width)
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(PPress())
    }
}
private struct Tiles: View {
    let s: PlatformSession
    let cats: [Cat]
    var inset: CGFloat = 16
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            ForEach(cats) { Tile(s: s, cat: $0) }
        }
        .padding(.horizontal, inset)
    }
}

// MARK: - pezzi

/// Copre l'orologio quando la pagina gli scorre sotto.
private struct TopFill: View {
    var body: some View { Look.bg.frame(height: 1).background(Look.bg.ignoresSafeArea(edges: .top)).accessibilityHidden(true) }
}

/// Testata delle schede: freccia, titolo a sinistra.
private struct TabHead<R: View>: View {
    let s: PlatformSession
    var title = ""
    var height: CGFloat = 72
    @ViewBuilder var right: () -> R
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("rai-arrow", "Torna a Tecno", size: 23) { s.back() }
            Text(title).font(rf(17, .demi)).lineLimit(1).minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            right()
        }
        .padding(.leading, 6).padding(.trailing, 16).frame(height: height)
        .background(Look.bg.ignoresSafeArea(edges: .top))
    }
}

/// Testata delle pagine interne: freccia e titolo al centro.
private struct PageHead: View {
    let s: PlatformSession
    let title: String
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("rai-arrow", "Indietro", size: 23) { s.back() }
            Text(title).font(rf(17, .demi)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 6).frame(height: 52)
        .background(Look.bg.ignoresSafeArea(edges: .top))
    }
}

private struct SmallTitle: View {
    let text: String
    var inset: CGFloat = 9
    init(_ text: String, inset: CGFloat = 9) { self.text = text; self.inset = inset }
    var body: some View {
        Text(text).font(rf(17, .demi)).padding(.horizontal, inset).padding(.top, 22).padding(.bottom, 9)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Fila orizzontale con titolo e, a destra, il collegamento azzurro.
private struct Shelf<C: View>: View {
    let title: String
    var icon: String?
    var more = "Vedi tutti"
    var action: (() -> Void)?
    var spacing: CGFloat = 7
    var top: CGFloat = 24
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if let icon { PIcon(icon, 19) }
                Text(title).font(rf(17, .demi)).lineLimit(2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let action {
                    Button(action: action) {
                        HStack(spacing: 5) { Text(more).font(rf(13.5)); PIcon("rai-fwd", 17) }
                            .foregroundStyle(Look.cyan).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress()).padding(.vertical, -10).fixedSize().accessibilityLabel("\(more), \(title)")
                }
            }
            .padding(.horizontal, 9).frame(minHeight: 24)
            PLine(spacing: spacing, inset: 9, content: content)
        }
        .padding(.top, top).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Fila di locandine; vuota = non si mostra.
private struct Posters: View {
    let s: PlatformSession
    let title: String
    let titles: [PTitle]
    var big = false
    var top: CGFloat = 24
    var action: (() -> Void)?
    var body: some View {
        if !titles.isEmpty {
            Shelf(title: title, action: action, spacing: big ? 8 : 7, top: top) {
                ForEach(titles.prefix(30)) { Post(s: s, t: $0, width: cq(big ? 28.6 : 24)) }
            }
        }
    }
}

/// Titolo delle liste che la fonte ufficiale dà fra quelli appena arrivati.
@MainActor private func arrived(_ t: PTitle, _ s: PlatformSession) -> Bool {
    t.real == nil && (s.show("nov")?.titles ?? []).contains { x in
        s.mine[x.rawID] == t && !(x.real?.says.hasPrefix("Annunciato") ?? false)
    }
}

/// Locandina 3:4 con la striscia azzurra delle novità (quelle ufficiali hanno già la data).
private struct Post: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var width: CGFloat?
    var number: Int?
    var body: some View {
        let new = arrived(t, s)
        Button { s.show(t) } label: {
            PArt(title: t)
                .overlay(alignment: .top) {
                    if new {
                        Text("NOVITÀ").font(rf(9, .bold)).foregroundStyle(Look.bg).frame(maxWidth: .infinity).frame(height: 13).background(Look.badge)
                    }
                }
                .aspectRatio(3 / 4, contentMode: .fit)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: Look.radius))
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([number.map { "Numero \($0)" }, t.name, t.note, new ? "novità" : nil, t.real?.mine == true ? "nelle tue liste" : nil], ", "))
        .pMenu(t, s, listName: "Salvati")
    }
}

private struct Grid3: View {
    let s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 9) {
            ForEach(titles) { Post(s: s, t: $0) }
        }
        .padding(.horizontal, 9).padding(.top, 6)
    }
}

private struct PlayDot: View {
    var body: some View {
        PIcon("play", 13).padding(.leading, 2).frame(width: 32, height: 32).background(Look.bg.opacity(0.62), in: Circle())
    }
}

/// Miniatura 16:9 di puntate, download e programmi.
private struct Thumb: View {
    let url: String?
    let name: String
    let width: CGFloat
    var play = true
    var progress: Double = 0
    var body: some View {
        PImage(url: url, size: "w500") { PTone.color(name) }
            .overlay { LinearGradient(colors: [Look.bg.opacity(0), Look.bg.opacity(0.82)], startPoint: .center, endPoint: .bottom) }
            .overlay { if play { PlayDot() } }
            .overlay(alignment: .bottom) { if progress > 0 { PBar(value: progress, tint: Look.prog) } }
            .frame(width: width, height: width * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

// MARK: numeri della Top 10, solo il contorno

@MainActor private enum Digits {
    private static var made: [Int: UIImage] = [:]
    static func image(_ n: Int) -> UIImage {
        if let i = made[n] { return i }
        let font = UIFont(name: W.heavy.rawValue, size: 104) ?? UIFont.systemFont(ofSize: 104, weight: .heavy)
        let text = NSAttributedString(string: "\(n)", attributes: [
            .font: font, .kern: -7, .foregroundColor: UIColor(Look.bg),
            .strokeColor: UIColor(Color(hex: 0x1ec1e8)), .strokeWidth: -2
        ])
        let size = CGSize(width: ceil(text.size().width) + 14, height: ceil(font.capHeight) + 8)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            text.draw(at: CGPoint(x: 3, y: 4 - (font.ascender - font.capHeight)))
        }
        made[n] = img
        return img
    }
}

private struct Ranked: View {
    let s: PlatformSession
    let t: PTitle
    let number: Int
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Post(s: s, t: t, width: cq(33), number: number).padding(.leading, number > 9 ? 74 : 34)
            Image(uiImage: Digits.image(number)).padding(.bottom, 3).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

// MARK: fogli

private struct SheetBox<C: View>: View {
    let s: PlatformSession
    let title: String
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(rf(18, .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                PIconButton("x", "Chiudi", size: 22) { s.closeSheet() }
            }
            .padding(.leading, 21).padding(.trailing, 8).padding(.top, 16).padding(.bottom, 4)
            content()
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).background(Look.box.ignoresSafeArea())
    }
}

private struct SheetItem: View {
    var icon: String?
    let label: String
    var on = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let icon { PIcon(icon, 22) }
                Text(label).font(rf(16))
                Spacer(minLength: 0)
                if on { PIcon("check", 20) }
            }
            .foregroundStyle(on ? Look.cyan : .white)
            .padding(.horizontal, 21).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct TwoButtons: View {
    let s: PlatformSession
    var cancel = "ANNULLA"
    let label: String
    let action: () -> Void
    var body: some View {
        HStack(spacing: 21) {
            Button { s.closeSheet() } label: {
                Text(cancel).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(hex: 0x656571), in: RoundedRectangle(cornerRadius: 3))
            }
            Button(action: action) {
                Text(label).foregroundStyle(Look.bg).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Look.go, in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .font(rf(13.5, .bold)).buttonStyle(PPress()).padding(.horizontal, 21).padding(.top, 14).padding(.bottom, 8)
    }
}

/// Prima di scaricare una puntata, finché non si sceglie "Non mostrare più".
private struct DownloadSheet: View {
    let s: PlatformSession
    let start: () -> Void
    @State private var never = false
    var body: some View {
        SheetBox(s: s, title: "Download e visione offline") {
            Text("Una volta scaricato, il contenuto si può vedere senza Internet.").font(rf(14.5)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 21).padding(.top, 4)
            Button { never.toggle() } label: {
                HStack(spacing: 9) {
                    ZStack {
                        if never { Look.badge } else { Color.clear }
                        if never { PIcon("check", 17).foregroundStyle(Look.bg) }
                    }
                    .frame(width: 19, height: 19).clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(never ? Color.clear : Color(hex: 0xc3c4d0), lineWidth: 1.5))
                    Text("Non mostrare più").font(rf(14.5)).foregroundStyle(Color(hex: 0xc3c4d0))
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 21).padding(.top, 6)
            .accessibilityAddTraits(never ? .isSelected : [])
            TwoButtons(s: s, label: "DOWNLOAD") {
                if never { UserDefaults.standard.set(true, forKey: Look.skipKey) }
                s.closeSheet(start)
            }
        }
    }
}

/// Conferma prima di eliminare, al posto dell'avviso di iOS.
private struct RemoveSheet: View {
    let s: PlatformSession
    let text: String
    let ids: [String]
    var body: some View {
        SheetBox(s: s, title: "Elimina il download") {
            Text(text).font(rf(14.5)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 21).padding(.top, 4)
            TwoButtons(s: s, label: "ELIMINA") {
                s.closeSheet()
                s.downloads.remove(ids: ids)
                s.say("Download eliminato")
            }
        }
    }
}
@MainActor private func askRemove(_ l: [PDownload], of t: PTitle, _ s: PlatformSession) {
    guard let first = l.first else { return }
    let text: String
    if l.count > 1 {
        text = "\(t.name), \(l.count) contenuti. Restano visibili con Internet."
    } else if let r = first.ref {
        text = "\(t.name), \(st(r.season, r.number)). La puntata resta visibile con Internet."
    } else {
        text = "\(t.name). \(t.isSeries ? "La puntata" : "Il film") resta visibile con Internet."
    }
    let ids = l.map { $0.id }
    // Dal menu dei tre puntini un foglio è già aperto: prima si chiude.
    s.closeSheet { s.present([.height(230)]) { RemoveSheet(s: s, text: text, ids: ids) } }
}

private struct SeasonSheet: View {
    let s: PlatformSession
    @ObservedObject var m: PTitleModel
    var body: some View {
        SheetBox(s: s, title: "Stagioni") {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(m.seasons) { x in
                        SheetItem(label: x.label, on: x.number == m.season) { m.season = x.number; s.closeSheet() }
                    }
                }
                .padding(.bottom, 24)
            }
            .layoutPriority(1)
        }
    }
}

/// Tocco sulla freccia di una puntata: la prima volta spiega, poi scarica (o pausa, riprende, elimina).
@MainActor private func askDownload(_ e: PEpisode, of t: PTitle, _ s: PlatformSession) {
    if let d = s.download(e.key), d.state == .completed {
        askRemove([PDownload(item: d, ref: PLauncher.ref(e, t))], of: t, s)
    } else if s.download(e.key) != nil || UserDefaults.standard.bool(forKey: Look.skipKey) {
        s.toggleDownload(e, of: t)
    } else {
        s.present([.height(270)]) { DownloadSheet(s: s, start: { s.toggleDownload(e, of: t) }) }
    }
}

// MARK: - testata di un titolo (Home e scheda)

private struct HeroImage: View {
    let url: String?
    let name: String
    private static let stops: [Gradient.Stop] = [
        .init(color: Look.bg.opacity(0.12), location: 0), .init(color: Look.bg.opacity(0), location: 0.25),
        .init(color: Look.bg.opacity(0), location: 0.5), .init(color: Look.bg.opacity(0.66), location: 0.8),
        .init(color: Look.bg, location: 0.99)
    ]
    var body: some View {
        PImage(url: url, size: "w780") { PTone.color(name) }
            .overlay { LinearGradient(stops: Self.stops, startPoint: .top, endPoint: .bottom) }
    }
}

/// Riga piccola, nome e dati del titolo.
private struct Headline: View {
    let s: PlatformSession
    @ObservedObject var m: PTitleModel
    let size: CGFloat
    private var kick: String? {
        let t = m.title
        if let r = t.real { return PText.clean(r.says) }
        if t.isNew { return "\(t.isSeries ? "Arrivata" : "Arrivato") da poco nelle tue liste" }
        return s.data.ranked && s.data.top10.contains(t) ? "Tra i più votati nelle tue liste" : nil
    }
    private var facts: [String] {
        let seasons = m.seasons.filter { $0.number > 0 }.count
        let length: String? = m.title.isSeries ? (seasons > 0 ? PFmt.seasons(seasons) : nil) : m.minutes.map { PFmt.minutes($0) }
        // Dei titoli ufficiali la durata non si sa: si dice che cosa sono.
        return [m.year, m.genres.first, m.title.real == nil ? length : m.title.kindLabel].compactMap { $0 }.filter { !$0.isEmpty }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let kick { Text(kick).font(rf(14.5, .demi)).shadow(color: Look.bg.opacity(0.9), radius: 2, y: 1).padding(.bottom, 5) }
            Text(m.title.name).font(rf(size, .bold)).lineLimit(3).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                .shadow(color: Look.bg.opacity(0.8), radius: 3, y: 1).accessibilityAddTraits(.isHeader)
            PFlow(spacing: 13, line: 2) {
                ForEach(Array(facts.enumerated()), id: \.offset) { _, x in Text(x) }
            }
            .font(rf(13.5)).foregroundStyle(Color(hex: 0xc3c4d0)).padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// RIPRODUCI, con la puntata che parte scritta a destra.
private struct PlayButton: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    private var next: String? {
        guard m.title.isSeries else { return nil }
        if let r = s.resume(of: m.title)?.ref { return st(r.season, r.number) }
        guard m.loaded, let e = PLauncher.target(m.title, app: s.app, model: m) else { return nil }
        return st(e.season, e.number)
    }
    var body: some View {
        let label = next
        Button { s.play(m.title) } label: {
            HStack(spacing: 10) {
                PIcon("play", 16)
                Text(s.playLabel(m.title, "Riproduci").uppercased()).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let label { Text(label) }
            }
            .font(rf(14, .bold)).foregroundStyle(Look.bg).padding(.horizontal, 17).frame(height: 40)
            .background(Look.go, in: RoundedRectangle(cornerRadius: 3))
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.98)).accessibilityLabel(PFmt.join([s.playLabel(m.title, "Riproduci"), label], " "))
    }
}

private struct Hero: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    var body: some View {
        let t = m.title
        VStack(spacing: 0) {
            HeroImage(url: t.backdrop ?? m.backdrop ?? m.poster, name: t.name).frame(height: cq(93))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 7) { PMark(id: .rai, size: 32, radius: 4); Text("Rai").font(rf(21, .bold)) }
                        .shadow(color: Look.bg.opacity(0.8), radius: 3, y: 1).frame(height: 44).padding(.leading, 54).padding(.top, 6)
                }
            VStack(spacing: 0) {
                Headline(s: s, m: m, size: 29)
                PlayButton(s: s, m: m).padding(.top, 16)
                HStack(spacing: 62) {
                    small("info", "Info") { s.show(t) }
                    if !s.outside(t) {
                        small(s.inList(t) ? "check" : "plus", "Salva") { s.toggleList(t, name: "Salvati") }
                            .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 16).padding(.top, -cq(20))
        }
        .task(id: ObjectIdentifier(m)) {
            if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) }
            await m.load(app: s.app)
        }
    }
    private func small(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) { PIcon(icon, 23); Text(label).font(rf(12)) }.frame(width: 64, height: 56).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }
}

// MARK: - Home

/// Dice solo quando si supera `y`: la pagina non si ridisegna a ogni punto di scorrimento.
private func crossing(_ flag: Binding<Bool>, at y: CGFloat) -> Binding<CGFloat> {
    Binding(get: { flag.wrappedValue ? y + 1 : 0 }, set: { v in
        let on = v > y
        if on != flag.wrappedValue { flag.wrappedValue = on }
    })
}

/// I voti li dà il fornitore: non è una classifica della Rai.
private func votedTitle(_ d: PlatformData) -> String { d.ranked ? "I più votati nelle tue liste" : "In evidenza nelle tue liste" }

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    @State private var down = false

    private var hero: PTitle? {
        let d = s.data
        return s.hero.first ?? d.top10.first { $0.isNew } ?? d.recent.first { $0.backdrop != nil } ?? d.titles.first
    }

    var body: some View {
        let h = hero
        ZStack(alignment: .topLeading) {
            PScroll(offset: crossing($down, at: 30), top: s.scrollTop) {
                if let h { Hero(s: s, m: s.store.model(for: h)) } else { PEmpty(title: "Niente da mostrare").padding(.top, 40) }
                PRealRows(s: s, inset: 9, titleFont: rf(17, .demi)) { official($0) }
                first(h)
                second
                PRealRows(s: s, part: .rest, inset: 9, titleFont: rf(17, .demi)) { official($0) }
                live
            }
            TopFill()
            Button { s.back() } label: {
                PIcon("rai-arrow", 23).frame(width: 36, height: 36)
                    .background(down ? Look.box : Look.bg.opacity(0.8), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Torna a Tecno").padding(6)
        }
    }

    /// Una sezione ufficiale con le file di questa pagina.
    @ViewBuilder private func official(_ x: RealShow) -> some View {
        if x.ranked {
            Shelf(title: x.title) {
                ForEach(Array(x.titles.enumerated()), id: \.element.id) { i, t in Ranked(s: s, t: t, number: t.rank ?? i + 1) }
            }
        } else {
            Posters(s: s, title: x.title, titles: x.titles, action: x.titles.count > 12 ? { s.push(.page("real|\(x.id)")) } : nil)
        }
    }
    @ViewBuilder private func first(_ h: PTitle?) -> some View {
        let res = s.resumes, best = s.data.top10, shown = h.flatMap { s.own($0) }
        if !res.isEmpty {
            Shelf(title: "Continua a guardare") { ForEach(res) { ResumeCard(s: s, r: $0) } }
        }
        Posters(s: s, title: "Ultimi arrivi nelle tue liste", titles: s.data.recent.filter { $0 != shown })
        if best.count > 2 { Posters(s: s, title: votedTitle(s.data), titles: best) }
    }
    @ViewBuilder private var live: some View {
        let l = channels(s)
        if !l.isEmpty {
            Shelf(title: "In Diretta", icon: "rai-waves", more: "Vedi tutte le dirette", action: { s.go("dir") }, spacing: 9) {
                ForEach(l) { c in LiveCard(s: s, c: c, list: l, width: cq(72), height: max(112, cq(28))) }
            }
        }
    }
    @ViewBuilder private var second: some View {
        let d = s.data, cats = Cat.list(d)
        Posters(s: s, title: "Crime", titles: d.titles(inAny: Cat.crime))
        if !cats.isEmpty {
            Shelf(title: "Esplora il catalogo", more: "Vedi tutto", action: { s.go("cat") }) {
                ForEach(cats) { Tile(s: s, cat: $0, width: cq(38)) }
            }
        }
        Posters(s: s, title: "Serie drammatiche", titles: d.titles(in: "Dramma"))
        Posters(s: s, title: "Commedie", titles: d.titles(in: "Commedie"))
        Posters(s: s, title: "Documentari", titles: d.titles(in: "Documentari"))
        Posters(s: s, title: "Titoli che hai salvato", titles: s.myList)
    }
}

private struct ResumeCard: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        let w = cq(46)
        Button { s.play(r) } label: {
            VStack(alignment: .leading, spacing: 0) {
                PArt(title: r.title, shape: .wide, showName: false)
                    .overlay { PlayDot() }
                    .overlay(alignment: .bottom) { PBar(value: r.fraction, tint: Look.prog) }
                    .frame(width: w, height: w * 9 / 16).clipShape(RoundedRectangle(cornerRadius: Look.radius))
                Text(r.title.name).font(rf(13.5, .demi)).lineLimit(1).padding(.top, 6)
                Text(PFmt.join([r.ref.map { st($0.season, $0.number) }, r.leftLabel], " • ")).font(rf(12)).foregroundStyle(Look.mute).lineLimit(1)
            }
            .frame(width: w, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([r.title.name, r.ref.map { st($0.season, $0.number) }, r.leftLabel], ", "))
        .pMenu(r.title, s, resume: r, listName: "Salvati")
    }
}

// MARK: - Dirette

private func channelKey(_ c: PChannel) -> String { PText.key(c.name).filter { $0.isLetter || $0.isNumber } }

/// Ordine dell'app: le tre reti, poi news e sport, poi gli altri.
@MainActor private func channels(_ s: PlatformSession) -> [PChannel] {
    let l = s.data.channels
    let head = ["rai1", "rai2", "rai3", "rainews24", "raisport"].compactMap { k in l.first { channelKey($0) == k } }
    return head + l.filter { !head.contains($0) }
}
private func channelColor(_ c: PChannel) -> Color {
    let known: [(String, UInt32)] = [
        ("rai1", 0x4343c7), ("rai2", 0xd91a20), ("rai3", 0x118459), ("rainews", 0x0a35e6), ("raisport", 0x1a45c4),
        ("rai4", 0x8a2bd2), ("rai5", 0x8a5a1e), ("raimovie", 0x8c1d4f), ("raipremium", 0x0d6f86), ("raistoria", 0x6b5526),
        ("raiyoyo", 0xb0460e), ("raigulp", 0x0f7440), ("raiscuola", 0x3c6a90)
    ]
    let k = channelKey(c)
    return Color(hex: known.first { k.hasPrefix($0.0) }?.1 ?? 0x343b7a)
}
/// Se il programma in onda è anche fra i titoli della piattaforma, se ne usa l'immagine.
@MainActor private func catalogTitle(_ p: EPGProgram, _ s: PlatformSession) -> PTitle? {
    let k = PText.key(p.title)
    guard k.count > 2 else { return nil }
    return s.data.titles.first { $0.backdrop != nil && $0.searchKey.hasPrefix(k) && PText.key($0.name) == k }
}

private struct LiveCard: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    let list: [PChannel]
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        // Ogni minuto: programma e avanzamento.
        TimelineView(.periodic(from: .now, by: 60)) { ctx in card(s.app.epg.current(for: c.epgID, at: ctx.date), ctx.date) }
    }
    private func card(_ p: EPGProgram?, _ now: Date) -> some View {
        let color = channelColor(c)
        return Button { s.play(c, in: list) } label: {
            color
                .overlay(alignment: .trailing) { picture(p, color).frame(width: width * 0.53, height: height) }
                .overlay(alignment: .leading) { texts(p, now, color) }
                .overlay(alignment: .bottomTrailing) {
                    PIcon("play", 19).padding(.leading, 3).frame(width: 44, height: 44).background(color.opacity(0.93), in: Circle()).padding(11)
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(PPress(scale: 0.98))
        .accessibilityLabel(PFmt.join([c.name, p?.title, p.map { "dalle \(Fmt.clock($0.start))" }], ", "))
        .pMenu(c, s, in: list)
    }
    @ViewBuilder private func picture(_ p: EPGProgram?, _ color: Color) -> some View {
        if let t = p.flatMap({ catalogTitle($0, s) }) {
            PImage(url: t.backdrop, size: "w500") { color }
                .overlay {
                    LinearGradient(stops: [.init(color: color, location: 0.03), .init(color: color.opacity(0.72), location: 0.34),
                                           .init(color: color.opacity(0), location: 0.72)], startPoint: .leading, endPoint: .trailing)
                }
        } else {
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.28)], startPoint: .leading, endPoint: .trailing)
                .overlay(alignment: .topTrailing) {
                    PImage(url: c.logo, size: "w185", mode: .fit) { Color.clear }.frame(width: 84, height: 40).padding(12)
                }
        }
    }
    private func texts(_ p: EPGProgram?, _ now: Date, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(c.name).font(rf(16, .heavy)).lineLimit(1)
            Spacer(minLength: 0)
            if let p {
                Text(Fmt.clock(p.start)).font(rf(13)).padding(.bottom, 2)
                Text(p.title).font(rf(16, .demi)).lineLimit(1).shadow(color: color, radius: 3).shadow(color: color, radius: 6)
                    .padding(.trailing, 66)
                PBar(value: p.progress(at: now), height: 5, rounded: true).frame(width: 106).padding(.top, 9)
            } else {
                Text("In diretta").font(rf(16, .demi))
            }
        }
        .padding(.leading, 13).padding(.top, 12).padding(.bottom, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct LiveTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let l = channels(s)
        VStack(spacing: 0) {
            TabHead(s: s, title: "Dirette") {
                if !l.isEmpty {
                    Button { s.push(.page("guide")) } label: {
                        HStack(spacing: 9) { PIcon("rai-list", 21); Text("Guida Tv").font(rf(15)) }
                            .foregroundStyle(Look.cyan).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress())
                }
            }
            PScroll(top: s.scrollTop) {
                if l.isEmpty { PEmpty(title: "Nessun canale in diretta", text: "Il tuo fornitore non ha canali Rai.") }
                LazyVStack(spacing: 15) {
                    ForEach(l) { c in LiveCard(s: s, c: c, list: l, width: cq(100) - 32, height: max(118, cq(35))) }
                }
            }
        }
    }
}

// MARK: - guida TV

private let guideDay: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "it_IT")
    f.dateFormat = "EEE dd"
    return f
}()

private struct GuidePage: View {
    @ObservedObject var s: PlatformSession
    @State private var chosen: PChannel?
    @State private var day = 0
    @Environment(\.pBarSpace) private var space

    private var list: [PChannel] { s.data.channels }
    private func date(_ d: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: Date())) ?? Date()
    }
    private func programs(_ c: PChannel, _ d: Int) -> [EPGProgram] {
        s.app.epg.programsInWindow(for: c.epgID, from: date(d), to: date(d + 1))
    }
    private func label(_ d: Int) -> String {
        switch d {
        case -1: return "IERI"
        case 0: return "OGGI"
        case 1: return "DOMANI"
        default: return guideDay.string(from: date(d)).uppercased()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHead(s: s, title: "Guida TV")
            if let c = chosen ?? list.first {
                // Solo i giorni che la guida copre davvero.
                let days = (-6...3).filter { $0 == day || !programs(c, $0).isEmpty }
                GuideStrip(items: list, on: c, height: 56, spacing: 12, name: { $0.name.uppercased() }, pick: { chosen = $0; day = 0 })
                GuideStrip(items: days.map { GuideDay(id: $0) }, on: GuideDay(id: day), height: 62, spacing: 14, name: { label($0.id) }, pick: { day = $0.id })
                    .background(Color(hex: 0x252638)).padding(.bottom, 8)
                programList(c, programs(c, day))
            } else {
                PEmpty(title: "Nessun canale in diretta", text: "Il tuo fornitore non ha canali Rai.")
                Spacer(minLength: 0)
            }
        }
        .task { s.app.ensureEPG() }
    }

    private func programList(_ c: PChannel, _ l: [EPGProgram]) -> some View {
        ScrollViewReader { r in
            ScrollView(.vertical, showsIndicators: false) {
                if l.isEmpty {
                    if s.app.epgLoading { ProgressView().tint(.white).padding(48) } else {
                        PEmpty(title: "Guida non disponibile", text: "Per questo canale non ci sono programmi.")
                    }
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(l.enumerated()), id: \.offset) { _, p in
                        ProgramRow(s: s, c: c, p: p) { tap(p, c) }
                    }
                }
                Color.clear.frame(height: space + 16)
            }
            .task(id: "\(c.id)|\(day)|\(l.count)") {
                // Il programma in onda in cima all'elenco.
                let now = Date()
                guard !l.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 60_000_000)
                r.scrollTo(l.firstIndex { $0.stop > now && $0.start <= now } ?? 0, anchor: .top)
            }
        }
    }

    private func tap(_ p: EPGProgram, _ c: PChannel) {
        let now = Date()
        if p.start > now { s.present([.medium, .large]) { ProgramSheet(s: s, c: c, p: p) }; return }
        if p.stop > now { s.play(c, in: list); return }
        guard let v = replay(p, c, s) else { s.say("Già trasmesso: questo canale non ha l'archivio"); return }
        Task { @MainActor in
            if let l = await GuideActions.catchup(v, p, app: s.app) {
                if s.playing == nil { s.playing = PPlay(url: l.url, name: l.title, heading: "\(c.name), \(GuideActions.whenLabel(p))") }
            } else { s.say("Programma non disponibile") }
        }
    }
}

private struct GuideDay: Identifiable { let id: Int }

/// Striscia di canali o di giorni: quello scelto sta al centro, anche all'apertura.
private struct GuideStrip<T: Identifiable>: View {
    let items: [T]
    let on: T
    let height: CGFloat
    let spacing: CGFloat
    let name: (T) -> String
    let pick: (T) -> Void
    @State private var placed = false

    /// Cambia quando si sceglie altro o quando arrivano altri giorni.
    private var mark: [T.ID] { items.map { $0.id } + [on.id] }

    var body: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    ForEach(items) { x in item(x) }
                }
                .padding(.horizontal, 7)
            }
            .task(id: mark) {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if Task.isCancelled { return }
                if placed {
                    withAnimation { r.scrollTo(on.id, anchor: .center) }
                } else {
                    placed = true
                    r.scrollTo(on.id, anchor: .center)
                }
            }
        }
        .frame(height: height)
    }
    private func item(_ x: T) -> some View {
        let sel = x.id == on.id
        return Button { pick(x) } label: {
            Text(name(x)).font(rf(13, sel ? .bold : .demi)).foregroundStyle(sel ? Look.bg : Color(hex: 0xdcdde6)).lineLimit(1)
                .padding(.horizontal, 16).frame(minWidth: 82).frame(height: 37)
                .background { if sel { RoundedRectangle(cornerRadius: 3).fill(Look.go) } }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityAddTraits(sel ? .isSelected : [])
    }
}

/// La versione del canale che ha ancora in archivio un programma già finito.
@MainActor private func replay(_ p: EPGProgram, _ c: PChannel, _ s: PlatformSession) -> XtreamLiveStream? {
    c.variants.first { GuideActions.canCatchup($0, p, app: s.app, now: Date()) }
}

private struct ProgramRow: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    let p: EPGProgram
    let action: () -> Void
    var body: some View {
        let now = Date(), on = p.start <= now && p.stop > now
        let minutes = max(1, Int(p.stop.timeIntervalSince(p.start) / 60))
        let when = "\(Fmt.clock(p.start)) • \(minutes) min"
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 10) {
                    thumb(play: on || (p.stop <= now && replay(p, c, s) != nil))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(when).foregroundStyle(Color(hex: 0xdcdde6))
                            if on { Text("In onda").foregroundStyle(Look.cyan) }
                        }
                        .font(rf(12.5))
                        Text(p.title).font(rf(14, .demi)).lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                if !p.desc.isEmpty { Text(p.desc).font(rf(12)).foregroundStyle(Look.mute).lineLimit(3) }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
    @ViewBuilder private func thumb(play: Bool) -> some View {
        let w = cq(32.5)
        if let t = catalogTitle(p, s) { Thumb(url: t.backdrop, name: t.name, width: w, play: play) } else {
            channelColor(c)
                .overlay { PImage(url: c.logo, size: "w185", mode: .fit) { Color.clear }.padding(12).opacity(play ? 0.55 : 1) }
                .overlay { if play { PlayDot() } }
                .frame(width: w, height: w * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }
}

/// Programma che deve ancora andare in onda: dettagli e promemoria di Tecno.
private struct ProgramSheet: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    let p: EPGProgram
    @ObservedObject private var reminders = ReminderManager.shared
    var body: some View {
        let on = reminders.isScheduled(scope: s.app.listScope, streamId: c.stream.streamId, start: p.start)
        SheetBox(s: s, title: p.title) {
            Text("\(c.name) • \(GuideActions.whenLabel(p))").font(rf(14)).foregroundStyle(Look.cyan).padding(.horizontal, 21).padding(.top, 2)
            if !p.desc.isEmpty {
                ScrollView { Text(p.desc).font(rf(14.5)).lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 21) }
                    .padding(.top, 10)
            }
            TwoButtons(s: s, cancel: "CHIUDI", label: on ? "TOGLI PROMEMORIA" : "RICORDAMELO") {
                GuideActions.toggleReminder(c.stream, p, app: s.app) { s.say("Per i promemoria attiva le notifiche di Tecno nelle Impostazioni") }
            }
        }
    }
}

// MARK: - Catalogo

private struct CatalogTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            TabHead(s: s, title: "Scopri i contenuti in catalogo") { EmptyView() }
            PScroll(top: s.scrollTop) { Tiles(s: s, cats: Cat.list(s.data)) }
        }
    }
}

private struct CategoryPage: View {
    @ObservedObject var s: PlatformSession
    let cat: Cat
    var body: some View {
        let l = cat.titles(s.data)
        VStack(spacing: 0) {
            PageHead(s: s, title: cat.name)
            PScroll {
                if l.isEmpty {
                    PEmpty(title: "Niente da mostrare")
                } else if l.count < 4 {
                    Posters(s: s, title: "Tutti i titoli", titles: l, big: true, top: 14)
                } else {
                    rows(l)
                }
            }
        }
    }
    private func rows(_ l: [PTitle]) -> some View {
        let best = l.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.added > $1.added }
        let groups: [PGenre] = s.data.genres.filter { $0.name != cat.name }.compactMap { g in
            let x = l.filter { $0.genres.contains(g.name) }
            return x.count > 1 ? PGenre(name: g.name, titles: x) : nil
        }
        return LazyVStack(spacing: 0) {
            Posters(s: s, title: best.contains { $0.rating > 0 } ? "I più votati nelle tue liste" : "Tutti i titoli", titles: best, big: true, top: 14) { s.push(.grid(cat.name, best)) }
            ForEach(groups) { g in
                Posters(s: s, title: g.name, titles: g.titles, big: true, top: 22,
                        action: g.titles.count > 3 ? { s.push(.grid(g.name, g.titles)) } : nil)
            }
        }
    }
}

private struct GridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            PageHead(s: s, title: name)
            PScroll { if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { Grid3(s: s, titles: titles) } }
        }
    }
}

/// Tutti i titoli di una sezione ufficiale: si rilegge dalla sessione, le locandine arrivano mentre si guarda.
private struct ShowPage: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        let x = s.show(id)
        GridPage(s: s, name: x?.title ?? "Rai", titles: x?.titles ?? [])
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @FocusState private var focus: Bool

    private var key: String { PText.key(q).trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                PIconButton("rai-arrow", "Torna a Tecno", size: 23) { s.back() }
                field
            }
            .padding(.leading, 4).padding(.trailing, 9).padding(.top, 8).padding(.bottom, 10)
            .background(Look.bg.ignoresSafeArea(edges: .top))
            PScroll(top: s.scrollTop) { if key.isEmpty { explore } else { results } }
        }
        // Un altro tocco sulla scheda attiva: ricerca vuota.
        .onChange(of: s.scrollTop) { _ in if s.tab == "find" { q = "" } }
    }

    private var field: some View {
        HStack(spacing: 0) {
            TextField("", text: $q, prompt: Text("Cerca su Rai...").foregroundColor(Color(hex: 0xa9aab8)))
                .font(rf(16)).foregroundStyle(.white).tint(Look.cyan).focused($focus)
                .submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(.leading, 15).frame(height: 46).accessibilityLabel("Cerca su Rai")
            Button { q = ""; focus = true } label: {
                PIcon(q.isEmpty ? "rai-lens" : "x", 22).frame(width: 46, height: 46).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel(q.isEmpty ? "Cerca" : "Cancella")
        }
        .background(Look.box, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(focus ? Look.cyan : .clear, lineWidth: 1.5))
    }

    private var explore: some View {
        VStack(spacing: 0) {
            Posters(s: s, title: votedTitle(s.data), titles: s.data.top10, big: true, top: 14)
            SmallTitle("Esplora per")
            Tiles(s: s, cats: Cat.list(s.data), inset: 9)
        }
    }

    /// Prima i nomi, poi generi e attori; anche i nomi dei riquadri del catalogo ("crime"). In fondo i titoli ufficiali che non sono nelle liste.
    private var found: [PTitle] {
        let k = key
        let hits = s.data.search(q)
        let byName = hits.filter { PText.key($0.name).contains(k) }
        let cats: [PTitle] = k.count > 3 ? Cat.list(s.data).filter { PText.key($0.name).hasPrefix(k) }.flatMap { $0.titles(s.data) } : []
        var seen = Set<String>()
        return Array((byName + hits + cats).filter { seen.insert($0.id).inserted }.prefix(90)) + s.official(q, besides: seen)
    }

    @ViewBuilder private var results: some View {
        let k = key, l = found
        let live = channels(s).filter { PText.key($0.name).contains(k) || PText.key(s.now($0)?.title ?? "").contains(k) }
        if l.isEmpty, live.isEmpty { PEmpty(title: "Nessun risultato", text: "Controlla come è scritto, oppure prova con una parola sola.") }
        if !l.isEmpty {
            SmallTitle("Suggerimenti").padding(.top, -12)
            ForEach(l.prefix(5)) { t in
                Button { focus = false; s.show(t) } label: {
                    Text(t.name.lowercased()).font(rf(15.5)).foregroundStyle(Color(hex: 0xdcdde6)).lineLimit(1)
                        .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.99))
            }
        }
        if !live.isEmpty {
            SmallTitle("Dirette")
            VStack(spacing: 15) { ForEach(live) { c in LiveCard(s: s, c: c, list: live, width: cq(100) - 18, height: max(118, cq(35))) } }
        }
        if !l.isEmpty {
            SmallTitle("Risultati")
            Grid3(s: s, titles: l).padding(.top, -6)
        }
    }
}

// MARK: - Altro

private struct MoreTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            TabHead(s: s, height: 48) { EmptyView() }
            PScroll(top: s.scrollTop) {
                VStack(spacing: 20) {
                    card { profile }
                    card { line("rai-pair", "Trasmetti alla TV") { s.castHint() } }
                    card {
                        line("rai-save", "Le mie liste") { s.push(.page("lists")) }
                        divider
                        line("rai-down", "Download") { s.push(.page("dl")) }
                        divider
                        line("gear", "Impostazioni") { s.openSettings() }
                    }
                    card { line(nil, "Guida Genitori") { s.openSettings() } }
                    if s.store.platforms.count > 1 {
                        card { line("rai-grid", "Le altre piattaforme") { s.push(.page("apps")) } }
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }
    private var divider: some View { Color(hex: 0x11111f).frame(height: 1) }
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }.frame(maxWidth: .infinity).background(Look.box, in: RoundedRectangle(cornerRadius: 12))
    }
    private var profile: some View {
        HStack(spacing: 14) {
            Text("T").font(rf(24, .bold)).frame(width: 58, height: 58).background(Color(hex: 0x2a6d7c), in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Tecno").font(rf(15.5, .demi)).padding(.top, 4)
                HStack(spacing: 22) {
                    small("Gestisci") { s.openSettings() }
                    small("Esci da Rai") { s.exit() }
                }
                .padding(.vertical, -6)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
    private func small(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(rf(13.5)).foregroundStyle(Color(hex: 0xc3c4d0)).frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }
    private func line(_ icon: String?, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                if let icon { PIcon(icon, 21) }
                Text(text).font(rf(15))
                Spacer(minLength: 0)
                PIcon("next", 16).foregroundStyle(Color(hex: 0xa9aab8))
            }
            .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

private struct ListsPage: View {
    @ObservedObject var s: PlatformSession
    @State private var pick = "Salvati"
    private static let names = ["Salvati", "Download", "Valutati", "Ultimi visti"]

    private var titles: [PTitle] {
        switch pick {
        case "Download": return downloaded(s).map { $0.title }
        case "Valutati": return s.data.titles.filter { s.like($0) != 0 }
        case "Ultimi visti": return s.resumes.map { $0.title }
        default: return s.myList
        }
    }
    private var hint: String {
        switch pick {
        case "Download": return "Tocca la freccia accanto a una puntata."
        case "Valutati": return "Apri una serie e tocca «Valuta»."
        case "Ultimi visti": return "Qui trovi le serie che hai iniziato."
        default: return "Apri una serie e tocca «Salva»."
        }
    }
    var body: some View {
        let l = titles
        VStack(spacing: 0) {
            PageHead(s: s, title: "Le mie liste")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.names, id: \.self) { n in
                        Button { pick = n } label: { PillText(text: n, on: n == pick) }
                            .buttonStyle(PPress()).accessibilityAddTraits(n == pick ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 9)
            }
            .frame(height: 56)
            PScroll { if l.isEmpty { PEmpty(title: "Lista vuota", text: hint) } else { Grid3(s: s, titles: l) } }
                .id(pick)
        }
    }
}

private struct PillText: View {
    let text: String
    let on: Bool
    var body: some View {
        Text(text).font(rf(13, .demi)).foregroundStyle(on ? Look.bg : .white).padding(.horizontal, 15).frame(height: 36)
            .background(on ? Color.white : Color(hex: 0x1b1c2e), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct AppsPage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            PageHead(s: s, title: "Le altre piattaforme")
            PScroll {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 16) {
                    ForEach(s.store.platforms.filter { $0.id != .rai }) { p in PlatformButton(id: p.id) { PlatformGridLabel(id: p.id) } }
                }
                .padding(.horizontal, 12).padding(.top, 14)
            }
        }
    }
}

// MARK: - Download

/// Tutto quello che si è scaricato di un titolo.
private struct Saved: Identifiable {
    let title: PTitle
    var groups: [PDownloadGroup]
    var id: String { title.id }
    var items: [PDownload] { groups.flatMap { $0.items } }
    var bytes: Int64 { groups.reduce(Int64(0)) { $0 + $1.bytes } }
}
@MainActor private func downloaded(_ s: PlatformSession) -> [Saved] {
    var out: [Saved] = []
    for g in s.downloadGroups {
        if let i = out.firstIndex(where: { $0.title == g.title }) { out[i].groups.append(g) } else { out.append(Saved(title: g.title, groups: [g])) }
    }
    for i in out.indices { out[i].groups.sort { ($0.season ?? 0) < ($1.season ?? 0) } }
    return out
}
private func isRunning(_ d: PDownload) -> Bool { d.item.state == .downloading || d.item.state == .queued }

private struct PlainRow: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(.white).listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Look.bg)
    }
}
private struct PlainList: ViewModifier {
    func body(content: Content) -> some View {
        content.listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
    }
}

private struct ManageBar: View {
    let count: Int
    let size: String
    @Binding var editing: Bool
    var body: some View {
        HStack(spacing: 18) {
            Text(count == 1 ? "1 titolo" : "\(count) titoli")
            Text(size)
            Spacer(minLength: 0)
            Button { withAnimation(.easeOut(duration: 0.2)) { editing.toggle() } } label: {
                Text(editing ? "Fine" : "Gestisci").font(rf(13.5, .demi)).foregroundStyle(.white)
                    .frame(minWidth: 84, minHeight: 44, alignment: .trailing).padding(.trailing, 14).contentShape(Rectangle())
            }
            .buttonStyle(PPress())
        }
        .font(rf(13.5)).foregroundStyle(Look.soft).padding(.leading, 14).frame(height: 40)
        .background(Look.box, in: RoundedRectangle(cornerRadius: 3))
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 14)
    }
}

/// Striscia sopra la barra mentre si scarica.
private struct DownloadStrip: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let l = s.downloadGroups.flatMap { $0.items }.filter { isRunning($0) }
        if !l.isEmpty {
            let done = l.reduce(0.0) { $0 + $1.item.fractionCompleted } / Double(l.count)
            Text("Download in corso (\(l.count))").font(rf(13.5, .demi)).frame(maxWidth: .infinity).frame(height: 42)
                .background(Color(hex: 0x2a2b3e))
                .overlay(alignment: .bottom) { PBar(value: done, tint: Look.cyan, track: .clear, height: 3) }
        }
    }
}

private struct DownloadPage: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    @Environment(\.pBarSpace) private var space
    var body: some View {
        let l = downloaded(s)
        VStack(spacing: 0) {
            PageHead(s: s, title: "Download")
            if l.isEmpty {
                PEmpty(title: "Nessun download", text: "Apri una serie e tocca la freccia accanto a una puntata.")
                Spacer(minLength: 0)
            } else {
                ManageBar(count: l.count, size: s.downloads.formatBytes(l.reduce(Int64(0)) { $0 + $1.bytes }), editing: $editing)
                List {
                    ForEach(l) { d in
                        row(d).modifier(PlainRow())
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button("Elimina") { delete(d) }.tint(Look.red) }
                    }
                    Color.clear.frame(height: space + 58).modifier(PlainRow())
                }
                .modifier(PlainList())
            }
        }
        .overlay(alignment: .bottom) { DownloadStrip(s: s).padding(.bottom, space) }
    }
    private func delete(_ d: Saved) { askRemove(d.items, of: d.title, s) }

    private func row(_ d: Saved) -> some View {
        let n = d.items.count
        let running = d.items.first { isRunning($0) }
        return HStack(alignment: .top, spacing: 0) {
            Button { s.push(.page("dl|\(d.id)")) } label: {
                HStack(alignment: .top, spacing: 11) {
                    Thumb(url: d.title.backdrop ?? d.title.poster, name: d.title.name, width: cq(32.5), play: false)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(d.title.name).font(rf(14.5, .demi)).lineLimit(2)
                        Text(n == 1 ? "1 contenuto" : "\(n) contenuti").font(rf(12)).foregroundStyle(Look.soft)
                        if let running { Text(running.stateLabel).font(rf(12)).foregroundStyle(Look.cyan).monospacedDigit() }
                    }
                    Spacer(minLength: 0)
                    if !editing { PIcon("next", 20).frame(width: 44, height: 44).padding(.top, -10) }
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if editing { PIconButton("rai-bin", "Elimina \(d.title.name)", size: 20) { delete(d) }.padding(.top, -10) }
        }
        .padding(.leading, 16).padding(.trailing, 5).padding(.vertical, 10)
    }
}

/// Le puntate scaricate di una serie.
private struct DownloadTitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var editing = false
    @Environment(\.pBarSpace) private var space
    private var t: PTitle { m.title }
    var body: some View {
        let saved = downloaded(s).first { $0.title == t }
        VStack(spacing: 0) {
            PageHead(s: s, title: t.name)
            if let saved {
                ManageBar(count: saved.items.count, size: s.downloads.formatBytes(saved.bytes), editing: $editing)
                List {
                    ForEach(saved.groups) { g in
                        if let n = g.season { SmallTitle(n == 0 ? "Speciali" : "Stagione \(n)", inset: 16).padding(.top, -12).modifier(PlainRow()) }
                        ForEach(g.items) { d in
                            row(d).modifier(PlainRow())
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button("Elimina") { delete(d) }.tint(Look.red) }
                        }
                    }
                    Color.clear.frame(height: space + 58).modifier(PlainRow())
                }
                .modifier(PlainList())
            } else {
                PEmpty(title: "Nessun download", text: "Le puntate scaricate di questa serie compaiono qui.")
                Spacer(minLength: 0)
            }
        }
        .overlay(alignment: .bottom) { DownloadStrip(s: s).padding(.bottom, space) }
        // Serve solo per le trame: senza rete la pagina funziona lo stesso.
        .task { await m.load(app: s.app) }
    }
    private func delete(_ d: PDownload) { askRemove([d], of: t, s) }

    private func row(_ d: PDownload) -> some View {
        let e = m.episode(key: d.id)
        let name = d.ref?.name ?? e?.name ?? t.name
        let ready = d.item.state == .completed
        let minutes: Int? = d.ref?.minutes ?? e?.minutes
        let length: String? = minutes.map { "\($0) min" }
        let note: String = ready ? PFmt.join([length, s.downloads.formatBytes(d.item.receivedBytes)]) : d.stateLabel
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 0) {
                Button { s.play(d, of: t) } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Thumb(url: d.ref?.image ?? t.backdrop ?? t.poster, name: t.name, width: cq(33), play: ready)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(rf(14, .demi)).lineLimit(2)
                            Text(note).font(rf(12)).foregroundStyle(ready ? Look.mute : Look.cyan).monospacedDigit()
                        }
                        .padding(.top, 2)
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.99))
                if editing { PIconButton("rai-bin", "Elimina \(name)", size: 20) { delete(d) }.padding(.top, -8) } else {
                    PIconButton("dots", "Altre azioni, \(name)", size: 22) { s.present([.height(250)]) { SavedSheet(s: s, t: t, d: d, name: name) } }
                        .padding(.top, -8)
                }
            }
            if let p = e?.plot { Text(p).font(rf(12)).foregroundStyle(Look.mute).lineLimit(3).padding(.trailing, 11) }
        }
        .padding(.leading, 16).padding(.trailing, 5).padding(.top, 14).padding(.bottom, 12)
    }
}

private struct SavedSheet: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let d: PDownload
    let name: String
    var body: some View {
        let state = s.download(d.id)?.state
        SheetBox(s: s, title: name) {
            if state == .completed { SheetItem(icon: "play", label: "Riproduci") { s.play(d, of: t) } }
            if state == .downloading || state == .queued {
                SheetItem(icon: "pause", label: "Metti in pausa il download") { s.downloads.pause(id: d.id); s.closeSheet() }
            }
            if state == .paused || state == .failed {
                SheetItem(icon: "restart", label: "Riprendi il download") { s.downloads.resume(id: d.id); s.closeSheet() }
            }
            SheetItem(icon: "rai-bin", label: "Elimina il download") { askRemove([d], of: t, s) }
        }
    }
}

// MARK: - scheda del titolo

private struct Vote {
    let value: Int
    let label: String
    let icon: String
    static let all = [Vote(value: 2, label: "Fantastico!", icon: "rai-heart"), Vote(value: 1, label: "Mi Piace", icon: "like"),
                      Vote(value: -1, label: "Non fa per me", icon: "nope")]
}

private struct VoteSheet: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var body: some View {
        SheetBox(s: s, title: "Valuta") {
            ForEach(Vote.all, id: \.value) { v in
                SheetItem(icon: v.icon, label: v.label, on: s.like(t) == v.value) { s.setLike(t, v.value); s.closeSheet() }
            }
        }
    }
}

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var down = false
    private var t: PTitle { m.title }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                PScroll(offset: crossing($down, at: 230)) {
                    HeroImage(url: m.backdrop ?? m.poster, name: t.name).frame(height: g.safeAreaInsets.top + cq(74))
                    info.padding(.horizontal, 16).padding(.top, -cq(17))
                    if t.isSeries { episodes } else { PLoadState(model: m, app: s.app) }
                    Posters(s: s, title: "Ti potrebbero interessare", titles: s.data.similar(to: t, limit: 18), top: 20)
                }
                .ignoresSafeArea(edges: .top)
                head
            }
        }
        .task { await m.load(app: s.app) }
    }

    private var head: some View {
        HStack(spacing: 0) {
            PIconButton("rai-arrow", "Indietro", size: 23) { s.back() }.shadow(color: .black.opacity(0.8), radius: 2)
            Text(t.name).font(rf(17, .demi)).lineLimit(1).frame(maxWidth: .infinity).opacity(down ? 1 : 0).accessibilityHidden(true)
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 6).frame(height: 52)
        .background(Look.bg.opacity(down ? 1 : 0).ignoresSafeArea(edges: .top))
        .animation(.easeOut(duration: 0.2), value: down)
    }

    private var info: some View {
        VStack(spacing: 0) {
            Headline(s: s, m: m, size: 22)
            PlayButton(s: s, m: m).padding(.top, 16)
            actions.padding(.top, 16).padding(.bottom, 16)
            if let p = m.plot { Plot(text: p, director: m.director, cast: m.cast) }
            if t.isSeries {
                PillText(text: "Episodi", on: true).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 26).padding(.bottom, 12)
                if m.seasons.count > 1 { seasonBox }
            }
        }
    }

    private var actions: some View {
        let vote = Vote.all.first { $0.value == s.like(t) }, saved = s.inList(t)
        return HStack(alignment: .top, spacing: 0) {
            Button { s.toggleList(t, name: "Salvati") } label: { act(saved ? "check" : "plus", "Salva") }
                .buttonStyle(PPress()).accessibilityAddTraits(saved ? .isSelected : [])
            Button { s.present([.height(270)]) { VoteSheet(s: s, t: t) } } label: {
                act(vote?.icon ?? "like", vote?.label ?? "Valuta", on: vote != nil)
            }
            .buttonStyle(PPress())
            if !t.isSeries {
                Button { film() } label: {
                    actBox("Scarica") { PDownloadIcon(item: s.download(t.id), icon: "rai-down", size: 22) }
                }
                .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(s.download(t.id)))
            }
            PShare(title: t) { act("rai-out", "Condividi") }
        }
        .frame(maxWidth: .infinity)
    }
    private func film() {
        if let d = s.download(t.id), d.state == .completed { askRemove([PDownload(item: d, ref: nil)], of: t, s) } else { s.toggleDownload(t) }
    }
    private func act(_ icon: String, _ label: String, on: Bool = false) -> some View {
        actBox(label) { PIcon(icon, 22).foregroundStyle(on ? Look.cyan : .white) }
    }
    private func actBox<I: View>(_ label: String, @ViewBuilder icon: () -> I) -> some View {
        VStack(spacing: 7) {
            icon().frame(width: 50, height: 50).background(Color(hex: 0x343545), in: Circle())
            Text(label).font(rf(12.5)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: cq(t.isSeries ? 29.4 : 22.5)).contentShape(Rectangle())
    }

    private var seasonBox: some View {
        Button { s.present(m.seasons.count > 6 ? [.medium, .large] : [.medium]) { SeasonSheet(s: s, m: m) } } label: {
            HStack {
                Text(m.seasons.first { $0.number == m.season }?.label ?? "Stagioni").font(rf(13.5, .demi))
                Spacer(minLength: 0)
                PIcon("drop", 16)
            }
            .padding(.leading, 9).padding(.trailing, 11).frame(height: 38).background(Look.box, in: RoundedRectangle(cornerRadius: 3))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99)).padding(.bottom, 8).accessibilityHint("Cambia stagione")
    }

    private var episodes: some View {
        LazyVStack(spacing: 0) {
            PLoadState(model: m, app: s.app)
            if m.loaded, m.episodes.isEmpty { PEmpty(title: "Nessuna puntata disponibile") }
            ForEach(m.episodes) { e in EpisodeRow(s: s, t: t, e: e, image: e.image ?? m.backdrop ?? m.poster) }
        }
    }
}

/// Trama su cinque righe che sfuma; toccandola si apre, con regia e interpreti.
private struct Plot: View {
    let text: String
    let director: String?
    let cast: String?
    @State private var open = false
    private var fades: Bool { !open && text.count > 230 }
    var body: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(rf(14)).lineSpacing(1).foregroundStyle(Color(hex: 0xdcdde6)).lineLimit(open ? nil : 5)
                    .fixedSize(horizontal: false, vertical: true)
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: 0.74), .init(color: .black.opacity(fades ? 0.3 : 1), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                if open {
                    if let director { Text("Regia: \(director)").font(rf(12)).foregroundStyle(Look.mute) }
                    if let cast { Text("Interpreti: \(cast)").font(rf(12)).foregroundStyle(Look.mute) }
                }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint(open ? "Tocca per chiudere" : "Tocca per leggere tutto")
    }
}

private struct EpisodeRow: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let e: PEpisode
    let image: String?
    var body: some View {
        let d = s.download(e.key)
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 0) {
                Button { s.play(e, of: t) } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Thumb(url: image, name: t.name, width: cq(33), progress: s.progress(e))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).font(rf(14, .demi)).lineLimit(3)
                            Text(PFmt.join([st(e.season, e.number), e.minutes.map { "\($0) min" }], " • ")).font(rf(12)).foregroundStyle(Look.mute)
                        }
                        .padding(.top, 2)
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.99)).accessibilityLabel("Episodio \(e.number), \(e.name)")
                Button { askDownload(e, of: t, s) } label: { mark(d).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(PPress()).padding(.top, -8)
                    .accessibilityLabel("\(PDownloadIcon.label(d)), episodio \(e.number)")
            }
            if let p = e.plot {
                Text(p).font(rf(12)).lineSpacing(1).foregroundStyle(Look.mute).lineLimit(3).padding(.trailing, 11)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { s.play(e, of: t) }
            }
        }
        .padding(.leading, 16).padding(.trailing, 5).padding(.top, 14).padding(.bottom, 12)
    }
    @ViewBuilder private func mark(_ d: DownloadItem?) -> some View {
        switch d?.state {
        case .completed?: PIcon("rai-done", 23).foregroundStyle(Look.green)
        case .downloading?: Text("\(Int((d?.fractionCompleted ?? 0) * 100))%").font(rf(12, .demi)).monospacedDigit().foregroundStyle(Look.cyan)
        case nil: PIcon("rai-down", 23)
        default: PDownloadIcon(item: d, icon: "rai-down", size: 23, tint: Look.cyan)
        }
    }
}

// MARK: - lettore

@MainActor
private struct Controls: View {
    enum Panel { case details, episodes }
    let c: PlayerSkinContext
    @State private var panel: Panel?

    /// "S1 E3 · Titolo" → ("St 1 Ep 3", "Titolo").
    private static func split(_ x: String) -> (code: String?, name: String) {
        guard let r = x.range(of: " · ") else { return (nil, x) }
        let code = x[..<r.lowerBound].split(separator: " ")
        guard code.count == 2, code[0].hasPrefix("S"), code[1].hasPrefix("E"),
              let a = Int(code[0].dropFirst()), let b = Int(code[1].dropFirst()) else { return (nil, x) }
        return (st(a, b), String(x[r.upperBound...]))
    }
    private var small: String? {
        if c.live { return c.detail.map { "Diretta di \($0)" } ?? "Diretta" }
        guard let d = c.detail else { return nil }
        return PFmt.join([c.name, Self.split(d).code], " - ")
    }
    private var big: String { c.live ? c.name : (c.detail.map { Self.split($0).name } ?? c.name) }

    private func show(_ p: Panel?) {
        withAnimation(.easeOut(duration: 0.2)) { panel = p }
        c.hold(p != nil)
    }

    var body: some View {
        ZStack {
            PControls(c: c) { top } middle: {
                PCenter(c: c, spacing: 84, size: 32, fill: Color(hex: 0x0c0c22, 0.72))
            } bottom: { bottom }
            if let panel { side(panel).transition(.opacity) }
        }
        .foregroundStyle(.white).tint(.white)
    }

    private var top: some View {
        ZStack {
            VStack(spacing: 0) {
                if c.live {
                    Text(big).font(rf(15, .bold)).lineLimit(1)
                    if let small { Text(small).font(rf(14)).lineLimit(1) }
                } else {
                    if let small { Text(small).font(rf(14)).lineLimit(1) }
                    Text(big).font(rf(15, .bold)).lineLimit(1)
                }
            }
            .padding(.horizontal, 104)
            HStack(spacing: 0) {
                PCtl("rai-arrow", "Chiudi il lettore", action: c.close)
                Spacer()
                ShareLink(item: PFmt.join([c.name, c.detail], ", ")) { PIcon("share", 25).frame(width: 46, height: 46).contentShape(Rectangle()) }
                    .buttonStyle(PPress(scale: 0.9)).accessibilityLabel("Condividi")
                if !c.live { PMore(c: c) { PIcon("dots", 25) } }
            }
        }
    }

    private var bottom: some View {
        VStack(spacing: 0) {
            if c.live, c.behindLive {
                HStack { Spacer(); PText2("Torna alla diretta", icon: "rai-nextf", action: c.goLive) }
            }
            HStack(spacing: 10) {
                if c.live, c.canRestartLive { PCtl("rai-again", "Dall'inizio", size: 27, action: c.restart) }
                if c.position != nil {
                    PSeek(c: c, tint: Color(hex: 0x2cbcea), knob: 22, knobColor: Color(hex: 0x2bbfe9))
                    Text(c.live ? c.total : c.remaining).font(rf(14, .demi)).monospacedDigit().frame(minWidth: 62, alignment: .trailing)
                }
            }
            if c.live { liveButtons } else {
                ViewThatFits(in: .horizontal) { buttons(22); buttons(11) }
            }
        }
    }

    private var liveButtons: some View {
        HStack(spacing: 38) {
            PCtl("rai-infof", "Dettagli", size: 27) { show(.details) }
            if c.channels.count > 1 { PCtl("rai-chan", "Altre dirette", size: 27, action: c.showChannels) }
            PCtl("rai-subs", "Audio e sottotitoli", size: 27, action: c.tracks)
            PMore(c: c) { PIcon("gear", 27) }
        }
    }
    private func buttons(_ spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            button("rai-infof", "Dettagli") { show(.details) }
            button("rai-subs", "Audio e sottotitoli", c.tracks)
            if c.episodes.count > 1 { button("rai-vids", "Altri video") { show(.episodes) } }
            if c.hasNext { button("rai-nextf", "Prossimo", c.next) }
            PSpeed(c: c) { caption("gear", "Impostazioni") }
        }
    }
    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { caption(icon, label).frame(minWidth: 44, minHeight: 46).contentShape(Rectangle()) }.buttonStyle(PPress())
    }
    private func caption(_ icon: String, _ label: String) -> some View {
        HStack(spacing: 8) { PIcon(icon, 23); Text(label).font(rf(12.5, .demi)).lineLimit(1).fixedSize() }
            .foregroundStyle(.white).shadow(color: .black, radius: 2, y: 1)
    }

    // MARK: pannello a destra

    private func side(_ p: Panel) -> some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { show(nil) }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(p == .details ? "Dettagli" : "Altri video").font(rf(18, .bold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    PCtl("x", "Chiudi", size: 22) { show(nil) }
                }
                .padding(.leading, 21).padding(.top, c.insets.top)
                switch p {
                case .details: details
                case .episodes: list
                }
            }
            .padding(.trailing, max(c.insets.trailing - 8, 8))
            .frame(width: 340 + c.insets.trailing).frame(maxHeight: .infinity, alignment: .top)
            .background(Look.box)
        }
        .ignoresSafeArea()
    }

    /// Titolo, riga azzurra e testo del pannello Dettagli.
    private var facts: (title: String, line: String, text: String?) {
        if c.live {
            let now = c.channels.indices.contains(c.channelIndex) ? c.app.epg.current(for: c.channels[c.channelIndex].epgChannelId) : nil
            let time: String? = now.map { "\(Fmt.clock($0.start)) - \(Fmt.clock($0.stop))" }
            return (c.name, PFmt.join([c.detail, time], " • "), now.flatMap { $0.desc.isEmpty ? nil : $0.desc })
        }
        guard let t = c.title else { return (big, c.detail == nil ? "" : c.name, nil) }
        let m = PlatformStore.shared.model(for: t)
        let e = c.episodes.indices.contains(c.episodeIndex) ? m.episode(key: c.episodes[c.episodeIndex].resumeKey) : nil
        return (big, PFmt.join([small, e?.dateLabel ?? m.year], " • "), e?.plot ?? m.plot)
    }
    private var details: some View {
        let f = facts
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(f.title).font(rf(16, .bold))
                if !f.line.isEmpty { Text(f.line).font(rf(13)).foregroundStyle(Look.cyan) }
                Text(f.text ?? "Per questo video non c'è una descrizione.").font(rf(14)).lineSpacing(2).foregroundStyle(Look.soft)
                if c.live, let n = c.nextProgram {
                    Text("A seguire: \(Fmt.clock(n.start)) \(n.title)").font(rf(13, .demi)).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 21).padding(.bottom, c.insets.bottom + 8)
        }
    }
    private var list: some View {
        ScrollViewReader { r in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(c.episodes.enumerated()), id: \.offset) { i, e in episode(i, e.title) }
                }
                .padding(.bottom, c.insets.bottom)
            }
            .onAppear { r.scrollTo(c.episodeIndex, anchor: .center) }
        }
    }
    private func episode(_ i: Int, _ title: String) -> some View {
        let x = Self.split(title), on = i == c.episodeIndex
        return Button {
            show(nil)
            if !on { c.playEpisode(i) }
        } label: {
            HStack(spacing: 12) {
                PIcon("play", 13).opacity(on ? 1 : 0.6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(x.name).font(rf(14, .demi)).lineLimit(2).multilineTextAlignment(.leading)
                    if let code = x.code { Text(on ? "\(code) • In riproduzione" : code).font(rf(12)).opacity(0.75) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Look.cyan : .white)
            .padding(.horizontal, 21).padding(.vertical, 6).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
