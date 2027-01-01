import SwiftUI
import XtreamKit

// discovery+ per iPhone. Schede: Home, La mia lista (con i download), Cerca.
// Immagine a tutta pagina, testata a tondi scuri ferma sopra il contenuto, barra con sole icone.

private enum Look {
    static let bg = Color(hex: 0x121317)
    static let mute = Color(hex: 0xbebec0)
    static let text = Color(hex: 0xd7d8dc)
    static let soft = Color(hex: 0xe4e5e8)
    static let blue = Color(hex: 0x2175d8)
    static let light = Color(hex: 0x72b8f3)
    static let chip = Color(hex: 0x373e48)
    static let round = Color(hex: 0x18161a, 0.72)
    static let sheet = Color(hex: 0x1a1a1c)
    static let live = Color(hex: 0xd90029)
    static let side: CGFloat = 21

    static func avenir(_ size: CGFloat, _ weight: String = "Medium") -> Font { .custom("AvenirNext-\(weight)", size: size) }
    /// Locandine e generi: due per schermo e un pezzo della terza.
    @MainActor static var poster: CGFloat { min(PScreen.width * 0.433, 200) }
    @MainActor static var wide: CGFloat { min(PScreen.width * 0.585, 270) }
    @MainActor static var height: CGFloat { PScreen.window?.bounds.height ?? 800 }
}

enum DiscoveryApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "discovery-home", iconOn: "discovery-home-on"),
        PTab(id: "mine", label: "La mia lista", icon: "discovery-mine", iconOn: "discovery-mine-on"),
        PTab(id: "find", label: "Cerca", icon: "discovery-find", iconOn: "discovery-find-on")
    ]
    static let background = Look.bg
    static let tint = Color.white
    static let barHeight: CGFloat = 60

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: 60, background: Color(hex: 0x0b0b0d, 0.9),
                        off: Color(hex: 0xc4c4c8), iconSize: 23, showLabels: false))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "mine": return AnyView(DvMine(s: s))
        case "find": return AnyView(DvFind(s: s))
        default: return AnyView(DvHome(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(DvTitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(DvGridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(DvGenrePage(s: s, name: g))
        case .page(let id):
            // "ch|<id>" = pagina di un canale.
            if id.hasPrefix("ch|"), let c = s.data.channels.first(where: { $0.id == String(id.dropFirst(3)) }) {
                return AnyView(DvChannelPage(s: s, c: c))
            }
            return AnyView(DvNews(s: s))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(DvControls(c: c)) }
}

// MARK: - cornice delle pagine

/// Quanto si è scesi: oggetto a parte, così scorrendo si ridisegnano solo testata e sfondo.
private final class DvScroll: ObservableObject {
    @Published var y: CGFloat = 0
    var binding: Binding<CGFloat> {
        Binding(get: { self.y }, set: { v in
            let q = (v / 4).rounded() * 4
            if q != self.y { self.y = q }
        })
    }
}

/// Pagina che passa sotto l'orologio, con la testata ferma sopra.
private struct DvPage<Head: View, Content: View>: View {
    let scroll: DvScroll
    var top = 0
    @ViewBuilder var head: () -> Head
    @ViewBuilder var content: () -> Content
    var body: some View {
        ZStack(alignment: .top) {
            DvBackdrop(scroll: scroll)
            PScroll(offset: scroll.binding, top: top, content: content).ignoresSafeArea(edges: .top)
            head().frame(height: 60).background { DvVeil(scroll: scroll) }
        }
    }
}

/// Il fondo schiarisce un poco scorrendo, da #121317 a #22252c.
private struct DvBackdrop: View {
    @ObservedObject var scroll: DvScroll
    var body: some View {
        let far: CGFloat = (scroll.y - 700) / 1000
        let k: Double = Double(min(max(far, 0), 1))
        let red: Double = (18 + 16 * k) / 255, green: Double = (19 + 18 * k) / 255, blue: Double = (23 + 21 * k) / 255
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
            .ignoresSafeArea()
    }
}

/// Sfocatura sotto la testata: compare appena si scende.
private struct DvVeil: View {
    @ObservedObject var scroll: DvScroll
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color(hex: 0x0e0f13, 0.72)
        }
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0.62), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .padding(.bottom, -18)
        .ignoresSafeArea(edges: .top)
        .opacity(scroll.y > 40 ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: scroll.y > 40)
        .allowsHitTesting(false)
    }
}

/// Tondo scuro con filo chiaro.
private struct DvRound: ViewModifier {
    var width: CGFloat = 45
    func body(content: Content) -> some View {
        content.frame(width: width, height: 45).background(Look.round, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1)).contentShape(Capsule())
    }
}
private struct DvRoundButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    init(_ icon: String, _ label: String, action: @escaping () -> Void) { self.icon = icon; self.label = label; self.action = action }
    var body: some View {
        Button(action: action) { PIcon(icon, 24).modifier(DvRound()) }.buttonStyle(PPress()).accessibilityLabel(label)
    }
}

/// Testata delle tre schede: freccia, nome, trasmetti, novità e impostazioni.
private struct DvHead: View {
    @ObservedObject var s: PlatformSession
    /// Ultima novità già vista: il puntino azzurro compare solo se ne è arrivata un'altra.
    @AppStorage("pf.discovery.novita") private var seen = ""

    /// Vuoto finché le fonti non hanno risposto: il puntino non deve accendersi e spegnersi.
    private var newest: String {
        s.shows.isEmpty ? "" : (s.show("nov")?.titles.first).map { PTitle.bare($0.id) } ?? s.data.recent.first?.id ?? ""
    }

    var body: some View {
        let small = PScreen.width <= 385
        HStack(spacing: 0) {
            DvRoundButton("back", "Torna a Tecno") { s.back() }
            HStack(spacing: small ? 6 : 7) {
                PMark(id: .discovery, size: 27, radius: 8)
                if PScreen.width > 350 { Text("discovery+").font(Look.avenir(small ? 17 : 18)).lineLimit(1).fixedSize() }
            }
            .padding(.leading, small ? 9 : 13)
            Spacer(minLength: 4)
            DvRoundButton("cast", "Trasmetti") { s.castHint() }
            pill.padding(.leading, small ? 8 : 11)
        }
        .padding(.leading, small ? 15 : 21).padding(.trailing, small ? 13 : 17).padding(.top, 6).padding(.bottom, 9)
    }

