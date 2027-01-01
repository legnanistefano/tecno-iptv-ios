import SwiftUI
import UIKit
import XtreamKit

// Disney+ per iPhone. Schede: Home («Per te»), Cerca, Profilo (barra piatta a tutta larghezza).
// Pagine interne: "brand", "film", "serie", "new", "list" (La mia lista), "dl" (Download),
// "eps|<gruppo>" (puntate scaricate), "set" (Impostazioni app).

private enum Look {
    static let bg = Color(hex: 0x18171c)
    static let deep = Color(hex: 0x0b0c11)
    static let mute = Color(hex: 0xafafb9)
    static let text = Color(hex: 0xdadbdd)
    static let tile = Color(hex: 0x232429)
    static let line = Color(hex: 0x3f3e46)
    static let accent = Color(hex: 0x7bebff)
    static let teal = Color(hex: 0x036e85)
}
private enum Weight: String { case regular = "Regular", medium = "Medium", semi = "DemiBold", bold = "Bold" }
private func av(_ size: CGFloat, _ w: Weight = .medium) -> Font { .custom("AvenirNext-\(w.rawValue)", fixedSize: size) }

enum DisneyApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "disney-home"),
        PTab(id: "find", label: "Cerca", icon: "disney-find"),
        PTab(id: "me", label: "Profilo", icon: "disney-home")
    ]
    static let background = Look.bg
    static let tint = Look.accent
    static let barHeight: CGFloat = 54

    static func bar(_ s: PlatformSession) -> AnyView { AnyView(TabStrip(s: s)) }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "find": return AnyView(FindTab(s: s))
        case "me": return AnyView(MeTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(CatalogPage(s: s, name: name, source: .list(l)))
        case .genre(let g): return AnyView(CatalogPage(s: s, name: g, source: .genre(g)))
        case .page(let name): return inner(name, s)
        }
    }
    private static func inner(_ name: String, _ s: PlatformSession) -> AnyView {
        if name.hasPrefix("eps|") { return AnyView(DownloadedEpisodes(s: s, id: String(name.dropFirst(4)))) }
        switch name {
        case "film": return AnyView(CatalogPage(s: s, name: "Film", source: .movies))
        case "serie": return AnyView(CatalogPage(s: s, name: "Serie", source: .series))
        case "new": return AnyView(NewPage(s: s))
        case "list": return AnyView(MyListPage(s: s))
        case "dl": return AnyView(DownloadPage(s: s))
        case "set": return AnyView(SettingsPage(s: s))
        default: return AnyView(BrandPage(s: s))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

// MARK: - barra in basso

private struct TabStrip: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        HStack(spacing: 0) {
            ForEach(DisneyApp.tabs) { t in
                button(t).frame(maxWidth: t.id == "find" ? .infinity : 84)
            }
        }
        .frame(height: DisneyApp.barHeight)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color(hex: 0x1e1d24, 0.9)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) { Color(hex: 0x393a3f).frame(height: 1) }
    }
    private func button(_ t: PTab) -> some View {
        let on = t.id == s.tab
        return Button { s.go(t.id) } label: {
            VStack(spacing: 3) {
                if t.id == "me" {
                    Avatar(size: 24).overlay { if on { Circle().strokeBorder(.white, lineWidth: 1.5) } }
                } else { PIcon(t.icon, 23) }
                Text(t.label).font(av(11, on ? .bold : .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? .white : Look.mute).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(t.label).accessibilityAddTraits(on ? .isSelected : [])
    }
}
/// Tondo con l'iniziale di Tecno, al posto della faccia del profilo.
private struct Avatar: View {
    let size: CGFloat
    var body: some View {
        Text("T").font(av(size * 0.52, .bold)).foregroundStyle(.white).frame(width: size, height: size).background(Color(hex: 0x1c6f86), in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - testi e ordini

private enum Order {
    static let top = "In primo piano", new = "Ultimi arrivi nelle tue liste", az = "Dalla A alla Z"
    static let all = [top, new, az]
}
/// Dal voto più alto; un 10 tondo viene quasi sempre da pochissimi voti e va in fondo.
private func ranked(_ l: [PTitle]) -> [PTitle] {
    l.sorted { a, b in
        let x: Double = a.rating > 9.4 ? 5 : a.rating
        let y: Double = b.rating > 9.4 ? 5 : b.rating
        return x != y ? x > y : a.added > b.added
    }
}
private func seasonName(_ n: Int) -> String { n == 0 ? "Speciali" : "Stagione \(n)" }
private func genresText(_ g: [String]) -> String? { g.isEmpty ? nil : g.prefix(2).joined(separator: ", ") }

// MARK: - pezzi

private struct BackButton: View {
    let s: PlatformSession
    var body: some View {
        Button { s.back() } label: {
            PIcon("back", 16).padding(.trailing, 2).frame(width: 26, height: 26).background(Color(hex: 0x2f2d33), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(s.path.isEmpty ? "Torna a Tecno" : "Indietro")
    }
}
/// Trasmetti e download, in alto a destra.
private struct HeadIcons: View {
    let s: PlatformSession
    var downloads = true
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("disney-cast", "Trasmetti", size: 23) { s.castHint() }
            if downloads { PIconButton("disney-dls", "Download", size: 23) { s.push(.page("dl")) } }
        }
        .foregroundStyle(Color(hex: 0xececee))
    }
}
/// Testata delle pagine interne: titolo al centro.
private struct InnerHead: View {
    enum Icons { case all, cast, none }
    let s: PlatformSession
    var title = ""
    var icons: Icons = .all
    var body: some View {
        ZStack {
            Text(title).font(av(17, .semi)).lineLimit(1).padding(.horizontal, icons == .all ? 96 : 52).accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                BackButton(s: s)
                Spacer(minLength: 0)
                if icons != .none { HeadIcons(s: s, downloads: icons == .all) }
            }
        }
        .padding(.leading, 6).padding(.trailing, 4).frame(height: 52).background(Look.bg.ignoresSafeArea(edges: .top))
    }
}

private struct Pill<L: View>: View {
    var size: CGFloat = 14
    let action: () -> Void
    @ViewBuilder var label: () -> L
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) { label() }.font(av(size, .semi)).lineLimit(1).padding(.horizontal, 13).frame(height: 35)
                .background(Look.tile, in: Capsule()).overlay { Capsule().strokeBorder(Color(hex: 0x393a3f), lineWidth: 1) }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }
}

private struct Cover: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    /// true = prende la larghezza della colonna.
    var fill = false
    /// Posto in una classifica ufficiale.
    var number: Int?
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t).aspectRatio(ratio, contentMode: .fit).frame(width: fill ? nil : width)
                .overlay(alignment: .topLeading) {
                    if let number {
                        Text("\(number)").font(av(19, .bold)).foregroundStyle(.white).frame(minWidth: 32, minHeight: 32)
                            .background(Look.deep.opacity(0.88), in: UnevenRoundedRectangle(bottomTrailingRadius: 5))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([number.map { "Numero \($0)" }, t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", ")).pMenu(t, s)
    }
    private var ratio: CGFloat { fill ? 186.0 / 262.0 : 2.0 / 3.0 }
    /// Tre locandine e un pezzo della quarta.
    private var width: CGFloat { max((PScreen.width - 36) / 3.58, 84) }
}
private struct Line<C: View>: View {
    let title: String
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(av(15.5, .semi)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            PLine(spacing: 10, inset: 16, content: content)
        }
        .padding(.top, 20).frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct CoverLine: View {
    let s: PlatformSession
    let title: String
    let titles: [PTitle]
    /// Classifica ufficiale: con il numero sulla locandina.
    var ranked = false
    var body: some View {
        if !titles.isEmpty {
            Line(title: title) {
                ForEach(Array(titles.enumerated()), id: \.element.id) { i, t in Cover(s: s, t: t, number: ranked ? t.rank ?? i + 1 : nil) }
            }
        }
    }
}
private struct CoverGrid: View {
    let s: PlatformSession
    let titles: [PTitle]
    var inset: CGFloat = 16
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(titles) { t in Cover(s: s, t: t, fill: true) }
        }
        .padding(.horizontal, inset)
    }
}
/// Tondo bianco con il play sopra le miniature.
private struct PlayDot: View {
    var body: some View {
        PIcon("play", 11).foregroundStyle(Look.bg).padding(.leading, 1).frame(width: 26, height: 26).background(.white, in: Circle())
    }
}
private struct SeenBar: View {
    let value: Double
    var body: some View {
        PBar(value: value, tint: Look.accent, track: Color(hex: 0x393937), rounded: true).padding(.horizontal, 8).padding(.bottom, 5)
    }
}
/// Icona del download: freccia, avanzamento, telefonino con la spunta.
private struct DownloadMark: View {
    let item: DownloadItem?
    var size: CGFloat = 24
    var body: some View {
        if item?.state == .completed { PIcon("disney-done", size).foregroundStyle(Look.accent) } else { PDownloadIcon(item: item, icon: "disney-get", size: size) }
    }
}
private struct WhitePill: View {
    let text: String
    var on = true
    var body: some View {
        Text(text).font(av(16, .semi)).foregroundStyle(on ? .black : Color(hex: 0xb4b3bc)).frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? Color.white : Color(hex: 0x3a3940), in: Capsule())
    }
}

