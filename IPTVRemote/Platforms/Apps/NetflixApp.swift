import SwiftUI
import UIKit
import XtreamKit

// Netflix per iPhone. Schede: Home, Novità, Cerca, Il mio Netflix (barra a capsula).
// Pagine interne: "list" (La mia lista), "dl" (Download). La scheda del titolo copre anche la barra.

private enum Look {
    static let red = Color(hex: 0xd90b1f)
    static let mute = Color(hex: 0xa8a8a8)
    static let track = Color(hex: 0x595959)
    static let gray = Color(hex: 0x2f2f2f)
    static let sheet = Color(hex: 0x1f1f1f)
    static let me = Color(hex: 0x1f7a68)
}

enum NetflixApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "netflix-home"),
        PTab(id: "news", label: "Novità", icon: "netflix-cards"),
        PTab(id: "find", label: "Cerca", icon: "search"),
        PTab(id: "me", label: "Il mio Netflix", icon: "netflix-home")
    ]
    static let background = Color.black
    static let tint = Color.white
    /// La capsula scende un poco nell'area sicura: 9 punti, o 22 dal bordo se l'area sicura non c'è.
    static var barHeight: CGFloat { 63 + barDrop }
    static var barDrop: CGFloat { max(22, PScreen.bottom - 9) - PScreen.bottom }

    static func bar(_ s: PlatformSession) -> AnyView { AnyView(Bar(s: s)) }
    static func barSpace(_ s: PlatformSession) -> CGFloat {
        if let last = s.path.last, case .title = last { return 0 }
        return barHeight
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "news": return AnyView(NewsTab(s: s))
        case "find": return AnyView(FindTab(s: s))
        case "me": return AnyView(MeTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(GridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(GridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page(let name): return name == "dl" ? AnyView(DownloadPage(s: s)) : AnyView(ListPage(s: s))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

private struct Bar: View {
    @ObservedObject var s: PlatformSession
    private var hidden: Bool {
        if case .title? = s.path.last { return true }
        return false
    }
    var body: some View {
        PTabBar(s: s, tabs: NetflixApp.tabs, floating: PScreen.width * (PScreen.width < 351 ? 0.05 : 0.08), height: 63,
                background: Color(hex: 0x2c2c2c, 0.82), blur: true, off: Color(hex: 0xb4b4b4), onFill: .white.opacity(0.1),
                fontOn: .system(size: 10, weight: .semibold),
                special: { t, _ in t.id == "me" ? AnyView(Face(size: 24)) : nil })
            .offset(y: -NetflixApp.barDrop)
            .opacity(hidden ? 0 : 1).allowsHitTesting(!hidden).accessibilityHidden(hidden)
            .animation(.easeOut(duration: 0.2), value: hidden)
    }
}

// MARK: - testi e azioni

/// "1h 26m"
private func hm(_ m: Int) -> String { m >= 60 ? "\(m / 60)h" + (m % 60 > 0 ? " \(m % 60)m" : "") : "\(m)m" }
private func code(_ season: Int, _ number: Int) -> String { "S\(season):E\(number)" }
private func seasonName(_ n: Int) -> String { n == 0 ? "Speciali" : "Stagione \(n)" }
/// Arrivato da poco nelle liste dell'utente: non è una novità di Netflix.
private func newLabel(_ t: PTitle) -> String? { t.isNew ? "Nuovo nelle liste" : nil }
private func about(_ t: PTitle) -> String {
    let g = t.genres.prefix(2).joined(separator: ", ")
    return PFmt.join([t.year, g.isEmpty ? t.kindLabel : g], ", ")
}
/// Dal voto più alto; un 10 tondo viene quasi sempre da pochissimi voti e va in fondo.
private func ranked(_ l: [PTitle]) -> [PTitle] {
    l.sorted { a, b in
        let x: Double = a.rating > 9.4 ? 5 : a.rating
        let y: Double = b.rating > 9.4 ? 5 : b.rating
        return x != y ? x > y : a.added > b.added
    }
}
private struct Vote: Identifiable {
    let value: Int
    let icon: String
    let label: String
    var id: Int { value }
    static let all = [Vote(value: -1, icon: "netflix-no", label: "Non fa per me"),
                      Vote(value: 1, icon: "netflix-up", label: "Mi piace"),
                      Vote(value: 2, icon: "netflix-love", label: "Adoro!")]
    static func of(_ v: Int) -> Vote? { all.first { $0.value == v } }
}
@MainActor private func rate(_ s: PlatformSession, _ t: PTitle, _ v: Vote) {
    s.setLike(t, v.value)
    s.say(s.like(t) == v.value ? v.label : "Valutazione tolta")
}
/// Scarica (o mette in pausa, riprende, elimina) la puntata da guardare adesso.
@MainActor private func downloadNext(_ s: PlatformSession, _ t: PTitle) {
    guard t.isSeries else { s.toggleDownload(t); return }
    let m = s.store.model(for: t)
    Task { @MainActor in
        await m.ready(app: s.app)
        if let e = PLauncher.target(t, app: s.app, model: m) { s.toggleDownload(e, of: t) } else { s.say(m.errorMessage ?? "Nessuna puntata disponibile") }
    }
}
/// Colore medio della locandina, scurito: è lo sfondo in cima alla Home.
private func averageColor(_ t: PTitle) async -> Color? {
    guard let u = ImageSizing.url(t.poster, tmdb: "w780"), let i = await PImageCache.shared.load(u, 1300), let cg = i.cgImage,
          let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.interpolationQuality = .high
    c.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    func part(_ n: Int) -> Double { (Double(p[n]) * 0.62 + 9) / 255 }
    return Color(.sRGB, red: part(0), green: part(1), blue: part(2), opacity: 1)
}

// MARK: - pezzi

/// Quadratino con l'iniziale di Tecno, al posto della foto del profilo.
private struct Face: View {
    var size: CGFloat = 25
    var body: some View {
        Text("T").font(.system(size: size * 0.6, weight: .bold)).foregroundStyle(.white).frame(width: size, height: size)
            .background(Look.me, in: RoundedRectangle(cornerRadius: size * 0.21)).accessibilityHidden(true)
    }
}
private struct HeadTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 23, weight: .bold)).tracking(-0.2).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
    }
}

/// Pagina di una scheda: la testata resta ferma e prende una fascia scura appena si scorre.
private struct Page<L: View, C: View>: View {
    @ObservedObject var s: PlatformSession
    var tint: Color?
    @ViewBuilder var label: () -> L
    @ViewBuilder var content: () -> C
    @State private var down = false

    /// Solo il passaggio "in cima / scesa": la pagina non si ridisegna a ogni punto.
    private var offset: Binding<CGFloat> {
        Binding(get: { down ? 4 : 0 }, set: { v in if (v > 3) != down { down = v > 3 } })
    }
    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: offset, top: s.scrollTop) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 48)
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) { if let tint { glow(tint) } }
            }
            head
        }
    }
    private func glow(_ c: Color) -> some View {
        VStack(spacing: 0) {
            c.frame(height: 400)
            ZStack {
                c
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.3), location: 0.4), .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(height: 690)
        }
        .offset(y: -400 - PScreen.top)
        .allowsHitTesting(false)
    }
    private var head: some View {
        HStack(spacing: 0) {
            PIconButton("back", "Torna a Tecno", size: 23) { s.back() }
            label()
            Spacer(minLength: 0)
            PIconButton("cast", "Trasmetti", size: 25) { s.castHint() }
            PIconButton("netflix-down", "Download", size: 25) { s.push(.page("dl")) }
        }
        .padding(.trailing, 4).frame(height: 48)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(hex: 0x101010, 0.88)
            }
            .ignoresSafeArea(edges: .top).opacity(down ? 1 : 0).animation(.easeOut(duration: 0.2), value: down)
        }
    }
}

/// Testata delle pagine interne: freccia, titolo al centro, un pulsante.
private struct InnerHead<E: View>: View {
    let s: PlatformSession
    let title: String
    @ViewBuilder var end: () -> E
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("back", "Indietro", size: 23) { s.back() }
            Text(title).font(.system(size: 18, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            ZStack { end() }.frame(width: 44, height: 44)
        }
        .padding(.trailing, 4).frame(height: 48).background(Color.black.ignoresSafeArea(edges: .top))
    }
}
private struct Pen: View {
    @Binding var on: Bool
    var body: some View { PIconButton(on ? "check" : "netflix-pen", on ? "Fine" : "Modifica", size: 25) { on.toggle() } }
}