    private var pill: some View {
        HStack(spacing: 0) {
            Button { if !newest.isEmpty { seen = newest }; s.push(.page("new")) } label: {
                PIcon("discovery-bell", 25)
                    .overlay(alignment: .topTrailing) {
                        if !newest.isEmpty, seen != newest { Circle().fill(Look.light).frame(width: 8, height: 8) }
                    }
                    .frame(width: 48, height: 45).contentShape(Rectangle())
            }
            .accessibilityLabel("Novità")
            Button { s.openSettings() } label: {
                Text("T").font(.system(size: 13, weight: .bold)).frame(width: 26, height: 26)
                    .background(Color(hex: 0x0b6f78), in: Circle()).frame(width: 48, height: 45).contentShape(Rectangle())
            }
            .accessibilityLabel("Impostazioni")
        }
        .buttonStyle(PPress()).modifier(DvRound(width: 96))
    }
}

/// Testata delle pagine interne: solo la freccia e un pulsante a destra.
private struct DvInnerHead<R: View>: View {
    let s: PlatformSession
    @ViewBuilder var right: () -> R
    var body: some View {
        HStack(spacing: 0) {
            DvRoundButton("back", "Indietro") { s.back() }
            Spacer(minLength: 0)
            right()
        }
        .padding(.horizontal, 17).padding(.top, 6).padding(.bottom, 9)
    }
}

// MARK: - pezzi

/// Locandina con angoli vivi e tre puntini.
private struct DvPoster: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    /// nil = riempie la colonna.
    var width: CGFloat?
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { s.show(t) } label: {
                PArt(title: t, size: "w500").aspectRatio(2 / 3, contentMode: .fit).frame(width: width).clipShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", ")).pMenu(t, s)
            // Titoli ufficiali: in quell'angolo c'è il segno «nelle tue liste», e il foglio vale solo per i titoli del fornitore.
            if t.real == nil { dots }
        }
    }
    @ViewBuilder private var dots: some View {
        RadialGradient(colors: [.black.opacity(0.55), .clear], center: .topTrailing, startRadius: 0, endRadius: 46)
            .frame(width: 60, height: 60).allowsHitTesting(false)
        Button { s.present([.medium]) { DvMenu(s: s, m: s.store.model(for: t)) } } label: {
            VStack(spacing: 3.5) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 3.5, height: 3.5) } }
                .padding(.trailing, 8).padding(.top, 9)
                .frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel("Altre azioni per \(t.name)")
    }
}

private struct DvGrid: View {
    let s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(titles) { DvPoster(s: s, t: $0) }
        }
        .padding(.horizontal, Look.side)
    }
}

private struct DvHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 16.5, weight: .bold)).lineLimit(1).padding(.horizontal, Look.side)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

private struct DvLine<C: View>: View {
    let title: String
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            DvHeading(title)
            PLine(spacing: 10, inset: Look.side, content: content)
        }
        .padding(.top, 21)
    }
}

/// Fila di locandine: senza titoli non si mostra.
private struct DvTitles: View {
    let s: PlatformSession
    let title: String
    let titles: [PTitle]
    var body: some View {
        if !titles.isEmpty { DvLine(title: title) { ForEach(titles) { DvPoster(s: s, t: $0, width: Look.poster) } } }
    }
}

/// Sezioni ufficiali con le locandine di discovery+.
private struct DvReal: View {
    let s: PlatformSession
    var part: PRealRows<DvTitles>.Part = .first
    var body: some View {
        PRealRows(s: s, part: part, inset: Look.side, titleFont: .system(size: 16.5, weight: .bold)) { x in DvTitles(s: s, title: x.title, titles: x.titles) }
    }
}
private let dvRecent = "Ultimi arrivi nelle tue liste"
/// I voti li dà il fornitore: non è una classifica.
private func dvTop(_ d: PlatformData) -> String { d.ranked ? "I più votati nelle tue liste" : "In evidenza nelle tue liste" }

private struct DvPlayMark: View {
    var body: some View {
        PIcon("play", 17).shadow(color: .black.opacity(0.7), radius: 3).padding(11)
    }
}

/// «Continua a guardare»: immagine larga, triangolo in basso, nome sotto.
private struct DvResume: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        Button { s.play(r) } label: {
            VStack(alignment: .leading, spacing: 5) {
                PArt(title: r.title, shape: .wide, showName: false)
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom) }
                    .overlay(alignment: .bottomLeading) { DvPlayMark() }
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(Rectangle())
                Text(r.title.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color(hex: 0xdadbdf)).lineLimit(1)
            }
            .frame(width: Look.wide, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([r.title.name, r.ref.map { "stagione \($0.season), episodio \($0.number)" }, r.leftLabel], ", "))
        .pMenu(r.title, s, resume: r)
    }
}

