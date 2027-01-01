import SwiftUI
import UIKit
import XtreamKit

// TIM Vision per iPhone. Schede: HOME, CERCA, SERIE, Altro.
// Il fornitore per TIM ha solo serie e nessun canale: la scheda TV dell'app vera qui non c'è.

private enum TimLook {
    static let bg = Color(hex: 0x001135)
    static let blue = Color(hex: 0x0032a1)
    static let button = Color(hex: 0x003263)
    static let cyan = Color(hex: 0x00b5e2)
    static let link = Color(hex: 0x35c8f0)
    static let line = Color(hex: 0x1ea8d3)
    static let red = Color(hex: 0xd50017)
    static let prog = Color(hex: 0xe4203a)
    static let track = Color(hex: 0xaab0be, 0.62)
    static let mute = Color(hex: 0x98a1b3)
    static let off = Color(hex: 0x8ca3d4)
    static let soft = Color(hex: 0xb9c8ef)
    static let delete = Color(hex: 0xff8a82)
    static let sheet = Color(hex: 0x0a1a3f)
    static func futura(_ size: CGFloat) -> Font { .custom("Futura-Bold", fixedSize: size) }
    /// Una parte della larghezza dello schermo: le misure dell'app sono tutte in proporzione.
    @MainActor static func w(_ part: CGFloat) -> CGFloat { PScreen.width * part }
    @MainActor static var inset: CGFloat { w(0.034) }
    @MainActor static var gap: CGFloat { w(0.019) }
}

enum TimApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "HOME", icon: "tim-home"),
        PTab(id: "find", label: "CERCA", icon: "tim-find"),
        PTab(id: "serie", label: "SERIE", icon: "tim-cam"),
        PTab(id: "more", label: "Altro", icon: "tim-more")
    ]
    static let background = TimLook.bg
    static let tint = TimLook.prog
    static let barHeight: CGFloat = 46

    static func barSpace(_ s: PlatformSession) -> CGFloat {
        if let last = s.path.last, case .title = last { return 0 }
        return barHeight
    }
    static func bar(_ s: PlatformSession) -> AnyView {
        // Nella scheda di una serie la barra non c'è, come nell'app.
        if let last = s.path.last, case .title = last { return AnyView(EmptyView()) }
        return AnyView(PTabBar(s: s, tabs: tabs, height: 46, background: Color(hex: 0x0033a1), on: Color(hex: 0x12c2ee), off: Color(hex: 0xa9bdee),
                               iconSize: 24, spacing: 4, font: .system(size: 10.5), fontOn: .system(size: 10.5, weight: .semibold), tracking: 0.4))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "find": return AnyView(TimFindTab(s: s))
        case "serie": return AnyView(TimSeriesTab(s: s))
        case "more": return AnyView(TimMoreTab(s: s))
        default: return AnyView(TimHomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TimTitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(TimGridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(TimGridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page(let name): return AnyView(TimMinePage(s: s, start: name))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(TimControls(c: c)) }
}

// MARK: - playlist e menu

@MainActor private func timPlaylist(_ t: PTitle, _ s: PlatformSession) {
    guard let t = s.own(t) else { s.say("Nella playlist vanno solo i titoli delle tue liste"); return }
    s.say(s.store.toggleList(t, app: s.app) ? "Aggiunto alla playlist" : "Tolto dalla playlist")
}

private extension View {
    /// Come `pMenu`, con le parole di TIM per la playlist.
    @MainActor func timMenu(_ t: PTitle, _ s: PlatformSession, resume r: PResume? = nil) -> some View {
        contextMenu { TimMenu(s: s, t: t, resume: r) }
    }
}
private struct TimMenu: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let resume: PResume?
    var body: some View {
        // Titolo ufficiale che nelle liste non c'è: si può solo aprire la sua scheda.
        if let own = s.own(t) { mine(own) } else { Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") } }
    }
    @ViewBuilder private func mine(_ t: PTitle) -> some View {
        let saved = s.inList(t)
        Button { s.play(t) } label: { Label(s.resume(of: t) == nil ? "Riproduci" : "Riprendi", systemImage: "play.fill") }
        Button { timPlaylist(t, s) } label: {
            Label(saved ? "Togli dalla playlist" : "Aggiungi alla playlist", systemImage: saved ? "minus.circle" : "plus.circle")
        }
        if t.isSeries {
            Button { s.toggleMenuSeason(t) } label: { Label(s.seasonMenuLabel(t), systemImage: "arrow.down.circle") }
        } else {
            Button { s.toggleDownload(t) } label: { Label(PDownloadIcon.label(s.download(t.id)), systemImage: "arrow.down.circle") }
        }
        Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
        if let resume {
            Button(role: .destructive) { s.removeResume(resume) } label: { Label("Togli da Continua a guardare", systemImage: "xmark.circle") }
        }
    }
}

// MARK: - pezzi

/// Riga in alto: freccia nel cerchio, titolo al centro, a destra trasmetti e impostazioni (o altro).
private struct TimHead<L: View, R: View>: View {
    @ObservedObject var s: PlatformSession
    @ViewBuilder var label: () -> L
    @ViewBuilder var right: () -> R
    var body: some View {
        ZStack {
            label().font(.system(size: 16, weight: .semibold)).lineLimit(1).padding(.horizontal, 96).accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Button { s.back() } label: { TimRound(icon: "back") }
                    .buttonStyle(PPress()).accessibilityLabel(s.path.isEmpty ? "Torna a Tecno" : "Indietro")
                Spacer(minLength: 0)
                right()
            }
        }
        .padding(.horizontal, 6).frame(height: 50)
    }
}
private struct TimRound: View {
    let icon: String
    var body: some View {
        PIcon(icon, 17).frame(width: 31, height: 31).background(Color(hex: 0x00275a), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}
private struct TimHeadButtons: View {
    let s: PlatformSession
    var cast = true
    var profile = true
    var body: some View {
        HStack(spacing: 0) {
            if cast { PIconButton("cast", "Trasmetti", size: 27) { s.castHint() } }
            if profile {
                Button { s.openSettings() } label: {
                    Text("T").font(.system(size: 14, weight: .bold)).frame(width: 28, height: 28)
                        .background(Color(hex: 0x1f7fa6), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("Impostazioni")
            }
        }
    }
}

/// Barra rossa di quanto si è visto, staccata dai bordi dell'immagine.
private struct TimProgress: View {
    let value: Double
    var body: some View {
        PBar(value: value, tint: TimLook.prog, track: TimLook.track, rounded: true).padding(.horizontal, 4).padding(.bottom, 5)
    }
}

/// Fascia rossa in cima all'immagine: titoli appena arrivati nelle liste dell'utente.
private struct TimBand: View {
    var big = false
    var body: some View {
        Text("ULTIMI ARRIVI").font(.system(size: big ? 11 : 9, weight: .bold)).tracking(big ? 1.2 : 0.8).foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: big ? 18 : 14).background(TimLook.red)
    }
}

private struct TimLine<C: View>: View {
    let title: String
    var more: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text(title).font(.system(size: 21, weight: .medium)).lineLimit(2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let more {
                    Button(action: more) {
                        Text("Vedi tutti").font(.system(size: 14)).foregroundStyle(Color(hex: 0xa9bdee)).padding(.leading, 14)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PPress()).padding(.vertical, -9).accessibilityLabel("Vedi tutti, \(title)")
                }
            }
            .padding(.horizontal, TimLook.inset)
            PLine(spacing: TimLook.gap, inset: TimLook.inset, content: content)
        }
        .padding(.top, 21).frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct TimTitleText: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 21, weight: .medium)).padding(.horizontal, TimLook.inset).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Locandina 3:4. Senza `width` riempie la colonna.
private struct TimPoster: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var band = false
    var width: CGFloat?
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t)
                .overlay(alignment: .top) { if band && t.isNew { TimBand() } }
                .aspectRatio(3 / 4, contentMode: .fit).frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", ")).timMenu(t, s)
    }
}
/// Fila di locandine.
private struct TimPosters: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var band = false
    var limit = 20
    var body: some View {
        if !titles.isEmpty {
            TimLine(title: name) { ForEach(titles.prefix(limit)) { TimPoster(s: s, t: $0, band: band, width: TimLook.w(0.298)) } }
        }
    }
}
/// Sezioni ufficiali con le locandine di TIM.
private struct TimOfficial: View {
    @ObservedObject var s: PlatformSession
    var rest = false
    var body: some View {
        PRealRows(s: s, part: rest ? .rest : .first, inset: TimLook.inset, titleFont: .system(size: 21, weight: .medium)) { x in
            TimPosters(s: s, name: x.title, titles: x.titles, limit: x.titles.count)
        }
    }
}
private struct TimGrid3: View {
    @ObservedObject var s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: TimLook.gap), count: 3), spacing: TimLook.gap) {
            ForEach(titles) { TimPoster(s: s, t: $0) }
        }
        .padding(.horizontal, TimLook.inset).padding(.top, 10)
    }
}