// MARK: - Home

/// File della Home, calcolate una volta sola quando arrivano i titoli.
private struct Rows {
    var heroes: [PTitle] = []
    var best: [PTitle] = []
    init() {}
    init(_ d: PlatformData) {
        // Tre film e tre serie dal voto più alto, alternati.
        let films = Array(ranked(d.movies).lazy.filter { $0.poster != nil }.prefix(3))
        let order = ranked(d.series)
        let shows = Array(order.lazy.filter { $0.poster != nil }.prefix(films.isEmpty ? 6 : 3))
        for i in 0..<max(films.count, shows.count) {
            if i < films.count { heroes.append(films[i]) }
            if i < shows.count { heroes.append(shows[i]) }
        }
        best = Array((order.isEmpty ? ranked(d.movies) : order).prefix(36))
    }
}

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    @State private var rows = Rows()
    /// Titoli simili all'ultimo guardato, se c'è.
    @State private var near: [PTitle] = []

    var body: some View {
        let res = s.resumes, official = s.hero, heroes = official.isEmpty ? rows.heroes : official
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BackButton(s: s)
                Text("Per te").font(av(25, .semi)).lineLimit(1).padding(.leading, 2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                HeadIcons(s: s)
            }
            .padding(.leading, 6).padding(.trailing, 4).frame(height: 52).background(Look.bg.ignoresSafeArea(edges: .top))
            PScroll(top: s.scrollTop) {
                chips
                // Altri titoli = carosello nuovo, dal primo; se arriva solo una locandina si resta dove si è.
                if !heroes.isEmpty { HeroCarousel(s: s, titles: heroes).id(heroes.map { PTitle.bare($0.id) }) }
                PRealRows(s: s, titleFont: av(15.5, .semi)) { x in CoverLine(s: s, title: x.title, titles: x.titles, ranked: x.ranked) }
                if !res.isEmpty { Line(title: "Continua a guardare") { ForEach(res) { r in ResumeCard(s: s, r: r) } } }
                CoverLine(s: s, title: "Consigliati per te", titles: advised(res, heroes))
                CoverLine(s: s, title: Order.new, titles: s.data.recent)
                CoverLine(s: s, title: "La mia lista", titles: s.myList)
                ForEach(s.data.genres.prefix(5)) { g in CoverLine(s: s, title: g.name, titles: Array(g.titles.prefix(20))) }
                PRealRows(s: s, part: .rest, titleFont: av(15.5, .semi)) { x in CoverLine(s: s, title: x.title, titles: x.titles, ranked: x.ranked) }
            }
        }
        .task(id: "\(s.store.version)|\(s.data.titles.count)") { rows = Rows(s.data) }
        .task(id: seed(res)?.id) { near = seed(res).map { s.data.similar(to: $0, limit: 20) } ?? [] }
    }
    private func seed(_ res: [PResume]) -> PTitle? { res.first { !$0.title.genres.isEmpty }?.title }
    private func advised(_ res: [PResume], _ heroes: [PTitle]) -> [PTitle] {
        let skip = Set(heroes.compactMap { s.own($0)?.id }).union(res.map { $0.id })
        let l = near.filter { !skip.contains($0.id) }
        return Array((l.count >= 4 ? l : rows.best.filter { !skip.contains($0.id) }).prefix(15))
    }
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Pill(action: { s.push(.page("brand")) }) { Text("Disney+") }
                if !s.data.movies.isEmpty { Pill(action: { s.push(.page("film")) }) { PIcon("disney-film", 15); Text("Film") } }
                if !s.data.series.isEmpty { Pill(action: { s.push(.page("serie")) }) { PIcon("disney-serie", 15); Text("Serie") } }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 2).padding(.bottom, 6)
    }
}