/// Di quale titolo del catalogo è il programma in onda (confronto sul nome).
@MainActor
private enum DvPrograms {
    private static var version = -1
    private static var names: [String: PTitle] = [:]
    private static let tail = PText.regex(#"\s*[-:,(]?\s*\b(s\d+|st\.?\s*\d+|stagione|ep\.?\s*\d+|puntata|episodio)\b.*$"#)

    static func title(_ p: EPGProgram?, _ s: PlatformSession) -> PTitle? {
        guard let p else { return nil }
        if version != s.store.version {
            version = s.store.version
            let all = s.store.data(.discovery)?.titles ?? []
            names = Dictionary(all.map { (PText.key($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        }
        let key = PText.key(p.title).trimmingCharacters(in: .whitespaces)
        return names[key] ?? names[PText.remove(tail, key)]
    }
}

/// Immagine del canale: quella della serie in onda, se è nel catalogo.
private struct DvChannelArt: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    var body: some View {
        if let t = DvPrograms.title(s.now(c), s) {
            PImage(url: t.backdrop ?? t.poster, size: "w780") { PTone.color(c.name) }
        } else {
            LinearGradient(colors: [PTone.color(c.name), PTone.color(c.name).opacity(0.35)], startPoint: .topTrailing, endPoint: .bottomLeading)
        }
    }
}

private func dvHours(_ p: EPGProgram) -> String { "\(Fmt.clock(p.start)) - \(Fmt.clock(p.stop))" }

private struct DvChannel: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    var body: some View {
        let p = s.now(c)
        Button { s.push(.page("ch|\(c.id)")) } label: {
            VStack(alignment: .leading, spacing: 0) {
                DvChannelArt(s: s, c: c)
                    .overlay(Look.bg.opacity(0.5))
                    .overlay {
                        Text(c.name).font(Look.avenir(25, "Bold")).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 8)
                    }
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(Rectangle())
                Text(p?.title ?? c.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Color(hex: 0xdadbdf)).lineLimit(1).padding(.top, 5)
                Text(p.map { "In onda, \(dvHours($0))" } ?? "In diretta").font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
            }
            .frame(width: Look.wide, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join([c.name, p.map { "in onda \($0.title)" }], ", "))
        .pMenu(c, s, in: s.data.channels)
    }
}

/// Riquadro colorato di un genere.
private struct DvGenreTile: View {
    let s: PlatformSession
    let name: String
    let index: Int
    var width: CGFloat?
    var body: some View {
        Button { s.push(.genre(name)) } label: {
            Canvas { ctx, size in DvPaint.draw(ctx, size, index) }
                .overlay(alignment: .leading) {
                    Text(name).font(Look.avenir(PScreen.width <= 350 ? 17 : 20)).multilineTextAlignment(.leading).lineLimit(3).minimumScaleFactor(0.75)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1).padding(.leading, 14).padding(.trailing, 8)
                }
                .aspectRatio(1, contentMode: .fit).frame(width: width).clipShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(name)
    }
}

/// Fondi dei generi: impronte, luci, onde e cerchi in otto colori.
private enum DvPaint {
    static let colors: [[UInt32]] = [
        [0x0f5a2c, 0x2f9a3c, 0xc9f277], [0x7c1290, 0x4a2bb0, 0xff7ae0], [0x0a5a70, 0x0f8a8f, 0x7df0e0], [0x0a5a45, 0x0d7f5a, 0x8ff0bd],
        [0x8a3f0a, 0xc06a14, 0xffd27a], [0x143a8c, 0x2a6fd0, 0xa5d0ff], [0x8a1430, 0xc02a4a, 0xffb0b8], [0x4a4312, 0x8a7a1c, 0xfff0a0]
    ]

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ index: Int) {
        let set = colors[index % colors.count]
        let glow = Color(hex: set[2])
        let u: CGFloat = size.width / 170
        let all = Path(CGRect(origin: .zero, size: size))
        ctx.fill(all, with: .linearGradient(Gradient(colors: [Color(hex: set[0]), Color(hex: set[1])]),
                                            startPoint: CGPoint(x: 0, y: size.height * 0.7), endPoint: CGPoint(x: size.width, y: 0)))
        ctx.fill(all, with: .radialGradient(Gradient(colors: [glow.opacity(0.6), glow.opacity(0)]),
                                            center: CGPoint(x: size.width * 0.95, y: size.height * 0.1), startRadius: 0, endRadius: size.width * 0.6))
        // Sempre lo stesso disegno per lo stesso genere.
        var seed = UInt64(index * 41 + 9)
        func random() -> CGFloat {
            seed = (seed &* 1_103_515_245 &+ 12_345) % 2_147_483_648
            return CGFloat(seed) / 2_147_483_648
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * u, y: y * u) }

        switch index % 4 {
        case 0:
            for n in 1..<17 {
                let k = CGFloat(n)
                var p = Path()
                let a: CGPoint = at(100 + k * 4.5, 88 - k * 4), a1: CGPoint = at(50 - k * 5, 100 - k * 5), a2: CGPoint = at(84 - k, 62 - k * 5.5)
                let b: CGPoint = at(104 + k * 5, 175), b1: CGPoint = at(116 + k * 10, 114 - k * 2.5), b2: CGPoint = at(116 + k * 5, 150)
                p.move(to: at(60 - k * 4.5, 170))
                p.addCurve(to: a, control1: a1, control2: a2)
                p.addCurve(to: b, control1: b1, control2: b2)
                let full: CGFloat = 20 + random() * 40, gap: CGFloat = 2 + random() * 6
                let dash: [CGFloat] = [full * u, gap * u]
                ctx.stroke(p, with: .color(glow.opacity(0.34)), style: StrokeStyle(lineWidth: 1.7 * u, dash: dash))
            }
        case 1:
            for n in 0..<26 {
                let big = n < 5
                let least: CGFloat = big ? 14 : 1, more: CGFloat = big ? 20 : 3
                let r: CGFloat = (least + random() * more) * u
                let c = at(60 + random() * 120, random() * 170)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(glow.opacity(big ? 0.16 : 0.5)))
            }
        case 2:
            for n in 0..<13 {
                let k = CGFloat(n), y: CGFloat = 20 + k * 13, bend: CGFloat = 22 - k * 2
                var p = Path()
                p.move(to: at(-5, y))
                p.addQuadCurve(to: at(85, y), control: at(40, y - bend))
                p.addQuadCurve(to: at(175, y), control: at(130, y + bend))
                ctx.stroke(p, with: .color(glow.opacity(0.3)), lineWidth: 1.5 * u)
            }
        default:
            let c = at(160, 24)
            for n in 1..<12 {
                let r: CGFloat = CGFloat(n) * 14 * u
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                           with: .color(glow.opacity(0.26)), lineWidth: (n % 3 == 0 ? 3 : 1) * u)
            }
        }
    }
}