/// Immagine larga con nome e riga grigia sotto. Con `r` riprende da dove eri.
private struct TimWide: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var r: PResume?
    var width: CGFloat?
    var body: some View {
        Button { if let r { s.play(r) } else { s.show(t) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                PArt(title: t, shape: .wide, showName: false)
                    .overlay(alignment: .top) { if r == nil && t.isNew { TimBand() } }
                    .overlay(alignment: .bottom) { if let r { TimProgress(value: r.fraction) } }
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 3))
                Text(t.name).font(.system(size: 16)).lineLimit(r == nil ? 2 : 1).multilineTextAlignment(.leading).padding(.top, 7)
                Text(note).font(.system(size: 14)).foregroundStyle(TimLook.mute).lineLimit(1).padding(.top, 1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.name, t.note, note], ", ")).timMenu(t, s, resume: r)
    }
    private var note: String {
        if let r { return PFmt.join([r.episodeLabel, r.leftLabel], ", ") }
        let text = PFmt.join([t.year, t.genres.first], ", ")
        return text.isEmpty ? (t.kindLabel == "Serie" ? "Serie TV" : t.kindLabel) : text
    }
}

// MARK: - immagini grandi in cima

private struct TimOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Ferma lo scorrimento orizzontale su ogni immagine e lascia vedere un pezzo della successiva.
private struct TimPaging: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context: Context) { v.apply() }
    final class Probe: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        override func layoutSubviews() { super.layoutSubviews(); apply() }
        func apply() {
            var v = superview
            while let x = v {
                if let scroll = x as? UIScrollView {
                    scroll.isPagingEnabled = true
                    scroll.clipsToBounds = false
                    return
                }
                v = x.superview
            }
        }
    }
}

private struct TimHeroes: View {
    @ObservedObject var s: PlatformSession
    let titles: [PTitle]
    var band = false
    @State private var page = 0

    var body: some View {
        let width = TimLook.w(0.934), step = width + TimLook.w(0.0166)
        if !titles.isEmpty {
            VStack(spacing: 9) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(titles) { t in card(t, width).frame(width: step, alignment: .leading) }
                    }
                    .background(TimPaging())
                    .background {
                        GeometryReader { g in Color.clear.preference(key: TimOffsetKey.self, value: -g.frame(in: .named("timhero")).minX) }
                    }
                }
                .coordinateSpace(name: "timhero")
                .id(titles.count)       // arrivano i titoli ufficiali: si riparte dal primo, mai oltre l'ultimo
                .onPreferenceChange(TimOffsetKey.self) { [shown = $page, last = titles.count - 1] x in
                    let n = min(max(Int((x / step).rounded()), 0), last)
                    if n != shown.wrappedValue { shown.wrappedValue = n }
                }
                .frame(width: step, height: width * 9 / 16)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, TimLook.w(0.033))
                PDots(count: titles.count, page: min(page, titles.count - 1), off: Color(hex: 0x33415f), size: 6)
            }
            .padding(.top, 18).padding(.bottom, 9)
        }
    }
    private func card(_ t: PTitle, _ width: CGFloat) -> some View {
        // La data sta sopra il nome: la riga in fondo all'immagine lo coprirebbe.
        var art = t
        art.note = nil
        let says = t.real?.says ?? ""
        return Button { s.show(t) } label: {
            PArt(title: art, shape: .wide, showName: false)
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: Color(hex: 0x00081e, 0.75), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 3) {
                        if !says.isEmpty { Text(says).font(.system(size: 14, weight: .semibold)).lineLimit(2) }
                        Text(t.name).font(.system(size: 28, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.7)
                    }
                    .multilineTextAlignment(.center).foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 4, y: 1)
                    .padding(.horizontal, width * 0.12).padding(.bottom, width * 0.045)
                }
                .overlay(alignment: .top) { if band && t.isNew { TimBand(big: true) } }
                .frame(width: width, height: width * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain).accessibilityLabel(PFmt.join([t.name, says], ", ")).timMenu(t, s)
    }
}

