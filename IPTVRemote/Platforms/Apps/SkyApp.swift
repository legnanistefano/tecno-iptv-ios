import SwiftUI
import XtreamKit

// Sky per iPhone. Schede: Home, Canali TV, Categorie, Download. La ricerca si apre dalla lente.

private enum SkyLook {
    static let bg = Color(hex: 0x0054ae)
    static let head = Color(hex: 0x0567cf)
    static let filter = Color(hex: 0x0561c4)
    static let deep = Color(hex: 0x023d83)
    static let prog = Color(hex: 0x35c8f0)
    static let soft = Color(hex: 0xe4effb)
    static let edge = Color(hex: 0xbedcff, 0.5)
    static let page = LinearGradient(stops: [.init(color: Color(hex: 0x006bdd), location: 0), .init(color: Color(hex: 0x0054ae), location: 0.45),
                                             .init(color: Color(hex: 0x023d83), location: 1)], startPoint: .top, endPoint: .bottom)

    enum Weight: String { case regular = "Regular", medium = "Medium", demi = "DemiBold", bold = "Bold" }
    static func font(_ size: CGFloat, _ w: Weight = .regular) -> Font { .custom("AvenirNext-\(w.rawValue)", fixedSize: size) }
    /// "1h 52m", "49m"
    static func time(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }
}

enum SkyApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "home"),
        PTab(id: "live", label: "Canali TV", icon: "tv"),
        PTab(id: "cat", label: "Categorie", icon: "menu"),
        PTab(id: "dl", label: "Download", icon: "down")
    ]
    static let background = SkyLook.bg
    static let tint = SkyLook.prog
    static let barHeight: CGFloat = 54

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: 54, background: Color(hex: 0xe7e5e6), on: Color(hex: 0x1769c4), off: Color(hex: 0x4b4d52),
                        spacing: 2, font: .system(size: 11, weight: .medium)))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "live": return AnyView(SkyLiveTab(s: s))
        case "cat": return AnyView(SkyCategoriesTab(s: s))
        case "dl": return AnyView(SkyDownloadTab(s: s))
        default: return AnyView(SkyHomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(SkyTitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(SkyGridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(SkyGridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page("Cerca"): return AnyView(SkyFindPage(s: s))
        case .page(let name): return AnyView(SkyCategoryPage(s: s, name: name))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(SkyControls(c: c)) }
}

// MARK: - pezzi

/// Riga in alto: freccia, titolo al centro, lente.
private struct SkyHead<L: View>: View {
    @ObservedObject var s: PlatformSession
    var find = true
    @ViewBuilder var label: () -> L
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("back", s.path.isEmpty ? "Torna a Tecno" : "Indietro", size: 25) { s.back() }
            Spacer(minLength: 0)
            label().font(SkyLook.font(18, .demi)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if find {
                PIconButton("search", "Cerca", size: 25) { s.push(.page("Cerca")) }
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 6).frame(height: 48).background(SkyLook.head.ignoresSafeArea(edges: .top))
    }
}

/// Etichetta colorata: rossa per lo sport, viola per il cinema, azzurra per il resto.
private struct SkyBox: View {
    let text: String
    var size: CGFloat = 12
    var lines = 1
    private var color: Color {
        if text.contains("sport") { return Color(hex: 0xd5202c) }
        return text.contains("cinema") ? Color(hex: 0xb3195c) : Color(hex: 0x1f7fe0)
    }
    var body: some View {
        Text(text).font(.system(size: size, weight: .bold)).tracking(-0.2).lineLimit(lines).multilineTextAlignment(.center)
            .minimumScaleFactor(0.7).foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1).background(color, in: RoundedRectangle(cornerRadius: 2))
    }
}

/// Nome di un canale: "Sky Sport Uno" diventa "sky" più il resto nell'etichetta.
private struct SkyChannelTag: View {
    let name: String
    var size: CGFloat = 12
    var vertical = false
    private var low: String { name.lowercased() }
    private var rest: String? { low.hasPrefix("sky ") ? String(low.dropFirst(4)) : nil }
    var body: some View {
        Group {
            if let rest {
                if vertical {
                    VStack(spacing: 1) { plain("sky"); SkyBox(text: rest, size: size, lines: 3) }
                } else {
                    HStack(spacing: 3) { plain("sky"); SkyBox(text: rest, size: size) }
                }
            } else {
                plain(low)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }
    private func plain(_ t: String) -> some View {
        Text(t).font(.system(size: size, weight: .bold)).tracking(-0.2).lineLimit(vertical ? 3 : 1).multilineTextAlignment(.center).foregroundStyle(.white)
    }
}

/// Etichetta di un titolo: il suo genere (il fornitore non dice su quale canale va in onda).
private struct SkyGenreTag: View {
    let t: PTitle
    private var text: String { t.genres.first ?? (t.kindLabel == "Serie" ? "Serie TV" : t.kindLabel) }
    var body: some View { if !text.isEmpty { SkyBox(text: text.lowercased()) } }
}

private extension PTitle {
    /// Per l'immagine: la riga breve qui sta nel testo, sopra l'immagine coprirebbe etichetta e nome.
    var skyArt: PTitle { var t = self; t.note = nil; return t }
    /// Posto in classifica, giorno di arrivo o di uscita: solo titoli ufficiali.
    var skyNote: String? {
        let l = PFmt.join([rank.map { "Numero \($0) in Italia" }, note], ", ")
        return l.isEmpty ? nil : l
    }
}

private struct SkyPlay: View {
    var size: CGFloat = 32
    var stop = false
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.35))
            Circle().strokeBorder(.white, lineWidth: 1.5)
            if stop {
                Rectangle().fill(.white).frame(width: 11, height: 11)
            } else {
                PIcon("play", size * 0.4).padding(.leading, 2)
            }
        }
        .foregroundStyle(.white).frame(width: size, height: size)
    }
}