private struct RedTag: View {
    let text: String
    var second: String?
    var body: some View {
        VStack(spacing: 0) {
            Text(text).padding(.horizontal, 6).padding(.vertical, 2).frame(maxWidth: second == nil ? nil : .infinity).background(Look.red)
            if let second {
                Text(second).foregroundStyle(.black).padding(.vertical, 1).frame(maxWidth: .infinity).background(Color.white)
            }
        }
        // La riga bianca, più corta, prende tutta la larghezza dell'etichetta.
        .background(second == nil ? Color.clear : Color.white)
        .font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
    }
}
private struct TopTag: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("TOP").font(.system(size: 7, weight: .bold))
            Text("10").font(.system(size: 11, weight: .bold))
        }
        .padding(.top, 2).padding(.bottom, 3).frame(width: 20).background(Look.red)
    }
}
private struct PlayDot: View {
    var size: CGFloat = 42
    var icon: CGFloat = 18
    var body: some View {
        PIcon("play", icon).padding(.leading, 2).frame(width: size, height: size)
            .background(Color(hex: 0x141414, 0.62), in: Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
    }
}
/// Tondo con il play in fondo alle righe.
private struct PlayRing: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            PIcon("play", 15).padding(.leading, 2).frame(width: 36, height: 36).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(label)
    }
}

/// L'etichetta «TOP 10» sta solo sui titoli della classifica ufficiale, anche quando sono nelle liste dell'utente.
@MainActor private func isTop(_ s: PlatformSession, _ t: PTitle) -> Bool {
    let own = s.own(t)
    return ["topfilm", "topserie"].contains { id in
        s.show(id)?.titles.contains { $0.rawID == t.rawID || (own != nil && s.own($0) == own) } ?? false
    }
}

private struct Cover: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var plain = false
    /// true = prende la larghezza della colonna.
    var fill = false
    static func width(_ screen: CGFloat) -> CGFloat { min(max(screen * 0.283, 88), 150) }
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t)
                .overlay(alignment: .topLeading) { if !plain, isTop(s, t) { TopTag() } }
                .overlay(alignment: .bottom) { if !plain, let x = newLabel(t) { RedTag(text: x) } }
                .aspectRatio(0.72, contentMode: .fit)
                .frame(width: fill ? nil : Cover.width(PScreen.width))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([t.rank.map { "Numero \($0)" }, t.name, t.note, plain ? nil : newLabel(t), t.real?.mine == true ? "nelle tue liste" : nil], ", "))
        .pMenu(t, s)
    }
}
/// Top 10 ufficiale: il posto in grande accanto alla locandina.
private struct TopCover: View {
    let s: PlatformSession
    let t: PTitle
    let place: Int
    var body: some View {
        HStack(alignment: .bottom, spacing: -9) {
            Text("\(place)").font(.system(size: 92, weight: .heavy)).tracking(-8).foregroundStyle(Look.track).lineLimit(1).fixedSize().accessibilityHidden(true)
            Cover(s: s, t: t, plain: true)
        }
    }
}

/// Locandina con play, linea rossa, «i» e tre puntini.
private struct ResumeCard: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        let t = r.title
        VStack(spacing: 0) {
            Button { s.play(r) } label: {
                PArt(title: t)
                    .overlay { PlayDot() }
                    .overlay(alignment: .topLeading) { if isTop(s, t) { TopTag() } }
                    .overlay(alignment: .bottom) {
                        // Solo se la puntata da vedere è davvero quella nuova, non ancora iniziata.
                        if t.isSeries, t.isNew, r.fraction == 0 { RedTag(text: "Nuovo episodio", second: "Guarda ora") }
                    }
                    .aspectRatio(0.72, contentMode: .fit)
            }
            .buttonStyle(PPress()).accessibilityLabel(PFmt.join(["Riprendi \(t.name)", r.episodeLabel, r.leftLabel], ", ")).pMenu(t, s, resume: r)
            PBar(value: r.fraction, tint: Look.red, track: Look.track, rounded: true).padding(.horizontal, 6).padding(.top, 6)
            HStack(spacing: 0) {
                foot("info", "Episodi e info, \(t.name)", 25) { s.show(t) }
                Color(hex: 0x3a3a3a).frame(width: 1, height: 22)
                foot("dots", "Altre azioni, \(t.name)", 22) { s.present([.medium, .large]) { DotsSheet(s: s, r: r) } }
            }
        }
        .frame(width: Cover.width(PScreen.width)).background(Color(hex: 0x191919)).clipShape(RoundedRectangle(cornerRadius: 4))
    }
    private func foot(_ icon: String, _ label: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { PIcon(icon, size).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(PPress()).accessibilityLabel(label)
    }
}

private struct RowTitle: View {
    let title: String
    var icon: String?
    var all: (() -> Void)?
    var body: some View {
        HStack(spacing: 7) {
            if let icon { PIcon(icon, 20) }
            Text(title).font(.system(size: 18, weight: .bold)).tracking(-0.1).lineLimit(2).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let all {
                Button(action: all) { HStack(spacing: 3) { Text("Vedi tutti"); PIcon("next", 15) }.font(.system(size: 14, weight: .medium)).frame(minHeight: 44) }
                    .buttonStyle(PPress()).padding(.vertical, -12)
            }
        }
        .padding(.horizontal, 10).frame(minHeight: 24).padding(.top, 15).padding(.bottom, 8)
    }
}
private struct Line<C: View>: View {
    let title: String
    var icon: String?
    var all: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowTitle(title: title, icon: icon, all: all)
            PLine(spacing: 8, inset: 10, content: content)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct PosterLine: View {
    let s: PlatformSession
    let title: String
    var icon: String?
    let titles: [PTitle]
    /// Classifica ufficiale: con i numeri.
    var top = false
    var body: some View {
        if !titles.isEmpty {
            Line(title: title, icon: icon) {
                ForEach(Array(titles.enumerated()), id: \.element.id) { i, t in
                    if top { TopCover(s: s, t: t, place: t.rank ?? i + 1) } else { Cover(s: s, t: t) }
                }
            }
        }
    }
}
private struct PosterGrid: View {
    let s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
            ForEach(titles) { t in Cover(s: s, t: t, fill: true) }
        }
        .padding(.horizontal, 10)
    }
}

/// Riga con miniatura: elenchi, risultati consigliati, La mia lista, Download.
private struct Item<E: View>: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var num: Int?
    var note: String?
    var plain = false
    var open: (() -> Void)?
    @ViewBuilder var end: () -> E
    var body: some View {
        let tag = plain ? nil : newLabel(t)
        HStack(spacing: 0) {
            Button { if let open { open() } else { s.show(t) } } label: {
                HStack(spacing: 14) {
                    if let num { Text("\(num)").font(.system(size: 20, weight: .bold)).frame(width: 24).padding(.trailing, -4) }
                    // I titoli ufficiali hanno già la data sull'immagine: il nome sta solo di fianco.
                    PArt(title: t, shape: .wide, showName: tag == nil && t.real == nil, nameFont: .system(size: 12, weight: .bold))
                        .overlay(alignment: .bottom) { if let tag { RedTag(text: tag) } }
                        .frame(width: artWidth, height: artWidth * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.name).font(.system(size: 15, weight: .medium)).lineLimit(3)
                        if let note, !note.isEmpty { Text(note).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(3) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98)).pMenu(t, s)
            end()
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 7)
    }
    private var artWidth: CGFloat { min(PScreen.width * 0.335, 190) }
}

private struct Wide: View {
    let text: String
    var icon: String?
    var white = false
    var radius: CGFloat = 4
    var body: some View {
        HStack(spacing: 9) {
            if let icon { PIcon(icon, icon == "play" ? 18 : 21) }
            Text(text).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(white ? .black : .white)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
        .background(white ? Color.white : Look.gray, in: RoundedRectangle(cornerRadius: radius))
    }
}

/// Pulsante sotto la testata: il primo ha il lato sinistro tondo.
private struct Chip<L: View>: View {
    var on = false
    var first = false
    let action: () -> Void
    @ViewBuilder var label: () -> L
    var body: some View {
        let r: CGFloat = first ? 20 : 10
        let shape = UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r, bottomTrailingRadius: 10, topTrailingRadius: 10)
        Button(action: action) {
            HStack(spacing: 4) { label() }.font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                .foregroundStyle(on ? .black : .white).padding(.horizontal, 15).frame(height: 45)
                .background(on ? Color.white : Color.white.opacity(0.13), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 1) }
        }
        .buttonStyle(PPress()).accessibilityAddTraits(on ? .isSelected : [])
    }
}
private struct Chips<C: View>: View {
    @ViewBuilder var content: () -> C
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() }.padding(.horizontal, 12) }.padding(.top, 2)
    }
}