// MARK: - HOME

/// Riquadro con la scritta su una striscia scura in basso.
private struct TimTile<Art: View>: View {
    let name: String
    var ratio: CGFloat = 4 / 3
    var bar: CGFloat = 16
    let action: () -> Void
    @ViewBuilder var art: () -> Art
    var body: some View {
        Button(action: action) {
            art().aspectRatio(ratio, contentMode: .fit).frame(width: TimLook.w(0.298))
                .overlay(alignment: .bottom) {
                    Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.white)
                        .padding(.horizontal, 2).frame(maxWidth: .infinity).frame(height: bar).background(Color(hex: 0x06080e, 0.82))
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(PPress()).accessibilityLabel(name)
    }
}

/// Ciak a strisce del riquadro "I miei contenuti".
private struct TimClap: View {
    var body: some View {
        Canvas { g, size in
            let k = max(size.width / 120, size.height / 90)
            g.scaleBy(x: k, y: k)
            let sky = Gradient(colors: [Color(hex: 0x5b74e8), Color(hex: 0xc05af0)])
            g.fill(Path(CGRect(x: 0, y: 0, width: 120, height: 90)),
                   with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 120, y: 90)))
            g.fill(Path(CGRect(x: -6, y: 42, width: 122, height: 60)), with: .color(Color(hex: 0x1d1f25)))
            timStripes(g, CGRect(x: -6, y: 42, width: 122, height: 12))
            var top = g
            top.translateBy(x: -6, y: 40)
            top.rotate(by: .degrees(-13))
            timStripes(top, CGRect(x: 0, y: -12, width: 122, height: 12))
        }
        .accessibilityHidden(true)
    }
}
private func timStripes(_ context: GraphicsContext, _ r: CGRect) {
    var g = context
    g.clip(to: Path(r))
    g.fill(Path(r), with: .color(Color(hex: 0x16181d)))
    for i in 0..<6 {
        let x = r.minX + CGFloat(i) * 26
        var p = Path()
        p.move(to: CGPoint(x: x, y: r.minY))
        p.addLine(to: CGPoint(x: x + 13, y: r.minY))
        p.addLine(to: CGPoint(x: x + 4, y: r.maxY))
        p.addLine(to: CGPoint(x: x - 9, y: r.maxY))
        p.closeSubpath()
        g.fill(p, with: .color(Color(hex: 0xf3f4f6)))
    }
}

private let timMystery = ["Crime", "Misteri", "Thriller"]
private let timWorlds = ["Fantascienza e fantasy", "Fantascienza", "Azione e avventura", "Avventura"]

private struct TimHomeTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            TimHead(s: s) {
                HStack(spacing: 8) { PMark(id: .tim, size: 28, radius: 7); Text("TIM Vision").font(.system(size: 21, weight: .semibold)) }
            } right: { TimHeadButtons(s: s) }
            PScroll(top: s.scrollTop) {
                TimHeroes(s: s, titles: hero)
                TimOfficial(s: s)
                tiles
                TimPosters(s: s, name: s.data.ranked ? "I più votati nelle tue liste" : "Dalle tue liste", titles: picks)
                TimPosters(s: s, name: "Ultimi arrivi nelle tue liste", titles: s.data.recent)
                started
                TimPosters(s: s, name: "Gialli e thriller", titles: s.data.titles(inAny: timMystery))
                TimOfficial(s: s, rest: true)
            }
        }
    }
    private var hero: [PTitle] { s.hero.isEmpty ? Array(s.data.top10.prefix(6)) : s.hero }

    /// I voti più alti fra i titoli che non sono già in cima o fra gli ultimi arrivi.
    private var picks: [PTitle] {
        let shown = Set(hero.map { $0.id })
        let l = s.data.titles.filter { !$0.isNew && !shown.contains($0.id) && $0.rating <= 9.4 }
        return Array(l.sorted { $0.rating > $1.rating }.prefix(20))
    }
    /// Al posto di "Canali TV" e "Sport", che qui non esistono, due generi.
    private var genres: [PGenre] {
        let l = s.data.genres
        return l.filter { $0.name == "Documentari" } + l.filter { $0.name != "Documentari" }.prefix(2)
    }
    private var tiles: some View {
        PLine(spacing: TimLook.gap, inset: TimLook.inset) {
            TimTile(name: "I miei contenuti", action: { s.push(.page("list")) }) { TimClap() }
            if let t = s.data.titles.first(where: { $0.backdrop != nil }) ?? s.data.titles.first {
                TimTile(name: "Serie", action: { s.go("serie") }) { PArt(title: t, shape: .wide, showName: false) }
            }
            ForEach(genres) { g in
                TimTile(name: g.name, action: { s.push(.genre(g.name)) }) {
                    if let t = g.titles.first(where: { $0.backdrop != nil }) ?? g.titles.first { PArt(title: t, shape: .wide, showName: false) }
                }
            }
        }
    }
    @ViewBuilder private var started: some View {
        let l = s.resumes
        if !l.isEmpty {
            TimLine(title: "Continua a guardare", more: { s.push(.page("cont")) }) {
                ForEach(l) { TimWide(s: s, t: $0.title, r: $0, width: TimLook.w(0.457)) }
            }
        }
    }
}

// MARK: - CERCA