/// Linguette con la riga bianca sotto quella scelta.
private struct DvTabs: View {
    let items: [(id: String, label: String)]
    let on: String
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 18) {
            ForEach(items, id: \.id) { x in
                Button { pick(x.id) } label: {
                    Text(x.label).font(.system(size: 16, weight: x.id == on ? .bold : .regular)).foregroundStyle(x.id == on ? .white : Look.soft)
                        .frame(minHeight: 44).overlay(alignment: .bottom) { if x.id == on { Color.white.frame(height: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(x.id == on ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .background(alignment: .bottom) { Color(hex: 0x595a5e).frame(height: 1.5) }
        .padding(.horizontal, Look.side)
    }
}

/// Pastiglie a scorrimento: generi e lettere.
private struct DvChips: View {
    let items: [String]
    let on: String
    let pick: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items, id: \.self) { x in
                    Button { pick(x) } label: {
                        Text(x).font(.system(size: 14.5, weight: x == on ? .bold : .semibold)).foregroundStyle(x == on ? .white : Look.soft)
                            .padding(.horizontal, 16).frame(minWidth: 48, minHeight: 44)
                            .background(x == on ? Look.chip : .clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(x == on ? .clear : Color(hex: 0x46484e), lineWidth: 1)).contentShape(Capsule())
                    }
                    .buttonStyle(PPress()).accessibilityAddTraits(x == on ? .isSelected : [])
                }
            }
            .padding(.horizontal, Look.side)
        }
    }
}

/// Pulsante blu a tutta larghezza.
private struct DvGo: View {
    let text: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { PIcon("play", 18); Text(text) }.font(.system(size: 16.5, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 50).background(Look.blue, in: RoundedRectangle(cornerRadius: 2)).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.98))
    }
}

private struct DvLiveBadge: View {
    var body: some View {
        Text("In diretta").font(.system(size: 12, weight: .bold)).padding(.horizontal, 7).frame(height: 20)
            .background(Look.live, in: RoundedRectangle(cornerRadius: 3))
    }
}

/// Foglio dei tre puntini.
private struct DvMenu: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    private var t: PTitle { m.title }

    var body: some View {
        let saved = s.downloadGroups.filter { $0.title == t }.flatMap { $0.items.map { $0.item } }
        VStack(alignment: .leading, spacing: 0) {
            Text(t.name).font(.system(size: 17, weight: .bold)).lineLimit(2).padding(.horizontal, 21).padding(.top, 30).padding(.bottom, 6)
            row(s.inList(t) ? "x" : "plus", s.inList(t) ? "Togli da La mia lista" : "Aggiungi a La mia lista") { s.toggleList(t) }
            if !t.isSeries {
                row("discovery-down", PDownloadIcon.label(s.download(t.id))) { s.toggleDownload(t) }
            } else {
                if let season = m.seasons.first(where: { $0.number == m.season }), s.seasonState(season) != .done {
                    row("discovery-down", "Scarica \(season.number == 0 ? "gli speciali" : "la stagione \(season.number)")") { s.toggleSeason(season, of: t) }
                } else if m.loading {
                    HStack(spacing: 14) { ProgressView().tint(.white).frame(width: 24); Text("Carico gli episodi") }
                        .font(.system(size: 17.5)).foregroundStyle(Look.mute).padding(.horizontal, 21).frame(minHeight: 54)
                }
                if !saved.isEmpty {
                    row("x", saved.count == 1 ? "Elimina l'episodio scaricato" : "Elimina i \(saved.count) episodi scaricati") { s.askDelete(saved, name: t.name) }
                }
            }
            row("info", "Apri la scheda") { s.show(t) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).background(Look.sheet.ignoresSafeArea())
        .task { await m.load(app: s.app) }
    }
    private func row(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) { PIcon(icon, 24); Text(label).font(.system(size: 17.5)).foregroundStyle(Look.soft); Spacer(minLength: 0) }
                .padding(.horizontal, 21).frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

// MARK: - Home

private struct DvHome: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = DvScroll()
    @State private var page = 0
    @State private var top = 0

    var body: some View {
        DvPage(scroll: scroll, top: top) { DvHead(s: s) } content: {
            if best.isEmpty { Color.clear.frame(height: PScreen.top + 60) }
            if s.data.titles.isEmpty, best.isEmpty { PEmpty(title: "Nessuna serie", text: "Nella lista del tuo fornitore non ci sono serie di discovery+.") }
            hero
            DvReal(s: s)
            DvTitles(s: s, title: "Consigliati per te", titles: suggested)
            genres
            resumes
            DvTitles(s: s, title: "In primo piano nelle tue liste", titles: fresh)
            DvTitles(s: s, title: dvTop(s.data), titles: s.hero.isEmpty ? Array(s.data.top10.dropFirst(3)) : s.data.top10)
            DvTitles(s: s, title: dvRecent, titles: s.data.recent)
            DvReal(s: s, part: .rest)
            channels
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "home" { top = v } }
    }

    private var best: [PTitle] { let real = s.hero; return real.isEmpty ? Array(s.data.top10.prefix(5)) : real }

    @ViewBuilder private var hero: some View {
        // I titoli ufficiali arrivano a pagina aperta: l'elenco può accorciarsi.
        let l = best, h = max(Look.height * 0.8, 420), now = min(page, max(l.count - 1, 0))
        if !l.isEmpty {
            PCarousel(items: l, height: h, page: Binding(get: { min(page, max(l.count - 1, 0)) }, set: { page = $0 })) { DvHero(s: s, t: $0).ignoresSafeArea() }     // le pagine non devono restringersi sotto l'orologio
                .overlay(alignment: .bottom) {
                    HStack(spacing: 16) {
                        ForEach(l.indices, id: \.self) { i in Circle().fill(i == now ? Color.white : Color(hex: 0x4e5673)).frame(width: 9, height: 9) }
                    }
                    .padding(.bottom, 8).allowsHitTesting(false).accessibilityHidden(true)
                }
        }
    }

    /// Simili a quello che si guarda o si è salvato; altrimenti i voti più alti dopo l'evidenza.
    private var suggested: [PTitle] {
        let seeds = s.resumes.map { $0.title } + s.myList
        let skip = Set(best.map { $0.id } + seeds.map { $0.id })
        if let first = seeds.first {
            let l = s.data.similar(to: first, limit: 40).filter { !skip.contains($0.id) }
            if l.count >= 6 { return Array(l.prefix(20)) }
        }
        return Array(s.data.titles.filter { !skip.contains($0.id) }.sorted { $0.rating > $1.rating }.prefix(20))
    }
    /// Uscite più recenti per anno, a parità di anno le più votate.
    private var fresh: [PTitle] {
        Array(s.data.titles.filter { $0.year != nil }.sorted { a, b in
            let x = a.year ?? "", y = b.year ?? ""
            return x != y ? x > y : a.rating > b.rating
        }.prefix(15))
    }

    @ViewBuilder private var genres: some View {
        if !s.data.genres.isEmpty {
            DvLine(title: "Sfoglia per genere") {
                ForEach(Array(s.data.genres.enumerated()), id: \.element.id) { i, g in DvGenreTile(s: s, name: g.name, index: i, width: Look.poster) }
            }
        }
    }
    @ViewBuilder private var resumes: some View {
        let l = s.resumes
        if !l.isEmpty { DvLine(title: "Continua a guardare") { ForEach(l) { DvResume(s: s, r: $0) } } }
    }
    @ViewBuilder private var channels: some View {
        if !s.data.channels.isEmpty { DvLine(title: "Canali") { ForEach(s.data.channels) { DvChannel(s: s, c: $0) } } }
    }
}

