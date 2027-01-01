import SwiftUI
import Combine
import XtreamKit

// Le sezioni ufficiali dentro la pagina di ogni piattaforma. I titoli diventano `PTitle`, così ogni
// piattaforma li mostra con le sue schede: qui ci sono solo ordine, fonte, motivo se manca qualcosa,
// scheda del titolo e partite. Nessun titolo è scritto nell'app.

/// Una sezione pronta da disegnare.
struct RealShow: Identifiable, Equatable {
    let id: String
    let title: String
    /// "Netflix, letto oggi alle 15:58"
    let src: String
    /// Perché è vuota.
    let why: String
    /// Classifica: i posti sono in `PTitle.rank`.
    let ranked: Bool
    var titles: [PTitle] = []
    var events: [RealItem] = []
    var isEmpty: Bool { titles.isEmpty && events.isEmpty }
    static func == (a: RealShow, b: RealShow) -> Bool {
        a.id == b.id && a.title == b.title && a.src == b.src && a.why == b.why && a.titles == b.titles && a.events == b.events
    }

    /// Le sezioni nell'ordine della fonte; film e serie del catalogo ufficiale solo se le liste non ne hanno.
    @MainActor static func make(_ p: RealPage, _ s: PlatformSession) -> [RealShow] {
        let hidden = s.store.hiddenIDs(on: s.id).map { PTitle.bare($0) }
        var out: [RealShow] = [], cat: [(PTitle, RealItem)] = []
        for r in p.righe {
            var x = RealShow(id: r.id, title: r.title, src: r.src, why: r.why, ranked: r.top)
            if p.sport { x.events = r.items.filter { $0.ev != nil } } else {
                // Nascosto l'uno, nascosto l'altro: il titolo ufficiale e quello delle liste sono lo stesso.
                let l = r.items.map { ($0, s.title($0, ranked: r.top)) }.filter { !hidden.contains(PTitle.bare($0.1.id)) && !hidden.contains(s.mine[$0.0.id]?.id ?? "") }
                x.titles = l.map { $0.1 }
                if r.id == "cf" || r.id == "cs" {
                    guard (r.id == "cf" ? s.data.movies : s.data.series).isEmpty else { continue }
                    cat += l.map { ($0.1, $0.0) }
                }
            }
            out.append(x)
        }
        var by: [String: [PTitle]] = [:], order: [String] = []
        for (t, _) in cat { for g in t.genres { if by[g] == nil { order.append(g) }; by[g, default: []].append(t) } }
        let genres = order.filter { (by[$0]?.count ?? 0) >= 6 }.sorted { (by[$0]?.count ?? 0) > (by[$1]?.count ?? 0) }.prefix(8)
        let from = p.righe.first { $0.id == "cf" || $0.id == "cs" }?.src ?? ""
        out += genres.map { RealShow(id: "g:\($0)", title: $0, src: from, why: "", ranked: false, titles: by[$0] ?? []) }
        return out
    }
    /// In cima alla pagina: novità, classifiche, uscite, raccolte. Il resto va dopo i titoli dell'utente.
    var first: Bool { !(id == "cf" || id == "cs" || id == "exp" || id.hasPrefix("g:")) }
}

extension PTitle {
    /// L'id senza i segni che cambiano quando arrivano la locandina o le liste.
    static func bare(_ id: String) -> String { id.hasPrefix("real:") ? String(id.prefix { $0 != "\u{1}" }) : id }
}

// MARK: - ricerca nelle liste

/// Trova un titolo ufficiale nelle liste dell'utente: stesso nome e stesso anno. Nel dubbio, niente.
struct PFinder: Sendable {
    /// `lang`: 0 cartella italiana, 1 inglese, 2 altra lingua.
    private struct Entry: Sendable { let series: Bool; let at: Int; let year: Int?; let lang: Int }
    private var by: [String: [Entry]] = [:]
    private let series: [XtreamSeries]
    private let movies: [XtreamVODStream]