// MARK: - Home

/// File della Home, calcolate una volta sola per ogni filtro.
private struct Rows {
    var hero: PTitle?
    var love: [PTitle] = []
    var fresh: [PTitle] = []
    var genres: [PGenre] = []
    var top: [PTitle] = []
    var all: [PTitle] = []
    init() {}
    init(_ d: PlatformData, _ kind: String) {
        let list = kind.isEmpty ? d.titles : (kind == "Serie" ? d.series : d.movies)
        let order = ranked(list)
        top = kind.isEmpty ? d.top10 : Array(order.prefix(10))
        hero = top.first { $0.poster != nil } ?? list.first
        let skip = Set(top.map { $0.id })
        love = Array(order.lazy.filter { !skip.contains($0.id) }.prefix(24))
        fresh = Array(list.prefix(20))
        genres = kind == "Film" ? [] : Array(d.genres.prefix(4))
        // Senza film non c'è il filtro «Serie»: l'elenco completo sta in Home.
        all = kind.isEmpty ? (d.movies.isEmpty ? d.series : []) : list
    }
}

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    /// "" = tutto, "Serie", "Film".
    @State private var kind = ""
    @State private var genre: String?
    @State private var rows = Rows()
    @State private var tint = Color(hex: 0x1c1c1c)

    /// In evidenza: un titolo ufficiale; se non c'è, uno delle liste.
    private var hero: PTitle? {
        let l = s.hero.filter { kind.isEmpty || $0.kindLabel == kind }
        return l.first { $0.poster != nil } ?? l.first ?? rows.hero
    }

    var body: some View {
        Page(s: s, tint: genre == nil ? tint : Color(hex: 0x1c1c1c)) {
            PMark(id: .netflix, size: 27, radius: 6).padding(.trailing, 8)
            HeadTitle(text: kind.isEmpty ? "Home" : kind)
        } content: {
            chips
            if let genre { category(genre) } else { main }
        }
        .task(id: "\(s.store.version)|\(s.data.titles.count)|\(kind)") { rows = Rows(s.data, kind) }
        .task(id: hero?.id) {
            guard let h = hero, let c = await averageColor(h) else { return }
            withAnimation(.easeOut(duration: 0.4)) { tint = c }
        }
        .onChange(of: s.scrollTop) { _ in
            if s.tab == "home" { kind = ""; genre = nil }
        }
    }

    private var chips: some View {
        let two = !s.data.series.isEmpty && !s.data.movies.isEmpty
        let filtered = !kind.isEmpty || genre != nil
        return Chips {
            if filtered {
                Button { kind = ""; genre = nil } label: {
                    PIcon("x", 18).frame(width: 45, height: 45).background(.white.opacity(0.13), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1) }
                }
                .buttonStyle(PPress()).accessibilityLabel("Togli i filtri")
            }
            if two, kind != "Film" { Chip(on: kind == "Serie", first: !filtered, action: { pick("Serie") }) { Text("Serie") } }
            if two, kind != "Serie", genre == nil { Chip(on: kind == "Film", action: { pick("Film") }) { Text("Film") } }
            if !filtered { Chip(first: !two, action: { s.go("news") }) { Text("Novità del momento") } }
            // I film del fornitore non hanno il genere.
            if kind != "Film", !s.data.genres.isEmpty {
                Chip(on: genre != nil, action: categories) { Text(genre ?? "Categorie"); PIcon("netflix-tri", 18) }
            }
        }
    }
    private func pick(_ k: String) { kind = kind == k ? "" : k; genre = nil }
    private func categories() {
        let every = "Tutte le categorie"
        s.choose("Categorie", [every] + s.data.genres.map { $0.name }.sorted(), selected: genre ?? every, background: Look.sheet) { g in
            genre = g == every ? nil : g
        }
    }
    private func category(_ g: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RowTitle(title: g)
            PosterGrid(s: s, titles: s.data.titles(in: g))
        }
    }

    @ViewBuilder private var main: some View {
        let res = s.resumes.filter { kind.isEmpty || $0.title.isSeries == (kind == "Serie") }
        let started = Set(res.map { $0.id })
        if let h = hero { Hero(s: s, t: h, resume: started.contains(s.own(h)?.id ?? h.id)) }
        if !res.isEmpty { Line(title: "Continua a guardare") { ForEach(res) { r in ResumeCard(s: s, r: r) } } }
        official(rest: false)
        if let first = res.first(where: { !$0.title.genres.isEmpty }) { Because(s: s, t: first.title) }
        PosterLine(s: s, title: "Potrebbero piacerti, dalle tue liste", icon: "netflix-love", titles: Array(rows.love.filter { !started.contains($0.id) }.prefix(12)))
        PosterLine(s: s, title: "Ultimi arrivi nelle tue liste", titles: rows.fresh)
        if kind.isEmpty, s.data.genres.isEmpty { PosterLine(s: s, title: "Serie", titles: Array(s.data.series.prefix(20))) }
        ForEach(rows.genres) { g in PosterLine(s: s, title: g.name, titles: Array(g.titles.prefix(20))) }
        PosterLine(s: s, title: s.data.ranked ? "I più votati nelle tue liste" : "In evidenza nelle tue liste", titles: rows.top)
        official(rest: true)
        // L'elenco completo è lungo: sta per ultimo.
        if !rows.all.isEmpty {
            RowTitle(title: kind == "Film" ? "Tutti i film" : "Tutte le serie")
            PosterGrid(s: s, titles: rows.all)
        }
    }
    private func official(rest: Bool) -> some View {
        // Con il filtro Serie o Film restano i titoli di quel tipo; una fila rimasta vuota non si mostra.
        func only(_ x: RealShow) -> [PTitle] { kind.isEmpty ? x.titles : x.titles.filter { $0.kindLabel == kind } }
        let skip = Set(s.shows.filter { !$0.titles.isEmpty && only($0).isEmpty }.map { $0.id })
        return PRealRows(s: s, part: rest ? .rest : .first, inset: 10, titleFont: .system(size: 18, weight: .bold), skip: skip) { x in
            PosterLine(s: s, title: x.title, titles: only(x), top: x.ranked)
        }
    }
}

private struct Because: View {
    let s: PlatformSession
    let t: PTitle
    @State private var list: [PTitle] = []
    var body: some View {
        VStack(spacing: 0) { PosterLine(s: s, title: "Perché hai guardato \(t.name)", titles: list) }
            .task(id: t.id) { list = s.data.similar(to: t, limit: 15) }
    }
}

private struct Hero: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let resume: Bool
    var body: some View {
        let w = min(PScreen.width * 0.88, 440)
        ZStack(alignment: .bottom) {
            Button { s.show(t) } label: { PImage(url: t.poster, size: "w780") { PTone.color(t.name) }.frame(width: w, height: w / 0.7) }
                .buttonStyle(.plain).accessibilityLabel(t.name).pMenu(t, s)
            VStack(spacing: 14) {
                VStack(spacing: 12) {
                    if let w = t.real?.says, !w.isEmpty { Text(w).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center) }
                    Text(t.name).font(.system(size: 34, weight: .heavy)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                        .shadow(color: .black.opacity(0.6), radius: 5).accessibilityHidden(true)
                    genres
                }
                .allowsHitTesting(false)
                HStack(spacing: 9) {
                    Button { s.play(t) } label: { Wide(text: s.playLabel(t, resume ? "Riprendi" : "Riproduci"), icon: "play", white: true, radius: 22) }
                    if !s.outside(t) {
                        Button { s.toggleList(t) } label: { list }
                            .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
                    }
                }
                .buttonStyle(PPress())
            }
            .padding(.horizontal, 16).padding(.bottom, 16).padding(.top, 74).frame(maxWidth: .infinity)
            // La sfumatura cresce con il nome, che può stare su due righe.
            .background { shade.allowsHitTesting(false) }
        }
        .overlay(alignment: .topLeading) { PMark(id: .netflix, size: 24, radius: 6).padding(13).allowsHitTesting(false) }
        .frame(width: w, height: w / 0.7).clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.24), lineWidth: 1).allowsHitTesting(false) }
        .frame(maxWidth: .infinity).padding(.top, 20)
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
    private var shade: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.62), location: 0.52), .init(color: .black.opacity(0.82), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
    private var list: some View {
        HStack(spacing: 7) { PIcon(s.inList(t) ? "check" : "plus", 21); Text("La mia lista").lineLimit(1).minimumScaleFactor(0.8) }
            .font(.system(size: 15.5, weight: .semibold)).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(hex: 0x6e7070, 0.62), in: Capsule())
    }
    private var genres: some View {
        let l = ([t.kindLabel] + (t.genres.isEmpty ? [t.year ?? ""] : Array(t.genres.prefix(2)))).filter { !$0.isEmpty }
        return HStack(spacing: 7) {
            ForEach(Array(l.enumerated()), id: \.offset) { i, g in
                if i > 0 { Text("•").foregroundStyle(Color(hex: 0xc4c4c4)) }
                Text(g).fontWeight(g == t.kindLabel ? .bold : .regular).lineLimit(1)
            }
        }
        .font(.system(size: 14))
    }
}