private struct TimFindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @FocusState private var focus: Bool

    private var empty: Bool { q.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            TimHead(s: s) { Text("Cerca") } right: { TimHeadButtons(s: s, cast: false) }
            field
            Color(hex: 0x15277a).frame(height: 1).padding(.horizontal, 12).padding(.top, 10)
            PScroll(top: s.scrollTop) { if empty { trends } else { results } }
        }
    }
    private var field: some View {
        HStack(spacing: 8) {
            PIcon("search", 25)
            TextField("", text: $q, prompt: Text("Cerca").foregroundColor(.white))
                .font(.system(size: 20)).foregroundStyle(.white).tint(TimLook.link)
                .focused($focus).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("Cerca in TIM Vision")
            if !q.isEmpty { PIconButton("x", "Cancella", size: 18) { q = "" }.padding(.trailing, -6) }
        }
        .padding(.horizontal, 9).frame(height: 46).background(Color(hex: 0x1c2948), in: RoundedRectangle(cornerRadius: 9))
        .overlay { if focus { RoundedRectangle(cornerRadius: 9).stroke(Color(hex: 0x08bbe8), lineWidth: 2) } }
        .padding(.horizontal, TimLook.w(0.044)).contentShape(Rectangle()).onTapGesture { focus = true }
    }
    private var trends: some View {
        let new = Array(s.data.recent.prefix(2))
        let l = new + s.data.top10.filter { !new.contains($0) }
        return VStack(spacing: 0) {
            TimTitleText(text: s.data.ranked ? "Ultimi arrivi e più votati nelle tue liste" : "Dalle tue liste")
            grid(Array(l.prefix(10)))
        }
    }
    @ViewBuilder private var results: some View {
        let l = s.data.search(q), other = official(l)
        if l.isEmpty && other.isEmpty {
            PEmpty(title: "Nessun risultato", text: "Prova con una parola sola, per esempio il nome di un attore o un genere.")
        } else {
            if !l.isEmpty { TimTitleText(text: s.data.movies.isEmpty ? "Serie" : "Titoli"); grid(l) }
            if !other.isEmpty { TimTitleText(text: "Altri titoli di TIM Vision").padding(.top, l.isEmpty ? 0 : 14); grid(other) }
        }
    }
    /// Titoli ufficiali che non sono già fra i risultati, una volta sola.
    private func official(_ hit: [PTitle]) -> [PTitle] {
        let words = PText.key(q).split(separator: " ").map(String.init)
        var seen = Set(hit.map { $0.id })
        return s.shows.flatMap { $0.titles }.filter { t in words.allSatisfy { t.searchKey.contains($0) } && seen.insert(s.own(t)?.id ?? PTitle.bare(t.id)).inserted }
    }
    private func grid(_ l: [PTitle]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: TimLook.w(0.041), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 13) {
            ForEach(l) { TimWide(s: s, t: $0) }
        }
        .padding(.horizontal, TimLook.inset)
    }
}

// MARK: - SERIE

private struct TimSeriesTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let new = s.data.recent
        VStack(spacing: 0) {
            TimHead(s: s) { Text("") } right: { TimHeadButtons(s: s) }
            PScroll(top: s.scrollTop) {
                TimHeroes(s: s, titles: hero, band: true)
                TimPosters(s: s, name: "Ultimi arrivi nelle tue liste", titles: new, band: true)
                TimPosters(s: s, name: "Altri mondi", titles: s.data.titles(inAny: timWorlds))
                TimPosters(s: s, name: "Gialli e thriller", titles: s.data.titles(inAny: timMystery))
                if !s.data.genres.isEmpty {
                    TimLine(title: "Generi") { ForEach(s.data.genres) { tile($0) } }
                }
                if !s.data.series.isEmpty {
                    TimTitleText(text: "Tutte le serie")
                    TimGrid3(s: s, titles: s.data.series)
                }
            }
        }
    }
    /// Serie ufficiali; se non ce ne sono, tre ultimi arrivi delle liste e poi i voti più alti.
    private var hero: [PTitle] {
        let real = s.hero.filter { $0.kindLabel == "Serie" }
        if !real.isEmpty { return real }
        let new: [PTitle] = Array(s.data.recent.filter { $0.backdrop != nil }.prefix(3))
        let best: [PTitle] = s.data.top10.filter { !new.contains($0) }
        return Array((new + best).prefix(6))
    }
    private func tile(_ g: PGenre) -> some View {
        TimTile(name: g.name, ratio: 3 / 4, bar: 22, action: { s.push(.genre(g.name)) }) {
            if !g.titles.isEmpty { PArt(title: g.titles[g.name.count % g.titles.count]) }
        }
    }
}

private struct TimGridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            TimHead(s: s) { Text(name) } right: { TimHeadButtons(s: s, profile: false) }
            PScroll { if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { TimGrid3(s: s, titles: titles) } }
        }
    }
}

// MARK: - Altro

private struct TimMoreTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let saved = s.myList.count, started = s.resumes.count, files = s.downloadGroups.reduce(0) { $0 + $1.items.count }
        VStack(spacing: 0) {
            TimHead(s: s) { Text("Altro") } right: { TimHeadButtons(s: s) }
            PScroll(top: s.scrollTop) {
                VStack(spacing: 0) {
                    item("tim-clap", "I miei contenuti", "\(saved) in playlist, \(files) download") { s.push(.page("list")) }
                    item("play", "Continua a guardare", started == 1 ? "1 titolo iniziato" : "\(started) titoli iniziati") { s.push(.page("cont")) }
                    item("tim-star", "Opinioni", "I titoli che hai votato") { s.push(.page("like")) }
                    item("down", "Download", "Tutti quelli di Tecno") { s.openDownloads() }
                    item("gear", "Preferenze", "Le impostazioni di Tecno") { s.openSettings() }
                }
                .padding(.horizontal, TimLook.inset).padding(.top, 6)
            }
        }
    }
    private func item(_ icon: String, _ name: String, _ note: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                PIcon(icon, 24).foregroundStyle(TimLook.link)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 17))
                    Text(note).font(.system(size: 13)).foregroundStyle(TimLook.mute)
                }
                Spacer(minLength: 0)
                PIcon("next", 17).foregroundStyle(TimLook.off)
            }
            .frame(minHeight: 64).overlay(alignment: .bottom) { Color(hex: 0x15264f).frame(height: 1) }.contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