    init(_ input: PlatformInput) {
        series = input.series.filter { !input.skipSeries.contains($0.categoryId ?? "") && !$0.seriesId.isEmpty }
        movies = input.movies.filter { !input.skipMovies.contains($0.categoryId ?? "") && !$0.streamId.isEmpty }
        func langs(_ l: [XtreamCategory]) -> [String: Int] { Dictionary(l.map { ($0.id, PlatformBuilder.folderLanguage($0.name)) }, uniquingKeysWith: { a, _ in a }) }
        let sl = langs(input.seriesCats), ml = langs(input.movieCats)
        for (i, s) in series.enumerated() {
            let n = PText.title(s.name)
            by[Self.key(n.name), default: []].append(Entry(series: true, at: i, year: (PText.year(in: s.releaseDate) ?? n.year).flatMap { Int($0) }, lang: sl[s.categoryId ?? ""] ?? 0))
        }
        for (i, m) in movies.enumerated() {
            let n = PText.title(m.name)
            by[Self.key(n.name), default: []].append(Entry(series: false, at: i, year: n.year.flatMap { Int($0) }, lang: ml[m.categoryId ?? ""] ?? 0))
        }
    }
    private static func key(_ s: String) -> String { PText.key(s).filter { $0.isLetter || $0.isNumber } }
    private func id(_ e: Entry) -> String { e.series ? "series:\(series[e.at].seriesId)" : "movie:\(movies[e.at].streamId)" }
    private func make(_ e: Entry) -> PTitle { e.series ? PlatformBuilder.title(series[e.at]) : PlatformBuilder.title(movies[e.at]) }

    /// `here` = titoli della piattaforma aperta: senza l'anno vale solo una sua cartella.
    func find(_ x: RealItem, here: Set<String>) -> PTitle? {
        let names = (x.names ?? [x.t]).map { Self.key($0) }.filter { !$0.isEmpty }
        let year = PText.year(in: x.y).flatMap { Int($0) }
        func one(_ wantSeries: Bool) -> Entry? {
            // Una copia in un'altra lingua vale solo se la piattaforma stessa è fatta di quelle cartelle. Prima le italiane.
            var l: [Entry] = []
            for n in names { l += by[n] ?? [] }
            l = l.filter { (e: Entry) -> Bool in e.series == wantSeries && (e.lang < 2 || here.contains(id(e))) }
            l.sort { (a: Entry, b: Entry) -> Bool in a.lang < b.lang }
            guard let year else {
                let a = l.filter { here.contains(id($0)) }
                return Set(a.compactMap { $0.year }).count > 1 ? nil : a.first      // omonimi di anni diversi: non si sa quale
            }
            func near(_ e: Entry) -> Bool { e.year.map { abs($0 - year) < 2 } ?? false }
            let own = l.filter { here.contains(id($0)) }
            // Una condizione per volta: tutte insieme in una riga sono troppo per il compilatore di Apple.
            if let e = own.first(where: { $0.year == year }) { return e }
            if let e = l.first(where: { $0.year == year && $0.lang == 0 }) { return e }
            if let e = own.first(where: { $0.year == nil }) { return e }
            if let e = l.first(where: { $0.year == year }) { return e }
            if let e = own.first(where: near) { return e }
            return l.first(where: near)
        }
        let got = (x.k == "film" ? [false] : x.k == "serie" ? [true] : [true, false]).compactMap { one($0) }
        return got.count == 1 ? make(got[0]) : nil
    }
}

// MARK: - sessione

extension PlatformSession {
    /// Il titolo dell'utente: lui stesso, o quello che corrisponde a un titolo ufficiale. nil = non è nelle liste.
    func own(_ t: PTitle) -> PTitle? { t.real.map { mine[$0.key] } ?? t }
    /// Un titolo ufficiale che nelle liste non c'è: si guarda solo sulla piattaforma.
    func outside(_ t: PTitle) -> Bool { own(t) == nil }
    /// Scritta del pulsante che fa partire un titolo.
    func playLabel(_ t: PTitle, _ normal: String) -> String { outside(t) ? "Guarda su \(id.name)" : normal }

