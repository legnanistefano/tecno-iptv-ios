import SwiftUI
import XtreamKit

// Pagina comune delle piattaforme senza un disegno loro (HBO Max, DAZN, Infinity+, Crunchyroll, MUBI,
// La7, Pluto TV, Rakuten TV, Samsung TV Plus) e di quelle che nelle liste dell'utente non hanno titoli.
// Cambiano i colori; struttura e contenuti arrivano dalle fonti ufficiali e dalle liste.

private struct Theme {
    var back: UInt32 = 0x0b0d12
    var tint: UInt32 = 0x3f7cff
    /// Testo sopra il colore della piattaforma.
    var ink = Color.white

    static func of(_ id: PlatformID?) -> Theme {
        switch id {
        case .hbomax?: return Theme(back: 0x07040f, tint: 0x7a5cff)
        case .dazn?: return Theme(back: 0x0c161c, tint: 0xf7ff1a, ink: .black)
        case .infinity?: return Theme(back: 0x0a0c1c, tint: 0x2a6bff)
        case .crunchyroll?: return Theme(back: 0x000000, tint: 0xf47521, ink: .black)
        case .mubi?: return Theme(back: 0x0d0d0d, tint: 0x3d5cff)
        case .la7?: return Theme(back: 0x0a1120, tint: 0x2b86d9)
        case .pluto?: return Theme(back: 0x0d0d19, tint: 0xfff200, ink: .black)
        case .rakuten?: return Theme(back: 0x101010, tint: 0xe0003c)
        case .samsung?: return Theme(back: 0x0a1026, tint: 0x4a84ff)
        case .netflix?: return Theme(back: 0x000000, tint: 0xe50914)
        case .prime?: return Theme(back: 0x0f171e, tint: 0x1a98ff)
        case .disney?: return Theme(back: 0x0d1020, tint: 0x0f79af)
        case .sky?: return Theme(back: 0x000b26, tint: 0x2f6bff)
        case .apple?: return Theme(back: 0x000000, tint: 0xffffff, ink: .black)
        case .paramount?: return Theme(back: 0x020a1f, tint: 0x0064ff)
        case .discovery?: return Theme(back: 0x050d1c, tint: 0x2a6bff)
        case .mediaset?: return Theme(back: 0x0a0f1e, tint: 0x2f6bff)
        case .rai?: return Theme(back: 0x0a1420, tint: 0x2f7fd6)
        case .tim?: return Theme(back: 0x001135, tint: 0x00b5e2, ink: .black)
        case nil: return Theme()
        }
    }
}