/// Immagine grande con un pezzo delle vicine ai lati: gira in tondo.
private struct HeroCarousel: View {
    let s: PlatformSession
    let titles: [PTitle]
    /// Posizione nella striscia, copie comprese (la prima vera è la 1).
    @State private var page = 1
    private static let gap: CGFloat = 12

    /// La striscia comincia con una copia dell'ultima e finisce con una copia della prima.
    private var strip: [PTitle] {
        guard titles.count > 1, let a = titles.first, let z = titles.last else { return titles }
        return [z] + titles + [a]
    }
    var body: some View {
        let card: CGFloat = PScreen.width * 0.874
        let height: CGFloat = card * 930 / 693
        let list = strip
        PeekPager(count: titles.count, step: card + Self.gap, page: $page, strip: AnyView(
            HStack(spacing: Self.gap) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, t in
                    HeroCard(s: s, t: t, on: list.count == 1 || i == page).frame(width: card, height: height)
                }
            }
            .padding(.horizontal, Self.gap / 2)
        ))
        .frame(height: height)
    }
}
private struct HeroCard: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let on: Bool
    var body: some View {
        Button { s.show(t) } label: {
            GeometryReader { g in
                PImage(url: t.poster, size: "w780") { PTone.color(t.name) }
                    .overlay(alignment: .bottom) {
                        LinearGradient(stops: [.init(color: Look.deep.opacity(0), location: 0), .init(color: Look.deep.opacity(0.82), location: 0.62), .init(color: Look.deep, location: 0.92)],
                                       startPoint: .top, endPoint: .bottom).frame(height: g.size.height * 0.58)
                    }
                    .overlay(alignment: .bottom) { words(g.size) }
                    .overlay { Look.deep.opacity(on ? 0 : 0.55).animation(.easeOut(duration: 0.25), value: on) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain).accessibilityLabel(PFmt.join([t.name, t.real?.says], ", ")).accessibilityHidden(!on).pMenu(t, s)
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
    /// Il bianco va detto qui: dentro UIHostingConfiguration non arriva il colore della pagina.
    private func words(_ size: CGSize) -> some View {
        VStack(spacing: 8) {
            if let w = PText.clean(t.real?.says) { Text(w).font(av(14, .semi)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 8) }
            Text(t.name).font(av(30, .bold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.6), radius: 5).padding(.horizontal, size.width * 0.08)
            Text(PFmt.join([t.year, genresText(t.genres) ?? t.kindLabel], " • ")).font(av(14)).foregroundStyle(Color(hex: 0xd5d5da))
                .lineLimit(1).padding(.horizontal, 8)
        }
        .padding(.bottom, size.height * 0.07)
    }
}

/// Scorrimento a pagine più strette dello schermo: con SwiftUI di iOS 16 non si può fare, qui c'è UIScrollView.
private struct PeekPager: UIViewRepresentable {
    /// Pagine vere, senza le due copie.
    let count: Int
    let step: CGFloat
    @Binding var page: Int
    let strip: AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> PagerView {
        let v = PagerView(step: step, cells: count > 1 ? count + 2 : count, start: count > 1 ? 1 : 0)
        v.scroll.delegate = context.coordinator
        v.embed(config.makeContentView())
        return v
    }
    func updateUIView(_ v: PagerView, context: Context) {
        context.coordinator.parent = self
        v.resize(step, page: count > 1 ? page : 0)
        v.content?.configuration = config
    }
    private var config: UIContentConfiguration { UIHostingConfiguration { strip }.margins(.all, 0) }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: PeekPager
        init(_ p: PeekPager) { parent = p }
        private func index(_ v: UIScrollView) -> Int { Int((v.contentOffset.x / max(parent.step, 1)).rounded()) }
        func scrollViewDidScroll(_ v: UIScrollView) {
            let i = index(v)
            if parent.count > 1, i != parent.page { parent.page = i }
        }
        func scrollViewDidEndDecelerating(_ v: UIScrollView) { settle(v) }
        func scrollViewDidEndDragging(_ v: UIScrollView, willDecelerate: Bool) { if !willDecelerate { settle(v) } }
        /// Arrivati su una copia, si salta senza farsi vedere sull'immagine vera.
        private func settle(_ v: UIScrollView) {
            guard parent.count > 1 else { return }
            let i = index(v)
            if i < 1 { v.contentOffset.x = parent.step * CGFloat(parent.count) } else if i > parent.count { v.contentOffset.x = parent.step }
        }
    }
}
private final class PagerView: UIView {
    let scroll = UIScrollView()
    private(set) var content: (UIView & UIContentView)?
    private var step: CGFloat
    private let cells: Int
    private var start: Int
    private var placed = false

    init(step: CGFloat, cells: Int, start: Int) {
        self.step = step; self.cells = cells; self.start = start
        super.init(frame: .zero)
        clipsToBounds = true
        scroll.isPagingEnabled = true
        scroll.clipsToBounds = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.scrollsToTop = false
        scroll.contentInsetAdjustmentBehavior = .never
        addSubview(scroll)
        // Si può trascinare anche dalle fette ai lati, fuori dalla pagina.
        addGestureRecognizer(scroll.panGestureRecognizer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("non usato") }

    func embed(_ v: UIView & UIContentView) {
        content = v
        v.backgroundColor = .clear
        scroll.addSubview(v)
        setNeedsLayout()
    }
    /// Telefono girato: la pagina cambia misura e si resta sulla stessa immagine.
    func resize(_ s: CGFloat, page: Int) {
        guard abs(s - step) > 0.5 else { return }
        step = s; start = page; placed = false
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let page = CGRect(x: (bounds.width - step) / 2, y: 0, width: step, height: bounds.height)
        let whole = CGRect(x: 0, y: 0, width: step * CGFloat(cells), height: bounds.height)
        if scroll.frame != page { scroll.frame = page }
        if scroll.contentSize != whole.size { scroll.contentSize = whole.size }
        if content?.frame != whole { content?.frame = whole }
        if !placed {
            placed = true
            scroll.contentOffset = CGPoint(x: step * CGFloat(start), y: 0)
        }
    }
}

private struct ResumeCard: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    var body: some View {
        Button { s.play(r) } label: {
            VStack(alignment: .leading, spacing: 0) {
                PArt(title: r.title, shape: .wide, showName: false).overlay { PlayDot() }.overlay(alignment: .bottom) { SeenBar(value: r.fraction) }
                    .frame(width: 206, height: 116).clipShape(RoundedRectangle(cornerRadius: 5))
                Text(r.title.name).font(av(14, .semi)).lineLimit(1).padding(.top, 7)
                Text(PFmt.join([r.episodeLabel, r.leftLabel], ", ")).font(av(13)).foregroundStyle(Look.mute).lineLimit(1).padding(.top, 1)
            }
            .frame(width: 206, alignment: .leading)
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join(["Riprendi \(r.title.name)", r.episodeLabel, r.leftLabel], ", ")).pMenu(r.title, s, resume: r)
    }
}

// MARK: - pagine interne

/// Film, Serie e raccolte: tre locandine per riga, con il filtro a pillola.
private struct CatalogPage: View {
    enum Source { case movies, series, genre(String), list([PTitle]) }
    @ObservedObject var s: PlatformSession
    let name: String
    let source: Source
    @State private var filter = Order.top
    @State private var titles: [PTitle] = []
    @State private var ready = false

    private var options: [String] {
        if case .series = source { return Order.all + s.data.genres.map { $0.name } }
        return Order.all
    }
    var body: some View {
        VStack(spacing: 0) {
            InnerHead(s: s, title: name)
            PScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Pill(size: 15, action: { s.choose("Mostra", options, selected: filter, tint: Look.accent, background: Look.tile) { filter = $0 } }) {
                        Text(filter); PIcon("drop", 15)
                    }
                    .accessibilityLabel("Ordina e filtra: \(filter)").padding(.horizontal, 16).padding(.bottom, 13)
                    if ready, titles.isEmpty { PEmpty(title: "Nessun titolo") }
                    CoverGrid(s: s, titles: titles)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(filter)     // un altro filtro riparte dall'alto
        }
        .task(id: "\(filter)|\(s.store.version)|\(s.data.titles.count)") { titles = shown(); ready = true }
    }
    private func shown() -> [PTitle] {
        let base: [PTitle]
        switch source {
        case .movies: base = s.data.movies
        case .series: base = s.data.series
        case .genre(let g): base = s.data.titles(in: g)
        case .list(let l): base = l
        }
        switch filter {
        case Order.top: return ranked(base)
        case Order.new: return base.sorted { $0.added > $1.added }
        case Order.az: return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        default: return base.filter { $0.genres.contains(filter) }
        }
    }
}

/// Novità: prima le sezioni ufficiali, poi gli arrivi nelle liste dell'utente.
private struct NewPage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            InnerHead(s: s, title: "Novità")
            PScroll {
                PRealRows(s: s, titleFont: av(15.5, .semi)) { x in CoverLine(s: s, title: x.title, titles: x.titles, ranked: x.ranked) }
                CoverLine(s: s, title: Order.new, titles: s.data.recent)
            }
        }
    }
}