    func show(_ id: String) -> RealShow? { shows.first { $0.id == id } }
    /// In evidenza: le novità ufficiali più recenti; se non ce ne sono, le uscite o la classifica. Vuoto = niente di ufficiale.
    var hero: [PTitle] {
        let arrived = (show("nov")?.titles ?? []).filter { !($0.real?.says.hasPrefix("Annunciato") ?? false) }
        let top = (show("topfilm")?.titles ?? []) + (show("topserie")?.titles ?? [])
        guard let l = [arrived, show("usc")?.titles ?? [], top].first(where: { !$0.isEmpty }) else { return [] }
        return Array(l.prefix(5))       // sempre gli stessi: le immagini che arrivano dopo non li scambiano
    }
    /// Partite da mettere in evidenza: quelle in corso, poi le prossime.
    var heroEvents: [RealItem] {
        var seen = Set<String>()
        var l: [RealItem] = []
        for x in shows.flatMap({ $0.events }) {
            let stato = x.ev?.stato ?? ""
            if (stato == "ora" || stato == "poi") && seen.insert(x.id).inserted { l.append(x) }
        }
        l.sort { (a: RealItem, b: RealItem) -> Bool in (a.ev?.at ?? 0) < (b.ev?.at ?? 0) }
        return Array(l.prefix(5))
    }

    /// Un titolo della fonte nella forma che usano tutte le schede.
    func title(_ x: RealItem, ranked: Bool) -> PTitle {
        func text(_ s: String?) -> String? { PText.clean(s) }
        let own = mine[x.id], poster = text(x.tall) ?? own?.poster, back = text(x.back) ?? own?.backdrop
        // I segni in fondo cambiano l'id: le schede si ridisegnano quando arriva la locandina o si trova il titolo nelle liste.
        var marks = "\u{1}"
        if poster != nil { marks += "p" }
        if back != nil { marks += "b" }
        if own != nil { marks += "m" }
        if text(x.plot) != nil { marks += "t" }
        let genres = (x.genre ?? "").components(separatedBy: ", ").filter { !$0.isEmpty }
        var t = PTitle(id: "real:\(x.id)" + marks, kind: x.k == "serie" ? .series : .movie, rawID: x.id, name: x.t, year: PText.year(in: x.y),
                       poster: poster ?? back, backdrop: back, plot: text(x.plot) ?? own?.plot, cast: nil, director: nil, genres: genres,
                       rating: 0, added: 0, series: nil, movie: nil, searchKey: PText.key(x.t))
        t.real = RealRef(platform: id.rawValue, key: x.id, says: x.dice ?? "", future: x.futuro ?? false, unsure: (x.k ?? "").isEmpty,
                         mine: own != nil, ready: x.pronto ?? true)
        t.note = text(x.sub)
        t.rank = ranked ? x.n.flatMap { $0 > 0 ? $0 : nil } : nil
        return t
    }

    func startReal(_ bag: inout Set<AnyCancellable>) {
        let news = RealNews.shared, me = id.rawValue
        news.$pages.map { $0[me] }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] p in if let p { self?.take(p) } }.store(in: &bag)
        news.$keys.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification).receive(on: RunLoop.main)
            .sink { _ in news.show(me) }.store(in: &bag)
        news.show(me)
    }
    func refreshReal() {
        say("Rileggo le fonti di \(id.name)…")
        RealNews.shared.refresh(id.rawValue)
    }

    /// Ricerca: i titoli ufficiali con tutte le parole di `text`, tranne quelli già trovati (`besides`: i loro id).
    func official(_ text: String, besides: Set<String> = []) -> [PTitle] {
        let words = PText.key(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        var seen = besides
        return shows.flatMap { $0.titles }.filter { t in
            words.allSatisfy { t.searchKey.contains($0) } && seen.insert(own(t)?.id ?? PTitle.bare(t.id)).inserted
        }
    }

    /// Scheda ufficiale di un titolo.
    func openReal(_ t: PTitle) {
        guard let r = t.real else { return }
        closeSheet { [weak self] in
            guard let self else { return }
            self.present([.large]) { PRealSheet(s: self, t: t, ref: r) }
        }
    }
    func openEvent(_ x: RealItem) { present([.medium, .large]) { PEventSheet(s: self, x: x) } }
    func openKeys() { present([.large]) { RealKeysSheet(close: { [weak self] in self?.closeSheet() }) } }
    /// Apre l'app della piattaforma (se c'è) o il suo sito.
    func openOutside(_ link: String?) {
        guard let u = [link, real?.web].compactMap({ $0 }).first(where: { $0.hasPrefix("https://") }).flatMap({ URL(string: $0) }) else {
            say("Apri l'app \(id.name) e cerca il titolo"); return
        }
        UIApplication.shared.open(u) { [weak self] ok in if !ok { self?.say("Non riesco ad aprire \(self?.id.name ?? "il sito")") } }
    }
    func searchLists(_ text: String) {
        closeSheet { [weak self] in self?.app.pendingSearch = text; self?.exit() }
    }
    /// Il canale delle liste che sta trasmettendo la partita, se lo dice la guida TV.
    func channel(for x: RealItem) -> PChannel? {
        let teams = x.t.components(separatedBy: " - ").map { PText.key($0) }
        guard x.ev?.live == true, teams.count == 2 else { return nil }
        return data.channels.first { c in now(c).map { p in teams.allSatisfy { PText.key(p.title).contains($0) } } ?? false }
    }
}