enum NewsApp: PlatformApp {
    /// La sessione si registra prima del primo disegno: da lei si sa di quale piattaforma è la pagina.
    private static var session: PlatformSession? { PlatformStore.shared.session }
    private static var theme: Theme { .of(session?.id) }
    static var tabs: [PTab] {
        var l = [PTab(id: "home", label: "Home", icon: "home")]
        if let s = session, !s.data.channels.isEmpty { l.append(PTab(id: "live", label: "Canali", icon: "tv")) }
        return l + [PTab(id: "find", label: "Cerca", icon: "search"), PTab(id: "list", label: "La mia lista", icon: "plus")]
    }
    static var background: Color { Color(hex: theme.back) }
    static var tint: Color { Color(hex: theme.tint) }
    static let barHeight: CGFloat = 50

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: barHeight, background: Color(hex: Theme.of(s.id).back, 0.86), blur: true, line: .white.opacity(0.1)))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "live": return AnyView(NewsLive(s: s))
        case "find": return AnyView(NewsFind(s: s))
        case "list": return AnyView(NewsList(s: s))
        default: return AnyView(NewsHome(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(NewsTitle(s: s, t: t, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(NewsGridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(NewsGridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page: return AnyView(s.data.channels.isEmpty ? AnyView(NewsHome(s: s)) : AnyView(NewsLive(s: s)))
        }
    }
    /// Il lettore usa i comandi normali di Tecno (vedi `PPlayerCover`).
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(EmptyView()) }
}

// MARK: - pezzi

private struct Head: View {
    @ObservedObject var s: PlatformSession
    let title: String
    var mark = false
    var body: some View {
        HStack(spacing: 8) {
            PIconButton("back", s.path.isEmpty ? "Torna a Tecno" : "Indietro", size: 23) { s.back() }
            if mark { PMark(id: s.id, size: 30, radius: 8) }
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            PIconButton("cast", "Trasmetti", size: 24) { s.castHint() }
        }
        .padding(.leading, 4).padding(.trailing, 8).frame(height: 50)
        .background(Color(hex: Theme.of(s.id).back, 0.94).ignoresSafeArea(edges: .top))
    }
}
private struct Cover: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var width: CGFloat? = 118
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t).aspectRatio(2 / 3, contentMode: .fit).frame(width: width).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.rank.map { "Numero \($0)" }, t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", ")).pMenu(t, s)
    }
}
private struct Row: View {
    @ObservedObject var s: PlatformSession
    let title: String
    let titles: [PTitle]
    var ranked = false
    var all = false
    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(title).font(.system(size: 19, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if all, titles.count > 12 { Button("Tutti") { s.push(.grid(title, titles)) }.font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).frame(minHeight: 44).padding(.vertical, -11) }
                }
                .padding(.horizontal, 16)
                PLine {
                    ForEach(titles.prefix(40)) { t in
                        if ranked { numbered(t) } else { Cover(s: s, t: t) }
                    }
                }
            }
            .padding(.top, 24)
        }
    }
    private func numbered(_ t: PTitle) -> some View {
        HStack(alignment: .bottom, spacing: -10) {
            Text(t.rank.map { "\($0)" } ?? "").font(.system(size: 78, weight: .heavy)).tracking(-5).foregroundStyle(.white.opacity(0.88)).lineLimit(1).fixedSize().accessibilityHidden(true)
            Cover(s: s, t: t)
        }
    }
}
private struct Channels: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        TimelineView(.everyMinute) { _ in
            LazyVStack(spacing: 0) {
                ForEach(s.data.channels) { c in
                    let p = s.now(c)
                    Button { s.play(c, in: s.data.channels) } label: {
                        HStack(spacing: 14) {
                            PLogo(channel: c).padding(5).frame(width: 76, height: 50).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                if let p {
                                    Text("\(p.title), fino alle \(Fmt.clock(p.stop))").font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.68)).lineLimit(2).multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: 0)
                            PIcon("play", 16).foregroundStyle(.white.opacity(0.7))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress(scale: 0.99)).pMenu(c, s, in: s.data.channels)
                }
            }
        }
    }
}

// MARK: - Home

private struct NewsHome: View {
    @ObservedObject var s: PlatformSession
    @State private var page = 0

