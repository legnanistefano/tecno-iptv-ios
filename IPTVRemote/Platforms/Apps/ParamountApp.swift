import SwiftUI
import UIKit
import XtreamKit

// Paramount+ per iPhone. Schede: HOME, CERCA, LA MIA LISTA, PROFILO.
// Schede grandi che girano al centro, sfondo che prende il colore dell'immagine, barra piatta.

private enum Look {
    static let bg = Color(hex: 0x121212)
    static let mute = Color(hex: 0xa6a6a3)
    static let soft = Color(hex: 0xc4c4be)
    static let green = Color(hex: 0x00d86d)
    static let blue = Color(hex: 0x2f7bff)
    static let ribbon = Color(hex: 0x1a5fe6)
    static let key = Color.white.opacity(0.2)
    static let sheet = Color(hex: 0x1c1c1c)
    static let red = Color(hex: 0xc81e1e)
    static let radius: CGFloat = 7
    /// Spazio fra le schede e fra le locandine.
    static let gap: CGFloat = 8.4
    static let tiles: [Color] = [Color(hex: 0x1360e0), Color(hex: 0xc01522), Color(hex: 0xb84a00), Color(hex: 0x6a2bd0), Color(hex: 0x00786a),
                                 Color(hex: 0xb0186c), Color(hex: 0x2f6d1f), Color(hex: 0x7a5a00), Color(hex: 0x00699c)]
}

private enum Weight: String {
    case regular = "AvenirNext-Regular", medium = "AvenirNext-Medium", demi = "AvenirNext-DemiBold", bold = "AvenirNext-Bold", heavy = "AvenirNext-Heavy"
}
private func av(_ size: CGFloat, _ w: Weight = .medium) -> Font { Font.custom(w.rawValue, fixedSize: size) }

enum ParamountApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "HOME", icon: "paramount-home", iconOn: "paramount-home-on"),
        PTab(id: "find", label: "CERCA", icon: "paramount-find", iconOn: "paramount-find-on"),
        PTab(id: "mine", label: "LA MIA LISTA", icon: "paramount-plus", iconOn: "paramount-plus-on"),
        PTab(id: "me", label: "PROFILO", icon: "gear")
    ]
    static let background = Look.bg
    static let tint = Look.blue
    static let barHeight: CGFloat = 51

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: 51, background: Color(hex: 0x1b1b1b, 0.92), blur: true, off: Color(hex: 0xb2b3ad),
                        iconSize: 24, spacing: 5, font: av(10, .demi), fontOn: av(10, .heavy), tracking: 0.35,
                        special: { t, on in
                            guard t.id == "me" else { return nil }
                            return AnyView(Smile().overlay(Circle().strokeBorder(.white, lineWidth: 1.5).opacity(on ? 1 : 0)))
                        }))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "find": return AnyView(FindTab(s: s))
        case "mine": return AnyView(MineTab(s: s))
        case "me": return AnyView(MeTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(GridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(HubPage(s: s, name: g))
        case .page("dl"): return AnyView(DownloadsPage(s: s))
        case .page(let p):
            if p.hasPrefix("dl|") { return AnyView(DownloadedPage(s: s, id: String(p.dropFirst(3)))) }     // "dl|<titolo>"
            return AnyView(HubPage(s: s, name: p))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

/// L'elenco può cambiare lunghezza mentre la pagina è aperta, quando arrivano i titoli ufficiali.
private extension Binding where Value == Int {
    func within(_ n: Int) -> Binding<Int> {
        Binding<Int>(get: { wrappedValue < n ? wrappedValue : 0 }, set: { wrappedValue = $0 })
    }
}

/// Che cosa dicono le fonti ufficiali di un titolo, anche di uno delle liste.
private extension PlatformSession {
    private func official(_ t: PTitle, in id: String) -> PTitle? {
        show(id)?.titles.first { x in t.real.map { x.real?.key == $0.key } ?? (own(x) == t) }
    }
    /// Arrivato da poco sulla piattaforma (non nelle liste).
    func isFresh(_ t: PTitle) -> Bool { official(t, in: "nov").map { !($0.real?.says.hasPrefix("Annunciato") ?? false) } ?? false }
    /// Risultati di ricerca: prima i titoli delle liste, poi quelli ufficiali che lì non ci sono.
    func find(_ q: String) -> [PTitle] {
        let l = data.search(q), words = PText.key(q).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        var seen = Set(l.map { $0.id })
        return l + shows.flatMap { $0.titles }.filter { t in
            words.allSatisfy { t.searchKey.contains($0) } && seen.insert(own(t)?.id ?? PTitle.bare(t.id)).inserted
        }
    }
}

/// Pagine «Serie», «Novità»… e una per genere.
private enum Hub {
    static let series = "Serie", movies = "Film", fresh = "Novità"
    static func names(_ d: PlatformData) -> [String] {
        var out: [String] = []
        if !d.series.isEmpty { out.append(series) }
        if !d.movies.isEmpty { out.append(movies) }
        out.append(fresh)
        out.append(contentsOf: d.genres.map { $0.name })
        return out
    }
    static func titles(_ name: String, _ d: PlatformData) -> [PTitle] {
        switch name {
        case series: return d.series
        case movies: return d.movies
        case fresh: return d.recent
        default: return d.titles(in: name)
        }
    }
    /// I voti più alti (un 10 tondo viene quasi sempre da pochissimi voti).
    static func best(_ l: [PTitle], _ n: Int) -> [PTitle] {
        func score(_ t: PTitle) -> Double { t.rating > 9.4 ? 0 : t.rating }
        return Array(l.sorted { score($0) > score($1) }.prefix(n))
    }
}

// MARK: - colori presi dall'immagine

private struct Tone: Equatable, Sendable {
    /// Rosso, verde e blu (0...1) della parte alta e di quella bassa.
    var top: SIMD3<Double>
    var bottom: SIMD3<Double>
    static let plain = Tone(top: SIMD3(0.27, 0.29, 0.33), bottom: SIMD3(0.16, 0.17, 0.2))

    private static func blend(_ c: SIMD3<Double>, _ k: Double) -> Color {
        let b: Double = 18.0 / 255.0 * (1 - k)
        return Color(.sRGB, red: c.x * k + b, green: c.y * k + b, blue: c.z * k + b, opacity: 1)
    }
    /// Sfondo della Home e delle pagine con le schede grandi.
    var sky: Gradient {
        Gradient(stops: [.init(color: Tone.blend(top, 0.44), location: 0), .init(color: Tone.blend(top, 0.34), location: 0.22),
                         .init(color: Tone.blend(bottom, 0.34), location: 0.7), .init(color: Look.bg, location: 1)])
    }
    /// Sfondo della scheda di un titolo.
    var dusk: Color { Tone.blend(bottom, 0.3) }
    /// Parte bassa delle schede grandi, sotto i testi: mai chiara.
    var low: Color {
        let most = max(bottom.x, bottom.y, bottom.z, 0.01)
        return Tone.blend(bottom * min(1, 0.32 / most), 0.8)
    }

    init(top: SIMD3<Double>, bottom: SIMD3<Double>) { self.top = top; self.bottom = bottom }

    /// Media dei colori su una copia minuscola dell'immagine.
    init(image: UIImage) {
        let w = 8, h = 12
        self = Tone.plain
        guard let cg = image.cgImage,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        func mean(_ rows: Range<Int>) -> SIMD3<Double> {
            var sum = SIMD3<Double>(0, 0, 0)
            for y in rows {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    sum += SIMD3<Double>(Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
                }
            }
            let c = sum / (Double(rows.count * w) * 255.0)
            let most = max(c.x, c.y, c.z)
            return most > 0.75 ? c * (0.75 / most) : c
        }
        top = mean(0..<6)
        bottom = mean(7..<12)
    }
}

@MainActor
private enum Tones {
    private static var known: [String: Tone] = [:]
    static func ready(_ t: PTitle) -> Tone { known[t.id] ?? .plain }
    static func find(_ t: PTitle) async -> Tone {
        if let k = known[t.id] { return k }
        // Stessa misura delle locandine: di solito è già in memoria.
        guard let url = ImageSizing.url(t.poster ?? t.backdrop, tmdb: "w342"), let img = await PImageCache.shared.load(url, 640) else { return .plain }
        let tone = await Task.detached(priority: .utility) { Tone(image: img) }.value
        known[t.id] = tone
        return tone
    }
}

/// Sfumatura dietro le schede grandi: cambia piano quando gira la scheda al centro.
private struct Backdrop: View {
    let t: PTitle
    @State private var shown: Tone = .plain
    @State private var key = ""
    var body: some View {
        ZStack {
            LinearGradient(gradient: shown.sky, startPoint: .top, endPoint: .bottom).id(key).transition(.opacity)
        }
        .frame(height: 900).allowsHitTesting(false).accessibilityHidden(true)
        .task(id: t.id) {
            let tone = await Tones.find(t)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.45)) { shown = tone; key = t.id } }
        }
    }
}