/// Il pulsante «Disney+»: tutto il catalogo, una fila sotto l'altra.
private struct BrandPage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            InnerHead(s: s)
            PScroll {
                Text("Disney+").font(av(28, .semi)).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                CoverLine(s: s, title: s.data.ranked ? "I più votati nelle tue liste" : Order.top, titles: s.data.top10)
                CoverLine(s: s, title: "Film", titles: Array(s.data.movies.prefix(20)))
                CoverLine(s: s, title: "Serie", titles: Array(s.data.series.prefix(20)))
                ForEach(s.data.genres.prefix(4)) { g in CoverLine(s: s, title: g.name, titles: Array(g.titles.prefix(20))) }
            }
        }
    }
}

private struct MyListPage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let l = s.myList
        VStack(spacing: 0) {
            InnerHead(s: s, title: "La mia lista")
            PScroll {
                if l.isEmpty { PEmpty(title: "La lista è vuota", text: "Apri un titolo e tocca il più.") } else { CoverGrid(s: s, titles: l).padding(.top, 4) }
            }
        }
    }
}

// MARK: - Download

private struct DownloadPage: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    @State private var picked: Set<String> = []

    var body: some View {
        let l = s.downloadGroups
        VStack(spacing: 0) {
            InnerHead(s: s, title: "Download", icons: .cast)
            PScroll {
                if l.isEmpty { PEmpty(title: "Nessun download", text: "Apri un titolo e tocca la freccia in giù.") } else {
                    HStack {
                        Text(summary(l)).foregroundStyle(Look.mute)
                        Spacer()
                        Button { editing.toggle(); picked = [] } label: {
                            Text(editing ? "Fine" : "Modifica").font(av(15, .semi)).foregroundStyle(Look.accent).frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                        }
                    }
                    .font(av(14)).padding(.horizontal, 16)
                    LazyVStack(spacing: 0) { ForEach(l) { g in row(g) } }
                    if editing { remove(l) }
                }
            }
        }
    }
    private func summary(_ l: [PDownloadGroup]) -> String {
        let bytes = l.reduce(Int64(0)) { $0 + $1.bytes }
        return PFmt.join([l.count == 1 ? "1 titolo" : "\(l.count) titoli", s.downloads.formatBytes(bytes)], ", ")
    }
    private func remove(_ l: [PDownloadGroup]) -> some View {
        let sel = l.filter { picked.contains($0.id) }
        return Button {
            s.askDelete(sel.flatMap { g in g.items.map { $0.item } }, name: PFmt.join(sel.map { $0.title.name }, ", "))
        } label: { WhitePill(text: sel.isEmpty ? "Rimuovi" : "Rimuovi (\(sel.count))", on: !sel.isEmpty) }
            .buttonStyle(PPress()).disabled(sel.isEmpty).padding(16)
    }
    private func row(_ g: PDownloadGroup) -> some View {
        let on = picked.contains(g.id)
        return HStack(spacing: 0) {
            Button { open(g) } label: {
                HStack(spacing: 13) {
                    PArt(title: g.title, shape: .wide, showName: false).overlay { if g.season == nil, !editing { PlayDot() } }
                        .frame(width: 135, height: 76).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.title.name).font(av(15.5, .semi)).lineLimit(2)
                        Text(g.season.map { "\(seasonName($0)), \(PFmt.episodes(g.items.count))" } ?? g.items.first?.stateLabel ?? "").font(av(13)).foregroundStyle(Look.mute)
                        Text(s.downloads.formatBytes(g.bytes)).font(av(13)).foregroundStyle(Look.mute)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if editing { tick(on) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98)).accessibilityAddTraits(editing && on ? .isSelected : [])
            if !editing {
                Button { mark(g) } label: { DownloadMark(item: pending(g) ?? g.items.first?.item).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(pending(g) ?? g.items.first?.item)), \(g.title.name)")
            }
        }
        .padding(.leading, 16).padding(.trailing, 5).padding(.vertical, 8)
    }
    private func tick(_ on: Bool) -> some View {
        PIcon("check", 15).foregroundStyle(Look.bg).opacity(on ? 1 : 0).frame(width: 24, height: 24)
            .background(on ? Color.white : Color.clear, in: Circle()).overlay { Circle().strokeBorder(on ? Color.white : Look.mute, lineWidth: 1.5) }
            .frame(width: 44, height: 44)
    }
    /// Il primo download del gruppo non ancora finito.
    private func pending(_ g: PDownloadGroup) -> DownloadItem? { g.items.first { $0.item.state != .completed }?.item }
    private func open(_ g: PDownloadGroup) {
        if editing {
            if picked.contains(g.id) { picked.remove(g.id) } else { picked.insert(g.id) }
        } else if g.season != nil {
            s.push(.page("eps|\(g.id)"))
        } else if let d = g.items.first { s.play(d, of: g.title) }
    }
    private func mark(_ g: PDownloadGroup) {
        if g.season == nil { s.toggleDownload(g.title) }
        else if pending(g) == nil { s.askDelete(g.items.map { $0.item }, name: "\(g.title.name), \(seasonName(g.season ?? 1))") }
        else { s.push(.page("eps|\(g.id)")) }
    }
}