// MARK: - I miei contenuti

private struct TimMinePage: View {
    @ObservedObject var s: PlatformSession
    @State private var tab: String
    @State private var edit = false
    private static let names: [(id: String, label: String)] = [("list", "PLAYLIST"), ("dl", "DOWNLOADS"), ("cont", "CONTINUA A GUARDARE"), ("like", "OPINIONI")]

    init(s: PlatformSession, start: String) {
        _s = ObservedObject(wrappedValue: s)
        _tab = State(initialValue: Self.names.contains { $0.id == start } ? start : "list")
    }

    var body: some View {
        let can = (tab == "dl" && !s.downloadGroups.isEmpty) || (tab == "cont" && !s.resumes.isEmpty)
        VStack(spacing: 0) {
            TimHead(s: s) { Text("I miei contenuti") } right: {
                if can {
                    Button(edit ? "Fine" : "Modifica") { edit.toggle() }.font(.system(size: 15, weight: .semibold)).foregroundStyle(TimLook.link)
                        .padding(.horizontal, 8).frame(minHeight: 44)
                }
            }
            tabs
            PScroll {
                switch tab {
                case "dl": downloads
                case "cont": started
                case "like": votes
                default: playlist
                }
            }
            .id(tab)
        }
    }
    private var tabs: some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: TimLook.w(0.05)) {
                    ForEach(Self.names, id: \.id) { x in
                        Button { tab = x.id; edit = false } label: {
                            Text(x.label).font(.system(size: 14.5, weight: .bold)).foregroundStyle(x.id == tab ? .white : TimLook.off)
                                .frame(minWidth: 44, minHeight: 48)
                                .overlay(alignment: .bottom) { if x.id == tab { TimLook.line.frame(height: 2) } }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(x.id == tab ? .isSelected : []).id(x.id)
                    }
                }
                .padding(.horizontal, TimLook.inset)
            }
            .onAppear { r.scrollTo(tab, anchor: .center) }
            .onChange(of: tab) { t in withAnimation { r.scrollTo(t, anchor: .center) } }
        }
        .frame(height: 48).padding(.top, 5)
    }

    @ViewBuilder private var playlist: some View {
        let l = s.myList
        if l.isEmpty { PEmpty(title: "La playlist è vuota", text: "Apri una serie e tocca la stella.") } else { TimGrid3(s: s, titles: l) }
    }

    @ViewBuilder private var started: some View {
        let l = s.resumes
        if l.isEmpty { PEmpty(title: "Niente da continuare", text: "Qui trovi le serie che hai iniziato.") }
        LazyVStack(spacing: 0) {
            ForEach(l) { r in
                TimMineRow(t: r.title, first: r.episodeLabel ?? "Film", second: r.leftLabel, value: r.fraction, action: { s.play(r) }) {
                    if edit { remove(r.title.name) { s.removeResume(r) } }
                }
                .timMenu(r.title, s, resume: r)
            }
        }
    }

    @ViewBuilder private var downloads: some View {
        let l = s.downloadGroups
        if l.isEmpty { PEmpty(title: "Nessun download", text: "Apri una serie e tocca «Scaricare».") }
        LazyVStack(spacing: 0) {
            ForEach(l) { g in
                TimMineRow(t: g.title, first: label(g), second: size(g), action: { play(g) }) {
                    if edit {
                        remove(g.title.name) { s.askDelete(g.items.map { $0.item }, name: g.title.name) }
                    } else {
                        PIconButton("info", "Dettagli del download") { details(g) }
                    }
                }
            }
        }
    }
    private func label(_ g: PDownloadGroup) -> String {
        guard let n = g.season else { return "Film" }
        return "\(n == 0 ? "Extra" : "S\(n)"), \(PFmt.episodes(g.items.count))"
    }
    private func size(_ g: PDownloadGroup) -> String {
        let busy = g.items.first { $0.item.state != .completed }
        return PFmt.join([s.downloads.formatBytes(g.bytes), busy?.stateLabel], ", ")
    }
    /// La puntata da riprendere se è scaricata, altrimenti la prima pronta.
    private func play(_ g: PDownloadGroup) {
        let ready = g.items.filter { $0.item.state == .completed }
        let key = s.resume(of: g.title)?.key
        if let d = ready.first(where: { $0.id == key }) ?? ready.first { s.play(d, of: g.title) } else { details(g) }
    }
    private func details(_ g: PDownloadGroup) { s.present([.medium, .large]) { TimDownloadSheet(s: s, id: g.id) } }

    private func remove(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button("Elimina", action: action).font(.system(size: 15, weight: .semibold)).foregroundStyle(TimLook.delete)
            .frame(minWidth: 44, minHeight: 44).padding(.trailing, 8).accessibilityLabel("Elimina \(name)")
    }

    @ViewBuilder private var votes: some View {
        let good = s.data.titles.filter { s.like($0) > 0 }, bad = s.data.titles.filter { s.like($0) < 0 }
        if good.isEmpty && bad.isEmpty { PEmpty(title: "Nessuna opinione", text: "Apri una serie e tocca la faccina.") }
        if !good.isEmpty { TimTitleText(text: "Mi piace"); TimGrid3(s: s, titles: good) }
        if !bad.isEmpty { TimTitleText(text: "Non mi piace"); TimGrid3(s: s, titles: bad) }
    }
}

private struct TimMineRow<End: View>: View {
    let t: PTitle
    let first: String
    let second: String
    var value: Double = 0
    let action: () -> Void
    @ViewBuilder var end: () -> End
    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 12) {
                    PArt(title: t, shape: .wide, showName: false)
                        .overlay(alignment: .bottom) { if value > 0 { TimProgress(value: value) } }
                        .aspectRatio(16 / 9, contentMode: .fit).frame(width: TimLook.w(0.452))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.name).font(.system(size: 16, weight: .medium)).lineLimit(2)
                        Text(first).font(.system(size: 14)).foregroundStyle(TimLook.mute)
                        Text(second).font(.system(size: 14)).foregroundStyle(TimLook.mute).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98)).accessibilityLabel("Guarda \(t.name), \(first), \(second)")
            end()
        }
        .padding(.leading, TimLook.inset).padding(.trailing, 4).padding(.vertical, 7)
    }
}