// MARK: - pezzi

/// Faccina del profilo (disegno nostro).
private struct Smile: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k))
            }
            let brown = Color(hex: 0x4a2c00)
            ctx.fill(circle(12, 12, 12), with: .color(Color(hex: 0x1c9a8e)))
            var half = Path()
            half.addArc(center: p(12, 12), radius: 12 * k, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
            half.closeSubpath()
            ctx.fill(half, with: .color(Color(hex: 0x0f6f78)))
            ctx.fill(circle(12, 12.6, 7.4), with: .color(Color(hex: 0xffd36a)))
            for x in [CGFloat(8), CGFloat(13.6)] {
                var eye = Path()
                eye.move(to: p(x, 11.4))
                eye.addCurve(to: p(x + 2.4, 11.4), control1: p(x + 0.6, 10.5), control2: p(x + 1.8, 10.5))
                ctx.stroke(eye, with: .color(brown), style: StrokeStyle(lineWidth: 1.1 * k, lineCap: .round))
            }
            var mouth = Path()
            mouth.move(to: p(8.2, 14))
            mouth.addCurve(to: p(15.8, 14), control1: p(9.2, 16.9), control2: p(14.8, 16.9))
            mouth.closeSubpath()
            ctx.fill(mouth, with: .color(brown))
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

/// Misure della pagina, aree sicure comprese: seguono anche la rotazione del telefono.
private struct Sized<C: View>: View {
    @ViewBuilder var content: (CGSize) -> C
    var body: some View {
        GeometryReader { g in
            content(CGSize(width: g.size.width, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct BackButton: View {
    let s: PlatformSession
    var body: some View {
        PIconButton("back", s.path.isEmpty ? "Torna a Tecno" : "Indietro", size: 25) { s.back() }.shadow(color: .black.opacity(0.5), radius: 2)
    }
}

/// Pagina che passa sotto l'ora, con la riga in alto ferma: prende il fondo quando si scende di `limit`.
private struct Stage<B: View, C: View>: View {
    @ObservedObject var s: PlatformSession
    /// Scheda a cui appartiene: un secondo tocco sulla sua voce la riporta in cima.
    var tab: String?
    var limit: CGFloat = 4
    var color: Color = Look.bg
    @ViewBuilder var bar: () -> B
    @ViewBuilder var content: () -> C
    @State private var down = false
    @State private var top = 0

    /// Dice solo quando si passa la soglia, così la pagina non si ridisegna a ogni punto.
    private var offset: Binding<CGFloat> {
        Binding<CGFloat>(get: { -1_000_000 }, set: { v in
            let now = v > limit
            if now != down { down = now }
        })
    }

    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: offset, top: top, content: content).ignoresSafeArea(edges: .top)
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: PScreen.top + 6).offset(y: -PScreen.top).allowsHitTesting(false)
            bar().frame(maxWidth: .infinity).frame(height: 46)
                .background { color.ignoresSafeArea(edges: .top).opacity(down ? 1 : 0).allowsHitTesting(false) }
                .animation(.easeOut(duration: 0.2), value: down)
        }
        .onChange(of: s.scrollTop) { v in if let tab, tab == s.tab { top = v } }
    }
}

/// Riga in alto delle pagine semplici: freccia, titolo al centro, un pulsante a destra.
private struct TitleBar<R: View>: View {
    let s: PlatformSession
    let title: String
    @ViewBuilder var right: () -> R
    var body: some View {
        ZStack {
            Text(title).font(av(17, .demi)).lineLimit(1).padding(.horizontal, 82).accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) { BackButton(s: s); Spacer(minLength: 0); right() }.padding(.horizontal, 1)
        }
        .frame(height: 46).background(Look.bg.ignoresSafeArea(edges: .top))
    }
}
private struct BarText: View {
    let text: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(text).font(av(15, .regular)).padding(.horizontal, 15).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(PPress())
    }
}

/// Triangolino pieno accanto ai nomi che aprono un elenco.
private struct Triangle: View {
    var size: CGFloat = 13
    var body: some View { PIcon("paramount-tri", size).foregroundStyle(.white.opacity(0.55)) }
}