// MARK: - Novità

private struct NewsTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let series = Array(s.data.series.prefix(10))
        let official = ["nov", "topfilm", "topserie", "usc"].compactMap { s.show($0) }.filter { !$0.titles.isEmpty }
        ScrollViewReader { r in
            Page(s: s) { HeadTitle(text: "Novità") } content: {
                Chips {
                    ForEach(official) { x in Chip(first: x.id == official.first?.id, action: { jump(r, x.id) }) { Text(x.title) } }
                    Chip(first: official.isEmpty, action: { jump(r, "liste") }) { Text("Nelle tue liste") }
                }
                PRealRows(s: s, inset: 10, titleFont: .system(size: 18, weight: .bold)) { x in
                    VStack(alignment: .leading, spacing: 0) {
                        mark(x.id)
                        if x.ranked { chart(x) } else { PosterLine(s: s, title: x.title, titles: x.titles) }
                    }
                }
                mark("liste")
                PosterLine(s: s, title: "Ultimi arrivi nelle tue liste", titles: s.data.recent)
                if !series.isEmpty {
                    RowTitle(title: "Ultime serie nelle tue liste")
                    ForEach(series) { t in Item(s: s, t: t, note: about(t), plain: true) { PlayRing(label: "Riproduci \(t.name)") { s.play(t) } } }
                }
                RowTitle(title: s.data.ranked ? "I più votati nelle tue liste" : "In evidenza nelle tue liste")
                ForEach(s.data.top10) { t in
                    Item(s: s, t: t, note: PFmt.join([t.kindLabel, PFmt.rating(t.rating).map { "voto \($0)" }], ", "), plain: true) {
                        PlayRing(label: "Riproduci \(t.name)") { s.play(t) }
                    }
                }
            }
        }
    }
    /// Classifica ufficiale, un titolo per riga con il suo posto.
    private func chart(_ x: RealShow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            RowTitle(title: x.title)
            ForEach(Array(x.titles.enumerated()), id: \.element.id) { i, t in
                Item(s: s, t: t, num: t.rank ?? i + 1, note: about(t), plain: true) {
                    if !s.outside(t) { PlayRing(label: "Riproduci \(t.name)") { s.play(t) } }
                }
            }
        }
    }
    private func mark(_ id: String) -> some View { Color.clear.frame(height: 1).id("netflix-\(id)") }
    /// Un poco sotto il bordo: in alto c'è la testata.
    private func jump(_ r: ScrollViewProxy, _ id: String) {
        withAnimation { r.scrollTo("netflix-\(id)", anchor: UnitPoint(x: 0, y: 0.07)) }
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @FocusState private var focus: Bool
    var body: some View {
        Page(s: s) { HeadTitle(text: "Cerca") } content: {
            field
            if PText.key(q).trimmingCharacters(in: .whitespaces).isEmpty {
                RowTitle(title: s.data.ranked ? "I più votati nelle tue liste" : "Dalle tue liste")
                ForEach(s.data.top10) { t in Item(s: s, t: t) { PlayRing(label: "Riproduci \(t.name)") { s.play(t) } } }
            } else { results }
        }
        .onChange(of: s.scrollTop) { _ in if s.tab == "find" { q = "" } }
    }
    private var field: some View {
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                PIcon("search", 22)
                TextField("", text: $q, prompt: Text(s.data.movies.isEmpty ? "Cerca serie, attori, generi..." : "Cerca serie, film, generi...").foregroundColor(Color(hex: 0xbdbdbd)))
                    .font(.system(size: 16)).foregroundStyle(.white).tint(.white).focused($focus).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                if !q.isEmpty {
                    Button { q = ""; focus = true } label: {
                        PIcon("x", 12).foregroundStyle(Color(hex: 0x222222)).frame(width: 19, height: 19).background(Color(hex: 0xc8c8c8), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Cancella il testo")
                }
            }
            .foregroundStyle(Color(hex: 0xc8c8c8)).padding(.leading, 14).frame(height: 47)
            .background(Color(hex: 0x323232), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle()).onTapGesture { focus = true }
            if focus {
                Button("Annulla") { q = ""; focus = false }.font(.system(size: 14, weight: .medium)).padding(.leading, 12).padding(.trailing, 6).frame(minHeight: 44)
            }
        }
        .padding(.leading, 12).padding(.trailing, focus ? 6 : 12).padding(.top, 6).padding(.bottom, 4)
        .animation(.easeOut(duration: 0.2), value: focus)
    }
    @ViewBuilder private var results: some View {
        let hit = s.data.search(q), other = official(hit)
        if hit.isEmpty && other.isEmpty { PEmpty(title: "Nessun risultato", text: "Prova con una parola sola, il nome di un attore o un genere.") } else {
            PosterLine(s: s, title: "Risultati principali", titles: hit)
            PosterLine(s: s, title: "Altri titoli di Netflix", titles: other)
            ForEach(more(hit)) { g in PosterLine(s: s, title: g.name, titles: g.titles) }
        }
    }
    /// Titoli ufficiali che non sono già fra i risultati, una volta sola.
    private func official(_ hit: [PTitle]) -> [PTitle] {
        let words = PText.key(q).split(separator: " ").map(String.init)
        var seen = Set(hit.map { $0.id })
        return s.shows.flatMap { $0.titles }.filter { t in words.allSatisfy { t.searchKey.contains($0) } && seen.insert(s.own(t)?.id ?? PTitle.bare(t.id)).inserted }
    }
    /// File dei generi dei primi risultati, senza ripetere i titoli già trovati.
    private func more(_ hit: [PTitle]) -> [PGenre] {
        var names: [String] = []
        for g in hit.prefix(4).flatMap({ $0.genres }) where !names.contains(g) { names.append(g) }
        let found = Set(hit.map { $0.id })
        return names.prefix(4).map { g in PGenre(name: g, titles: Array(s.data.titles(in: g).lazy.filter { !found.contains($0.id) }.prefix(20))) }
            .filter { !$0.titles.isEmpty }
    }
}

// MARK: - Il mio Netflix