// MARK: - sezioni in pagina

/// Le sezioni ufficiali, con le file disegnate dalla piattaforma. `part` `.first` sta sotto il titolo in
/// evidenza; `.rest` (catalogo ufficiale e scadenze) dopo i titoli dell'utente.
struct PRealRows<Row: View>: View {
    enum Part { case first, rest }
    @ObservedObject var s: PlatformSession
    var part: Part = .first
    /// Margine ai lati, uguale a quello delle file della piattaforma.
    var inset: CGFloat = 16
    /// Carattere dei titoli delle file della piattaforma.
    var titleFont: Font = .system(size: 18, weight: .bold)
    /// Sezioni mostrate altrove nella pagina.
    var skip: Set<String> = []
    /// Disegna una fila: titolo della sezione, titoli, classifica o no.
    @ViewBuilder let row: (RealShow) -> Row

    var body: some View {
        let l = s.shows.filter { $0.first == (part == .first) && !skip.contains($0.id) }
        VStack(alignment: .leading, spacing: 0) {
            if s.shows.isEmpty, part == .first {
                HStack(spacing: 10) { ProgressView().tint(.white); small("Leggo le novità di \(s.id.name)…") }.padding(.horizontal, inset).padding(.vertical, 20)
            }
            ForEach(l) { x in
                VStack(alignment: .leading, spacing: 0) {
                    if !x.titles.isEmpty { row(x) } else {
                        Text(x.title).font(titleFont).lineLimit(2).accessibilityAddTraits(.isHeader).padding(.horizontal, inset).padding(.top, 15).padding(.bottom, 8)
                        if !x.events.isEmpty { PLine(spacing: 10, inset: inset) { ForEach(x.events) { e in PEventCard(s: s, x: e) } } }
                    }
                    if x.isEmpty { small(x.why).padding(.horizontal, inset).padding(.bottom, 6) }
                    if !x.src.isEmpty { small("Fonte: \(x.src)").padding(.horizontal, inset).padding(.top, x.isEmpty ? 0 : 7) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if part == .first { PRealFoot(s: s, inset: inset) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func small(_ t: String) -> some View {
        Text(t).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Aggiorna e, se servono, le chiavi.
struct PRealFoot: View {
    @ObservedObject var s: PlatformSession
    var inset: CGFloat = 16
    var body: some View {
        PFlow(spacing: 10, line: 10) {
            pill(s.real?.occupata == true ? "Leggo le fonti…" : "Aggiorna", "arrow.clockwise") { s.refreshReal() }.disabled(s.real?.occupata == true)
            if s.real?.senzaChiavi == true { pill("Collega le fonti gratuite", "key") { s.openKeys() } }
        }
        .padding(.horizontal, inset).padding(.top, 14)
    }
    private func pill(_ t: String, _ icon: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Label(t, systemImage: icon).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 15).frame(minHeight: 44)
                .background(.white.opacity(0.12), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PPress())
    }
}

// MARK: - partite

struct PBadge: View {
    let url: String
    let name: String
    var size: CGFloat = 46
    var body: some View {
        PImage(url: url.isEmpty ? nil : url, size: "w185", mode: .fit) {
            Text(String(name.prefix(3)).uppercased()).font(.system(size: size * 0.3, weight: .bold)).foregroundStyle(.white.opacity(0.8))
        }
        .frame(width: size, height: size)
    }
}

/// Squadre, campionato, giorno e ora italiani, stato. Il risultato solo se lo dà la fonte.
struct PEventCard: View {
    @ObservedObject var s: PlatformSession
    let x: RealItem
    var body: some View {
        if let e = x.ev {
            let teams = x.t.components(separatedBy: " - ")
            Button { s.openEvent(x) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 14) {
                        PBadge(url: e.h, name: teams.first ?? ""); PBadge(url: e.a, name: teams.last ?? "")
                        Spacer(minLength: 0)
                    }
                    Text(x.t).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    PEventState(e: e)
                    Text(PFmt.join([e.c, e.g.isEmpty ? nil : "\(e.g)ª giornata"], ", ")).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                .padding(14).frame(width: 236, alignment: .leading)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(e.stato == "off" || e.stato == "fine" ? 0.72 : 1)
            }
            .buttonStyle(PPress())
            .accessibilityElement(children: .ignore).accessibilityLabel(PFmt.join([x.t, e.dice, e.c], ", ")).accessibilityAddTraits(.isButton)
        }
    }
}
struct PEventState: View {
    let e: RealEvent
    var size: CGFloat = 13.5
    var body: some View {
        HStack(spacing: 6) {
            if e.live { Circle().fill(Color(hex: 0xff3b30)).frame(width: 8, height: 8) }
            Text(PFmt.capital(e.dice)).font(.system(size: size, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct PEventSheet: View {
    @ObservedObject var s: PlatformSession
    let x: RealItem
    /// Lo stato cambia mentre il foglio è aperto.
    private var now: RealItem { s.shows.lazy.flatMap { $0.events }.first { $0.id == x.id } ?? x }
    var body: some View {
        if let e = now.ev {
            let teams = x.t.components(separatedBy: " - "), ch = s.channel(for: now)
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 34) { PBadge(url: e.h, name: teams.first ?? "", size: 84); PBadge(url: e.a, name: teams.last ?? "", size: 84) }.padding(.top, 34)
                    Text(x.t).font(.system(size: 24, weight: .bold)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    PEventState(e: e, size: 17)
                    Text(PFmt.join([e.c, e.g.isEmpty ? nil : "\(e.g)ª giornata", e.v], ", ")).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    VStack(spacing: 10) {
                        if let ch { PRealButton(text: "Guarda su \(ch.name)", main: true) { s.play(ch, in: s.data.channels) } }
                        PRealButton(text: "Guarda su \(s.id.name)", main: ch == nil) { s.openOutside(nil) }
                        PRealButton(text: "Cerca nelle tue liste", main: false) { s.searchLists(teams.first ?? x.t) }
                    }
                    .padding(.top, 8)
                    Text("Data e ora italiane. " + (s.shows.first { $0.events.contains { $0.id == x.id } }.map { "Fonte: \($0.src). " } ?? "") + (s.real?.nota ?? ""))
                        .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20).padding(.bottom, 30).frame(maxWidth: .infinity)
            }
            .foregroundStyle(.white).background(Color(hex: 0x14171d).ignoresSafeArea())
        }
    }
}

struct PRealButton: View {
    let text: String
    let main: Bool
    let go: () -> Void
    var body: some View {
        Button(action: go) {
            Text(text).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(main ? .black : .white)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48)
                .background(main ? Color.white : Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PPress())
    }
}

// MARK: - scheda ufficiale

struct PRealSheet: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let ref: RealRef
    @State private var x: RealSheet?
    @State private var loading = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        let own = s.mine[ref.key], back = PText.clean(x?.back) ?? t.backdrop, tall = PText.clean(x?.tall) ?? t.poster
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PImage(url: back ?? tall, size: "w780") { PTone.color(t.name) }
                    .frame(height: back == nil && tall != nil ? 340 : 226)
                    .overlay { LinearGradient(colors: [.clear, Color(hex: 0x14171d)], startPoint: .center, endPoint: .bottom) }
                VStack(alignment: .leading, spacing: 12) {
                    Text(t.name).font(.system(size: 27, weight: .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    let meta = x?.meta ?? [t.year, t.kindLabel].compactMap { $0 }
                    if !meta.isEmpty { Text(PFmt.join(meta, "  ")).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.72)) }
                    if let w = PText.clean(x?.when) ?? PText.clean(ref.says) { Text(PFmt.capital(w)).font(.system(size: 15, weight: .semibold)) }
                    buttons(own)
                    if loading { ProgressView().tint(.white).frame(maxWidth: .infinity).padding(8) }
                    if let p = PText.clean(x?.plot) ?? t.plot { PPlot(text: p, lines: 8, font: .system(size: 15.5)) }
                    if let c = PText.clean(x?.cast) { Text("Con: \(c)").font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.78)) }
                    if let w = PText.clean(x?.why) { note(w) }
                    if x?.noKey == true { PRealButton(text: "Collega le fonti gratuite", main: false) { s.closeSheet { s.openKeys() } } }
                    if let w = PText.clean(x?.src) { note("Fonte: \(w)") }
                }
                .padding(.horizontal, 18).padding(.bottom, 30)
            }
        }
        .foregroundStyle(.white).background(Color(hex: 0x14171d).ignoresSafeArea())
        .task { x = await RealNews.shared.sheet(ref.platform, ref.key); loading = false }
    }
    @ViewBuilder private func buttons(_ own: PTitle?) -> some View {
        VStack(spacing: 10) {
            if let own {
                PRealButton(text: "Guarda dalle tue liste", main: true) { s.play(own) }
                PRealButton(text: "Apri la scheda", main: false) { s.show(own) }
            }
            PRealButton(text: "Guarda su \(s.id.name)", main: own == nil) { s.openOutside(x?.url) }
            if let yt = PText.clean(x?.yt), let u = URL(string: "https://www.youtube.com/watch?v=\(yt)") { PRealButton(text: "Trailer", main: false) { openURL(u) } }
            if own == nil { PRealButton(text: "Cerca nelle tue liste", main: false) { s.searchLists(t.name) } }
        }
    }
    private func note(_ t: String) -> some View {
        Text(t).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - chiavi

/// Le due chiavi gratuite: si incollano qui, si provano subito e restano nel Portachiavi dell'iPhone.
struct RealKeysSection: View {
    @ObservedObject private var news = RealNews.shared
    @State private var text: [RealKey: String] = [:]
    @State private var said: [RealKey: String] = [:]
    @State private var busy: RealKey?

    var body: some View {
        ForEach(RealKey.allCases) { k in
            Section {
                if news.keys.contains(k) {
                    Label("Collegata", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Togli da questo iPhone", role: .destructive) { send(k, "") }
                } else {
                    SecureField("Incolla la chiave \(k.name)", text: Binding(get: { text[k] ?? "" }, set: { text[k] = $0 }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(busy == k ? "Provo…" : "Prova e salva") { send(k, text[k] ?? "") }
                        .disabled(busy != nil || (text[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let u = URL(string: k.page) { Link(destination: u) { Label("Dove si trova la chiave", systemImage: "key") } }
                }
                if let m = said[k], !m.isEmpty { Text(m).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Novità: \(k.name)") } footer: { Text(k.use) }
        }
    }
    private func send(_ k: RealKey, _ v: String) {
        busy = k
        Task { @MainActor in
            said[k] = await news.set(k, v)
            if news.keys.contains(k) { text[k] = "" }
            busy = nil
        }
    }
}
struct RealKeysSheet: View {
    let close: () -> Void
    var body: some View {
        NavigationStack {
            Form { RealKeysSection() }
                .navigationTitle("Fonti gratuite").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Fine", action: close) } }
        }
    }
}