private struct SkyShade: View {
    var from: CGFloat = 0.25
    var dark: Double = 0.82
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: from), .init(color: .black.opacity(dark), location: 1)], startPoint: .top, endPoint: .bottom)
    }
}

private extension View {
    /// Bordo sottile azzurro di tutte le immagini.
    func skyEdge() -> some View { clipped().overlay { Rectangle().strokeBorder(SkyLook.edge, lineWidth: 1) } }
}

/// Riconosce il programma in onda fra i titoli di Sky, per mostrarne l'immagine.
@MainActor
private enum SkyMatch {
    private static var version = -1
    private static var names: [String: PTitle] = [:]
    private static let code = PText.regex(#"\s+[-–:]?\s*(S\d+|E\d+|St\.?\s*\d+|Ep\.?\s*\d+|Stagione\s*\d+).*$"#)

    static func title(_ p: EPGProgram?, _ s: PlatformSession) -> PTitle? {
        guard let p else { return nil }
        if version != s.store.version {
            version = s.store.version
            names = Dictionary((s.store.data(s.id)?.titles ?? []).map { (PText.key($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        }
        guard let t = names[PText.key(PText.remove(code, p.title)).trimmingCharacters(in: .whitespaces)], t.backdrop != nil else { return nil }
        return t
    }
}

/// Immagine di un canale: quella del programma se è fra i titoli di Sky, altrimenti il logo.
private struct SkyChannelArt: View {
    let c: PChannel
    let t: PTitle?
    /// Logo piccolo in alto a sinistra invece che al centro.
    var corner = false
    var body: some View {
        if let t {
            PArt(title: t, shape: .wide, showName: false)
        } else {
            LinearGradient(colors: [Color(hex: 0x0a4f9e), Color(hex: 0x021f4a)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(alignment: corner ? .topLeading : .center) {
                    if corner {
                        PLogo(channel: c).frame(width: 56, height: 30).padding(8)
                    } else {
                        PLogo(channel: c).padding(14).opacity(0.4)
                    }
                }
        }
    }
}

private struct SkyLine<C: View>: View {
    let title: String
    var action: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkyLineTitle(text: title, action: action)
            PLine(spacing: 9, content: content)
        }
        .padding(.top, 20).frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct SkyLineTitle: View {
    let text: String
    var action: (() -> Void)?
    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    Text(text).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).padding(.vertical, -11).accessibilityHint("Mostra tutti")
            } else {
                Text(text)
            }
        }
        .font(SkyLook.font(17, .demi)).padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
    }
}

/// Voci scritte in fila, quella scelta è sottolineata.
private struct SkyPicks: View {
    let items: [String]
    let selected: String
    let pick: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) { ForEach(items, id: \.self) { item($0) } }.padding(.horizontal, 16)
        }
    }
    private func item(_ x: String) -> some View {
        let on = x == selected
        return Button { pick(x) } label: {
            Text(x).font(SkyLook.font(14, on ? .bold : .regular)).foregroundStyle(on ? .white : SkyLook.soft).fixedSize()
                .overlay(alignment: .bottom) { if on { Color.white.frame(height: 1.5).offset(y: 5) } }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Riquadro di un canale in diretta.
private struct SkyLiveCard: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    let list: [PChannel]
    var width: CGFloat = 176
    private var height: CGFloat { width * 9 / 16 }
    // Ogni minuto: programma e avanzamento.
    var body: some View { TimelineView(.periodic(from: .now, by: 60)) { _ in card } }
    @ViewBuilder private var card: some View {
        let p = s.now(c)
        Button { s.play(c, in: list) } label: {
            SkyChannelArt(c: c, t: SkyMatch.title(p, s), corner: true)
                .overlay { SkyShade() }
                .overlay(alignment: .bottomLeading) { texts(p) }
                .overlay(alignment: .top) { SkyPlay().padding(.top, height * (width > 200 ? 0.32 : 0.25) - 16) }
                .overlay(alignment: .bottom) { if let p { PBar(value: p.progress(), tint: SkyLook.prog, height: 3) } }
                .frame(width: width, height: height).skyEdge()
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([c.name, "in diretta", p?.title], ", "))
        .pMenu(c, s, in: list)
    }
    private func texts(_ p: EPGProgram?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            SkyChannelTag(name: c.name)
            Text(p?.title ?? "In diretta").font(SkyLook.font(14, .demi)).lineLimit(1)
            if let p { Text("\(Fmt.clock(p.start)) - \(Fmt.clock(p.stop))").font(SkyLook.font(12)).lineLimit(1) }
        }
        .foregroundStyle(.white).padding(.horizontal, 7).padding(.bottom, 7)
    }
}

/// Riquadro largo di un titolo; con `r` riprende da dove eri.
private struct SkyCard: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var r: PResume?
    var body: some View {
        Button { if let r { s.play(r) } else { s.show(t) } } label: {
            PArt(title: t.skyArt, shape: .wide, showName: false)
                .overlay { SkyShade() }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        SkyGenreTag(t: t)
                        Text(name).font(SkyLook.font(14, .demi)).lineLimit(1)
                        if let n = t.skyNote { Text(n).font(SkyLook.font(12)).lineLimit(1).minimumScaleFactor(0.85) }
                    }
                    .foregroundStyle(.white).padding(.horizontal, 7).padding(.bottom, 8)
                }
                .overlay(alignment: .top) { if r != nil { SkyPlay().padding(.top, 9) } }
                .overlay(alignment: .bottom) { if let r { PBar(value: r.fraction, tint: SkyLook.prog, height: 3) } }
                .frame(width: 176, height: 99).skyEdge()
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([t.name, t.skyNote, r?.episodeLabel, r?.leftLabel], ", "))
        .pMenu(t, s, resume: r)
    }
    private var name: String {
        guard let ref = r?.ref else { return t.name }
        return "\(t.name) S.\(ref.season)"
    }
}