private struct Line<C: View>: View {
    let title: String
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(av(16, .demi)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            PLine(spacing: Look.gap, inset: 16, content: content)
        }
        .padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Sleeve: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var width: CGFloat? = 102.5
    /// Nastrino blu sulle novità ufficiali.
    var ribbon = false
    var number: Int?
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t)
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: Look.radius))
                .overlay(alignment: .topLeading) { if ribbon, s.isFresh(t) { Ribbon().padding(.top, 7) } }
                .overlay(alignment: .topLeading) { if let number { Numeral(n: number).offset(x: -13, y: -14) } }
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([number.map { "Numero \($0)" }, t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", "))
        .pMenu(t, s)
    }
}
/// Una sezione ufficiale: con i numeri se è una classifica.
private struct RealLine: View {
    @ObservedObject var s: PlatformSession
    let x: RealShow
    var body: some View {
        if x.ranked {
            VStack(alignment: .leading, spacing: 8) {
                Text(x.title).font(av(16, .demi)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
                PLine(spacing: Look.gap, inset: 0) {
                    ForEach(Array(x.titles.enumerated()), id: \.element.id) { i, t in
                        Sleeve(s: s, t: t, number: t.rank ?? i + 1).padding(.top, 14).padding(.leading, i == 0 ? 22 : 5)
                    }
                }
                .padding(.top, -8)
            }
            .padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Line(title: x.title) { ForEach(x.titles) { t in Sleeve(s: s, t: t) } }
        }
    }
}
private struct Ribbon: View {
    var body: some View {
        Text("NUOVO").font(av(9, .heavy)).tracking(0.1).padding(.leading, 5).padding(.trailing, 10).frame(height: 16)
            .background {
                GeometryReader { g in
                    Path { p in
                        let w = g.size.width, h = g.size.height
                        p.move(to: .zero)
                        p.addLine(to: CGPoint(x: w, y: 0))
                        p.addLine(to: CGPoint(x: w - 5, y: h / 2))
                        p.addLine(to: CGPoint(x: w, y: h))
                        p.addLine(to: CGPoint(x: 0, y: h))
                        p.closeSubpath()
                    }
                    .fill(Look.ribbon)
                }
            }
    }
}
/// Numero nero con il bordo bianco: SwiftUI non ha il contorno del testo, si fa con copie spostate.
private struct Numeral: View {
    let n: Int
    var body: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                let a = Double(i) * .pi / 6
                text.foregroundColor(.white).offset(x: CGFloat(cos(a)) * 1.8, y: CGFloat(sin(a)) * 1.8)
            }
            text.foregroundColor(.black)
        }
        .fixedSize().allowsHitTesting(false).accessibilityHidden(true)
    }
    private var text: Text { Text("\(n)").font(.system(size: 42, weight: .black)).tracking(-2) }
}

/// Tre per riga sull'iPhone, di più quando c'è posto.
private struct SleeveGrid: View {
    let s: PlatformSession
    let titles: [PTitle]
    var ribbon = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8.5)], spacing: 8.5) {
            ForEach(titles) { t in Sleeve(s: s, t: t, width: nil, ribbon: ribbon) }
        }
        .padding(.horizontal, 16)
    }
}

private struct ResumeCard: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        Button { s.play(r) } label: {
            VStack(alignment: .leading, spacing: 2) {
                PArt(title: r.title, shape: .wide, nameFont: av(14, .bold))
                    .overlay(alignment: .bottom) { if r.fraction > 0 { PBar(value: r.fraction, tint: Look.blue, height: 3) } }
                    .frame(width: 156, height: 88).clipShape(RoundedRectangle(cornerRadius: Look.radius)).padding(.bottom, 5)
                HStack(spacing: 8) {
                    if let e = r.episodeLabel { Text(e).font(av(13, .bold)) }
                    Text(PFmt.capital(r.leftLabel)).font(av(13, .regular)).foregroundStyle(Look.mute)
                }
                .lineLimit(1)
                Text(r.title.name).font(av(13)).lineLimit(1)
            }
            .frame(width: 156, alignment: .leading)
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([r.title.name, r.episodeLabel, r.leftLabel], ", "))
        .pMenu(r.title, s, resume: r)
    }
}

/// Pulsante bianco (o grigio, se spento) largo quanto la pagina: RIMUOVI, ELIMINA.
private struct BigKey: View {
    let text: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(av(13, .bold)).foregroundStyle(on ? .black : Color(hex: 0xc9c9c6)).frame(maxWidth: .infinity).frame(height: 46)
                .background(on ? .white : Color(hex: 0x3a3a3a), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(PPress(scale: 0.98)).disabled(!on).padding(.horizontal, 16)
    }
}
private struct Check: View {
    let on: Bool
    var body: some View {
        ZStack { if on { PIcon("check", 15) } }
            .foregroundStyle(.black).frame(width: 24, height: 24)
            .background(on ? Color.white : Color.black.opacity(0.5), in: Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
    }
}

// MARK: - schede grandi

/// Una scheda al centro e i bordi delle due vicine; gira senza fine.
/// iOS 16 non ha lo scorrimento a pagine con i vicini in vista: si regola lo scroll di UIKit qui sotto.
private struct Wheel: View {
    let s: PlatformSession
    let titles: [PTitle]
    /// Larghezza della pagina.
    let width: CGFloat
    /// Scheda al centro.
    @Binding var index: Int

    private struct Slot: Identifiable { let id: Int; let title: PTitle }
    /// Copie dell'ultima e della prima ai due capi.
    private var slots: [Slot] {
        guard titles.count > 1, let first = titles.first, let last = titles.last else { return titles.enumerated().map { Slot(id: $0.offset, title: $0.element) } }
        return ([last] + titles + [first]).enumerated().map { Slot(id: $0.offset, title: $0.element) }
    }

    var body: some View {
        let w: CGFloat = min(width * 0.874, 460), h: CGFloat = w * 482 / 341
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Look.gap) {
                ForEach(slots) { x in HeroCard(s: s, t: x.title, width: w).frame(width: w, height: h) }
            }
            .padding(.horizontal, Look.gap / 2)
            .background(WheelDriver(count: titles.count, step: w + Look.gap, index: $index))
        }
        .frame(width: w + Look.gap, height: h)
        .frame(maxWidth: .infinity)
        // Senza i segni finali: quando arriva una locandina la ruota resta dov'è.
        .id(titles.map { PTitle.bare($0.id) }.joined(separator: "|"))
    }
}

private struct WheelDriver: UIViewRepresentable {
    let count: Int
    let step: CGFloat
    @Binding var index: Int