/// Le puntate scaricate di una stagione.
private struct TimDownloadSheet: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        ScrollView {
            if let g = s.downloadGroups.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 0) {
                    TimSheetTitle(text: g.title.name)
                    if let n = g.season { TimFact(name: "Stagione", value: n == 0 ? "Speciali" : "\(n)") }
                    TimFact(name: "Scaricato", value: PFmt.join([g.season == nil ? nil : PFmt.episodes(g.items.count), s.downloads.formatBytes(g.bytes)], ", "))
                    VStack(spacing: 0) { ForEach(g.items) { row($0, g.title) } }.padding(.top, 12)
                    Button { s.askDelete(g.items.map { $0.item }, name: g.title.name) } label: {
                        Text("Elimina il download").font(.system(size: 16, weight: .semibold)).foregroundStyle(TimLook.delete)
                            .frame(maxWidth: .infinity, minHeight: 50).background(TimLook.button, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(PPress(scale: 0.98)).padding(16)
                }
            } else {
                PEmpty(title: "Nessun download")
            }
        }
        .foregroundStyle(.white).background(TimLook.sheet.ignoresSafeArea())
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        HStack(spacing: 0) {
            Button { s.play(d, of: t) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(d, t)).font(.system(size: 16, weight: .medium)).lineLimit(1)
                    Text(PFmt.join([d.stateLabel, s.downloads.formatBytes(max(d.item.receivedBytes, 0))], ", ")).font(.system(size: 13)).foregroundStyle(TimLook.mute)
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if d.item.state == .paused || d.item.state == .failed {
                PIconButton("restart", "Riprendi il download") { s.downloads.resume(id: d.id) }
            } else if d.item.state != .completed {
                PIconButton("pause", "Metti in pausa il download", size: 18) { s.downloads.pause(id: d.id) }
            }
            PIconButton("x", "Elimina", size: 20) { s.askDelete([d.item], name: d.item.title) }
        }
        .padding(.leading, 20).padding(.trailing, 8)
    }
    private func name(_ d: PDownload, _ t: PTitle) -> String {
        guard let r = d.ref else { return t.name }
        return PFmt.join(["E\(r.number)", r.name], "  ")
    }
}

private struct TimSheetTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 20, weight: .bold)).lineLimit(2).padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}
private struct TimFact: View {
    let name: String
    let value: String?
    var body: some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(hex: 0xa6b0c2))
                Text(value).font(.system(size: 16)).foregroundStyle(Color(hex: 0xdbe1ea)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 11).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - scheda della serie