/// Due colonne: immagine larga con il nome sotto.
private struct SkyGrid: View {
    @ObservedObject var s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 14) {
            ForEach(titles) { t in
                Button { s.show(t) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        PArt(title: t.skyArt, shape: .wide, showName: false)
                            .overlay { SkyShade(from: 0.5, dark: 0.6) }
                            .overlay(alignment: .bottomLeading) { SkyGenreTag(t: t).padding(.horizontal, 7).padding(.bottom, 8) }
                            .aspectRatio(16 / 9, contentMode: .fit).skyEdge()
                        Text(t.name).font(SkyLook.font(14, .demi)).lineLimit(2).multilineTextAlignment(.leading)
                        if let n = t.skyNote { Text(n).font(SkyLook.font(12)).foregroundStyle(SkyLook.soft).lineLimit(2).multilineTextAlignment(.leading) }
                    }
                }
                .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.name, t.skyNote], ", ")).pMenu(t, s)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// Immagine grande in cima, con etichetta e nome.
private struct SkyHero<Art: View, Tag: View>: View {
    let name: String
    /// "Arrivato il 1º gennaio"
    var note: String?
    let action: () -> Void
    @ViewBuilder var art: () -> Art
    @ViewBuilder var tag: () -> Tag
    var body: some View {
        Button(action: action) {
            art()
                .overlay { SkyShade(from: 0.4, dark: 0.72) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        tag()
                        Text(name).font(SkyLook.font(24, .demi)).lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.8)
                        if let note, !note.isEmpty { Text(note).font(SkyLook.font(14)).lineLimit(1) }
                    }
                    .foregroundStyle(.white).padding(.horizontal, 16).padding(.bottom, 14)
                }
                .clipped().contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(PFmt.join([name, note], ", "))
    }
}

// MARK: - Home