    var body: some View {
        let d = s.data
        VStack(spacing: 0) {
            Head(s: s, title: s.id.name, mark: true)
            PScroll(top: s.scrollTop) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    if !s.resumes.isEmpty { Row(s: s, title: "Continua a guardare", titles: s.resumes.map { $0.title }) }
                    PRealRows(s: s, titleFont: .system(size: 19, weight: .bold)) { x in Row(s: s, title: x.title, titles: x.titles, ranked: x.ranked) }
                    Row(s: s, title: "Ultimi arrivi nelle tue liste", titles: d.recent)
                    Row(s: s, title: "Film nelle tue liste", titles: d.movies, all: true)
                    Row(s: s, title: "Serie nelle tue liste", titles: d.series, all: true)
                    ForEach(d.genres) { g in Row(s: s, title: "\(g.name), nelle tue liste", titles: g.titles, all: true) }
                    PRealRows(s: s, part: .rest, titleFont: .system(size: 19, weight: .bold)) { x in Row(s: s, title: x.title, titles: x.titles) }
                    if !d.channels.isEmpty {
                        Text(channelsTitle).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader).padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 4)
                        Channels(s: s)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private var channelsTitle: String { s.real.flatMap { PText.clean($0.canali) } ?? "In diretta" }

    @ViewBuilder private var hero: some View {
        let ev = s.heroEvents, l = s.hero, own = s.data.top10.filter { $0.backdrop != nil || $0.poster != nil }
        if s.real?.sport == true {
            if let x = ev.first, let e = x.ev { eventHero(x, e) }
        } else if !l.isEmpty { titles(l) } else if !own.isEmpty { titles(Array(own.prefix(5))) }
    }
    private func titles(_ l: [PTitle]) -> some View {
        VStack(spacing: 10) {
            PCarousel(items: l, height: 430, page: Binding(get: { min(page, l.count - 1) }, set: { page = $0 })) { t in slide(t) }
            if l.count > 1 { PDots(count: l.count, page: min(page, l.count - 1)) }
        }
    }
    private func slide(_ t: PTitle) -> some View {
        ZStack(alignment: .bottomLeading) {
            PImage(url: t.backdrop ?? t.poster, size: "w780") { PTone.color(t.name) }
            LinearGradient(colors: [.clear, Color(hex: Theme.of(s.id).back)], startPoint: UnitPoint(x: 0.5, y: 0.25), endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                if let w = t.real?.says, !w.isEmpty { Text(w).font(.system(size: 14, weight: .semibold)) }
                Text(t.name).font(.system(size: 30, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Text(PFmt.join([t.year, t.kindLabel, t.genres.prefix(2).joined(separator: ", ")], "  ")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                if let p = t.plot { Text(p).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(2) }
                HStack(spacing: 10) {
                    main(s.playLabel(t, s.resume(of: t) == nil ? "Guarda" : "Riprendi")) { s.play(t) }
                    PRealButton(text: "Altre info", main: false) { s.show(t) }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
        }
        .contentShape(Rectangle()).onTapGesture { s.show(t) }
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
    private func main(_ text: String, _ go: @escaping () -> Void) -> some View {
        let c = Theme.of(s.id)
        return Button(action: go) {
            Text(text).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(c.ink).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48).background(Color(hex: c.tint), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PPress())
    }
    private func eventHero(_ x: RealItem, _ e: RealEvent) -> some View {
        let teams = x.t.components(separatedBy: " - "), ch = s.channel(for: x)
        return VStack(spacing: 12) {
            HStack(spacing: 40) { PBadge(url: e.h, name: teams.first ?? "", size: 92); PBadge(url: e.a, name: teams.last ?? "", size: 92) }
            Text(x.t).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center).minimumScaleFactor(0.7).lineLimit(2).accessibilityAddTraits(.isHeader)
            PEventState(e: e, size: 17)
            Text(PFmt.join([e.c, e.g.isEmpty ? nil : "\(e.g)ª giornata", e.v], ", ")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.72)).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                main(ch.map { "Guarda su \($0.name)" } ?? "Guarda su \(s.id.name)") { if let ch { s.play(ch, in: s.data.channels) } else { s.openOutside(nil) } }
                PRealButton(text: "Altre info", main: false) { s.openEvent(x) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 28).frame(maxWidth: .infinity)
        .background {
            ZStack {
                PImage(url: e.im.isEmpty ? nil : e.im, size: "w780") { Color.clear }.opacity(0.3)
                LinearGradient(colors: [.clear, Color(hex: Theme.of(s.id).back)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

// MARK: - altre schede

private struct NewsLive: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s, title: "Canali")
            PScroll(top: s.scrollTop) { Channels(s: s).padding(.top, 8) }
        }
    }
}
private struct NewsGrid: View {
    @ObservedObject var s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) { ForEach(titles) { t in Cover(s: s, t: t, width: nil) } }
            .padding(.horizontal, 16).padding(.top, 12)
    }
}
private struct NewsGridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s, title: name)
            PScroll { NewsGrid(s: s, titles: titles) }
        }
    }
}
private struct NewsList: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s, title: "La mia lista")
            PScroll(top: s.scrollTop) {
                if s.myList.isEmpty { PEmpty(title: "Ancora niente qui", text: "Apri un titolo delle tue liste e tocca «La mia lista».") } else { NewsGrid(s: s, titles: s.myList) }
            }
        }
    }
}
private struct NewsFind: View {
    @ObservedObject var s: PlatformSession
    @State private var text = ""
    @FocusState private var typing: Bool

    /// Prima i titoli dell'utente, poi quelli ufficiali che non ha.
    private var found: [PTitle] {
        let l = s.data.search(text)
        return l + s.official(text, besides: Set(l.map { $0.id }))
    }
    private var events: [RealItem] {
        let words = PText.key(text).split(separator: " ").map(String.init)
        var seen = Set<String>()
        return words.isEmpty ? [] : s.shows.flatMap { $0.events }.filter { x in
            let k = PText.key(x.t + " " + (x.ev?.c ?? ""))
            return words.allSatisfy { k.contains($0) } && seen.insert(x.id).inserted
        }
    }
    var body: some View {
        let l = found, e = events
        VStack(spacing: 0) {
            Head(s: s, title: "Cerca")
            HStack(spacing: 8) {
                PIcon("search", 18).foregroundStyle(.white.opacity(0.6))
                TextField("", text: $text, prompt: Text(s.real?.sport == true ? "Squadra o campionato" : "Titolo").foregroundColor(.white.opacity(0.5)))
                    .focused($typing).submitLabel(.search).autocorrectionDisabled().font(.system(size: 17))
                if !text.isEmpty { PIconButton("x", "Cancella", size: 18) { text = "" } }
            }
            .padding(.leading, 14).frame(height: 46).background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(.horizontal, 16).padding(.vertical, 8)
            PScroll(top: s.scrollTop) {
                if text.isEmpty { PEmpty(title: "Cerca in \(s.id.name)", text: "Trovi i titoli delle tue liste e quelli delle fonti ufficiali.") }
                else if l.isEmpty && e.isEmpty {
                    PEmpty(title: "Niente per “\(text)”", text: "Puoi cercarlo in tutte le tue liste.")
                    PRealButton(text: "Cerca in tutte le liste", main: false) { s.searchLists(text) }.padding(.horizontal, 32)
                } else {
                    if !e.isEmpty { PLine { ForEach(e) { x in PEventCard(s: s, x: x) } }.padding(.top, 12) }
                    NewsGrid(s: s, titles: l)
                }
            }
        }
    }
}