private struct TimTitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var tab = "ep"
    @State private var offset: CGFloat = 0
    @State private var opened = false

    private var t: PTitle { m.title }
    private var showsEpisodes: Bool { t.isSeries && tab == "ep" }

    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: $offset) {
                VStack(spacing: 0) {
                    art
                    meta
                    play
                    actions
                    texts
                }
                .background(TimLook.blue)
                low
            }
            .ignoresSafeArea(edges: .top)
            topBar
        }
        .background { VStack(spacing: 0) { TimLook.blue; TimLook.bg }.ignoresSafeArea() }
        .task {
            if m.loaded, !opened { opened = true; follow(resumed) }     // scheda già in memoria: non si aspetta il server
            await m.load(app: s.app)
            if !opened { opened = true; follow(resumed) }
        }
        // Finita una stagione guardando, si passa a quella dopo.
        .onChange(of: resumed) { n in follow(n) }
    }

    /// Stagione della puntata da riprendere.
    private var resumed: Int? { s.resume(of: t)?.ref?.season }
    private func follow(_ n: Int?) {
        if let n, m.season != n, m.seasons.contains(where: { $0.number == n }) { m.season = n }
    }

    private var topBar: some View {
        let solid = offset > TimLook.w(0.54) - 93
        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            PIconButton("cast", "Trasmetti", size: 27) { s.castHint() }
            Button { s.back() } label: { TimRound(icon: "x") }.buttonStyle(PPress()).accessibilityLabel("Chiudi")
        }
        .shadow(color: Color(hex: 0x001446, 0.7), radius: 2, y: 1)
        .padding(.horizontal, 2).frame(height: 48)
        .background(TimLook.blue.opacity(solid ? 1 : 0).ignoresSafeArea(edges: .top).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.12), value: solid)
    }

    /// L'immagine sfuma nel blu sopra e sotto.
    private var art: some View {
        let top = PScreen.top
        let height = top + TimLook.w(0.54)
        let fade = Gradient(stops: [.init(color: .clear, location: max(top - 8, 0) / height), .init(color: .black, location: (top + 34) / height),
                                    .init(color: .black, location: 0.74), .init(color: .clear, location: 0.98)])
        return PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
            .frame(height: height)
            .mask { LinearGradient(gradient: fade, startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottom) {
                Text(t.name).font(.system(size: 38, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.55).multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.55), radius: 5, y: 1).padding(.horizontal, 12).padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
            }
    }

    private var meta: some View {
        HStack(spacing: 14) {
            Text(kind).frame(maxWidth: .infinity, alignment: .leading)
            if let y = m.year { badge(y) }
            if let v = PFmt.rating(m.rating) { badge("★ \(v)").accessibilityLabel("Voto \(v) su 10") }
        }
        .font(.system(size: 13)).foregroundStyle(TimLook.soft)
        .padding(.leading, 12).padding(.trailing, 12).padding(.vertical, 2).frame(minHeight: 26)
    }
    private var kind: String {
        let genre = m.genres.first ?? (t.isSeries ? "Serie TV" : "Film")
        if !t.isSeries { return PFmt.join([genre, m.minutes.map(PFmt.minutes)], ", ") }
        let n = m.seasons.map { $0.number }.filter { $0 > 0 }
        guard let a = n.first, let b = n.last else { return genre }
        return a == b ? "\(genre) stagione \(a)" : "\(genre) stagione da \(a) a \(b)"
    }
    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).foregroundStyle(TimLook.blue).padding(.horizontal, 4).frame(height: 16).background(TimLook.soft)
    }

    /// Prima puntata della stagione scelta, quando non è quella lasciata a metà; nil = parte quella da riprendere.
    private var picked: PEpisode? {
        guard t.isSeries, m.loaded, resumed != m.season else { return nil }
        return m.episodes.first
    }
    /// "S1 E3" di quella che parte con GUARDA.
    private var target: String? {
        guard t.isSeries else { return nil }
        if let e = picked ?? PLauncher.target(t, app: s.app, model: m) { return "S\(e.season) E\(e.number)" }
        return s.resume(of: t)?.episodeLabel
    }
    private var play: some View {
        let first = picked, e = target
        let going = first == nil && (s.resume(of: t)?.fraction ?? 0) > 0
        return Button { if let first { s.play(first, of: t) } else { s.play(t) } } label: {
            HStack(spacing: 13) {
                PIcon("play", 21)
                Text("GUARDA").font(TimLook.futura(23))
                if let e { Text(e).font(.system(size: 14, weight: .semibold)) }
            }
            .foregroundStyle(TimLook.bg).frame(maxWidth: .infinity).frame(height: 58)
            .background(TimLook.cyan, in: RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(PPress(scale: 0.98)).padding(.horizontal, 4)
        .accessibilityLabel(PFmt.join([going ? "Riprendi" : "Guarda", e], " "))
    }

    // MARK: pulsanti tondi

    private var season: PSeason? { m.seasons.first { $0.number == m.season } }

    private var actions: some View {
        HStack(alignment: .top, spacing: 0) {
            download
            Button { timPlaylist(t, s) } label: {
                disc("Playlist") { PIcon(s.inList(t) ? "tim-star-fill" : "tim-star", 20).foregroundStyle(s.inList(t) ? Color(hex: 0x35d0f5) : .white) }
            }
            .buttonStyle(PPress()).accessibilityLabel(s.inList(t) ? "Togli dalla playlist" : "Aggiungi alla playlist")
            Button { opinion() } label: { disc("Opinione") { face } }
                .buttonStyle(PPress()).accessibilityLabel("Opinione").accessibilityValue(Self.opinions[opinionIndex])
            PShare(title: t) { disc("Condividi") { PIcon("tim-nodes", 20) } }
        }
        .padding(.top, 13).padding(.bottom, 28)
    }
    private func disc<I: View>(_ label: String, @ViewBuilder icon: () -> I) -> some View {
        VStack(spacing: 3) {
            icon().frame(width: 34, height: 34).background(TimLook.button, in: Circle())
            Text(label).font(.system(size: 12)).foregroundStyle(Color(hex: 0xd5dff8)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
    }
    @ViewBuilder private var download: some View {
        if t.isSeries {
            let state = season.map { s.seasonState($0) }
            Button {
                if let season { s.toggleSeason(season, of: t) } else { s.say("Le puntate non sono ancora arrivate") }
            } label: {
                disc(state == .done ? "Scaricata" : state == .busy ? "In download" : "Scaricare") {
                    PIcon(state == .done ? "check" : "tim-down", 20).foregroundStyle(state == .done || state == .busy ? Color(hex: 0x35d0f5) : .white)
                }
            }
            .buttonStyle(PPress())
            .accessibilityLabel(PFmt.join([state == .done ? "Elimina il download," : "Scarica", season?.label.lowercased()], " "))
        } else {
            let item = s.download(t.id)
            Button { s.toggleDownload(t) } label: {
                disc(item.map { PDownload(item: $0, ref: nil).stateLabel } ?? "Scaricare") { PDownloadIcon(item: item, icon: "tim-down", size: 20) }
            }
            .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(item))
        }
    }

    private static let opinions = ["Mi piace", "Non mi piace", "Nessuna opinione"]
    private var opinionIndex: Int { s.like(t) > 0 ? 0 : s.like(t) < 0 ? 1 : 2 }
    private var face: some View {
        PIcon(["tim-face-up", "tim-face-down", "tim-face-flat"][opinionIndex], 20).foregroundStyle(TimLook.button)
            .background(opinionIndex == 2 ? Color.white : Color(hex: 0x35d0f5), in: Circle())
    }
    private func opinion() {
        s.choose("Opinione", Self.opinions, selected: Self.opinions[opinionIndex], tint: TimLook.link, background: TimLook.sheet) { x in
            let now = s.like(t)
            // Ripetere lo stesso voto lo toglie.
            switch x {
            case Self.opinions[0]: if now <= 0 { s.setLike(t, 1) }
            case Self.opinions[1]: if now >= 0 { s.setLike(t, -1) }
            default: if now != 0 { s.setLike(t, now) }
            }
        }
    }

    // MARK: testi

    private var texts: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = m.plot { PPlot(text: p, font: .system(size: 17, weight: .medium), color: TimLook.soft) }
            if let c = m.cast { Text("Cast: \(c)").font(.system(size: 15)).foregroundStyle(TimLook.soft).lineLimit(2).padding(.top, 16) }
            Button { s.present([.medium, .large]) { TimInfoSheet(s: s, m: m) } } label: {
                Text("Ulteriori informazioni").font(.system(size: 22, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: TimLook.w(0.79), height: 68).background(TimLook.button, in: RoundedRectangle(cornerRadius: 2))
            }
            .buttonStyle(PPress(scale: 0.98)).frame(maxWidth: .infinity).padding(.top, 33).padding(.bottom, 13)
        }
        .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: episodi e simili

    private var low: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 24) {
                if t.isSeries { pick("EPISODI", on: showsEpisodes) { tab = "ep" } }
                pick("GUARDA ANCHE", on: !showsEpisodes) { tab = "rel" }
            }
            .padding(.horizontal, 4)
            if showsEpisodes { episodes } else { related }
        }
        .padding(.top, 6).frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading).background(TimLook.bg)
    }
    private func pick(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(TimLook.futura(18)).lineLimit(1).foregroundStyle(on ? .white : TimLook.off).padding(.horizontal, 15).frame(height: 46)
                .overlay(alignment: .bottom) { if on { TimLook.line.frame(height: 2) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private var related: some View {
        let l = s.data.similar(to: t, limit: 18)
        if l.isEmpty { PEmpty(title: "Nessun titolo simile") } else { TimGrid3(s: s, titles: l) }
    }
    private var episodes: some View {
        VStack(alignment: .leading, spacing: 0) {
            PLoadState(model: m, app: s.app)
            if !m.seasons.isEmpty { seasons }
            LazyVStack(spacing: 8) { ForEach(m.episodes) { episode($0) } }
        }
    }
    private var seasons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(m.seasons) { x in
                    let on = x.number == m.season
                    Button { m.season = x.number } label: {
                        Text(verbatim: x.number == 0 ? "Extra" : "S\(x.number)").font(.system(size: 15, weight: .bold)).foregroundStyle(on ? TimLook.bg : .white)
                            .frame(width: 69, height: 44).background(on ? TimLook.cyan : TimLook.button, in: RoundedRectangle(cornerRadius: 2))
                    }
                    .buttonStyle(PPress()).accessibilityLabel(x.label).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.top, 14).padding(.bottom, 13)
    }
    private func episode(_ e: PEpisode) -> some View {
        let done = s.progress(e), width = TimLook.w(0.57)
        let left = s.minutesLeft(e).map { "restano \($0) min" } ?? e.minutes.map { "\($0) min" }
        let own = e.name == "Episodio \(e.number)" ? nil : e.name
        return Button { s.play(e, of: t) } label: {
            HStack(spacing: 16) {
                PImage(url: e.image ?? m.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) }
                    .overlay(alignment: .bottom) { if done > 0 { TimProgress(value: done) } }
                    .frame(width: width, height: width * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("E\(e.number)").font(.system(size: 15, weight: .bold))
                        if s.isDownloaded(e.key) { PIcon("check", 15).foregroundStyle(TimLook.link) }
                    }
                    if let left { Text(left).font(.system(size: 14.5)).foregroundStyle(TimLook.mute) }
                    if let own { Text(own).font(.system(size: 13)).foregroundStyle(TimLook.mute).lineLimit(2) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 4).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.98))
        .accessibilityLabel(PFmt.join(["Episodio \(e.number)", own, left], ", "))
        .contextMenu {
            Button { s.play(e, of: t) } label: { Label("Guarda", systemImage: "play.fill") }
            if done > 0 { Button { s.play(e, of: t, fromStart: true) } label: { Label("Dall'inizio", systemImage: "arrow.counterclockwise") } }
            Button { s.toggleDownload(e, of: t) } label: { Label(PDownloadIcon.label(s.download(e.key)), systemImage: "arrow.down.circle") }
        }
    }
}