private struct DvHero: View {
    let s: PlatformSession
    let t: PTitle
    var body: some View {
        Button { s.show(t) } label: {
            PImage(url: t.backdrop ?? t.poster, size: "w1280") { PTone.color(t.name) }
                .overlay {
                    LinearGradient(stops: [
                        .init(color: Look.bg.opacity(0.62), location: 0), .init(color: Look.bg.opacity(0.06), location: 0.24),
                        .init(color: Look.bg.opacity(0), location: 0.46), .init(color: Look.bg.opacity(0.74), location: 0.74),
                        .init(color: Look.bg, location: 0.95)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottom) { words }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(PFmt.join([t.name, t.real?.says], ", "))
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
    private var words: some View {
        VStack(spacing: 0) {
            if let w = PText.clean(t.real?.says) { Text(PFmt.capital(w)).font(.system(size: 14, weight: .semibold)).shadow(color: .black.opacity(0.5), radius: 4).padding(.bottom, 8) }
            Text(t.name).font(.system(size: 44, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.55).shadow(color: .black.opacity(0.5), radius: 6)
            Text(PFmt.join([t.year, t.real == nil ? nil : t.kindLabel, t.genres.first], "   ")).font(.system(size: 12.5)).tracking(0.5).padding(.top, 12)
            Text(t.plot ?? " ").font(.system(size: 15)).lineSpacing(2).foregroundStyle(Color(hex: 0xf0f0f2))
                .lineLimit(2, reservesSpace: true).padding(.top, 5)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.bottom, 38)
    }
}

// MARK: - La mia lista e download

private struct DvMine: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = DvScroll()
    @State private var tab = "list"
    @State private var top = 0

    var body: some View {
        DvPage(scroll: scroll, top: top) { DvHead(s: s) } content: {
            DvTabs(items: [(id: "list", label: "La mia lista"), (id: "dl", label: "Download")], on: tab) { tab = $0 }
                .padding(.top, PScreen.top + 68).padding(.bottom, 14)
            if tab == "dl" { downloads } else { list }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "mine" { top = v } }
    }
    @ViewBuilder private var list: some View {
        let l = s.myList
        if l.isEmpty { PEmpty(title: "La lista è vuota", text: "Apri un titolo e tocca «La mia lista».") } else { DvGrid(s: s, titles: l) }
    }
    @ViewBuilder private var downloads: some View {
        let l = s.downloadGroups
        if l.isEmpty { PEmpty(title: "Nessun download", text: "Apri un titolo e tocca la freccia accanto a un episodio.") }
        LazyVStack(spacing: 0) {
            ForEach(l) { g in ForEach(g.items) { d in DvDownload(s: s, t: g.title, d: d) } }
        }
    }
}

/// Riga di un download: tocco = guarda, scorrimento a sinistra = Elimina.
private struct DvDownload: View {
    let s: PlatformSession
    let t: PTitle
    let d: PDownload
    @State private var x: CGFloat = 0
    @State private var from: CGFloat?

    var body: some View {
        ZStack(alignment: .trailing) {
            Button { shut(); delete() } label: {
                VStack(spacing: 3) { PIcon("x", 24); Text("Elimina").font(.system(size: 13)) }
                    .frame(width: 88).frame(maxHeight: .infinity).background(Look.chip).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(x < 0 ? 1 : 0).accessibilityHidden(true)
            row.background(Look.bg).offset(x: x)
                .onTapGesture { if x < 0 { shut() } else { tapped() } }
                .simultaneousGesture(DragGesture(minimumDistance: 22).onChanged { moved($0) }.onEnded { _ in
                    from = nil
                    withAnimation(.easeOut(duration: 0.2)) { x = x < -44 ? -88 : 0 }
                })
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Elimina il download") { delete() }
        }
        .clipped()
    }
    private var row: some View {
        HStack(spacing: 12) {
            PImage(url: d.ref?.image) { PArt(title: t, shape: .wide, showName: false) }
                .overlay(alignment: .bottomLeading) { DvPlayMark() }
                .overlay(alignment: .bottom) { if d.item.state != .completed { PBar(value: d.item.fractionCompleted, height: 3) } }
                .frame(width: 138, height: 78).clipShape(Rectangle())
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let r = d.ref {
                    Text(PFmt.join(["S\(r.season) E\(r.number)", r.name], ": ")).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                }
                Text(note).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, Look.side).padding(.trailing, 13).padding(.vertical, 9).contentShape(Rectangle())
    }
    private var note: String {
        d.item.state == .completed
            ? PFmt.join([d.ref?.minutes.map { "\($0) min" }, s.downloads.formatBytes(d.item.receivedBytes)], ", ") : d.stateLabel
    }
    private func moved(_ v: DragGesture.Value) {
        if from == nil {
            guard abs(v.translation.width) > abs(v.translation.height) else { return }
            from = x
        }
        x = min(0, max(-110, (from ?? 0) + v.translation.width))
    }
    private func shut() { withAnimation(.easeOut(duration: 0.2)) { x = 0 } }
    private func delete() { s.askDelete([d.item], name: d.item.title) }
    private func tapped() {
        switch d.item.state {
        case .completed: s.play(d, of: t)
        case .paused, .failed: s.downloads.resume(id: d.id); s.say("Download ripreso")
        default: s.downloads.pause(id: d.id); s.say("Download in pausa")
        }
    }
}

// MARK: - Cerca

private struct DvFind: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = DvScroll()
    @State private var q = ""
    @FocusState private var focus: Bool
    @State private var top = 0

    var body: some View {
        DvPage(scroll: scroll, top: top) { DvHead(s: s) } content: {
            field.padding(.top, PScreen.top + 68)
            if PText.key(q).trimmingCharacters(in: .whitespaces).isEmpty { genres } else { results }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "find" { top = v } }
    }
    private var field: some View {
        HStack(spacing: 10) {
            PIcon("search", 24)
            TextField("", text: $q, prompt: Text("Titolo, genere o canale").foregroundColor(Color(hex: 0xb4b6bc)))
                .font(.system(size: 17)).focused($focus).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("Cerca in discovery+")
            if !q.isEmpty { PIconButton("x", "Cancella") { q = ""; focus = true } }
        }
        .padding(.leading, 13).frame(height: 50).background(Color(hex: 0x0d0e12), in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(focus ? Color.white : Color(hex: 0xc9cace), lineWidth: focus ? 2 : 1).allowsHitTesting(false))
        .contentShape(Rectangle()).onTapGesture { focus = true }
        .padding(.horizontal, Look.side)
    }
    @ViewBuilder private var genres: some View {
        if s.data.titles.isEmpty { PEmpty(title: "Cerca una serie o un canale") }
        if !s.data.genres.isEmpty {
            DvHeading("Sfoglia per genere").padding(.top, 21).padding(.bottom, 9)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(Array(s.data.genres.enumerated()), id: \.element.id) { i, g in DvGenreTile(s: s, name: g.name, index: i) }
            }
            .padding(.horizontal, Look.side)
        }
        if !s.data.titles.isEmpty {
            DvHeading(s.data.movies.isEmpty ? "Tutte le serie" : "Tutti i titoli").padding(.top, 24).padding(.bottom, 9)
            DvAlphabet(s: s, titles: s.data.titles)
        }
    }
    @ViewBuilder private var results: some View {
        let key = PText.key(q).trimmingCharacters(in: .whitespaces)
        let ch = s.data.channels.filter { PText.key(PFmt.join([$0.name, s.now($0)?.title])).contains(key) }
        // Quelli che stanno in un'altra cartella delle liste vanno con i titoli dell'utente.
        let real = official(key), l = s.data.search(q) + real.filter { !s.outside($0) }, more = real.filter { s.outside($0) }
        if !ch.isEmpty { DvLine(title: "Canali") { ForEach(ch) { DvChannel(s: s, c: $0) } } }
        if !l.isEmpty {
            DvHeading(s.data.movies.isEmpty ? "Serie" : "Titoli").padding(.top, 21).padding(.bottom, 9)
            DvGrid(s: s, titles: l)
        }
        if !more.isEmpty {
            DvHeading("Su discovery+, non nelle tue liste").padding(.top, 24).padding(.bottom, 9)
            DvGrid(s: s, titles: more)
        }
        if ch.isEmpty, l.isEmpty, more.isEmpty { PEmpty(title: "Nessun risultato", text: "Prova con una parola sola, il nome di un genere o quello di un canale.") }
    }
    /// Titoli ufficiali che non sono fra quelli della cartella.
    private func official(_ key: String) -> [PTitle] {
        s.official(key, besides: Set(s.data.search(key).map { $0.id }))
    }
}

// MARK: - pagine interne

/// Novità: le sezioni ufficiali, poi gli ultimi arrivi delle liste.
private struct DvNews: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = DvScroll()
    var body: some View {
        DvPage(scroll: scroll) { DvInnerHead(s: s) { DvRoundButton("cast", "Trasmetti") { s.castHint() } } } content: {
            DvPageTitle(text: "Novità").padding(.bottom, -14)
            DvReal(s: s)
            if !s.data.recent.isEmpty {
                DvHeading(dvRecent).padding(.top, 24).padding(.bottom, 9)
                DvGrid(s: s, titles: s.data.recent)
            }
        }
    }
}

private struct DvPageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 25, weight: .bold)).padding(.horizontal, Look.side).padding(.top, PScreen.top + 70).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