// MARK: - scheda di un titolo delle liste

private struct NewsTitle: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    @ObservedObject var m: PTitleModel

    var body: some View {
        let r = s.resume(of: t), saved = s.inList(t)
        ZStack(alignment: .topLeading) {
            PScroll {
                VStack(alignment: .leading, spacing: 14) {
                    PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
                        .frame(height: 300 + PScreen.top)
                        .overlay { LinearGradient(colors: [.clear, Color(hex: Theme.of(s.id).back)], startPoint: .center, endPoint: .bottom) }
                        .padding(.top, -PScreen.top)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(t.name).font(.system(size: 29, weight: .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(PFmt.join([PFmt.rating(m.rating).map { "★ \($0)" }, m.year, t.isSeries ? (m.seasons.isEmpty ? "Serie" : PFmt.seasons(m.seasons.count)) : m.minutes.map { PFmt.minutes($0) }, m.genres.prefix(2).joined(separator: ", ")], "  "))
                            .font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.72))
                        PRealButton(text: PFmt.join([r == nil ? "Guarda" : "Riprendi", r?.episodeLabel], " "), main: true) { s.play(t) }
                        HStack(spacing: 10) {
                            PRealButton(text: saved ? "Nella lista" : "La mia lista", main: false) { s.toggleList(t) }
                            if !t.isSeries { PRealButton(text: s.isDownloaded(t.id) ? "Scaricato" : s.download(t.id) == nil ? "Scarica" : "In download", main: false) { s.toggleDownload(t) } }
                            if let u = m.trailer { Link(destination: u) { Text("Trailer").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 8)) } }
                        }
                        if let p = m.plot { PPlot(text: p, lines: 5, font: .system(size: 15.5)) }
                        if let c = m.cast { Text("Con: \(c)").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).lineLimit(3) }
                    }
                    .padding(.horizontal, 16)
                    PLoadState(model: m, app: s.app)
                    if t.isSeries, !m.seasons.isEmpty { episodes }
                    Row(s: s, title: "Simili nelle tue liste", titles: s.data.similar(to: t))
                }
            }
            PIconButton("back", "Indietro", size: 23) { s.back() }.background(.black.opacity(0.45), in: Circle()).padding(.leading, 10).padding(.top, 4)
        }
        .task { await m.load(app: s.app) }
    }
    private var episodes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { s.chooseSeason(m) } label: {
                HStack(spacing: 8) {
                    Text(m.seasons.first { $0.number == m.season }?.label ?? "Stagioni").font(.system(size: 18, weight: .bold))
                    if m.seasons.count > 1 { Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)) }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).disabled(m.seasons.count < 2)
            LazyVStack(spacing: 14) {
                ForEach(m.episodes) { e in
                    HStack(alignment: .top, spacing: 12) {
                        Button { s.play(e, of: t) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                PImage(url: e.image ?? m.backdrop ?? t.poster, size: "w342") { PTone.color(e.name) }
                                    .overlay(alignment: .bottom) { if s.progress(e) > 0 { PBar(value: s.progress(e), tint: NewsApp.tint) } }
                                    .frame(width: 130, height: 73).clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(e.number). \(e.name)").font(.system(size: 15, weight: .semibold)).lineLimit(2)
                                    if let n = e.minutes { Text(PFmt.minutes(n)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)) }
                                    if let p = e.plot { Text(p).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).lineLimit(3) }
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PPress(scale: 0.99))
                        Button { s.toggleDownload(e, of: t) } label: { PDownloadIcon(item: s.download(e.key), size: 21).frame(width: 44, height: 44) }
                            .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(s.download(e.key)))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }
}