private struct TimInfoSheet: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TimSheetTitle(text: "Ulteriori informazioni")
                if let p = m.plot {
                    Text(p).font(.system(size: 16)).lineSpacing(3).foregroundStyle(Color(hex: 0xdbe1ea)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20).padding(.top, 5)
                }
                TimFact(name: "Genere", value: m.genres.joined(separator: ", "))
                TimFact(name: "Anno", value: m.year)
                TimFact(name: "Voto", value: PFmt.rating(m.rating).map { "\($0) su 10" })
                TimFact(name: "Regia", value: m.director)
                TimFact(name: "Cast", value: m.cast)
                TimFact(name: "Stagioni", value: seasons)
                if let u = m.trailer {
                    Link(destination: u) {
                        HStack(spacing: 8) { PIcon("trailer", 20); Text("Trailer") }.font(.system(size: 16, weight: .semibold)).foregroundStyle(TimLook.link)
                            .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .padding(.horizontal, 20).padding(.top, 8)
                }
                Color.clear.frame(height: 28)
            }
        }
        .foregroundStyle(.white).background(TimLook.sheet.ignoresSafeArea())
    }
    private var seasons: String {
        let lines: [String] = m.seasons.map { x in
            let name = x.number == 0 ? "Extra" : "S\(x.number)"
            return "\(name), \(PFmt.episodes(x.episodes.count))"
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - lettore

@MainActor
private struct TimControls: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c) { top } middle: { PCenter(c: c) } bottom: { bottom }
    }
    private var top: some View {
        HStack(spacing: 4) {
            PCtl("x", "Chiudi il lettore", action: c.close)
            PCtl("pip", "Finestra piccola", action: c.pip)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                if let d = c.detail { Text(d).font(.system(size: 13)).foregroundStyle(Color(hex: 0xd5dae1)).lineLimit(1) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
            PCtl("air2", "AirPlay", action: c.airPlay)
            PCtl("cc", "Audio e sottotitoli", action: c.tracks)
            if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(.system(size: 15, weight: .bold)) } }
            PMore(c: c) { PIcon("dots", 24) }
        }
    }
    private var bottom: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                if c.live {
                    Text("LIVE").font(.system(size: 11, weight: .semibold)).tracking(0.4).padding(.horizontal, 5).padding(.vertical, 2).background(TimLook.red)
                    if let n = c.nextProgram { Text("Dopo: \(n.title)").font(.system(size: 15)).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if c.live, c.behindLive { PText2("Torna alla diretta", icon: "skipn", action: c.goLive) }
                if c.live, c.canRestartLive { PText2("Dall’inizio", icon: "restart", action: c.restart) }
                if c.hasNext { PText2("Prossimo episodio", icon: "skipn", action: c.next) }
            }
            .frame(minHeight: 44)
            if c.position != nil {
                HStack(spacing: 12) {
                    Text(c.elapsed).frame(minWidth: 48, alignment: .leading)
                    PSeek(c: c, tint: TimLook.prog, ring: .white)
                    Text(c.live ? c.total : c.remaining).frame(minWidth: 48, alignment: .trailing)
                }
                .font(.system(size: 13)).monospacedDigit()
            }
        }
    }
}