private struct MeTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        Page(s: s) {
            Button { s.present([.medium]) { ProfileSheet(s: s) } } label: {
                HStack(spacing: 7) { Face(); HeadTitle(text: "Il mio Netflix"); PIcon("netflix-tri", 17) }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Impostazioni e download")
        } content: {
            downloads
            let res = s.resumes, liked = s.data.titles.filter { s.like($0) > 0 }, mine = s.myList
            if !res.isEmpty { Line(title: "Continua a guardare") { ForEach(res) { r in ResumeCard(s: s, r: r) } } }
            if !liked.isEmpty {
                Line(title: s.data.movies.isEmpty ? "Serie che ti sono piaciute" : "Serie e film che ti sono piaciuti") { ForEach(liked) { t in Liked(s: s, t: t) } }
            }
            if mine.isEmpty { none } else {
                Line(title: "La mia lista", all: { s.push(.page("list")) }) { ForEach(mine) { t in Cover(s: s, t: t) } }
            }
        }
    }

    private var downloads: some View {
        let l = s.downloadGroups
        return VStack(alignment: .leading, spacing: 0) {
            Button { s.push(.page("dl")) } label: {
                HStack(spacing: 14) {
                    PIcon("netflix-down", 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Download").font(.system(size: 16, weight: .semibold))
                        if l.isEmpty { Text("Qui trovi quello che scarichi.").font(.system(size: 14)).foregroundStyle(Look.mute) }
                    }
                    Spacer(minLength: 0)
                    PIcon("next", 24)
                }
                .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 50).contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if !l.isEmpty {
                PLine(spacing: 8, inset: 10) {
                    ForEach(l) { g in
                        VStack(spacing: 7) {
                            Cover(s: s, t: g.title, plain: true)
                            Text(g.season == nil ? (g.items.first?.stateLabel ?? "") : PFmt.episodes(g.items.count))
                                .font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(width: Cover.width(PScreen.width))
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(.bottom, 4).background(Color(hex: 0x161616), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color(hex: 0x262626), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 10).padding(.top, 10)
    }
    private var none: some View {
        VStack(alignment: .leading, spacing: 0) {
            RowTitle(title: "La mia lista")
            VStack(spacing: 14) {
                Text("Tieni qui quello che vuoi guardare.").font(.system(size: 14)).foregroundStyle(Color(hex: 0xd0d0d0))
                Button { s.go("home") } label: { Wide(text: "Sfoglia i titoli", white: true).frame(width: 180) }.buttonStyle(PPress())
            }
            .padding(.horizontal, 16).padding(.vertical, 22).frame(maxWidth: .infinity)
            .background(Color(hex: 0x161616), in: RoundedRectangle(cornerRadius: 4)).padding(.horizontal, 10)
        }
    }
}

private struct Liked: View {
    let s: PlatformSession
    let t: PTitle
    var body: some View {
        VStack(spacing: 0) {
            Cover(s: s, t: t)
            PShare(title: t) {
                HStack(spacing: 7) { PIcon("netflix-plane", 18); Text("Condividi").font(.system(size: 13, weight: .medium)) }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Condividi \(t.name)")
        }
        .frame(width: Cover.width(PScreen.width)).background(Color(hex: 0x191919)).clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: - fogli dal basso

private struct SheetHead: View {
    let s: PlatformSession
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 18, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { s.closeSheet() } label: {
                PIcon("x", 18).frame(width: 34, height: 34).background(Color(hex: 0x3a3a3a), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Chiudi")
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.top, 20).padding(.bottom, 6)
    }
}
private struct SheetRow: View {
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) { PIcon(icon, 24); Text(label).font(.system(size: 16, weight: .medium)).multilineTextAlignment(.leading); Spacer(minLength: 0) }
                .padding(.horizontal, 18).frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

/// I tre puntini di «Continua a guardare».
private struct DotsSheet: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        let t = r.title
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHead(s: s, title: t.name)
                SheetRow(icon: "info", label: t.isSeries ? "Episodi e info" : "Info") { s.show(t) }
                SheetRow(icon: s.isDownloaded(r.key) ? "check" : "netflix-down", label: downloadLabel) { s.closeSheet { downloadNext(s, t) } }
                ForEach(Vote.all) { v in
                    SheetRow(icon: v.icon, label: v.label + (s.like(t) == v.value ? " (scelto)" : "")) { s.closeSheet(); rate(s, t, v) }
                }
                SheetRow(icon: "x", label: "Rimuovi dalla fila") { s.closeSheet(); s.removeResume(r) }
            }
        }
        .foregroundStyle(.white).background(Look.sheet.ignoresSafeArea())
    }
    private var downloadLabel: String {
        let ep = r.ref.map { " episodio " + code($0.season, $0.number) } ?? ""
        switch s.download(r.key)?.state {
        case .completed?: return "Elimina il download"
        case .downloading?, .queued?: return "Metti in pausa il download"
        case .paused?, .failed?: return "Riprendi il download"
        case nil: return "Scarica" + ep
        }
    }
}

private struct ProfileSheet: View {
    let s: PlatformSession
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(s: s, title: "Il mio Netflix")
            HStack(spacing: 14) { Face(size: 58); Text("Tecno").font(.system(size: 20, weight: .bold)); Spacer(minLength: 0) }
                .padding(14).background(Color(hex: 0x2c2c2c), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            SheetRow(icon: "gear", label: "Impostazioni dell’app") { s.closeSheet { s.openSettings() } }
            SheetRow(icon: "netflix-down", label: "Download") { s.closeSheet { s.push(.page("dl")) } }
            SheetRow(icon: "back", label: "Torna a Tecno") { s.closeSheet { s.exit() } }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).background(Look.sheet.ignoresSafeArea())
    }
}

// MARK: - pagine interne

private struct GridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            InnerHead(s: s, title: name) { EmptyView() }
            PScroll {
                if titles.isEmpty { PEmpty(title: "Nessun titolo") } else { PosterGrid(s: s, titles: titles).padding(.top, 10) }
            }
        }
    }
}

private struct ListPage: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    @State private var filter = ""
    @State private var order = "Aggiunti per ultimi"
    private static let orders = ["Aggiunti per ultimi", "Voto più alto", "Titolo"]

    var body: some View {
        let l = shown
        VStack(spacing: 0) {
            InnerHead(s: s, title: "La mia lista") { Pen(on: $editing) }
            PScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Text(s.data.movies.isEmpty ? "Serie" : "Serie e film").font(.system(size: 16, weight: .semibold)).padding(.top, 6)
                        .frame(minHeight: 48).overlay(alignment: .top) { Color(hex: 0xe50914).frame(height: 4) }
                        .padding(.horizontal, 12).padding(.top, 6)
                    filters
                    Button { s.choose("Ordina per", Self.orders, selected: order, background: Look.sheet) { order = $0 } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Ordina per").font(.system(size: 13)).foregroundStyle(Look.mute)
                            HStack(spacing: 4) { Text(order).font(.system(size: 16, weight: .semibold)); PIcon("netflix-tri", 17) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 4).frame(minHeight: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress(scale: 0.99))
                    if l.isEmpty {
                        PEmpty(title: filter.isEmpty ? "La lista è vuota" : "Nessun titolo con questo filtro",
                               text: filter.isEmpty ? "Apri un titolo e tocca «La mia lista»." : "Tocca di nuovo il filtro per toglierlo.")
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(l) { t in
                            Item(s: s, t: t) {
                                if editing { PIconButton("netflix-trash", "Togli \(t.name)") { s.toggleList(t) } }
                                else { PlayRing(label: "Riproduci \(t.name)") { s.play(t) } }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var filters: some View {
        let kinds: [String] = s.data.movies.isEmpty || s.data.series.isEmpty ? [] : ["Serie", "Film"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(kinds + ["Non iniziati", "Iniziati"], id: \.self) { k in
                    let on = k == filter
                    Button { filter = on ? "" : k } label: {
                        Text(k).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? .black : .white).padding(.horizontal, 12).frame(height: 32)
                            .background(on ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Color.clear : Color(hex: 0x5a5a5a), lineWidth: 1) }
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress()).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 12)
    }
    private var shown: [PTitle] {
        var l = s.myList
        let started = Set(s.resumes.map { $0.id })
        switch filter {
        case "Serie": l = l.filter { $0.isSeries }
        case "Film": l = l.filter { !$0.isSeries }
        case "Non iniziati": l = l.filter { !started.contains($0.id) }
        case "Iniziati": l = l.filter { started.contains($0.id) }
        default: break
        }
        if order == "Voto più alto" { return l.sorted { $0.rating > $1.rating } }
        if order == "Titolo" { return l.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        return l
    }
}

private struct DownloadPage: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    var body: some View {
        let l = s.downloadGroups
        VStack(spacing: 0) {
            InnerHead(s: s, title: "Download") { if !l.isEmpty { Pen(on: $editing) } }
            PScroll {
                if l.isEmpty { PEmpty(title: "Nessun download", text: "Apri un titolo e tocca «Scarica».") }
                LazyVStack(spacing: 0) {
                    ForEach(l) { g in
                        Item(s: s, t: g.title, note: note(g), plain: true, open: { s.present([.medium, .large]) { GroupSheet(s: s, id: g.id) } }) {
                            if editing { PIconButton("netflix-trash", "Elimina \(g.title.name)") { s.askDelete(g.items.map { $0.item }, name: g.title.name) } }
                            else if let d = g.items.first(where: { $0.item.state == .completed }) {
                                PlayRing(label: "Riproduci \(g.title.name)") { s.play(d, of: g.title) }
                            }
                        }
                    }
                }
                Button { s.go("home") } label: { Wide(text: "Vedi cosa puoi scaricare").frame(width: 240) }.buttonStyle(PPress()).padding(.vertical, 22)
            }
        }
    }
    private func note(_ g: PDownloadGroup) -> String {
        let first = g.season.map { "\(seasonName($0)), \(PFmt.episodes(g.items.count))" } ?? g.items.first?.stateLabel
        return PFmt.join([first, s.downloads.formatBytes(g.bytes)], "\n")
    }
}

/// Le puntate scaricate di una stagione (o il film): riproduci, pausa, elimina.
private struct GroupSheet: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        ScrollView {
            if let g = s.downloadGroups.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 0) {
                    SheetHead(s: s, title: PFmt.join([g.title.name, g.season.map { seasonName($0) }], ", "))
                    ForEach(g.items) { d in row(d, g.title) }
                }
            } else { PEmpty(title: "Nessun download") }
        }
        .foregroundStyle(.white).background(Look.sheet.ignoresSafeArea())
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        HStack(spacing: 0) {
            Button { s.play(d, of: t) } label: {
                HStack(spacing: 12) {
                    PlayDot(size: 32, icon: 13)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.ref.map { PFmt.join(["\($0.number).", $0.name], " ") } ?? t.name).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(PFmt.join([d.stateLabel, s.downloads.formatBytes(d.item.receivedBytes)], ", ")).font(.system(size: 13)).foregroundStyle(Look.mute)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98))
            if d.item.state == .paused || d.item.state == .failed {
                PIconButton("restart", "Riprendi il download", size: 22) { s.downloads.resume(id: d.id) }
            } else if d.item.state != .completed {
                PIconButton("pause", "Metti in pausa il download", size: 18) { s.downloads.pause(id: d.id) }
            }
            PIconButton("netflix-trash", "Elimina") { s.askDelete([d.item], name: d.item.title) }
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(minHeight: 60)
    }
}