    func makeCoordinator() -> Driver { Driver() }
    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        let driver = context.coordinator
        v.isUserInteractionEnabled = false
        v.found = { [weak driver] sv in driver?.attach(sv) }
        return v
    }
    func updateUIView(_ v: Probe, context: Context) {
        let d = context.coordinator
        let binding = $index
        d.changed = { i in if binding.wrappedValue != i { binding.wrappedValue = i } }
        d.update(count: count, step: step, index: index)
    }

    /// Vista vuota dentro lo scroll: serve solo a trovarlo.
    final class Probe: UIView {
        var found: ((UIScrollView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var v: UIView? = superview
            while let x = v {
                if let sv = x as? UIScrollView { found?(sv); return }
                v = x.superview
            }
        }
    }

    @MainActor
    final class Driver {
        var changed: (Int) -> Void = { _ in }
        private var count = 0
        private var step: CGFloat = 0
        private var index = 0
        private var ready = false
        private weak var view: UIScrollView?
        private var watch: NSKeyValueObservation?

        func attach(_ sv: UIScrollView) {
            guard sv !== view else { return }
            view = sv
            setup()
            watch = sv.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                guard let self else { return }
                MainActor.assumeIsolated { self.moved() }
            }
            place()
        }
        func update(count: Int, step: CGFloat, index: Int) {
            let resized = self.step != step || self.count != count
            self.count = count
            self.step = step
            if !ready { self.index = index }
            setup()
            if resized { place() }
        }
        private func setup() {
            guard let sv = view else { return }
            sv.isPagingEnabled = true
            sv.clipsToBounds = false
            sv.alwaysBounceVertical = false
        }
        /// Porta al centro la scheda scelta, appena il contenuto ha la sua misura.
        private func place(_ tries: Int = 12) {
            ready = false
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000)
                guard let self, let sv = self.view, self.count > 1, self.step > 0 else { return }
                if sv.contentSize.width + 1 < self.step * CGFloat(self.count + 2) {
                    if tries > 0 { self.place(tries - 1) }
                    return
                }
                sv.contentOffset = CGPoint(x: self.step * CGFloat(self.index + 1), y: 0)
                self.ready = true
            }
        }
        private func moved() {
            guard ready, count > 1, step > 0, let sv = view else { return }
            let x = sv.contentOffset.x / step
            // Arrivati su una copia si passa, senza che si veda, alla scheda vera.
            if !sv.isTracking {
                if x <= 0.003 { sv.contentOffset.x = step * CGFloat(count); return }
                if x >= CGFloat(count) + 0.997 { sv.contentOffset.x = step; return }
            }
            let i = (Int(x.rounded()) - 1 + count) % count
            if i != index, i >= 0 { index = i; changed(i) }
        }
    }
}

private struct HeroCard: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let width: CGFloat
    @State private var tone: Tone = .plain

    var body: some View {
        ZStack(alignment: .bottom) {
            Button { s.show(t) } label: {
                PImage(url: t.poster ?? t.backdrop, size: "w780") { PTone.color(t.name) }
                    .overlay {
                        LinearGradient(stops: [.init(color: tone.low.opacity(0), location: 0.4), .init(color: tone.low.opacity(0.85), location: 0.7),
                                               .init(color: tone.low, location: 0.88)], startPoint: .top, endPoint: .bottom)
                    }
            }
            .buttonStyle(.plain).accessibilityLabel("Apri \(t.name)")
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    BigName(text: t.name, size: 38)
                    Text(t.real.map { $0.says.isEmpty ? " " : $0.says.uppercased() } ?? "ORA IN STREAMING").font(av(t.real == nil ? 10.5 : 12, t.real == nil ? .medium : .demi))
                        .tracking(0.4).multilineTextAlignment(.center).lineLimit(2).padding(.top, 13).padding(.bottom, 17)
                }
                .allowsHitTesting(false)
                buttons
            }
            .padding(.horizontal, width * 0.048).padding(.bottom, 16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 12, y: 8)
        .task(id: t.id) {
            if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) }
            tone = Tones.ready(t)
            tone = await Tones.find(t)
        }
    }
    private var buttons: some View {
        let inner: CGFloat = width * 0.904 - 8
        let saved = s.inList(t), outside = s.outside(t)
        return HStack(spacing: 8) {
            Button { s.play(t) } label: {
                Text(s.playLabel(t, s.resume(of: t) == nil ? "Guarda ora" : "Riprendi").uppercased()).foregroundStyle(.black)
                    .modifier(KeyShape(width: outside ? inner + 8 : inner * 0.385, color: .white))
            }
            .buttonStyle(PPress(scale: 0.97))
            // In lista vanno solo i titoli dell'utente.
            if !outside {
                Button { s.toggleList(t) } label: {
                    HStack(spacing: 8) { PIcon(saved ? "check" : "plus", 16); Text("LA MIA LISTA") }.modifier(KeyShape(width: inner * 0.615, color: .white.opacity(0.18)))
                }
                .buttonStyle(PPress(scale: 0.97)).accessibilityLabel(saved ? "Togli da La mia lista" : "Aggiungi a La mia lista")
            }
        }
    }
    private struct KeyShape: ViewModifier {
        let width: CGFloat
        let color: Color
        func body(content: Content) -> some View {
            content.font(av(12.5, .demi)).lineLimit(1).minimumScaleFactor(0.8).frame(width: width, height: 43)
                .background(color, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }
    }
}