private struct DvGridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    @State private var scroll = DvScroll()
    var body: some View {
        DvPage(scroll: scroll) { DvInnerHead(s: s) { DvRoundButton("cast", "Trasmetti") { s.castHint() } } } content: {
            DvPageTitle(text: name)
            if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { DvGrid(s: s, titles: titles) }
        }
    }
}

/// Titoli in ordine alfabetico, con le lettere per restringere.
private struct DvAlphabet: View {
    @ObservedObject var s: PlatformSession
    let titles: [PTitle]
    @State private var letter = "Tutti"
    /// Calcolati una volta: la pagina si ridisegna spesso (download, avvisi) e l'elenco è lungo.
    @State private var list: [(title: PTitle, letter: String)] = []
    @State private var letters: [String] = []

    private func first(_ t: PTitle) -> String {
        guard let c = PText.key(t.name).first, c.isLetter else { return "#" }
        return String(c).uppercased()
    }
    var body: some View {
        VStack(spacing: 0) {
            if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else {
                DvChips(items: letters, on: letter) { letter = $0 }.padding(.bottom, 16)
                DvGrid(s: s, titles: list.filter { letter == "Tutti" || $0.letter == letter }.map { $0.title })
            }
        }
        .task(id: "\(s.store.version)|\(titles.count)") {
            list = titles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map { (title: $0, letter: first($0)) }
            letters = ["Tutti"] + Set(list.map { $0.letter }).sorted()
            if !letters.contains(letter) { letter = "Tutti" }
        }
    }
}