// MARK: - scheda del titolo

/// Dove stanno i pulsanti che aprono un riquadro sopra la pagina.
private struct SpotKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, b in b }
    }
}

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @Environment(\.pBarSpace) private var space
    @State private var tab = ""
    @State private var more = false
    /// "vote" o "season": riquadro aperto sopra la pagina.
    @State private var popup: String?
    @State private var similar: [PTitle] = []

    private var t: PTitle { m.title }
    private var current: String { tab.isEmpty ? (t.isSeries ? "ep" : "sim") : tab }

    var body: some View {
        VStack(spacing: 0) {
            video
            PScroll {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) { info }.padding(.horizontal, 10).padding(.top, 9)
                    actions
                    tabs
                    switch current {
                    case "ep": episodes
                    case "tra": trailer
                    default: related
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // La barra qui non si vede: resta solo lo spazio della finestra piccola, se c'è.
            .environment(\.pBarSpace, space + 8)
        }
        .padding(.top, 2)
        .overlayPreferenceValue(SpotKey.self) { spots in
            GeometryReader { g in
                if popup == "vote", let a = spots["vote"] { votePanel(g[a], g.size) }
                else if popup == "season", let a = spots["season"] { seasonPanel(g[a], g.size) }
            }
        }
        .task {
            similar = like(t.genres)
            await m.load(app: s.app)
            if !t.isSeries { similar = like(m.genres) }
        }
    }
    /// I film dell'elenco non hanno il genere: arriva solo con la scheda.
    private func like(_ genres: [String]) -> [PTitle] {
        if t.isSeries { return s.data.similar(to: t, limit: 18) }
        let l = genres.isEmpty ? [] : s.data.titles(inAny: genres).filter { $0 != t }
        return Array((l.isEmpty ? s.data.movies.filter { $0 != t } : l).prefix(18))
    }

    private var video: some View {
        PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
            .overlay {
                Button { s.play(t) } label: { PlayDot(size: 56, icon: 24) }.buttonStyle(PPress()).accessibilityLabel("Riproduci")
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    round("cast", "Trasmetti") { s.castHint() }
                    round("x", "Chiudi") { s.back() }
                }
                .padding(3)
            }
            .frame(height: min(PScreen.width * 9 / 16, 340))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 13, topTrailingRadius: 13))
    }
    private func round(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PIcon(icon, 18).frame(width: 32, height: 32).background(Color(hex: 0x121212, 0.82), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(label)
    }

    // MARK: testi e pulsanti

    @ViewBuilder private var info: some View {
        let r = s.resume(of: t)
        let e: PEpisode? = t.isSeries ? PLauncher.target(t, app: s.app, model: m) : nil
        Text("Netflix").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(hex: 0xf5303a))
        Text(t.name).font(.system(size: 22, weight: .bold)).padding(.top, 2).accessibilityAddTraits(.isHeader)
        meta
        if t.isNew { Text("Fra gli ultimi arrivi nelle tue liste").font(.system(size: 15.5, weight: .semibold)).padding(.bottom, 9) }
        Button { s.play(t) } label: { Wide(text: r == nil ? "Riproduci" : "Riprendi", icon: "play", white: true) }.buttonStyle(PPress(scale: 0.98))
        downloadButton(e).padding(.top, 9)
        if let r { left(r, e) }
        if let p = m.plot { PPlot(text: p, lines: 6).padding(.top, r?.ref == nil ? 11 : 3) }
        credits
        if !t.isSeries { PLoadState(model: m, app: s.app) }
    }
    private var meta: some View {
        HStack(spacing: 9) {
            if let y = m.year { Text(y) }
            if t.isSeries { if !m.seasons.isEmpty { Text(PFmt.seasons(m.seasons.count)) } } else if let n = m.minutes { Text(hm(n)) }
            if let v = PFmt.rating(m.rating) {
                Text("Voto \(v)").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 5).frame(height: 16)
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0x8a8a8a), lineWidth: 1) }
            }
        }
        .font(.system(size: 14.5)).foregroundStyle(Color(hex: 0xc0c0c0)).padding(.top, 4).padding(.bottom, 9)
    }
    @ViewBuilder private func downloadButton(_ e: PEpisode?) -> some View {
        if t.isSeries {
            if let e {
                Button { s.toggleDownload(e, of: t) } label: { downloadLabel(s.download(e.key), " " + code(e.season, e.number)) }.buttonStyle(PPress(scale: 0.98))
            }
        } else {
            Button { s.toggleDownload(t) } label: { downloadLabel(s.download(t.id), "") }.buttonStyle(PPress(scale: 0.98))
        }
    }
    private func downloadLabel(_ d: DownloadItem?, _ suffix: String) -> some View {
        let text = d.map { PDownload(item: $0, ref: nil).stateLabel } ?? "Scarica"
        return HStack(spacing: 9) { PDownloadIcon(item: d, icon: "netflix-down", size: 21); Text(text + suffix).lineLimit(1).minimumScaleFactor(0.8) }
            .font(.system(size: 15.5, weight: .semibold)).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
            .background(Look.gray, in: RoundedRectangle(cornerRadius: 4))
    }
    @ViewBuilder private func left(_ r: PResume, _ e: PEpisode?) -> some View {
        if r.fraction > 0 {
            HStack(spacing: 10) {
                PBar(value: r.fraction, tint: Look.red, track: Look.track, rounded: true)
                if let n = r.minutesLeft { Text("restano \(hm(n))").font(.system(size: 13)).foregroundStyle(Look.mute).fixedSize() }
            }
            .padding(.top, 13)
        }
        if let ref = r.ref {
            Text(PFmt.join([code(ref.season, ref.number), e?.name ?? ref.name], " ")).font(.system(size: 15.5, weight: .semibold)).padding(.top, 12)
        }
    }
    @ViewBuilder private var credits: some View {
        let names: [String] = (m.cast ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let long = names.count > 3 || !m.genres.isEmpty
        let brief: String = names.prefix(3).joined(separator: ", ")
        if !names.isEmpty || m.director != nil || !m.genres.isEmpty {
            Button { withAnimation(.easeInOut(duration: 0.2)) { more.toggle() } } label: {
                VStack(alignment: .leading, spacing: 0) {
                    if !names.isEmpty {
                        if more || !long { Text("Cast: " + names.joined(separator: ", ")) }
                        else { Text("Cast: \(brief)... ") + Text("altro").bold().foregroundColor(Color(hex: 0xd8d8d8)) }
                    }
                    if let d = m.director { Text("Regia: \(d)") }
                    if more || names.isEmpty, !m.genres.isEmpty { Text("Generi: " + m.genres.joined(separator: ", ")) }
                }
                .font(.system(size: 13)).lineSpacing(3).foregroundStyle(Look.mute).multilineTextAlignment(.leading)
                .padding(.vertical, 7).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: lista, valuta, condividi, scarica stagione

    private var actions: some View {
        let v = Vote.of(s.like(t))
        let season = m.seasons.first { $0.number == m.season }
        return HStack(alignment: .top, spacing: 0) {
            Button { s.toggleList(t) } label: { act(s.inList(t) ? "check" : "plus", "La mia lista") }
                .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
            Button { withAnimation(.easeOut(duration: 0.18)) { popup = "vote" } } label: { act(v?.icon ?? "netflix-up", v?.label ?? "Valuta") }
                .anchorPreference(key: SpotKey.self, value: .bounds) { ["vote": $0] }
            PShare(title: t) { act("netflix-plane", "Condividi") }
            if t.isSeries, let season {
                Button { s.toggleSeason(season, of: t) } label: { act(s.seasonState(season) == .done ? "check" : "netflix-downs", seasonLabel(season)) }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
        .buttonStyle(PPress()).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
    }
    private func act(_ icon: String, _ label: String) -> some View {
        VStack(spacing: 6) {
            PIcon(icon, 26).foregroundStyle(.white)
            Text(label).font(.system(size: 12)).foregroundStyle(Color(hex: 0xd6d6d6)).multilineTextAlignment(.center).lineLimit(3)
        }
        .padding(.top, 6).padding(.horizontal, 2).frame(maxWidth: .infinity, minHeight: 62, alignment: .top).contentShape(Rectangle())
    }
    private func seasonLabel(_ x: PSeason) -> String {
        switch s.seasonState(x) {
        case .done: return "\(x.label) scaricata"
        case .busy: return "\(x.label) in download"
        default: return "Scarica \(x.label)"
        }
    }
    private func votePanel(_ r: CGRect, _ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.7).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { popup = nil }.accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(Vote.all) { v in
                    let on = s.like(t) == v.value
                    Button { popup = nil; rate(s, t, v) } label: {
                        VStack(spacing: 8) { PIcon(v.icon, 30); Text(v.label).font(.system(size: 13, weight: on ? .bold : .medium)).lineLimit(1) }
                            .padding(.horizontal, 6).frame(minWidth: 88, minHeight: 74).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress()).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).background(Color(hex: 0x232323), in: Capsule())
            .offset(x: 10, y: max(r.minY - 98, 4))
            Button { popup = nil } label: { PIcon("x", 26).frame(width: 48, height: 48).background(Color(hex: 0x232323), in: Circle()) }
                .buttonStyle(PPress()).accessibilityLabel("Chiudi la valutazione").offset(x: r.midX - 24, y: r.minY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading).transition(.opacity)
    }

    // MARK: linguette

    private var tabs: some View {
        HStack(spacing: 24) {
            if t.isSeries { pick("ep", "Episodi") }
            if !similar.isEmpty { pick("sim", t.isSeries || similar.first?.isSeries == true ? "Titoli simili" : "Altri film") }
            if m.trailer != nil { pick("tra", "Trailer e altro") }
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }
    private func pick(_ id: String, _ label: String) -> some View {
        let on = id == current
        return Button { tab = id } label: {
            Text(label).font(.system(size: 16, weight: .semibold)).lineLimit(1).foregroundStyle(on ? .white : Look.mute).padding(.top, 6).frame(minHeight: 48)
                .overlay(alignment: .top) { if on { Color(hex: 0xe50914).frame(height: 4) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 0) {
            PLoadState(model: m, app: s.app)
            if let x = m.seasons.first(where: { $0.number == m.season }) { seasonLine(x) }
            LazyVStack(spacing: 0) { ForEach(m.episodes) { e in EpisodeRow(s: s, m: m, e: e) } }
        }
    }
    private func seasonLine(_ x: PSeason) -> some View {
        HStack(spacing: 0) {
            if m.seasons.count > 1 {
                Button { withAnimation(.easeOut(duration: 0.15)) { popup = "season" } } label: {
                    HStack(spacing: 10) { Text(x.label); PIcon("drop", 15) }.font(.system(size: 15.5, weight: .medium))
                        .padding(.horizontal, 14).frame(minHeight: 44).background(Color(hex: 0x333333), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(PPress()).accessibilityHint("Scegli la stagione")
                .anchorPreference(key: SpotKey.self, value: .bounds) { ["season": $0] }
            } else {
                Text(x.label).font(.system(size: 15.5)).foregroundStyle(Color(hex: 0xc0c0c0))
            }
            Spacer(minLength: 0)
            Button { s.say("\(x.label): \(PFmt.episodes(x.episodes.count))") } label: {
                Text("i").font(.custom("Georgia-Bold", fixedSize: 15)).foregroundStyle(.black).frame(width: 23, height: 23).background(.white, in: Circle())
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Informazioni sulla stagione")
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 4)
    }
    /// L'elenco si apre accanto al pulsante: sopra, o sotto se sopra non c'è posto.
    private func seasonPanel(_ r: CGRect, _ size: CGSize) -> some View {
        let h: CGFloat = min(CGFloat(m.seasons.count) * 46, 276)
        let above = r.minY - 4 - h
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { popup = nil }.accessibilityHidden(true)
            ScrollViewReader { p in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(m.seasons) { x in
                            let on = x.number == m.season
                            Button { m.season = x.number; popup = nil } label: {
                                Text(x.label).font(.system(size: 15.5, weight: on ? .bold : .regular)).foregroundStyle(on ? .white : Color(hex: 0xd0d0d0))
                                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .leading)
                                    .overlay(alignment: .top) { Color(hex: 0x444444).frame(height: 1) }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).id(x.number)
                        }
                    }
                }
                .onAppear { p.scrollTo(m.season, anchor: .center) }
            }
            .frame(width: 230, height: h).background(Color(hex: 0x2c2c2c)).clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.8), radius: 13, y: 6)
            .offset(x: r.minX, y: above >= 4 ? above : min(r.maxY + 4, max(size.height - h - 4, 4)))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading).transition(.opacity)
    }
    @ViewBuilder private var related: some View {
        if !similar.isEmpty { PosterGrid(s: s, titles: similar).padding(.top, 12) }
    }
    @ViewBuilder private var trailer: some View {
        if let u = m.trailer {
            Link(destination: u) {
                VStack(alignment: .leading, spacing: 8) {
                    PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }.overlay { PlayDot(size: 56, icon: 24) }
                        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                    Text("Trailer: \(t.name)").font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.leading)
                }
            }
            .buttonStyle(PPress(scale: 0.98)).padding(.horizontal, 10).padding(.top, 12)
        }
    }
}

private struct EpisodeRow: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    let e: PEpisode
    var body: some View {
        let t = m.title, done = s.progress(e), w = min(PScreen.width * 0.28, 220)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button { s.play(e, of: t) } label: {
                    HStack(spacing: 10) {
                        PImage(url: e.image ?? m.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) }
                            .overlay { PlayDot(size: 32, icon: 13) }
                            .overlay(alignment: .bottom) { if done > 0 { PBar(value: done, tint: Look.red, track: Look.track, height: 3) } }
                            .frame(width: w, height: w * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 4))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(e.number). \(e.name)").font(.system(size: 15, weight: .semibold)).lineLimit(3)
                            if let n = length { Text(n).font(.system(size: 13)).foregroundStyle(Look.mute) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.98)).accessibilityLabel("Riproduci l’episodio \(e.number), \(e.name)")
                Button { s.toggleDownload(e, of: t) } label: {
                    PDownloadIcon(item: s.download(e.key), icon: "netflix-down").frame(width: 44, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(s.download(e.key))), episodio \(e.number)")
            }
            if let p = e.plot { PPlot(text: p, lines: 4, font: .system(size: 14), color: Color(hex: 0xb5b5b5)).padding(.trailing, 8) }
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 9)
    }
    private var length: String? {
        if let n = s.minutesLeft(e) { return "restano \(hm(n))" }
        return e.minutes.map { hm($0) }
    }
}