private struct BigName: View {
    let text: String
    var size: CGFloat = 42
    var body: some View {
        Text(text).font(av(size, .heavy)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.5)
            .shadow(color: .black.opacity(0.55), radius: 6).frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Home

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    @State private var index = 0

    private var heads: [PTitle] {
        let official = s.hero
        if !official.isEmpty { return official }
        let l = s.data.recent.filter { $0.poster != nil }
        return Array((l.isEmpty ? s.data.recent : l).prefix(5))
    }
    /// Titoli simili a quelli iniziati.
    private var forYou: [PTitle] {
        let l = s.resumes.first.map { s.data.similar(to: $0.title, limit: 20) } ?? []
        return l.count > 3 ? l : []
    }
    /// Gli arrivi nelle liste, senza quelli già nelle schede grandi.
    private var arrived: [PTitle] {
        let l = s.hero.isEmpty ? Array(s.data.titles.dropFirst(5).prefix(20)) : s.data.recent
        return l.isEmpty ? s.data.titles : l
    }

    var body: some View {
        let l = heads
        Sized { size in
            Stage(s: s, tab: "home") { brand } content: {
                VStack(spacing: 0) {
                    links.padding(.top, PScreen.top + 46).padding(.bottom, 6)
                    if !l.isEmpty { Wheel(s: s, titles: l, width: size.width, index: $index.within(l.count)) }
                    rows
                }
                .background(alignment: .top) { if let t = l.indices.contains(index) ? l[index] : l.first { Backdrop(t: t) } }
            }
        }
        .onChange(of: l.count) { n in if index >= n { index = 0 } }
        .onChange(of: s.hero.isEmpty) { _ in index = 0 }
    }

    private var brand: some View {
        ZStack {
            HStack(spacing: 8) { PMark(id: .paramount, size: 26, radius: 7); Text("Paramount+").font(av(21, .bold)).tracking(-0.2) }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) { BackButton(s: s); Spacer(minLength: 0) }.padding(.leading, 1)
        }
    }
    private var links: some View {
        HStack(spacing: 10) {
            if !s.data.series.isEmpty { link("Serie") { s.push(.page(Hub.series)) } }
            if !s.data.movies.isEmpty { link("Film") { s.push(.page(Hub.movies)) } }
            link("Novità") { s.push(.page(Hub.fresh)) }
            if !s.data.genres.isEmpty {
                link("Collezioni", list: true) { s.choose("Collezioni", s.data.genres.map { $0.name }, tint: Look.blue, background: Look.sheet) { s.push(.genre($0)) } }
            }
        }
        .frame(maxWidth: .infinity).frame(height: 44)
    }
    private func link(_ text: String, list: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { Text(text).font(av(16.5, .bold)).lineLimit(1).fixedSize(); if list { Triangle() } }
                .padding(.horizontal, s.data.movies.isEmpty ? 16 : 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }

    @ViewBuilder private var rows: some View {
        let res = s.resumes
        if !res.isEmpty { Line(title: "Continua a guardare") { ForEach(res.prefix(15)) { r in ResumeCard(s: s, r: r) } } }
        PRealRows(s: s, titleFont: av(16, .demi)) { x in RealLine(s: s, x: x) }
        if !forYou.isEmpty { Line(title: "Potrebbe piacerti anche") { ForEach(forYou) { t in Sleeve(s: s, t: t) } } }
        Line(title: "Ultimi arrivi nelle tue liste") { ForEach(arrived) { t in Sleeve(s: s, t: t, ribbon: true) } }
        if !s.data.genres.isEmpty {
            Line(title: "Collezioni") {
                ForEach(Array(s.data.genres.enumerated()), id: \.element.id) { i, g in
                    Button { s.push(.genre(g.name)) } label: {
                        Text(g.name).font(av(19, .heavy)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7).padding(.horizontal, 8)
                            .frame(width: 157, height: 90).background(Look.tiles[i % Look.tiles.count], in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(PPress())
                }
            }
        }
        Line(title: s.data.movies.isEmpty ? "Le serie più recenti nelle tue liste" : "I titoli più recenti nelle tue liste") { ForEach(latest) { t in Sleeve(s: s, t: t, ribbon: true) } }
        PRealRows(s: s, part: .rest, titleFont: av(16, .demi)) { x in RealLine(s: s, x: x) }
    }
    /// Per anno di uscita.
    private var latest: [PTitle] { Array(s.data.titles.sorted { ($0.year ?? "") > ($1.year ?? "") }.prefix(20)) }
}

// MARK: - Serie, Novità, collezioni

private struct HubPage: View {
    @ObservedObject var s: PlatformSession
    @State private var name: String
    @State private var index = 0

    init(s: PlatformSession, name: String) {
        self.s = s
        _name = State(initialValue: name)
    }

    var body: some View {
        let l = Hub.titles(name, s.data)
        let official = name == Hub.fresh ? s.hero : []
        let heads = official.isEmpty ? Hub.best(l, 5) : official
        Sized { size in
            Stage(s: s, limit: 6) { HStack(spacing: 0) { BackButton(s: s); Spacer(minLength: 0) }.padding(.leading, 1) } content: {
                VStack(spacing: 0) {
                    Button { pick() } label: {
                        HStack(spacing: 9) { Text(name).font(av(22, .bold)).lineLimit(1).minimumScaleFactor(0.7); Triangle(size: 16) }
                            .padding(.horizontal, 15).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress(scale: 0.99)).accessibilityHint("Vai a un'altra pagina").padding(.top, PScreen.top + 46)
                    if heads.isEmpty, name != Hub.fresh { PEmpty(title: "Niente da mostrare") } else {
                        if !heads.isEmpty { Wheel(s: s, titles: heads, width: size.width, index: $index.within(heads.count)) }
                        if name == Hub.series { series(l) } else { all(l) }
                    }
                }
                .background(alignment: .top) { if let t = heads.indices.contains(index) ? heads[index] : heads.first { Backdrop(t: t) } }
            }
        }
        .id(name)
        .onChange(of: official.isEmpty) { _ in index = 0 }
    }
    /// Top 10 ufficiale, con la sua fonte.
    @ViewBuilder private func chart(_ id: String) -> some View {
        if let x = s.show(id), !x.titles.isEmpty {
            RealLine(s: s, x: x)
            Text("Fonte: \(x.src)").font(av(12.5, .regular)).foregroundStyle(Look.mute).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.top, 7).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func pick() {
        s.choose("Vai a", Hub.names(s.data), selected: name, tint: Look.blue, background: Look.sheet) { n in index = 0; name = n }
    }

    @ViewBuilder private func series(_ l: [PTitle]) -> some View {
        chart("topserie")
        Line(title: s.data.ranked ? "I più votati nelle tue liste" : "In evidenza") { ForEach(Hub.best(l, 10)) { t in Sleeve(s: s, t: t) } }
        ForEach(s.data.genres) { g in
            let x = g.titles.filter { $0.isSeries }
            if !x.isEmpty { Line(title: g.name) { ForEach(x.prefix(20)) { t in Sleeve(s: s, t: t) } } }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Tutte le serie").font(av(16, .demi)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            SleeveGrid(s: s, titles: l, ribbon: true)
        }
        .padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func all(_ l: [PTitle]) -> some View {
        if name == Hub.fresh { PRealRows(s: s, titleFont: av(16, .demi)) { x in RealLine(s: s, x: x) } }
        if name == Hub.movies { chart("topfilm") }
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(name == Hub.fresh ? "Ultimi arrivi nelle tue liste" : (s.data.movies.isEmpty ? "Tutte le serie" : "Tutti i titoli")).font(av(16, .demi))
                    .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
                SleeveGrid(s: s, titles: l, ribbon: true)
            }
            .padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct GridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            TitleBar(s: s, title: name) { EmptyView() }
            PScroll { if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { SleeveGrid(s: s, titles: titles).padding(.top, 16) } }
        }
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @State private var top = 0
    @FocusState private var focus: Bool
    private var key: String { PText.key(q).trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                BackButton(s: s)
                HStack(spacing: 9) {
                    PIcon("paramount-find", 21)
                    TextField("", text: $q, prompt: Text("Cerca").foregroundColor(Color(hex: 0xb4b4b0)))
                        .font(av(17, .regular)).foregroundStyle(.white).tint(Look.blue).focused($focus).submitLabel(.search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityLabel("Cerca in Paramount+")
                    if !q.isEmpty { PIconButton("x", "Svuota il campo", size: 18) { q = ""; focus = true }.padding(.trailing, -10) }
                }
                .foregroundStyle(Look.soft).padding(.horizontal, 12).frame(height: 46).background(Color(hex: 0x2b2b2b), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle()).onTapGesture { focus = true }
            }
            .padding(.leading, 1).padding(.trailing, 16).padding(.top, 6).padding(.bottom, 8)
            PScroll(top: top) { if key.isEmpty { popular } else { results } }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "find" { top = v } }
    }
    private func head(_ t: String) -> some View {
        Text(t).font(av(16, .demi)).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 9)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
    @ViewBuilder private var popular: some View {
        head(s.data.ranked ? "I più votati nelle tue liste" : "Dalle tue liste")
        SleeveGrid(s: s, titles: Hub.best(s.data.titles, 9))
    }
    @ViewBuilder private var results: some View {
        let l = s.find(key)
        if l.isEmpty { PEmpty(title: "Nessun risultato", text: "Prova con una parola sola: un titolo, un genere o il nome di un attore.") } else {
            head("Risultati")
            SleeveGrid(s: s, titles: l)
        }
    }
}

// MARK: - La mia lista

private struct MineTab: View {
    @ObservedObject var s: PlatformSession
    /// Titoli scelti; nil = non si sta modificando.
    @State private var chosen: Set<String>?
    @State private var top = 0
    @Environment(\.pBarSpace) private var space

    var body: some View {
        let l = s.myList
        VStack(spacing: 0) {
            TitleBar(s: s, title: "La Mia Lista") {
                if !l.isEmpty { BarText(text: chosen == nil ? "Modifica" : "Fine") { toggleEditing() } }
            }
            PScroll(top: top) {
                if l.isEmpty { PEmpty(title: "La lista è vuota", text: "Apri un titolo e tocca il più.") } else if let chosen {
                    choice(l, chosen).padding(.top, 16).padding(.bottom, 70)
                } else {
                    SleeveGrid(s: s, titles: l).padding(.top, 16)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let chosen, !l.isEmpty { BigKey(text: "RIMUOVI (\(chosen.count))", on: !chosen.isEmpty) { remove(l) }.padding(.bottom, space + 12) }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "mine" { top = v } }
        .onChange(of: l.isEmpty) { none in if none { chosen = nil } }
    }
    private func toggleEditing() {
        if chosen == nil { chosen = Set<String>() } else { chosen = nil }
    }
    private func choice(_ l: [PTitle], _ now: Set<String>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8.5)], spacing: 8.5) {
            ForEach(l) { t in
                let on = now.contains(t.id)
                Button { flip(t) } label: {
                    PArt(title: t).overlay { Color.black.opacity(on ? 0.35 : 0) }
                        .overlay(alignment: .topTrailing) { Check(on: on).padding(6) }
                        .aspectRatio(2 / 3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: Look.radius))
                }
                .buttonStyle(PPress()).accessibilityLabel(t.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
    }
    private func flip(_ t: PTitle) {
        var c = chosen ?? []
        if c.contains(t.id) { c.remove(t.id) } else { c.insert(t.id) }
        chosen = c
    }
    private func remove(_ l: [PTitle]) {
        let gone = l.filter { chosen?.contains($0.id) ?? false }
        for t in gone { s.store.toggleList(t, app: s.app) }
        chosen = nil
        s.say(gone.count == 1 ? "Un titolo tolto dalla lista" : "\(gone.count) titoli tolti dalla lista")
    }
}

// MARK: - Profilo e Download

private struct MeTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let n = s.downloadGroups.reduce(0) { $0 + $1.items.count }
        VStack(spacing: 0) {
            TitleBar(s: s, title: "") { EmptyView() }
            PScroll {
                VStack(spacing: 10) {
                    Smile().frame(width: 84, height: 84)
                    Text("Tecno").font(av(19, .demi))
                }
                .padding(.top, 2).padding(.bottom, 14)
                VStack(spacing: 0) {
                    row("Download", n == 0 ? nil : "\(n) video") { s.push(.page("dl")) }
                    row("Impostazioni", nil) { s.openSettings() }
                    row("Torna a Tecno", nil) { s.exit() }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
    }
    private func row(_ label: String, _ note: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(label).font(av(16)).frame(maxWidth: .infinity, alignment: .leading)
                if let note { Text(note).font(av(14, .regular)).foregroundStyle(Look.mute) }
                PIcon("next", 17)
            }
            .frame(minHeight: 56).contentShape(Rectangle()).overlay(alignment: .bottom) { Color(hex: 0x2c2c2c).frame(height: 1) }
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

/// Tutto quello che si è scaricato di un titolo, in ordine di stagione e puntata.
private struct Saved: Identifiable {
    let title: PTitle
    var items: [PDownload]
    var id: String { title.id }
    var bytes: Int64 { items.reduce(Int64(0)) { $0 + max($1.item.receivedBytes, 0) } }
    var note: String {
        if items.count == 1, let d = items.first, d.item.state != .completed || !title.isSeries { return d.stateLabel }
        let ready = items.filter { $0.item.state == .completed }.count
        if ready < items.count { return "\(ready) di \(items.count) scaricati" }
        return ready == 1 ? "1 Episodio" : "\(ready) Episodi"
    }
    static func list(_ groups: [PDownloadGroup]) -> [Saved] {
        var out: [Saved] = []
        for g in groups {
            if let i = out.firstIndex(where: { $0.id == g.title.id }) { out[i].items += g.items } else { out.append(Saved(title: g.title, items: g.items)) }
        }
        for i in out.indices {
            out[i].items.sort { a, b in
                let x = a.ref?.season ?? 0, y = b.ref?.season ?? 0
                return x != y ? x < y : (a.ref?.number ?? 0) < (b.ref?.number ?? 0)
            }
        }
        return out
    }
}

/// Elenco con lo scorrimento a sinistra di iOS per eliminare.
private struct SwipeList<C: View>: View {
    @ViewBuilder var rows: () -> C
    @Environment(\.pBarSpace) private var space
    var body: some View {
        List {
            Group {
                rows()
                Color.clear.frame(height: space + 76)
            }
            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
    }
}

/// Immagine a sinistra, testi a destra.
private struct SavedLabel<E: View>: View {
    let link: String?
    let title: PTitle
    let name: String
    let notes: [String]
    var bar: Double = 0
    @ViewBuilder var end: () -> E
    var body: some View {
        HStack(spacing: 12.5) {
            PImage(url: link ?? title.backdrop ?? title.poster, size: "w500") { PTone.color(title.name) }
                .overlay(alignment: .bottom) { if bar > 0 { PBar(value: bar, tint: Look.blue, height: 3) } }
                .frame(width: 150, height: 84.5).clipShape(RoundedRectangle(cornerRadius: Look.radius))
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(av(14.5, .demi)).lineLimit(2).multilineTextAlignment(.leading)
                ForEach(Array(notes.enumerated()), id: \.offset) { _, n in Text(n).font(av(13, .regular)).foregroundStyle(Look.mute).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            end()
        }
        .contentShape(Rectangle())
    }
}

private struct DownloadsPage: View {
    @ObservedObject var s: PlatformSession
    /// Titoli scelti; nil = non si sta modificando.
    @State private var chosen: Set<String>?
    @Environment(\.pBarSpace) private var space

    var body: some View {
        let l = Saved.list(s.downloadGroups)
        VStack(spacing: 0) {
            TitleBar(s: s, title: "Download") {
                if !l.isEmpty {
                    if chosen == nil { PIconButton("paramount-pencil", "Modifica", size: 22) { chosen = Set<String>() }.padding(.trailing, 4) } else {
                        BarText(text: "Fine") { chosen = nil }
                    }
                }
            }
            SwipeList {
                HStack(spacing: 10.5) { Smile().frame(width: 36, height: 36); Text("Tecno").font(av(16, .demi)) }
                    .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 14)
                ForEach(l) { x in
                    row(x).swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if chosen == nil { Button("Elimina") { s.askDelete(x.items.map { $0.item }, name: x.title.name) }.tint(Look.red) }
                    }
                }
                if l.isEmpty { PEmpty(title: "Nessun video scaricato", text: "Tocca la freccia accanto a un episodio per guardarlo anche senza rete.") }
                if chosen == nil { explore }
            }
        }
        .overlay(alignment: .bottom) {
            if let chosen, !l.isEmpty { BigKey(text: "ELIMINA (\(chosen.count))", on: !chosen.isEmpty) { remove(l) }.padding(.bottom, space + 12) }
        }
        .onChange(of: l.isEmpty) { none in if none { chosen = nil } }
    }
    private func row(_ x: Saved) -> some View {
        Button {
            if chosen == nil { s.push(.page("dl|" + x.id)) } else { flip(x.id) }
        } label: {
            SavedLabel(link: x.title.backdrop, title: x.title, name: x.title.name, notes: [x.note, s.downloads.formatBytes(x.bytes)]) {
                if let chosen { Check(on: chosen.contains(x.id)) } else { PIcon("next", 17).frame(width: 24) }
            }
            .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 8.3)
        }
        .buttonStyle(PPress(scale: 0.99))
        .accessibilityAddTraits(chosen?.contains(x.id) ?? false ? .isSelected : [])
    }
    private func flip(_ id: String) {
        var c = chosen ?? []
        if c.contains(id) { c.remove(id) } else { c.insert(id) }
        chosen = c
    }
    private func remove(_ l: [Saved]) {
        let gone = l.filter { chosen?.contains($0.id) ?? false }
        chosen = nil
        s.askDelete(gone.flatMap { $0.items.map { $0.item } }, name: gone.map { $0.title.name }.joined(separator: ", "))
    }
    private var explore: some View {
        Button { s.push(.page(s.data.series.isEmpty ? Hub.movies : Hub.series)) } label: {
            VStack(spacing: 12) { Text("Esplora i video disponibili").font(av(14, .regular)); PIcon("paramount-arrow", 26) }
                .foregroundStyle(Look.mute).frame(maxWidth: .infinity).padding(.top, 42).padding(.bottom, 20).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

/// Episodi scaricati di una serie (o il film).
private struct DownloadedPage: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        let x = Saved.list(s.downloadGroups).first { $0.id == id }
        VStack(spacing: 0) {
            TitleBar(s: s, title: x?.title.name ?? "Download") { EmptyView() }
            SwipeList {
                if let x {
                    ForEach(x.items) { d in
                        row(d, x.title).swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Elimina") { s.askDelete([d.item], name: d.item.title) }.tint(Look.red)
                        }
                    }
                } else { PEmpty(title: "Nessun episodio scaricato") }
            }
        }
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        let state = d.item.state
        let size = s.downloads.formatBytes(max(d.item.receivedBytes, 0))
        let place: String = PFmt.join([d.ref.map { "S\($0.season) E\($0.number)" }, d.ref?.minutes.map { "\($0) min" }], "  ")
        let status: String = state == .completed ? size : d.stateLabel
        let notes: [String] = place.isEmpty ? [status] : [place, status]
        return HStack(spacing: 0) {
            Button { s.play(d, of: t) } label: {
                SavedLabel(link: d.ref?.image, title: t, name: d.ref?.name ?? t.name, notes: notes) { EmptyView() }
            }
            .buttonStyle(PPress(scale: 0.99))
            if state == .completed {
                PIcon("play", 17).frame(width: 44)
            } else if state == .paused || state == .failed {
                PIconButton("restart", "Riprendi il download", size: 21) { s.downloads.resume(id: d.id) }
            } else {
                PIconButton("pause", "Metti in pausa il download", size: 18) { s.downloads.pause(id: d.id) }
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 8.3)
    }
}

// MARK: - scheda del titolo

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var tab = ""
    @State private var tone: Tone = .plain

    private var t: PTitle { m.title }
    private var current: String { tab.isEmpty ? (t.isSeries ? "ep" : "rel") : tab }

    var body: some View {
        Sized { size in
            Stage(s: s, limit: 300, color: tone.dusk) { HStack(spacing: 0) { BackButton(s: s); Spacer(minLength: 0) }.padding(.leading, 1) } content: {
                VStack(spacing: 0) {
                    BigName(text: t.name).padding(.horizontal, 16)
                        .frame(height: tall(size, 389, 0.52, 200), alignment: .bottom)
                    Text("ORA IN STREAMING").font(av(13.5, .bold)).tracking(0.1).foregroundStyle(Look.green)
                        .shadow(color: .black.opacity(0.55), radius: 4).padding(.vertical, 16)
                    acts
                    about
                    tabs
                    switch current {
                    case "ep": episodes
                    case "rel": related
                    default: facts
                    }
                }
                .background(alignment: .top) { art.frame(height: tall(size, 473, 0.64, 270)) }
            }
            .background(tone.dusk.ignoresSafeArea())
        }
        .task {
            tone = Tones.ready(t)
            let found = await Tones.find(t)
            withAnimation(.easeInOut(duration: 0.3)) { tone = found }
        }
        .task { await m.load(app: s.app) }
    }

    /// Altezza fissa sotto l'orologio, ma mai oltre una parte della pagina.
    private func tall(_ size: CGSize, _ fixed: CGFloat, _ part: CGFloat, _ least: CGFloat) -> CGFloat {
        let most: CGFloat = size.height * part
        return max(min(PScreen.top + fixed, most), least)
    }

    private var art: some View {
        PImage(url: t.poster ?? m.poster ?? m.backdrop, size: "w780") { PTone.color(t.name) }
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .clear, location: 0.22),
                                       .init(color: .clear, location: 0.5), .init(color: .black.opacity(0.5), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.52), .init(color: .clear, location: 0.97)], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
    }

    private var acts: some View {
        let r = s.resume(of: t)
        let saved = s.inList(t)
        return HStack(spacing: Look.gap) {
            Button { start(r) } label: {
                HStack(spacing: 10) { PIcon("play", 14); Text(playLabel(r)).font(av(13, .demi)).tracking(0.1).lineLimit(1).minimumScaleFactor(0.8) }
                    .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 43).background(.white, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(PPress(scale: 0.98))
            Button { s.toggleList(t) } label: { square { PIcon(saved ? "paramount-check" : "paramount-plus", 27) } }
                .buttonStyle(PPress()).accessibilityLabel(saved ? "Togli da La mia lista" : "Aggiungi a La mia lista")
            grab
        }
        .padding(.horizontal, 16)
    }
    private func square<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        v().frame(width: 50, height: 43).background(Look.key, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
    }
    /// Scarica la stagione mostrata (o il film).
    @ViewBuilder private var grab: some View {
        if t.isSeries {
            if let season = m.seasons.first(where: { $0.number == m.season }) {
                let done = s.seasonState(season) == .done
                Button { s.toggleSeason(season, of: t) } label: { square { PIcon(done ? "paramount-check" : "paramount-arrow", 26) } }
                    .buttonStyle(PPress()).accessibilityLabel(done ? "\(season.label) scaricata, tocca per eliminarla" : "Scarica: \(season.label)")
            }
        } else {
            let d = s.download(t.id)
            Button { s.toggleDownload(t) } label: { square { PDownloadIcon(item: d, icon: "paramount-arrow", size: 25) } }
                .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(d))
        }
    }
    private func playLabel(_ r: PResume?) -> String {
        guard let r else { return "GUARDA ORA" }
        return PFmt.join(["RIPRENDI", r.episodeLabel], " ")
    }
    /// Iniziata: riprende. Altrimenti la prima puntata della stagione mostrata.
    private func start(_ r: PResume?) {
        if r == nil, t.isSeries, let e = m.episodes.first { s.play(e, of: t) } else { s.play(t) }
    }

    private var about: some View {
        let length: String? = t.isSeries ? (m.seasons.isEmpty ? nil : PFmt.seasons(m.seasons.count)) : m.minutes.map { PFmt.minutes($0) }
        let bits: [String] = [m.genres.first, length, m.year].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) { ForEach(bits, id: \.self) { b in Text(b.uppercased()).font(av(12.5, .demi)).tracking(0.3).lineLimit(1) } }
                .padding(.top, 16)
            if let p = m.plot { Plot(text: p, back: tone.dusk).padding(.top, 7) }
            if let c = m.cast { Text("Con: \(c)").font(av(12.5, .regular)).foregroundStyle(Look.soft).lineLimit(2).padding(.top, 9) }
        }
        .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tabs: some View {
        HStack(spacing: 26) {
            if t.isSeries { pick("ep", "Episodi") } else { pick("rel", "Potrebbe piacerti anche") }
            pick("info", "Informazioni")
            Spacer(minLength: 0)
        }
        .background(alignment: .bottom) { Color.white.opacity(0.24).frame(height: 1) }
        .padding(.horizontal, 16).padding(.top, 34)
    }
    private func pick(_ id: String, _ label: String) -> some View {
        let on = id == current
        return Button { tab = id } label: {
            Text(label).font(av(14.5, on ? .bold : .regular)).foregroundStyle(on ? .white : Color(hex: 0xd0d0cb)).lineLimit(1)
                .padding(.horizontal, 5).frame(minHeight: 46)
                .overlay(alignment: .bottom) { if on { Color.white.frame(height: 1.5) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var episodes: some View {
        if m.seasons.count > 1 {
            Button { s.chooseSeason(m, tint: Look.blue, background: Look.sheet) } label: {
                HStack(spacing: 5) { Text(seasonLabel).font(av(16, .bold)); Triangle() }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99)).accessibilityHint("Scegli la stagione").modifier(SeasonPlace())
        } else if !m.seasons.isEmpty {
            Text(seasonLabel).font(av(16, .bold)).frame(minHeight: 44).modifier(SeasonPlace())
        }
        PLoadState(model: m, app: s.app)
        LazyVStack(spacing: 0) { ForEach(m.episodes) { e in EpisodeRow(s: s, t: t, e: e, link: e.image ?? m.backdrop) } }
    }
    private var seasonLabel: String { m.seasons.first { $0.number == m.season }?.label ?? "" }
    private struct SeasonPlace: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 2).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var related: some View {
        let l = s.data.similar(to: t, limit: 18)
        PLoadState(model: m, app: s.app)
        if l.isEmpty { PEmpty(title: "Nessun titolo simile") } else { SleeveGrid(s: s, titles: l).padding(.top, 14) }
    }
    private var facts: some View {
        VStack(alignment: .leading, spacing: 12) {
            fact("Genere", m.genres.isEmpty ? nil : m.genres.joined(separator: ", "))
            fact("Anno", m.year)
            fact("Voto", PFmt.rating(m.rating).map { "\($0) su 10" })
            fact("Regia", m.director)
            fact("Con", m.cast)
        }
        .padding(.horizontal, 16).padding(.top, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func fact(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(av(14.5, .bold))
                Text(value).font(av(14.5, .regular)).foregroundStyle(Look.soft)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Tre righe di trama con «più» in fondo.
private struct Plot: View {
    let text: String
    let back: Color
    @State private var open = false
    private var long: Bool { text.count > 135 }
    var body: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
            VStack(alignment: .trailing, spacing: 0) {
                Text(text).font(av(14.5, .regular)).multilineTextAlignment(.leading).lineLimit(open ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottomTrailing) {
                        if long, !open {
                            Text("... più").font(av(14.5, .heavy)).padding(.leading, 30)
                                .background(LinearGradient(colors: [back.opacity(0), back], startPoint: .leading, endPoint: UnitPoint(x: 0.36, y: 0.5)))
                        }
                    }
                if long, open { Text("meno").font(av(14.5, .heavy)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(long).accessibilityHint(long ? (open ? "Mostra meno" : "Mostra tutta la trama") : "")
    }
}

private struct EpisodeRow: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let e: PEpisode
    let link: String?
    private var note: String {
        let time: String? = s.minutesLeft(e).map { "restano \($0) min" } ?? e.minutes.map { "\($0) min" }
        return PFmt.join(["S\(e.season) E\(e.number)", time], "  ")
    }
    var body: some View {
        let d = s.download(e.key)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Button { s.play(e, of: t) } label: {
                    SavedLabel(link: link, title: t, name: e.name, notes: [note], bar: s.progress(e)) { EmptyView() }
                }
                .buttonStyle(PPress(scale: 0.99)).accessibilityLabel("Riproduci \(e.name), \(note)")
                Button { s.toggleDownload(e, of: t) } label: {
                    PDownloadIcon(item: d, icon: "paramount-arrow").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(d)), episodio \(e.number)")
            }
            if let p = e.plot { PPlot(text: p, font: av(13, .regular), color: Look.soft).padding(.trailing, 10) }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.top, 7).padding(.bottom, 11)
    }
}

// MARK: - lettore

private struct Controls: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c) {
            HStack(spacing: 4) {
                PCtl("x", "Chiudi il lettore", action: c.close)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(av(17, .demi)).lineLimit(1)
                    if let d = c.detail { Text(d).font(av(13, .regular)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
                PCtl("air2", "AirPlay", action: c.airPlay)
                PCtl("pip", "Finestra piccola", action: c.pip)
                PCtl("cc", "Audio e sottotitoli", action: c.tracks)
            }
        } middle: {
            PCenter(c: c, spacing: 74)
        } bottom: {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(av(15, .bold)) } }
                    PMore(c: c) { PIcon("dots", 24) }
                    if c.live, c.behindLive { PText2("Torna alla diretta", icon: "restart", action: c.goLive) }
                    Spacer()
                    if c.hasNext { PText2("Prossimo episodio", icon: "skipn", action: c.next) }
                }
                .frame(minHeight: 44)
                if c.position != nil {
                    HStack(spacing: 14) {
                        Text(c.elapsed)
                        PSeek(c: c, tint: Look.blue, knobColor: .white, ring: Look.blue)
                        Text(c.total)
                    }
                    .font(av(14)).monospacedDigit()
                }
            }
        }
    }
}