private struct SkyHomeTab: View {
    @ObservedObject var s: PlatformSession
    @State private var group = ""
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            SkyHead(s: s) {
                HStack(spacing: 8) { PMark(id: .sky, size: 28, radius: 7); Text("Sky") }
            }
            PScroll(top: s.scrollTop) {
                hero
                started
                PRealRows(s: s, titleFont: SkyLook.font(17, .demi)) { real($0) }
                rows
                PRealRows(s: s, part: .rest, titleFont: SkyLook.font(17, .demi)) { real($0) }
                onAir
                live
            }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }

    @ViewBuilder private var hero: some View {
        let new = s.hero, l = new.isEmpty ? Array(s.data.top10.prefix(4)) : new
        if !l.isEmpty {
            // I titoli ufficiali arrivano dopo e possono essere di meno.
            let now = min(page, l.count - 1)
            PCarousel(items: l, height: PScreen.width * 9.4 / 16, page: Binding(get: { now }, set: { page = $0 })) { t in
                SkyHero(name: t.name, note: t.real?.says, action: { s.show(t) }) { PArt(title: t.skyArt, shape: .wide, showName: false) } tag: { SkyGenreTag(t: t) }
            }
            .overlay(alignment: .topTrailing) { PDots(count: l.count, page: now, size: 5).padding(.top, 12).padding(.trailing, new.isEmpty ? 14 : 32) }      // accanto al segno «Nelle tue liste»
        }
    }

    /// Generi con almeno un canale.
    private var groups: [PChannelGroup] {
        let all: [PChannelGroup] = [.sport, .cinema, .intrattenimento]
        return all.filter { !s.data.channels($0).isEmpty }
    }

    @ViewBuilder private var onAir: some View {
        let all = groups
        if let g = all.first(where: { $0.rawValue == group }) ?? all.first {
            let l = s.data.channels(g)
            VStack(alignment: .leading, spacing: 0) {
                SkyLineTitle(text: "In onda adesso")
                SkyPicks(items: all.map { $0.rawValue }, selected: g.rawValue) { group = $0 }.padding(.bottom, 6)
                PLine(spacing: 9) { ForEach(l) { SkyLiveCard(s: s, c: $0, list: l, width: 206) } }.id(g.rawValue)
            }
            .padding(.top, 20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var started: some View {
        let l = s.resumes
        if !l.isEmpty { SkyLine(title: "Iniziati") { ForEach(l) { SkyCard(s: s, t: $0.title, r: $0) } } }
    }

    /// Solo serie, i voti più alti per primi (un 10 tondo viene quasi sempre da pochissimi voti).
    private var shows: [PTitle] {
        func vote(_ t: PTitle) -> Double { t.rating > 9.4 ? 0 : t.rating }
        return s.data.series.enumerated().sorted { a, b in
            let x = vote(a.element), y = vote(b.element)
            return x != y ? x > y : a.offset < b.offset
        }.map { $0.element }
    }

    private func real(_ x: RealShow) -> some View { SkyLine(title: x.title) { ForEach(x.titles) { SkyCard(s: s, t: $0) } } }

    @ViewBuilder private var rows: some View {
        let shows = self.shows
        let fun = s.data.titles(inAny: ["Commedie", "Documentari", "Reality", "Talk show"])
        titles(s.data.ranked ? "Le serie più votate nelle tue liste" : "Serie nelle tue liste", Array(shows.prefix(8)), all: shows)
        titles("Intrattenimento nelle tue liste", Array(fun.prefix(20)), all: fun)
        titles("Ultimi arrivi nelle tue liste", s.data.recent, all: s.data.recent)
    }
    @ViewBuilder private var live: some View {
        let sport = s.data.channels(.sport).filter { !$0.name.contains("24") }
        let cinema = s.data.channels(.cinema)
        if !sport.isEmpty { SkyLine(title: "Dirette Sport") { ForEach(sport) { SkyLiveCard(s: s, c: $0, list: sport) } } }
        if !cinema.isEmpty { SkyLine(title: "Il cinema in onda") { ForEach(cinema) { SkyLiveCard(s: s, c: $0, list: cinema) } } }
    }
    @ViewBuilder private func titles(_ name: String, _ l: [PTitle], all: [PTitle]) -> some View {
        if !l.isEmpty { SkyLine(title: name, action: { s.push(.grid(name, all)) }) { ForEach(l) { SkyCard(s: s, t: $0) } } }
    }
}

// MARK: - Canali TV

private struct SkyLiveTab: View {
    @ObservedObject var s: PlatformSession
    private static let all = "Tutti i generi"
    @State private var group = SkyLiveTab.all

    private var list: [PChannel] { PChannelGroup(rawValue: group).map { s.data.channels($0) } ?? s.data.channels }

    var body: some View {
        let l = list
        VStack(spacing: 0) {
            SkyHead(s: s) { Text("Canali TV") }
            if !s.data.channels.isEmpty { filter }
            PScroll(top: s.scrollTop) {
                if l.isEmpty { PEmpty(title: "Nessun canale Sky", text: "Nella tua lista non ci sono canali di Sky in diretta.") }
                LazyVStack(spacing: 0) { ForEach(l) { SkyChannelRow(s: s, c: $0, list: l) } }
            }
            .id(group)
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
    private var filter: some View {
        Button {
            let names = PChannelGroup.allCases.filter { !s.data.channels($0).isEmpty }.map { $0.rawValue }
            s.choose("Canali TV", [Self.all] + names, selected: group, tint: SkyLook.prog, background: Color(hex: 0x033b7e)) { group = $0 }
        } label: {
            HStack(spacing: 6) { Text(group); PIcon("drop", 15); Spacer(minLength: 0) }
                .font(SkyLook.font(16, .demi)).padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain).background(SkyLook.filter).accessibilityLabel("Genere: \(group)").accessibilityHint("Cambia genere")
    }
}

private struct SkyChannelRow: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    let list: [PChannel]
    var body: some View { TimelineView(.periodic(from: .now, by: 60)) { _ in row } }
    @ViewBuilder private var row: some View {
        let p = s.now(c)
        Button { s.play(c, in: list) } label: {
            HStack(spacing: 10) {
                SkyChannelTag(name: c.name, vertical: true).frame(width: 80)
                SkyChannelArt(c: c, t: SkyMatch.title(p, s))
                    .overlay { SkyPlay() }
                    .overlay(alignment: .bottom) { if let p { PBar(value: p.progress(), tint: SkyLook.prog, height: 3) } }
                    .frame(width: 124, height: 70).skyEdge()
                texts(p, s.next(c)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10).padding(.trailing, 12).frame(minHeight: 112)
            .overlay(alignment: .bottom) { Color.white.opacity(0.38).frame(height: 0.5) }
            .padding(.leading, 16).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
        .accessibilityLabel(PFmt.join([c.name, p?.title], ", "))
        .pMenu(c, s, in: list)
    }
    private func texts(_ p: EPGProgram?, _ n: EPGProgram?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let p { Text(Fmt.clock(p.start)) }
                Text(p?.title ?? c.name).lineLimit(3)
            }
            .font(SkyLook.font(14, .bold))
            if let n {
                Group {
                    Text(Fmt.clock(n.start)).padding(.top, 5)
                    Text(n.title).lineLimit(2)
                }
                .font(SkyLook.font(13)).foregroundStyle(SkyLook.soft)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

// MARK: - Categorie

private struct SkyCategory: Identifiable {
    let name: String
    let titles: [PTitle]
    let channels: [PChannel]
    var id: String { name }

    /// Solo le categorie con qualcosa dentro.
    static func all(_ d: PlatformData) -> [SkyCategory] {
        let l = [
            SkyCategory(name: "Intrattenimento", titles: d.titles(inAny: ["Commedie", "Romantico", "Reality", "Talk show", "Musica"]), channels: d.channels(.intrattenimento)),
            SkyCategory(name: "Serie TV", titles: d.series, channels: []),
            SkyCategory(name: "Cinema", titles: d.movies, channels: d.channels(.cinema)),
            SkyCategory(name: "Doc e Lifestyle", titles: d.titles(inAny: ["Documentari", "Storia"]), channels: d.channels(.documentari)),
            SkyCategory(name: "Bambini", titles: d.titles(inAny: ["Bambini", "Per la famiglia", "Animazione"]), channels: d.channels(.bambini)),
            SkyCategory(name: "Sport e Calcio", titles: [], channels: d.channels(.sport))
        ]
        return l.filter { !$0.titles.isEmpty || !$0.channels.isEmpty }
    }
    /// Con immagine, dal voto più alto.
    var best: [PTitle] {
        let good = titles.filter { $0.backdrop != nil && $0.rating <= 9.4 }
        return good.isEmpty ? titles : good.sorted { $0.rating > $1.rating }
    }
}

private struct SkyCategoriesTab: View {
    @ObservedObject var s: PlatformSession

    /// Una copertina diversa per ogni categoria.
    private var tiles: [(cat: SkyCategory, cover: PTitle?)] {
        var used = Set<String>()
        return SkyCategory.all(s.data).map { c in
            let best = c.best
            let t = best.first { !used.contains($0.id) } ?? best.first
            if let t { used.insert(t.id) }
            return (cat: c, cover: t)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            SkyHead(s: s) { Text("Categorie") }
            PScroll(top: s.scrollTop) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(tiles, id: \.cat.id) { x in tile(x.cat, x.cover) }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
            }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
    private func tile(_ c: SkyCategory, _ t: PTitle?) -> some View {
        Button { s.push(.page(c.name)) } label: {
            Group {
                if let t {
                    PArt(title: t, shape: .wide, showName: false)
                } else if let first = c.channels.first {
                    ZStack {
                        LinearGradient(colors: [Color(hex: 0x0a5fbd), Color(hex: 0x021f4a)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        PLogo(channel: first).padding(36)
                    }
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: Color(hex: 0x02183c, 0.78), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottom) {
                Text(c.name).font(SkyLook.font(19, .demi)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1).padding(.horizontal, 8).padding(.bottom, 10)
            }
            .aspectRatio(1, contentMode: .fit).skyEdge()
        }
        .buttonStyle(PPress()).accessibilityLabel(c.name)
    }
}

private struct SkyCategoryPage: View {
    @ObservedObject var s: PlatformSession
    let name: String

    var body: some View {
        VStack(spacing: 0) {
            SkyHead(s: s, find: false) { Text(name) }
            PScroll {
                if let c = SkyCategory.all(s.data).first(where: { $0.name == name }) {
                    hero(c)
                    if !c.channels.isEmpty {
                        SkyLine(title: "In onda adesso") { ForEach(c.channels) { SkyLiveCard(s: s, c: $0, list: c.channels) } }
                    }
                    rows(c)
                } else {
                    PEmpty(title: "Niente da mostrare")
                }
            }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
    @ViewBuilder private func hero(_ c: SkyCategory) -> some View {
        let h = PScreen.width * 9.4 / 16
        if let t = c.best.first {
            SkyHero(name: t.name, action: { s.show(t) }) { PArt(title: t, shape: .wide, showName: false) } tag: { SkyGenreTag(t: t) }
                .frame(height: h)
        } else if let first = c.channels.first {
            let p = s.now(first)
            SkyHero(name: p?.title ?? first.name, action: { s.play(first, in: c.channels) }) {
                SkyChannelArt(c: first, t: SkyMatch.title(p, s))
            } tag: { SkyChannelTag(name: first.name) }
                .frame(height: h)
        }
    }
    @ViewBuilder private func rows(_ c: SkyCategory) -> some View {
        let l = genres(c)
        if l.count > 1 {
            ForEach(l) { g in
                SkyLine(title: g.name, action: { s.push(.grid(g.name, g.titles)) }) { ForEach(g.titles.prefix(30)) { SkyCard(s: s, t: $0) } }
            }
        }
        // Sempre: non tutti i titoli hanno un genere.
        if !c.titles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SkyLineTitle(text: "Tutti i titoli")
                SkyGrid(s: s, titles: c.titles)
            }
            .padding(.top, 20)
        }
    }
    private func genres(_ c: SkyCategory) -> [PGenre] {
        guard !c.titles.isEmpty else { return [] }
        return s.data.genres.map { g in PGenre(name: g.name, titles: c.titles.filter { $0.genres.contains(g.name) }) }.filter { $0.titles.count > 1 }
    }
}

private struct SkyGridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            SkyHead(s: s, find: false) { Text(name) }
            PScroll {
                if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { SkyGrid(s: s, titles: titles).padding(.top, 14) }
            }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
}

// MARK: - Cerca

private struct SkyFindPage: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @FocusState private var focus: Bool

    private var words: [String] { PText.key(q).split(separator: " ").map(String.init) }

    var body: some View {
        VStack(spacing: 0) {
            SkyHead(s: s, find: false) { Text("Cerca") }
            field
            PScroll { if words.isEmpty { PEmpty(title: "Cerca in Sky", text: "Prova con «sport», «cinema» o «crime».") } else { results } }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
    private var field: some View {
        HStack(spacing: 8) {
            PIcon("search", 20)
            TextField("", text: $q, prompt: Text("Titoli e canali").foregroundColor(Color(hex: 0x5b6470)))
                .font(SkyLook.font(17)).foregroundStyle(Color(hex: 0x0a0f18)).tint(SkyLook.head)
                .focused($focus).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("Cerca in Sky")
            if !q.isEmpty { PIconButton("x", "Cancella", size: 18) { q = "" }.padding(.trailing, -10) }
        }
        .foregroundStyle(Color(hex: 0x4a525e)).padding(.horizontal, 16).frame(height: 50).background(.white, in: Capsule())
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle()).onTapGesture { focus = true }
    }
    private var channels: [PChannel] {
        let w = words
        return s.data.channels.filter { c in
            let text = PText.key(c.name + " " + (s.now(c)?.title ?? ""))
            return w.allSatisfy { text.contains($0) }
        }
    }
    /// Titoli ufficiali che l'utente non ha.
    private var outside: [PTitle] {
        s.official(q, besides: Set(s.data.search(q).map { $0.id }))
    }
    @ViewBuilder private var results: some View {
        let c = channels, l = s.data.search(q) + outside
        if !c.isEmpty { SkyLine(title: "In onda") { ForEach(c) { SkyLiveCard(s: s, c: $0, list: c) } }.padding(.top, -14) }
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 8) { SkyLineTitle(text: "Titoli"); SkyGrid(s: s, titles: l) }.padding(.top, c.isEmpty ? 6 : 20)
        }
        if c.isEmpty && l.isEmpty { PEmpty(title: "Nessun risultato", text: "Prova con una parola sola.") }
    }
}

// MARK: - righe con immagine: episodi e download

private struct SkyMediaRow: View {
    let t: PTitle
    let image: String?
    let title: String
    let sub: String
    var detail: String?
    var note: String?
    var value: Double = 0
    var stop = false
    var body: some View {
        HStack(spacing: 13) {
            PImage(url: image ?? t.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) }
                .overlay { SkyPlay(stop: stop) }
                .overlay(alignment: .bottom) { if value > 0 { PBar(value: value, tint: SkyLook.prog, height: 3) } }
                .frame(width: 138, height: 78).skyEdge()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(SkyLook.font(16, .demi)).lineLimit(2).foregroundStyle(.white)
                Text(sub)
                if let detail, !detail.isEmpty { Text(detail) }
                if let note { Text(note).lineLimit(2) }
            }
            .font(SkyLook.font(13)).foregroundStyle(SkyLook.soft).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12).contentShape(Rectangle())
    }
}

private struct SkyRowLine: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) { Color.white.opacity(0.38).frame(height: 0.5) }.padding(.leading, 16)
    }
}

private struct SkyDownloadTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let l = s.downloadGroups
        VStack(spacing: 0) {
            SkyHead(s: s) { Text("Download") }
            PScroll(top: s.scrollTop) {
                if l.isEmpty { PEmpty(title: "Nessun download", text: "Apri un titolo e scaricalo per vederlo anche senza Internet.") }
                LazyVStack(spacing: 0) {
                    ForEach(l) { g in ForEach(g.items) { d in row(d, g.title) } }
                }
            }
        }
        .background(SkyLook.page.ignoresSafeArea())
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        let busy = d.item.state == .downloading || d.item.state == .queued
        let size = d.item.receivedBytes > 0 ? s.downloads.formatBytes(d.item.receivedBytes) : nil
        return HStack(spacing: 0) {
            Button { tap(d, t) } label: {
                SkyMediaRow(t: t, image: d.ref?.image, title: t.name, sub: d.ref.map { "Stagione \($0.season), ep \($0.number)" } ?? "Film",
                            detail: PFmt.join([d.ref?.minutes.map { SkyLook.time($0) }, size]),
                            note: d.item.state == .completed ? "Download completato" : d.stateLabel,
                            value: d.item.state == .completed ? 0 : d.item.fractionCompleted, stop: busy)
            }
            .buttonStyle(PPress(scale: 0.99)).accessibilityHint(hint(d))
            Menu {
                if d.item.state != .completed {
                    Button { tap(d, t) } label: { Label(busy ? "Metti in pausa" : "Riprendi", systemImage: busy ? "pause.circle" : "arrow.clockwise") }
                }
                Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
                Button(role: .destructive) { s.askDelete([d.item], name: d.item.title) } label: { Label("Elimina il download", systemImage: "trash") }
            } label: { PIcon("dots", 20).frame(width: 44, height: 60).contentShape(Rectangle()) }
            .accessibilityLabel("Altre azioni")
        }
        .padding(.trailing, 4).modifier(SkyRowLine())
    }
    private func tap(_ d: PDownload, _ t: PTitle) {
        switch d.item.state {
        case .completed: s.play(d, of: t)
        case .downloading, .queued: s.downloads.pause(id: d.id)
        case .paused, .failed: s.downloads.resume(id: d.id)
        }
    }
    private func hint(_ d: PDownload) -> String {
        switch d.item.state {
        case .completed: return "Riproduci"
        case .downloading, .queued: return "Metti in pausa il download"
        case .paused, .failed: return "Riprendi il download"
        }
    }
}

// MARK: - scheda del titolo

private struct SkyTitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var offset: CGFloat = 0

    private var t: PTitle { m.title }

    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: $offset) {
                art
                info.padding(.horizontal, 16).padding(.top, 12)
                if t.isSeries { episodes }
                similar
            }
            .ignoresSafeArea(edges: .top)
            HStack {
                PIconButton("back", "Indietro", size: 25) { s.back() }.shadow(color: .black.opacity(0.7), radius: 2, y: 1)
                Spacer()
            }
            .padding(.horizontal, 6).frame(height: 46)
            .background(SkyLook.head.opacity(offset > 150 ? 1 : 0).ignoresSafeArea(edges: .top).allowsHitTesting(false))
            .animation(.easeOut(duration: 0.2), value: offset > 150)
        }
        .background(SkyLook.page.ignoresSafeArea())
        .task { await m.load(app: s.app) }
    }

    private var art: some View {
        PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
            .frame(height: PScreen.width * 10.8 / 16)
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.58), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay {
                Button { s.play(t) } label: { SkyPlay(size: 60).contentShape(Circle()) }
                    .buttonStyle(PPress(scale: 0.92)).accessibilityLabel(s.resume(of: t) == nil ? "Riproduci" : "Riprendi")
            }
            .padding(.bottom, -46)
    }

    /// Quale puntata parte con il pulsante grande.
    private func target(_ r: PResume?) -> (season: Int, number: Int, minutes: Int?)? {
        guard t.isSeries else { return nil }
        if let e = PLauncher.target(t, app: s.app, model: m) { return (e.season, e.number, e.minutes) }
        guard let x = r?.ref else { return nil }
        return (x.season, x.number, x.minutes)
    }

    private var info: some View {
        let r = s.resume(of: t)
        let e = target(r)
        let minutes = t.isSeries ? e?.minutes : m.minutes
        return VStack(alignment: .leading, spacing: 0) {
            SkyGenreTag(t: t)
            Text(t.name).font(SkyLook.font(24, .medium)).lineLimit(3).padding(.top, 4).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            if let e { Text(verbatim: "Stagione \(e.season), ep \(e.number)").font(SkyLook.font(15, .bold)) }
            facts(minutes).padding(.top, 5)
            if let r, r.fraction > 0 { left(r).padding(.top, 8) }
            if let text = plot { PPlot(text: text, lines: 6, font: SkyLook.font(15)).padding(.top, 10) }
            buttons.padding(.top, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func facts(_ minutes: Int?) -> some View {
        let vote = PFmt.rating(m.rating)
        if vote != nil || minutes != nil {
            HStack(spacing: 6) {
                if let vote {
                    HStack(spacing: 3) { Image(systemName: "star.fill").font(.system(size: 8)); Text(vote).font(.system(size: 11, weight: .semibold)) }
                        .padding(.horizontal, 4).padding(.vertical, 1).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white, lineWidth: 1))
                        .accessibilityElement(children: .ignore).accessibilityLabel("Voto \(vote) su 10")
                }
                if let minutes { Text(SkyLook.time(minutes)).font(SkyLook.font(14)) }
            }
        }
    }
    private func left(_ r: PResume) -> some View {
        HStack(spacing: 10) {
            PBar(value: r.fraction, tint: SkyLook.prog, height: 3).frame(width: 140)
            Text(r.leftLabel).font(SkyLook.font(13))
        }
    }
    private var plot: String? {
        let tail = PFmt.join([m.genres.joined(separator: ", "), m.year], ", ")
        guard let p = m.plot else { return tail.isEmpty ? nil : tail }
        return tail.isEmpty ? p : "\(p) (\(tail))"
    }

    private var season: PSeason? { m.seasons.first { $0.number == m.season } }

    private var buttons: some View {
        PFlow(spacing: 10, line: 10) {
            if t.isSeries {
                if let season { box(seasonLabel(season)) { s.toggleSeason(season, of: t) } }
            } else {
                box(movieLabel) { s.toggleDownload(t) }
            }
            box(s.inList(t) ? "Togli dalla mia lista" : "La mia lista") { s.toggleList(t) }
        }
    }
    private func seasonLabel(_ x: PSeason) -> String {
        let name = x.number == 0 ? "gli speciali" : "la stagione \(x.number)"
        switch s.seasonState(x) {
        case .done: return "Elimina \(name)"
        case .busy: return x.number == 0 ? "Speciali in download" : "Stagione \(x.number) in download"
        case .none, .partial: return "Scarica \(name) sul tuo smartphone"
        }
    }
    private var movieLabel: String {
        guard let d = s.download(t.id) else { return "Download sul tuo smartphone" }
        return d.state == .completed ? "Elimina il download" : PDownload(item: d, ref: nil).stateLabel
    }
    private func box(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(SkyLook.font(14, .demi)).lineLimit(2).padding(.horizontal, 14).frame(minHeight: 46)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: 0xa0cdff, 0.5), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 0) {
            SkyLineTitle(text: "Episodi")
            PLoadState(model: m, app: s.app)
            if let season {
                SkyPicks(items: m.seasons.map { $0.label }, selected: season.label) { x in
                    if let n = m.seasons.first(where: { $0.label == x })?.number { m.season = n }
                }
                .padding(.vertical, 4)
            }
            LazyVStack(spacing: 0) { ForEach(m.episodes) { episode($0) } }
        }
        .padding(.top, 20)
    }
    private func episode(_ e: PEpisode) -> some View {
        let done = s.progress(e)
        let note = s.isWatched(e) ? "Già vista" : s.minutesLeft(e).map { "Restano \($0) min" }
        return Button { s.play(e, of: t) } label: {
            SkyMediaRow(t: t, image: e.image, title: e.name, sub: "Stagione \(e.season), ep \(e.number)",
                        detail: e.minutes.map { SkyLook.time($0) }, note: note, value: done)
                .padding(.trailing, 16)
        }
        .buttonStyle(PPress(scale: 0.99))
        .contextMenu {
            Button { s.play(e, of: t) } label: { Label("Riproduci", systemImage: "play.fill") }
            if done > 0 { Button { s.play(e, of: t, fromStart: true) } label: { Label("Dall'inizio", systemImage: "arrow.counterclockwise") } }
            Button { s.toggleDownload(e, of: t) } label: { Label(PDownloadIcon.label(s.download(e.key)), systemImage: "arrow.down.circle") }
        }
        .modifier(SkyRowLine())
    }

    @ViewBuilder private var similar: some View {
        let l = s.data.similar(to: t, limit: 8)
        if !l.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                SkyLineTitle(text: "Programmi simili")
                LinearGradient(colors: [.white.opacity(0.1), Color(hex: 0xbfe0ff), .white.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 118, height: 1).padding(.leading, 16)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 9) {
                    ForEach(l) { x in
                        Button { s.show(x) } label: { PArt(title: x, size: "w500").aspectRatio(3 / 4, contentMode: .fit).clipped() }
                            .buttonStyle(PPress()).accessibilityLabel(x.name).pMenu(x, s)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .padding(.top, 20)
        }
    }
}