// MARK: - lettore

private struct Controls: View {
    let c: PlayerSkinContext
    @ObservedObject private var store = PlatformStore.shared
    /// "speed", "eps" o "lock".
    @State private var panel: String?

    var body: some View {
        ZStack {
            if panel == "lock" { Locked(open: { openPanel(nil) }) } else {
                main.opacity(panel == "speed" ? 0.6 : 1)
                if panel != nil {
                    Color.black.opacity(0.35).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { openPanel(nil) }.accessibilityHidden(true)
                }
                if panel == "speed" { SpeedStrip(c: c, close: { openPanel(nil) }).transition(.move(edge: .bottom)) }
                if panel == "eps" { EpisodePanel(c: c, close: { openPanel(nil) }).transition(.move(edge: .trailing)) }
            }
        }
        .foregroundStyle(.white)
        .onChange(of: c.episodeIndex) { _ in
            if panel == "lock" { c.hold(true) } else if panel != nil { openPanel(nil) }
        }
    }
    private func openPanel(_ p: String?) {
        withAnimation(.easeOut(duration: 0.22)) { panel = p }
        c.hold(p != nil)
    }

    private var main: some View {
        PControls(c: c, top: { top }, middle: { middle }, bottom: { bottom })
    }
    private var top: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(spacing: 10) {
                PCtl("x", "Chiudi il lettore", action: c.close)
                Text(heading).font(.system(size: 15, weight: .medium)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let t = c.title, !c.live { votes(t) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                PCtl("pip", "Finestra piccola", action: c.pip)
                PCtl("netflix-lock", "Blocca lo schermo") { openPanel("lock") }
                PMore(c: c) { PIcon("dots", 24) }
            }
            .frame(maxWidth: .infinity)
        }
    }
    /// "S1 E3 · Titolo" → "S1:E3 “Titolo”"
    private var heading: String {
        guard !c.live, let d = c.detail else { return c.live ? PFmt.join([c.name, c.detail], ", ") : c.name }
        guard let cut = d.range(of: " · ") else { return d }
        return d[..<cut.lowerBound].replacingOccurrences(of: " E", with: ":E") + " “\(d[cut.upperBound...])”"
    }
    private func votes(_ t: PTitle) -> some View {
        HStack(spacing: 14) {
            ForEach(Vote.all) { v in
                let on = store.like(t) == v.value
                Button {
                    store.setLike(t, v.value)
                    c.say(store.like(t) == v.value ? v.label : "Valutazione tolta")
                } label: {
                    PIcon(v.icon, 24).foregroundStyle(on ? .black : .white).frame(width: 44, height: 44).background(on ? Color.white : Color(hex: 0x2c2c2c), in: Circle())
                }
                .buttonStyle(PPress(scale: 0.9)).accessibilityLabel(v.label).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    private var middle: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Group {
                    if c.live { PCenter(c: c, size: 44) } else {
                        HStack(spacing: 0) {
                            if c.seekable { PSkip(c: c, back: true) }
                            Spacer(minLength: 0)
                            PPlayPause(c: c, size: 44)
                            Spacer(minLength: 0)
                            if c.seekable { PSkip(c: c, back: false) }
                        }
                        .padding(.horizontal, g.size.width * 0.15)
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
                Sun(c: c).frame(width: 48, height: g.size.height * 0.46).offset(x: c.insets.leading - 4, y: g.size.height * 0.23)
            }
        }
    }
    private var bottom: some View {
        VStack(spacing: 0) {
            if c.position != nil {
                HStack(spacing: 14) {
                    PSeek(c: c, tint: Look.red, track: Look.track)
                    Text(c.live ? c.total : c.remaining.replacingOccurrences(of: "-", with: "")).font(.system(size: 14)).monospacedDigit().fixedSize()
                }
            }
            HStack(spacing: 24) {
                if c.live {
                    if c.canRestartLive { command("restart", "Dall’inizio", c.restart) }
                    if c.behindLive { command("skipn", "Torna alla diretta", c.goLive) }
                } else {
                    command("netflix-speed", "Velocità (\(PlayerSkinContext.label(c.rate)))") { openPanel("speed") }
                }
                if c.episodes.count > 1 { command("netflix-eps", "Episodi") { openPanel("eps") } }
                command("cc", "Audio e sottotitoli", c.tracks)
                if c.hasNext { command("skipn", "Prossimo episodio", c.next) }
            }
            .padding(.top, -6)
        }
    }
    private func command(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) { PIcon(icon, 21); Text(label).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75) }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).shadow(color: .black.opacity(0.7), radius: 3)
    }
}