private struct DvGenrePage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    @State private var scroll = DvScroll()
    var body: some View {
        DvPage(scroll: scroll) { DvInnerHead(s: s) { DvRoundButton("cast", "Trasmetti") { s.castHint() } } } content: {
            DvPageTitle(text: name)
            DvAlphabet(s: s, titles: s.data.titles(in: name))
        }
    }
}

private struct DvChannelPage: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    @State private var scroll = DvScroll()
    @State private var genre = ""

    var body: some View {
        DvPage(scroll: scroll) { DvInnerHead(s: s) { DvRoundButton("cast", "Trasmetti") { s.castHint() } } } content: {
            top
            live
            rows
        }
    }
    private var top: some View {
        DvChannelArt(s: s, c: c)
            .overlay {
                LinearGradient(stops: [
                    .init(color: Look.bg.opacity(0.45), location: 0), .init(color: Look.bg.opacity(0), location: 0.4),
                    .init(color: Look.bg.opacity(0.35), location: 0.68), .init(color: Look.bg, location: 0.98)
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(height: max(Look.height * 0.47, 270))
            .overlay(alignment: .bottom) {
                Text(c.name).font(Look.avenir(84, "Bold")).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.3)
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 2).padding(.horizontal, 16).padding(.bottom, 48)
                    .accessibilityAddTraits(.isHeader)
            }
    }
    private var live: some View {
        let now = s.now(c), next = s.next(c)
        return VStack(alignment: .leading, spacing: 10) {
            DvGo(text: "Guarda la diretta") { s.play(c, in: s.data.channels) }.pMenu(c, s, in: s.data.channels)
            if let now {
                HStack(alignment: .top, spacing: 8) { DvLiveBadge(); Text("\(now.title), \(dvHours(now))") }
                if let t = DvPrograms.title(now, s) {
                    Button { s.show(t) } label: {
                        HStack(spacing: 6) { Text("Apri la scheda di \(t.name)").lineLimit(1); PIcon("next", 16) }.font(.system(size: 15, weight: .semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(PPress())
                }
            }
            if let next { Text("Dopo, alle \(Fmt.clock(next.start)): \(next.title)").foregroundStyle(Look.mute) }
        }
        .font(.system(size: 14)).foregroundStyle(Look.text).padding(.horizontal, Look.side).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Il fornitore non dice di quale canale è una serie: le file sono di tutto il catalogo.
    @ViewBuilder private var rows: some View {
        let names = s.data.genres.prefix(6).map { $0.name }
        let on = genre.isEmpty ? (names.first ?? "") : genre
        let now = DvPrograms.title(s.now(c), s)
        DvTitles(s: s, title: now.map { "Simili a \($0.name)" } ?? dvRecent,
                 titles: now.map { s.data.similar(to: $0) } ?? Array(s.data.recent.prefix(10)))
        if !names.isEmpty {
            DvChips(items: names, on: on) { genre = $0 }.padding(.top, 20)
            DvTitles(s: s, title: dvTop(s.data), titles: Array(s.data.titles(in: on).sorted { $0.rating > $1.rating }.prefix(10))).id(on)
        }
    }
}

// MARK: - scheda del titolo

private struct DvTitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var scroll = DvScroll()
    @State private var tab = "ep"

    private var t: PTitle { m.title }

    var body: some View {
        DvPage(scroll: scroll) {
            DvInnerHead(s: s) { PShare(title: t) { PIcon("share", 24).modifier(DvRound()) }.accessibilityLabel("Condividi") }
        } content: {
            top
            info
            if t.isSeries {
                DvTabs(items: [(id: "ep", label: "Episodi"), (id: "sim", label: "Potrebbe piacerti")], on: tab) { tab = $0 }.padding(.vertical, 14)
                if tab == "ep" { episodes } else { DvGrid(s: s, titles: s.data.similar(to: t, limit: 18)) }
            } else {
                PLoadState(model: m, app: s.app)
                DvHeading("Potrebbe piacerti").padding(.top, 24).padding(.bottom, 12)
                DvGrid(s: s, titles: s.data.similar(to: t, limit: 18))
            }
        }
        .task { await m.load(app: s.app) }
    }

    private var top: some View {
        let h = max(Look.height * 0.59, 330)
        return PImage(url: m.backdrop ?? m.poster, size: "w1280") { PTone.color(t.name) }
            .overlay {
                LinearGradient(stops: [
                    .init(color: Look.bg.opacity(0.5), location: 0), .init(color: Look.bg.opacity(0), location: 0.26),
                    .init(color: Look.bg.opacity(0), location: 0.52), .init(color: Look.bg.opacity(0.8), location: 0.84),
                    .init(color: Look.bg, location: 0.98)
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(height: h + 20).padding(.bottom, -20)
            .overlay(alignment: .bottomLeading) {
                Text(t.name).font(.system(size: 46, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.55).multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.5), radius: 6).padding(.leading, Look.side).padding(.trailing, PScreen.width * 0.2)
                    .accessibilityAddTraits(.isHeader)
            }
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(meta).font(.system(size: 12.5)).tracking(0.5).foregroundStyle(Look.mute)
            DvGo(text: playLabel) { s.play(t) }.padding(.top, 18)
            HStack(alignment: .top, spacing: 20) {
                action(s.inList(t) ? "check" : "plus", "La mia lista") { s.toggleList(t) }
                    .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
                if let u = m.trailer { Link(destination: u) { label(PIcon("discovery-clap", 24), "Trailer") }.buttonStyle(PPress()) }
                if t.isSeries {
                    if let season = m.seasons.first(where: { $0.number == m.season }) {
                        action(s.seasonState(season) == .done ? "check" : "discovery-down", seasonLabel(season)) { s.toggleSeason(season, of: t) }
                    }
                } else {
                    Button { s.toggleDownload(t) } label: { label(PDownloadIcon(item: s.download(t.id), icon: "discovery-down"), "Scarica") }
                        .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(s.download(t.id)))
                }
            }
            .padding(.top, 15)
            if let p = m.plot { PPlot(text: p, lines: 5, font: .system(size: 16), color: Look.text).padding(.top, 18) }
        }
        .padding(.horizontal, Look.side).padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var meta: String {
        let n = m.seasons.filter { $0.number > 0 }.count
        let what: String? = t.isSeries ? (n == 0 ? nil : n == 1 ? "1 Stagione" : "\(n) Stagioni") : m.minutes.map { PFmt.minutes($0) }
        return PFmt.join([m.year, what, m.genres.first], "   ")
    }
    private var playLabel: String {
        guard t.isSeries else { return "Guarda" }
        if let r = s.resume(of: t)?.ref { return "Guarda S\(r.season) E\(r.number)" }
        if let e = PLauncher.target(t, app: s.app, model: m) { return "Guarda S\(e.season) E\(e.number)" }
        return "Guarda"
    }
    private func seasonLabel(_ x: PSeason) -> String {
        switch s.seasonState(x) {
        case .done: return "Scaricata"
        case .busy: return "In download"
        default: return x.number == 0 ? "Scarica speciali" : "Scarica S\(x.number)"
        }
    }
    private func action(_ icon: String, _ text: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { label(PIcon(icon, 24), text) }.buttonStyle(PPress())
    }
    private func label<V: View>(_ icon: V, _ text: String) -> some View {
        VStack(spacing: 5) { icon; Text(text).font(.system(size: 12.5)).lineLimit(1).fixedSize() }
            .foregroundStyle(.white).frame(minWidth: 62, minHeight: 52).contentShape(Rectangle())
    }

    @ViewBuilder private var episodes: some View {
        if !m.seasons.isEmpty {
            Button { s.chooseSeason(m, background: Look.sheet) } label: {
                HStack { Text(m.seasons.first { $0.number == m.season }?.label ?? "Stagioni"); Spacer(); PIcon("drop", 18) }
                    .font(.system(size: 16, weight: .semibold)).padding(.horizontal, 14).frame(height: 50)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(hex: 0xc9cace), lineWidth: 1)).contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99)).padding(.horizontal, Look.side).padding(.top, 10).padding(.bottom, 12)
        }
        PLoadState(model: m, app: s.app)
        LazyVStack(spacing: 0) { ForEach(m.episodes) { DvEpisode(s: s, t: t, e: $0) } }
    }
}

private struct DvEpisode: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let e: PEpisode
    var body: some View {
        let done = s.progress(e), item = s.download(e.key), small = PScreen.width <= 350
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: small ? 10 : 12) {
                Button { s.play(e, of: t) } label: {
                    HStack(spacing: small ? 10 : 12) {
                        PImage(url: e.image) { PArt(title: t, shape: .wide, showName: false) }
                            .overlay(alignment: .bottomLeading) { DvPlayMark() }
                            .overlay(alignment: .bottom) { if done > 0 { PBar(value: done, height: 3) } }
                            .frame(width: small ? 116 : 138, height: small ? 65 : 78).clipShape(Rectangle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(e.number). \(e.name)").font(.system(size: 15, weight: .semibold)).lineLimit(3).multilineTextAlignment(.leading)
                            Text(note).font(.system(size: 13)).foregroundStyle(Look.mute)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.98)).accessibilityLabel(PFmt.join(["Episodio \(e.number)", e.name, note], ", "))
                Button { s.toggleDownload(e, of: t) } label: {
                    PDownloadIcon(item: item, icon: "discovery-down", tint: item?.state == .completed ? Look.light : .white)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(item)), episodio \(e.number)")
            }
            if let p = e.plot { PPlot(text: p, lines: 3, font: .system(size: 14), color: Look.text).padding(.trailing, 8) }
        }
        .padding(.leading, Look.side).padding(.trailing, 13).padding(.vertical, 9)
    }
    private var note: String {
        if let n = s.minutesLeft(e) { return "Restano \(n) min" }
        return PFmt.join([e.minutes.map { "\($0) min" }, s.isWatched(e) ? "già visto" : nil], ", ")
    }
}