/// Le puntate scaricate di una stagione: partono anche senza rete.
private struct DownloadedEpisodes: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        let g = s.downloadGroups.first { $0.id == id }
        VStack(spacing: 0) {
            InnerHead(s: s, title: g?.title.name ?? "Download", icons: .cast)
            PScroll {
                if let g {
                    if let n = g.season { Text(seasonName(n)).font(av(15)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 21) }
                    LazyVStack(spacing: 0) { ForEach(g.items) { d in row(d, g.title) } }
                } else { PEmpty(title: "Nessun episodio scaricato") }
            }
        }
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        HStack(spacing: 0) {
            Button { s.play(d, of: t) } label: {
                HStack(spacing: 13) {
                    PImage(url: d.ref?.image ?? t.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) }.overlay { PlayDot() }
                        .frame(width: 135, height: 76).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(d.ref.map { PFmt.join(["\($0.number).", $0.name], " ") } ?? t.name).font(av(15.5, .semi)).lineLimit(2)
                        Text(PFmt.join([d.stateLabel, s.downloads.formatBytes(d.item.receivedBytes)], ", ")).font(av(13)).foregroundStyle(Look.mute)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98))
            Button { change(d) } label: { DownloadMark(item: d.item).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(d.item)), \(d.item.title)")
        }
        .padding(.leading, 21).padding(.trailing, 9).padding(.vertical, 8)
        .contextMenu { Button(role: .destructive) { s.askDelete([d.item], name: d.item.title) } label: { Label("Rimuovi download", systemImage: "trash") } }
    }
    private func change(_ d: PDownload) {
        switch d.item.state {
        case .completed: s.askDelete([d.item], name: d.item.title)
        case .paused, .failed: s.downloads.resume(id: d.id); s.say("Download ripreso")
        case .downloading, .queued: s.downloads.pause(id: d.id); s.say("Download in pausa")
        }
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @State private var covers: [Cell] = []
    @FocusState private var focus: Bool
    /// Una raccolta (genere) con l'immagine di un suo titolo.
    private struct Cell: Identifiable {
        let name: String
        let title: PTitle
        var id: String { name }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) { BackButton(s: s); field }
                .padding(.leading, 6).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 8).background(Look.bg.ignoresSafeArea(edges: .top))
            PScroll(top: s.scrollTop) {
                if PText.key(q).trimmingCharacters(in: .whitespaces).isEmpty { explore } else { results }
            }
        }
        .task(id: "\(s.store.version)|\(s.data.titles.count)") { covers = cells() }
        .onChange(of: s.scrollTop) { _ in if s.tab == "find" { q = "" } }
    }
    private var field: some View {
        HStack(spacing: 8) {
            PIcon("disney-find", 17)
            TextField("", text: $q, prompt: Text("Titolo, attore o genere").foregroundColor(Color(hex: 0x5f5e69)))
                .font(av(16)).foregroundStyle(Look.bg).tint(Look.teal).focused($focus).submitLabel(.search)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !q.isEmpty { PIconButton("x", "Cancella il testo", size: 17) { q = ""; focus = true } }
        }
        .foregroundStyle(Color(hex: 0x4b4a55)).padding(.leading, 12).padding(.trailing, 4).frame(height: 44)
        .background(Color(hex: 0xe9e9ef), in: RoundedRectangle(cornerRadius: 4))
        .overlay { if focus { RoundedRectangle(cornerRadius: 4).stroke(Look.accent, lineWidth: 2) } }
        .contentShape(Rectangle()).onTapGesture { focus = true }
    }
    private func cells() -> [Cell] {
        var used = Set<String>()
        return s.data.genres.compactMap { g in
            guard let t = g.titles.first(where: { !used.contains($0.id) && $0.poster != nil }) ?? g.titles.first else { return nil }
            used.insert(t.id)
            return Cell(name: g.name, title: t)
        }
    }

    private var explore: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Esplora").font(av(27, .semi)).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                tile("disney-star", "Novità", "new")
                if !s.data.movies.isEmpty { tile("disney-film", "Film", "film") }
                if !s.data.series.isEmpty { tile("disney-serie", "Serie", "serie") }
            }
            .padding(.horizontal, 16).padding(.bottom, 14)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(covers) { c in collection(c) }
            }
            .padding(.horizontal, 16)
        }
    }
    private func tile(_ icon: String, _ label: String, _ page: String) -> some View {
        Button { s.push(.page(page)) } label: {
            VStack(spacing: 9) { PIcon(icon, 22); Text(label).font(av(14)) }
                .frame(maxWidth: .infinity, minHeight: 88).background(Look.tile, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(PPress())
    }
    private func collection(_ c: Cell) -> some View {
        Button { s.push(.genre(c.name)) } label: {
            PArt(title: c.title, showName: false, size: "w500")
                .overlay { LinearGradient(colors: [Look.deep.opacity(0), Look.deep.opacity(0.92)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: UnitPoint(x: 0.5, y: 0.85)) }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 5) {
                        Text(c.name).font(av(21, .bold)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.75)
                        Text("RACCOLTA").font(av(11)).tracking(2.4).foregroundStyle(Look.text)
                    }
                    .padding(.horizontal, 8).padding(.bottom, 20)
                }
                .aspectRatio(167 / 232, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(PPress()).accessibilityLabel("Raccolta \(c.name)")
    }
    /// Prima i titoli dell'utente, poi quelli ufficiali che non ha.
    private var found: [PTitle] {
        let l = s.data.search(q)
        return l + s.official(q, besides: Set(l.map { $0.id }))
    }
    @ViewBuilder private var results: some View {
        let l = found
        if l.isEmpty {
            PEmpty(title: "Nessun risultato per «\(q.trimmingCharacters(in: .whitespaces))»", text: "Prova con una parola sola, il nome di un attore o un genere.")
        } else { CoverGrid(s: s, titles: l).padding(.top, 2) }
    }
}

// MARK: - Profilo e impostazioni

private struct SettingRow<E: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder var end: () -> E
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label).font(av(15.5, .semi)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                end()
            }
            .frame(minHeight: 56).overlay(alignment: .bottom) { Color(hex: 0x33323a).frame(height: 1) }.contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99)).padding(.horizontal, 20)
    }
}