/// Luminosità dello schermo, a sinistra.
@MainActor private struct Sun: View {
    let c: PlayerSkinContext
    @State private var value: Double = 1
    var body: some View {
        VStack(spacing: 10) {
            PIcon("netflix-sun", 24)
            GeometryReader { g in
                ZStack(alignment: .bottom) {
                    Look.track
                    Color.white.frame(height: g.size.height * CGFloat(value))
                }
                .frame(width: 7).clipShape(Capsule()).frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            c.hold(true)
                            change(1 - Double(v.location.y / max(g.size.height, 1)))
                        }
                        .onEnded { _ in c.hold(false) }
                )
            }
        }
        .onAppear { value = Double(UIScreen.main.brightness) }
        .accessibilityElement().accessibilityLabel("Luminosità").accessibilityValue("\(Int(value * 100)) per cento")
        .accessibilityAdjustableAction { d in change(value + (d == .increment ? 0.1 : -0.1)) }
    }
    private func change(_ v: Double) {
        value = min(max(v, 0.05), 1)
        UIScreen.main.brightness = CGFloat(value)
    }
}

/// Striscia in basso con cinque scatti.
@MainActor private struct SpeedStrip: View {
    let c: PlayerSkinContext
    let close: () -> Void
    private static let steps: [Float] = [0.5, 0.75, 1, 1.25, 1.5]
    private var index: Int { Self.steps.firstIndex { abs($0 - c.rate) < 0.01 } ?? 2 }
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            GeometryReader { g in
                let col = g.size.width * 0.74 / 5
                ZStack(alignment: .topLeading) {
                    Capsule().fill(Color(hex: 0x343434)).frame(width: col * 4, height: 7).offset(x: col / 2, y: 12)
                    Capsule().fill(.white).frame(width: col * CGFloat(index), height: 7).offset(x: col / 2, y: 12)
                    Capsule().fill(.white).frame(width: 42, height: 27).offset(x: col * (CGFloat(index) + 0.5) - 21, y: 2)
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Self.steps, id: \.self) { r in step(r).frame(width: col) }
                    }
                }
                .frame(width: col * 5, alignment: .topLeading).frame(maxWidth: .infinity)
            }
            .frame(height: 84)
            .padding(.top, 18).padding(.bottom, max(c.insets.bottom, 22))
            .background(Color(hex: 0x1d1d1d))
            .overlay(alignment: .topTrailing) { PCtl("x", "Chiudi", size: 24, action: close).padding(.top, 8).padding(.trailing, c.insets.trailing) }
        }
        .ignoresSafeArea()
    }
    private func step(_ r: Float) -> some View {
        let on = Self.steps[index] == r
        return Button { c.setRate(r); close() } label: {
            VStack(spacing: 6) {
                Text(PlayerSkinContext.label(r)).font(.system(size: 15, weight: on ? .bold : .medium))
                if r == 1 { Text("Normale").font(.system(size: 14, weight: .medium)) }
            }
            .foregroundStyle(on ? .white : Color(hex: 0x9a9a9a)).padding(.top, 38).frame(maxWidth: .infinity, minHeight: 84, alignment: .top).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

@MainActor private struct EpisodePanel: View {
    let c: PlayerSkinContext
    let close: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Episodi").font(.system(size: 18, weight: .bold))
                    Spacer()
                    PCtl("x", "Chiudi", size: 24, action: close)
                }
                .padding(.leading, 18).padding(.top, c.insets.top)
                ScrollViewReader { p in
                    ScrollView {
                        LazyVStack(spacing: 0) { ForEach(Array(c.episodes.enumerated()), id: \.offset) { i, e in row(i, e.title) } }
                            .padding(.bottom, c.insets.bottom)
                    }
                    .onAppear { p.scrollTo(c.episodeIndex, anchor: .center) }
                }
            }
            .padding(.trailing, c.insets.trailing - 8).frame(width: 370).background(Color(hex: 0x1d1d1d))
        }
        .ignoresSafeArea()
    }
    private func row(_ i: Int, _ title: String) -> some View {
        let on = i == c.episodeIndex
        return Button { close(); if !on { c.playEpisode(i) } } label: {
            HStack(spacing: 12) {
                PIcon("play", 13).opacity(on ? 1 : 0)
                Text(title).font(.system(size: 15, weight: on ? .bold : .regular)).foregroundStyle(on ? .white : Color(hex: 0xc0c0c0)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).id(i)
    }
}

/// Schermo bloccato: i tocchi non fanno niente finché non si sblocca.
private struct Locked: View {
    let open: () -> Void
    @State private var taps = 0
    @State private var shown = true
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { shown = true; taps += 1 }
                .accessibilityLabel("Schermo bloccato").accessibilityAddTraits(.isButton)
            if shown {
                Button(action: open) {
                    HStack(spacing: 9) { PIcon("netflix-lock", 21); Text("Sblocca lo schermo").font(.system(size: 15, weight: .semibold)) }
                        .foregroundStyle(.black).padding(.horizontal, 20).frame(height: 46).background(.white, in: Capsule())
                }
                .buttonStyle(PPress()).padding(.bottom, 40).transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: shown)
        .task(id: taps) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { shown = false }
        }
    }
}