// MARK: - lettore

private struct DvControls: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c) {
            HStack(spacing: 4) {
                PCtl("back", "Chiudi il lettore", action: c.close)
                Spacer()
                PCtl("air2", "AirPlay", action: c.airPlay)
                PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
                PCtl("cc", "Audio e sottotitoli", action: c.tracks)
                if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(.system(size: 15, weight: .bold)) } }
                PMore(c: c) { PIcon("dots", 24) }
            }
        } middle: {
            PCenter(c: c)
        } bottom: {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 14) {
                    names
                    Spacer(minLength: 0)
                    if c.live { liveButton }
                    if c.hasNext { PText2("Prossimo episodio", icon: "skipn", action: c.next) }
                    PCtl("discovery-full", "Adatta o riempi lo schermo", size: 25, area: 44, action: c.fit)
                }
                if c.position != nil {
                    HStack(spacing: 12) {
                        PSeek(c: c, height: 3, knob: 12)
                        Text(c.live ? c.total : c.remaining).font(.system(size: 14)).monospacedDigit().fixedSize()
                    }
                }
            }
        }
    }
    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            if c.live { DvLiveBadge().opacity(c.behindLive ? 0.5 : 1).padding(.bottom, 5) }
            Text(c.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
            if let d = detail { Text(d).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
        }
        .shadow(color: .black.opacity(0.6), radius: 3)
    }
    private var detail: String? {
        guard c.live, c.position != nil else { return c.detail }
        return PFmt.join([c.detail, "\(c.elapsed) - \(c.total)"], ", ")
    }
    @ViewBuilder private var liveButton: some View {
        if c.behindLive { PText2("Torna alla diretta", icon: "restart", action: c.goLive) }
        else if c.canRestartLive { PText2("Dall'inizio", icon: "restart", action: c.restart) }
    }
}