private struct MeTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            InnerHead(s: s)
            PScroll(top: s.scrollTop) {
                VStack(spacing: 10) {
                    Avatar(size: 76).padding(4.5).overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                    Text("Tecno").font(av(14, .bold))
                }
                .padding(.top, 10).padding(.bottom, 24)
                row("La mia lista") { s.push(.page("list")) }
                row("Download") { s.push(.page("dl")) }
                row("Impostazioni app") { s.push(.page("set")) }
                row("Impostazioni di Tecno") { s.openSettings() }
                row("Torna a Tecno") { s.exit() }
            }
        }
    }
    private func row(_ label: String, _ action: @escaping () -> Void) -> some View {
        SettingRow(label: label, action: action) { PIcon("next", 18).foregroundStyle(Look.mute) }
    }
}

private struct SettingsPage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject private var downloads = DownloadManager.shared
    /// Capienza e spazio libero dell'iPhone.
    @State private var total: Int64 = 0
    @State private var free: Int64 = 0

    var body: some View {
        let items = s.downloadGroups.flatMap { g in g.items.map { $0.item } }
        VStack(spacing: 0) {
            InnerHead(s: s, title: "Impostazioni app", icons: .none)
            PScroll {
                Text("DOWNLOAD").font(av(11.5)).tracking(1.2).foregroundStyle(Color(hex: 0xcfcfd5)).padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).background(Color(hex: 0x29282d))
                SettingRow(label: "Scarica solo con il Wi-Fi", action: { downloads.wifiOnly.toggle() }) { knob(downloads.wifiOnly) }
                    .accessibilityValue(downloads.wifiOnly ? "Attivo" : "Spento")
                SettingRow(label: "Elimina tutti i download", action: { s.askDelete(items, name: "Tutti i download di Disney+") }) { PIcon("disney-bin", 18) }
                    .disabled(items.isEmpty).opacity(items.isEmpty ? 0.5 : 1)
                if total > 0 { memory(items.reduce(Int64(0)) { $0 + max($1.receivedBytes, 0) }) }
            }
        }
        .task(id: items.count) { measure() }
    }
    private func measure() {
        free = downloads.freeBytes() ?? 0
        let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey])
        total = Int64(v?.volumeTotalCapacity ?? 0)
    }
    private func knob(_ on: Bool) -> some View {
        Capsule().fill(on ? Look.teal : Color(hex: 0x45444d)).frame(width: 44, height: 18)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(on ? Color.white : Color(hex: 0xd8d7dc)).frame(width: 26, height: 26).padding(.horizontal, -2)
            }
            .animation(.easeOut(duration: 0.2), value: on)
    }
    private func memory(_ mine: Int64) -> some View {
        let used = max(total - free - mine, 0)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Memoria dell’iPhone").font(av(15.5, .semi))
            GeometryReader { g in
                HStack(spacing: 0) {
                    Color.white.frame(width: g.size.width * CGFloat(Double(used) / Double(total)))
                    Look.teal.frame(width: g.size.width * CGFloat(Double(mine) / Double(total)))
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 20).background(Color(hex: 0x454253)).padding(.top, 9).padding(.bottom, 10).accessibilityHidden(true)
            legend(.white, "Usati", used)
            legend(Look.teal, "Disney+", mine)
            legend(Color(hex: 0x454253), "Liberi", free)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func legend(_ c: Color, _ label: String, _ n: Int64) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 12, height: 12)
            Text("\(label): \(downloads.formatBytes(n))").font(av(13))
        }
        .frame(minHeight: 24)
    }
}