// MARK: - lettore

@MainActor
private struct SkyControls: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c) { top } middle: {
            PCenter(c: c, size: 28, ring: .white)
        } bottom: { bottom }
    }
    private var top: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                PCtl("back", "Chiudi il lettore", action: c.close)
                PCtl("pip", "Finestra piccola", action: c.pip)
                Spacer(minLength: 0)
            }
            .frame(width: 150)
            VStack(spacing: 1) {
                Text(c.name).font(SkyLook.font(17, .demi)).lineLimit(1)
                if let d = c.detail { Text(d).font(SkyLook.font(13)).foregroundStyle(Color(hex: 0xd5dae1)).lineLimit(1) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                PCtl("cc", "Audio e sottotitoli", action: c.tracks)
                if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(SkyLook.font(15, .bold)) } }
                PMore(c: c) { PIcon("dots", 24) }
            }
            .frame(width: 150)
        }
    }
    private var bottom: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                if c.live { SkyChannelTag(name: c.detail ?? c.name, size: 15) }
                Spacer(minLength: 0)
                if c.live, c.behindLive { PText2("Torna alla diretta", icon: "skipn", font: SkyLook.font(15, .bold), action: c.goLive) }
                if c.live, c.canRestartLive { PText2("Restart", icon: "restart", font: SkyLook.font(15, .bold), action: c.restart) }
                if c.hasNext { PText2("Prossimo episodio", icon: "skipn", font: SkyLook.font(15, .bold), action: c.next) }
            }
            .frame(minHeight: 44)
            if c.position != nil {
                HStack(spacing: 12) {
                    Text(c.elapsed).frame(minWidth: 48, alignment: .leading)
                    PSeek(c: c, tint: SkyLook.prog, knob: 20, ring: .white)
                    Text(c.total).frame(minWidth: 48, alignment: .trailing)
                }
                .font(SkyLook.font(13)).monospacedDigit()
            }
        }
    }
}