// MARK: - scheda del titolo

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var tab = ""
    /// Scesi oltre il titolo: in alto compare la fascia con il nome.
    @State private var down = false
    @State private var similar: [PTitle] = []

    private var t: PTitle { m.title }
    private var current: String { tab.isEmpty ? (t.isSeries ? "ep" : "sim") : tab }

    var body: some View {
        let w = PScreen.width
        let art: CGFloat = min(w * 462 / 641, 340)
        let edge: CGFloat = art - w * 0.205 + 14
        ZStack(alignment: .top) {
            PScroll(offset: Binding(get: { down ? edge + 1 : 0 }, set: { v in if (v > edge) != down { down = v > edge } })) {
                PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
                    .frame(height: art)
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.52), .init(color: .clear, location: 0.98)], startPoint: .top, endPoint: .bottom) }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 13, topTrailingRadius: 13))
                    .padding(.top, 2).padding(.bottom, -w * 0.205)
                Text(t.name).font(av(34, .bold)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.6), radius: 5).padding(.horizontal, 16).frame(minHeight: 52, alignment: .bottom)
                    .accessibilityAddTraits(.isHeader)
                facts
                VStack(alignment: .leading, spacing: 0) { main }.padding(.horizontal, 21).padding(.top, 12)
                tabs
                content.padding(.top, 6)
            }
            // Sotto l'orologio resta il colore di fondo, anche mentre l'immagine scorre.
            Color.clear.frame(height: 0).background(Look.bg.ignoresSafeArea(edges: .top))
            head
        }
        .task {
            similar = like(t.genres)
            await m.load(app: s.app)
            if !t.isSeries { similar = like(m.genres) }
        }
    }
    /// I film dell'elenco non hanno il genere: arriva solo con la scheda. Senza, si propongono altri film.
    private func like(_ genres: [String]) -> [PTitle] {
        if t.isSeries { return s.data.similar(to: t, limit: 18) }
        let l = genres.isEmpty ? [] : s.data.titles(inAny: genres).filter { $0 != t }
        return Array((l.isEmpty ? s.data.movies.filter { $0 != t } : l).prefix(18))
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text(t.name).font(av(17, .semi)).lineLimit(1).padding(.leading, 21).padding(.trailing, 8).opacity(down ? 1 : 0).accessibilityHidden(true)
            Spacer(minLength: 0)
            PShare(title: t) { PIcon("disney-up", 23).frame(width: 46, height: 46).contentShape(Rectangle()) }.accessibilityLabel("Condividi")
            Button { s.back() } label: {
                PIcon("x", 15).frame(width: 28, height: 28).background(down ? Color(hex: 0x2f2d33) : Color(hex: 0x18171c, 0.86), in: Circle())
                    .frame(width: 46, height: 46).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Chiudi")
        }
        .shadow(color: .black.opacity(down ? 0 : 0.55), radius: 3)
        .padding(.trailing, 7).frame(height: 60)
        .background {
            Look.bg.overlay(alignment: .bottom) { Look.line.frame(height: 1) }.opacity(down ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.18), value: down)
    }

    private var facts: some View {
        let length: String? = t.isSeries ? (m.seasons.isEmpty ? nil : PFmt.seasons(m.seasons.count)) : m.minutes.map { PFmt.minutes($0) }
        return VStack(spacing: 5) {
            if let v = PFmt.rating(m.rating) {
                Text("Voto \(v)").font(av(11, .bold)).padding(.horizontal, 5).frame(height: 18).background(Color(hex: 0x2d2e33), in: RoundedRectangle(cornerRadius: 3))
            }
            Text(PFmt.join([m.year, length, genresText(m.genres)], "  •  ")).font(av(13.5)).foregroundStyle(Look.text).multilineTextAlignment(.center)
        }
        .padding(.top, 17).padding(.horizontal, 16)
    }

    @ViewBuilder private var main: some View {
        let r = s.resume(of: t)
        Button { s.play(t) } label: {
            HStack(spacing: 11) { PIcon("play", 18); Text(playLabel(r)).font(av(16, .semi)).tracking(1.6) }
                .foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 44).background(.white, in: Capsule())
        }
        .buttonStyle(PPress(scale: 0.98))
        if let r, r.fraction > 0 {
            HStack(spacing: 10) {
                PBar(value: r.fraction, tint: Look.accent, track: Color(hex: 0x393937), rounded: true)
                Text(PFmt.capital(r.leftLabel)).font(av(13)).foregroundStyle(Look.mute).fixedSize()
            }
            .padding(.top, 10)
        }
        actions
        if let p = m.plot { PPlot(text: p, lines: 6, font: av(17, .regular), color: Look.text) }
        if !t.isSeries { PLoadState(model: m, app: s.app) }
    }
    private func playLabel(_ r: PResume?) -> String {
        guard let r else { return "RIPRODUCI" }
        let verb = r.fraction > 0 || !t.isSeries ? "RIPRENDI" : "RIPRODUCI"
        return PFmt.join([verb, r.episodeLabel], " ")
    }
    private var actions: some View {
        HStack(spacing: PScreen.width < 351 ? 2 : 14) {
            if !t.isSeries, let u = m.trailer { Link(destination: u) { act("TRAILER") { PIcon("disney-trailer", 25) } } }
            Button { s.toggleList(t) } label: { act("LA MIA LISTA") { PIcon(s.inList(t) ? "check" : "plus", 25) } }
                .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
            if !t.isSeries {
                Button { s.toggleDownload(t) } label: { act(movieLabel) { DownloadMark(item: s.download(t.id), size: 25) } }
            }
        }
        .buttonStyle(PPress()).frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 14)
    }
    private var movieLabel: String { s.download(t.id).map { PDownload(item: $0, ref: nil).stateLabel.uppercased() } ?? "SCARICA" }
    private func act<I: View>(_ label: String, @ViewBuilder _ icon: () -> I) -> some View {
        VStack(spacing: 6) {
            icon().foregroundStyle(.white)
            Text(label).font(av(11)).tracking(1.1).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Look.text)
        }
        .frame(minWidth: 88, minHeight: 58).contentShape(Rectangle())
    }

    // MARK: linguette

    private var tabs: some View {
        HStack(spacing: 17) {
            if t.isSeries { pick("ep", "EPISODI") }
            pick("sim", "SUGGERITI")
            pick("det", "DETTAGLI")
            Spacer(minLength: 0)
        }
        .background(alignment: .bottom) { Look.line.frame(height: 1) }
        .padding(.horizontal, 21).padding(.top, 26)
    }
    private func pick(_ id: String, _ label: String) -> some View {
        let on = id == current
        return Button { tab = id } label: {
            Text(label).font(av(PScreen.width < 351 ? 14 : 15.5, on ? .semi : .regular)).tracking(1.6).lineLimit(1).fixedSize()
                .foregroundStyle(on ? .white : Color(hex: 0xcfcfd5)).frame(minHeight: 44)
                .overlay(alignment: .bottom) { if on { Color.white.frame(height: 3) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private var content: some View {
        switch current {
        case "ep": episodes
        case "det": details
        default:
            if similar.isEmpty { PEmpty(title: "Nessun titolo simile") } else { CoverGrid(s: s, titles: similar, inset: 21).padding(.top, 8) }
        }
    }
    private var episodes: some View {
        VStack(spacing: 0) {
            PLoadState(model: m, app: s.app)
            if let x = m.seasons.first(where: { $0.number == m.season }) { seasonLine(x) }
            LazyVStack(spacing: 0) { ForEach(m.episodes) { e in EpisodeRow(s: s, m: m, e: e) } }
        }
    }
    private func seasonLine(_ x: PSeason) -> some View {
        let state = s.seasonState(x)
        return HStack(spacing: 8) {
            if m.seasons.count > 1 {
                Button { s.chooseSeason(m, tint: Look.accent, background: Look.tile) } label: {
                    HStack(spacing: 8) { Text(x.label); PIcon("drop", 17) }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Scegli la stagione")
            } else { Text(x.label) }
            Spacer(minLength: 0)
            Button { s.toggleSeason(x, of: t) } label: {
                HStack(spacing: 8) {
                    Text(state == .done ? "Scaricata" : state == .busy ? "In download" : "Scarica tutto")
                    PIcon(state == .done ? "disney-done" : "disney-get", 17)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .font(av(15)).buttonStyle(PPress()).padding(.horizontal, 21).frame(minHeight: 44)
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if t.isSeries { PLoadState(model: m, app: s.app) }
            if t.isSeries { field("Stagioni", m.seasons.isEmpty ? nil : "\(m.seasons.count)") } else { field("Durata", m.minutes.map { PFmt.minutes($0) }) }
            field("Anno", m.year)
            field("Genere", m.genres.isEmpty ? nil : m.genres.joined(separator: ", "))
            field("Voto", PFmt.rating(m.rating).map { "\($0) su 10" })
            field("Regia", m.director)
            field("Con", m.cast)
        }
        .padding(.horizontal, 21).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func field(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(av(13)).foregroundStyle(Look.mute)
                Text(value).font(av(15, .regular))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct EpisodeRow: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    let e: PEpisode
    var body: some View {
        let t = m.title, done = s.progress(e), narrow = PScreen.width < 351
        let w: CGFloat = narrow ? 112 : 135
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 0) {
                Button { s.play(e, of: t) } label: {
                    HStack(spacing: narrow ? 10 : 13) {
                        PImage(url: e.image ?? m.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) }
                            .overlay { PlayDot() }.overlay(alignment: .bottom) { if done > 0 { SeenBar(value: done) } }
                            .frame(width: w, height: w * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.1), lineWidth: 1) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(e.number). \(e.name)").font(av(15.5, .semi)).lineLimit(narrow ? 3 : 1)
                            if let n = length { Text(n).font(av(13)).foregroundStyle(Look.mute) }
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.98)).accessibilityLabel("Riproduci l’episodio \(e.number), \(e.name)")
                Button { s.toggleDownload(e, of: t) } label: { DownloadMark(item: s.download(e.key)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(s.download(e.key))), episodio \(e.number)")
            }
            if let p = e.plot { PPlot(text: p, lines: 4, font: av(15, .regular), color: Color(hex: 0xe6e6ea)).padding(.trailing, 12) }
        }
        .padding(.leading, 21).padding(.trailing, 9).padding(.top, 8).padding(.bottom, 12)
    }
    private var length: String? {
        if let n = s.minutesLeft(e) { return "restano \(n) min" }
        return e.minutes.map { "\($0) min" }
    }
}

// MARK: - lettore

@MainActor private struct Controls: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c, top: { top }, middle: { PCenter(c: c, spacing: 58) }, bottom: { bottom })
    }
    private var top: some View {
        HStack(spacing: 4) {
            PCtl("x", "Chiudi il lettore", action: c.close)
            PCtl("pip", "Finestra piccola", action: c.pip)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).font(av(17, .semi)).lineLimit(1)
                if let d = c.detail { Text(d).font(av(13)).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
            PCtl("cc", "Audio e sottotitoli", action: c.tracks)
            if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(av(15, .bold)) } }
            PMore(c: c) { PIcon("dots", 24) }
        }
    }
    private var bottom: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Spacer(minLength: 0)
                if c.live, c.behindLive { command("Torna alla diretta", "skipn", c.goLive) }
                if !c.live || c.canRestartLive { command("Riavvia", "restart", c.restart) }
                if c.hasNext { command("Prossimo episodio", "skipn", c.next) }
            }
            if c.position != nil {
                HStack(spacing: 14) {
                    Text(c.elapsed).fixedSize()
                    PSeek(c: c, tint: Look.accent)
                    Text(c.live ? c.total : c.remaining).fixedSize()
                }
                .font(av(14)).monospacedDigit()
            }
        }
    }
    private func command(_ text: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { PIcon(icon, 20); Text(text).font(av(15, .semi)).lineLimit(1) }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).shadow(color: .black.opacity(0.7), radius: 3)
    }
}
