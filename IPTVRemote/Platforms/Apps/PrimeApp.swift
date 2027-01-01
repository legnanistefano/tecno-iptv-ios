import SwiftUI
import UIKit
import XtreamKit

// Prime Video per iPhone. Schede: Home, La mia lista, Piattaforme, Scarica, Cerca.
// ESEMPIO per le altre piattaforme: un enum che dà barra, schede, pagine e comandi del lettore;
// ogni schermata è una struct con `@ObservedObject var s: PlatformSession`.

private enum Look {
    static let bg = Color(hex: 0x00040d)
    static let mute = Color(hex: 0xaab2bd)
    static let head = Color(hex: 0xc3c9d1)
    static let pill = Color(hex: 0x34373e)
    static let tile = Color(hex: 0x34343e)
    static let check = Color(hex: 0x1494ff)
    static let radius: CGFloat = 7
}

enum PrimeApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "home", iconOn: "home-fill"),
        PTab(id: "mine", label: "La mia lista", icon: "ring"),
        PTab(id: "apps", label: "Piattaforme", icon: "apps"),
        PTab(id: "dl", label: "Scarica", icon: "tray"),
        PTab(id: "find", label: "Cerca", icon: "search")
    ]
    static let background = Look.bg
    static let tint = Color.white
    static let barHeight: CGFloat = 66

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, floating: 14, height: 62, background: Color(hex: 0x262934, 0.74), blur: true,
                        off: Color(hex: 0xc6cad2), onFill: .white.opacity(0.17)))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "mine": return AnyView(MineTab(s: s))
        case "apps": return AnyView(AppsTab(s: s))
        case "dl": return AnyView(DownloadTab(s: s))
        case "find": return AnyView(FindTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(GridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(GridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page(let name): return AnyView(GridPage(s: s, name: name, titles: []))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

// MARK: - pezzi

/// Che cosa dicono le fonti ufficiali di un titolo, anche di uno delle liste.
private extension PlatformSession {
    private func official(_ t: PTitle, in id: String) -> PTitle? {
        show(id)?.titles.first { x in t.real.map { x.real?.key == $0.key } ?? (own(x) == t) }
    }
    /// Posto nella Top 10 ufficiale.
    func place(_ t: PTitle) -> Int? { (official(t, in: "topfilm") ?? official(t, in: "topserie"))?.rank }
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

/// Riga in alto: freccia, titolo, trasmetti, profilo. Sta sopra la pagina che scorre.
private struct Head<L: View>: View {
    let s: PlatformSession
    var buttons = true
    @ViewBuilder var label: () -> L
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("back", s.path.isEmpty ? "Torna a Tecno" : "Indietro") { s.back() }
            label()
            Spacer(minLength: 0)
            if buttons {
                PIconButton("cast", "Trasmetti") { s.castHint() }
                Button { s.openSettings() } label: {
                    Text("T").font(.system(size: 14, weight: .bold)).frame(width: 30, height: 30)
                        .background(Color(hex: 0x2a6d7c), in: Circle()).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Impostazioni")
            }
        }
        .padding(.horizontal, 6).frame(height: 52).background(Look.bg.ignoresSafeArea(edges: .top))
    }
}
private struct HeadTitle: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 20, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader) }
}

// MARK: pressione lunga

/// Stato di un tocco: dopo la pressione lunga il rilascio non deve valere anche come tocco.
private final class Press {
    private(set) var held = false
    private var wait: Task<Void, Never>?
    func change(_ down: Bool, _ hold: @escaping () -> Void) {
        wait?.cancel()
        if down {
            held = false
            wait = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled else { return }
                self.held = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                hold()
            }
        } else if held {
            // Il tocco può arrivare subito dopo il rilascio: si aspetta un attimo prima di riaccettarlo.
            wait = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                if !Task.isCancelled { self?.held = false }
            }
        }
    }
}

/// Segue `isPressed` del pulsante, che si annulla da sé appena la fila scorre: nessun gesto in più.
private struct HoldStyle: ButtonStyle {
    let press: Press
    let scale: CGFloat
    let hold: () -> Void
    @Environment(\.accessibilityReduceMotion) private var calm
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !calm ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { down in press.change(down, hold) }
    }
}

/// Pulsante con due azioni: tocco e pressione lunga (per VoiceOver un'azione con nome).
private struct HoldButton<L: View>: View {
    var scale: CGFloat = 0.96
    var holdName = "Altre azioni"
    let tap: () -> Void
    let hold: () -> Void
    @ViewBuilder var label: () -> L
    @State private var press = Press()
    var body: some View {
        Button { if !press.held { tap() } } label: { label() }
            .buttonStyle(HoldStyle(press: press, scale: scale, hold: hold))
            .accessibilityAction(named: Text(holdName)) { hold() }
    }
}

// MARK: immagini

/// Scritta nell'angolo in basso a destra di locandine e immagini.
private struct Own: View {
    var body: some View {
        Text("prime").font(.system(size: 11, weight: .bold)).tracking(-0.2).foregroundStyle(.white)
            .shadow(color: .black, radius: 1.5, y: 1).padding(.trailing, 6).padding(.bottom, 5).accessibilityHidden(true)
    }
}

/// Immagine 16:9 con il nome, che lascia libero l'angolo della scritta.
private struct Wide: View {
    let t: PTitle
    var font: Font = .system(size: 14, weight: .bold)
    var side: CGFloat = 10
    var end: CGFloat = 44
    var bottom: CGFloat = 9
    var body: some View {
        PImage(url: t.backdrop ?? t.poster, size: "w780") { PTone.color(t.name) }
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                Text(t.name).font(font).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .padding(.leading, side).padding(.trailing, end).padding(.bottom, bottom)
            }
            .overlay(alignment: .bottomTrailing) { Own() }
            .overlay(alignment: .topTrailing) {
                if t.real?.mine == true { PIcon("play", 10).padding(.leading, 1).frame(width: 20, height: 20).background(.black.opacity(0.65), in: Circle()).padding(6) }
            }
            .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
}

/// Locandina verticale o immagine larga.
private struct Card: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var shape: PArt.Shape = .poster
    var width: CGFloat? = 117
    var badge = true
    var number: Int?
    var body: some View {
        HoldButton(tap: { s.show(t) }, hold: { openMenu(s, t) }) {
            art
                .overlay(alignment: .topTrailing) {
                    if badge, t.real == nil, s.isFresh(t) {
                        Text("NOVITÀ").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.white, in: UnevenRoundedRectangle(bottomLeadingRadius: 4))
                    }
                }
                .aspectRatio(shape == .poster ? 2 / 3 : 16 / 9, contentMode: .fit)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: Look.radius))
        }
        .accessibilityLabel(PFmt.join([number.map { "Numero \($0)" }, t.name, t.note, t.real?.mine == true ? "nelle tue liste" : nil], ", "))
    }
    @ViewBuilder private var art: some View {
        // Dove c'è la data in fondo alla locandina, la scritta non ci sta.
        if shape == .poster { PArt(title: t).overlay(alignment: .bottomTrailing) { if (t.note ?? "").isEmpty { Own() } } } else { Wide(t: t) }
    }
}

/// Numeri della Top 10 ufficiale: solo il contorno.
@MainActor private enum Digits {
    private static var made: [Int: UIImage] = [:]
    static func image(_ n: Int) -> UIImage {
        if let i = made[n] { return i }
        let font = UIFont.systemFont(ofSize: 92, weight: .heavy)
        // strokeWidth è in percentuale del carattere: circa 2 punti. Negativo = anche il riempimento.
        let text = NSAttributedString(string: "\(n)", attributes: [
            .font: font, .kern: -6, .foregroundColor: UIColor(Look.bg),
            .strokeColor: UIColor(Color(hex: 0xaeb6c0)), .strokeWidth: -2.2
        ])
        let size = CGSize(width: ceil(text.size().width) + 12, height: ceil(font.capHeight) + 8)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            text.draw(at: CGPoint(x: 2, y: 4 - (font.ascender - font.capHeight)))
        }
        made[n] = img
        return img
    }
}

private struct Ranked: View {
    let s: PlatformSession
    let t: PTitle
    let number: Int
    private var side: CGFloat { number == 1 ? 38 : (number > 9 ? 76 : 44) }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: Digits.image(number)).padding(.bottom, 1).accessibilityHidden(true)
            Card(s: s, t: t, shape: .wide, width: 224, badge: false, number: number).padding(.leading, side)
        }
    }
}

private struct Line<C: View>: View {
    let title: String
    var action: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if let action {
                    Button(action: action) { HStack(spacing: 4) { Text(title); PIcon("next", 16) } }.frame(minHeight: 44).padding(.vertical, -11)
                } else { Text(title) }
            }
            .font(.system(size: 17, weight: .semibold)).foregroundStyle(Look.head).padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
            PLine(spacing: 9, content: content)
        }
        .padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor private func sub(_ t: PTitle) -> String { PFmt.join([t.year, t.isSeries ? "Serie TV" : t.kindLabel, t.real?.says]) }

/// Riga con immagine larga a sinistra: La mia lista, Scarica, risultati.
private struct Row: View {
    let s: PlatformSession
    let t: PTitle
    var title: String?
    var note: String?
    var action: (() -> Void)?
    /// Film: i tre puntini al posto della freccia.
    @MainActor private var dots: Bool { !t.isSeries && action == nil && !s.outside(t) }
    var body: some View {
        HStack(spacing: 0) {
            HoldButton(scale: 0.98, tap: { if let action { action() } else { s.show(t) } }, hold: { openMenu(s, t) }) { content }
                .accessibilityLabel(PFmt.join([title ?? t.name, note ?? sub(t)], ", "))
            if dots { PIconButton("dots", "Altre azioni", size: 22) { openMenu(s, t) } }
        }
        .padding(.trailing, 4)
    }
    @MainActor private var content: some View {
        HStack(spacing: 12) {
            Wide(t: t, font: .system(size: 13, weight: .bold))
                .overlay(alignment: .bottomLeading) {
                    if !t.isSeries, !s.outside(t) {
                        PIcon("play", 11).foregroundStyle(.black).padding(.leading, 1).frame(width: 24, height: 24)
                            .background(.white, in: Circle()).padding(.leading, 7).padding(.bottom, 34)
                    }
                }
                .frame(width: 155, height: 87).clipShape(RoundedRectangle(cornerRadius: Look.radius))
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? t.name).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                Text(note ?? sub(t)).font(.system(size: 14)).foregroundStyle(Look.mute).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !dots { PIcon("next", 20).frame(width: 40, height: 44) }
        }
        .padding(.leading, 16).padding(.vertical, 8.5).contentShape(Rectangle())
    }
}

/// Foglio nero con le azioni di un titolo, alto quanto le sue voci.
@MainActor private func openMenu(_ s: PlatformSession, _ t: PTitle, resume: PResume? = nil) {
    // Titolo ufficiale che nelle liste non c'è: non ha azioni, solo la sua scheda.
    guard let own = s.own(t) else { s.show(t); return }
    var rows: CGFloat = 6
    if (s.resume(of: t)?.fraction ?? 0) > 0 { rows += 1 }
    if resume != nil { rows += 1 }
    let height: CGFloat = 104 + rows * 50
    s.present([.height(height)]) { MenuSheet(s: s, m: s.store.model(for: own), shown: t, resume: resume) }
}

private struct MenuSheet: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    /// Quello toccato: può essere il titolo ufficiale di `m`.
    let shown: PTitle
    /// Aperto da «Continua a guardare»: si può togliere da lì.
    var resume: PResume?

    private var t: PTitle { m.title }
    /// La puntata che partirebbe (nil per i film e finché la scheda non è arrivata).
    private var episode: PEpisode? { t.isSeries ? PLauncher.target(t, app: s.app, model: m) : nil }

    var body: some View {
        let r = s.resume(of: t)
        let e = episode
        let code: String? = e.map { "S\($0.season) E\($0.number)" } ?? r?.episodeLabel
        let begun = (r?.fraction ?? 0) > 0
        let d = s.download(t.isSeries ? (e?.key ?? r?.key ?? "") : t.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(heading(e?.season ?? r?.ref?.season)).font(.system(size: 19, weight: .bold)).lineLimit(2)
                    .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
                item("play", playText(begun ? r : nil, code)) { s.play(t) }
                if begun { item("restart", code.map { "\($0) dall’inizio" } ?? "Dall’inizio") { s.play(t, fromStart: true) } }
                item(s.inList(t) ? "check" : "plus", "La mia lista") { s.toggleList(t) }
                item(d?.state == .completed ? "check" : "tray", downloadText(d, code)) { download() }
                item("ban", "Nascondi questo video") { s.hide(t); if shown != t { s.hide(shown) } }
                PShare(title: t) { line("share", "Condividi") }
                item("info", "Vedi dettagli") { s.show(t) }
                if let resume { item("x", "Togli da Continua a guardare") { s.removeResume(resume) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).background(Color(hex: 0x101216).ignoresSafeArea())
        .task { await m.load(app: s.app) }
    }
    private func heading(_ season: Int?) -> String {
        guard t.isSeries, let season else { return t.name }
        return "\(t.name) - " + (season == 0 ? "Speciali" : "Stagione \(season)")
    }
    private func playText(_ r: PResume?, _ code: String?) -> String {
        let what = PFmt.join([r == nil ? "Riproduci" : "Riprendi", code], " ")
        return PFmt.join([what, r?.leftLabel], ", ")
    }
    private func downloadText(_ d: DownloadItem?, _ code: String?) -> String {
        let what: String
        switch d?.state {
        case .completed?: what = "Elimina il download"
        case .downloading?, .queued?: what = "Metti in pausa il download"
        case .paused?, .failed?: what = "Riprendi il download"
        case nil: what = "Scarica"
        }
        return PFmt.join([what, code], " ")
    }
    private func download() {
        let s = self.s, m = self.m, t = m.title
        guard t.isSeries else { s.toggleDownload(t); return }
        Task { @MainActor in
            await m.ready(app: s.app)
            if let e = PLauncher.target(t, app: s.app, model: m) { s.toggleDownload(e, of: t) } else {
                s.say(m.errorMessage ?? "Nessuna puntata disponibile")
            }
        }
    }
    /// Prima si chiude il foglio, poi parte l'azione: avvisi e pagine non si aprono mentre scende.
    private func item(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { s.closeSheet(action) } label: { line(icon, label) }.buttonStyle(PPress(scale: 0.99))
    }
    private func line(_ icon: String, _ label: String) -> some View {
        HStack(spacing: 14) { PIcon(icon, 22); Text(label).font(.system(size: 16, weight: .medium)).lineLimit(1); Spacer(minLength: 0) }
            .padding(.horizontal, 20).frame(minHeight: 50).contentShape(Rectangle())
    }
}

// MARK: - Home

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    @State private var filter = ""
    @State private var genre: String?
    @State private var page = 0

    private var live: Bool { !s.data.channels.isEmpty }
    /// Solo i filtri che nella lista del fornitore hanno qualcosa dietro.
    private var filters: [String] {
        var f: [String] = []
        if !s.data.series.isEmpty { f.append("Serie TV") }
        if !s.data.movies.isEmpty { f.append("Film") }
        if live { f += Self.liveFilters }
        return f
    }
    /// Aprono lo stesso elenco.
    private static let liveFilters = ["Sport", "TV in diretta"]

    var body: some View {
        VStack(spacing: 0) {
            Head(s: s) {
                HStack(spacing: 8) { PMark(id: .prime, size: 26, radius: 7); Text("Prime Video").font(.system(size: 18, weight: .bold)) }
            }
            chips
            PScroll(top: s.scrollTop) {
                if Self.liveFilters.contains(filter) { events } else if let genre { grid(s.data.titles(in: genre), genre) }
                else if filter == "Film" { grid(s.data.movies, "Film") } else { rows }
            }
            .id(filter + (genre ?? ""))
        }
        .onChange(of: s.hero.isEmpty) { _ in page = 0 }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !filter.isEmpty {
                    chip(on: true) { filter = ""; genre = nil } label: { PIcon("x", 16) }.accessibilityLabel("Togli il filtro")
                }
                ForEach(filters.filter { filter.isEmpty || $0 == filter }, id: \.self) { f in
                    chip(on: f == filter) { filter = f == filter ? "" : f; genre = nil } label: { Text(f) }
                }
                if filter == "Serie TV", !s.data.genres.isEmpty {
                    chip(on: genre != nil) {
                        s.choose("Generi", ["Tutti i generi"] + s.data.genres.map { $0.name }, selected: genre ?? "Tutti i generi") { genre = $0 == "Tutti i generi" ? nil : $0 }
                    } label: { HStack(spacing: 6) { Text(genre ?? "Generi"); PIcon("drop", 13) } }
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 44).padding(.bottom, 4).background(Look.bg)
    }
    private func chip<L: View>(on: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? .black : .white)
                .padding(.horizontal, 16).frame(height: 35)
                .background(on ? Color.white : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? .clear : Color(hex: 0x434a55), lineWidth: 1))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }

    @ViewBuilder private var rows: some View {
        let official = s.hero.filter { fits($0) }, hero = official.isEmpty ? Array(s.data.top10.prefix(5)) : official, res = s.resumes
        // Il numero dei titoli cambia quando arrivano quelli ufficiali.
        let at = min(page, max(hero.count - 1, 0))
        if !hero.isEmpty {
            PCarousel(items: hero, height: PScreen.width * 0.6, page: Binding(get: { at }, set: { page = $0 })) { t in
                Button { s.show(t) } label: {
                    Wide(t: t, font: .system(size: 27, weight: .heavy), side: 16, end: PScreen.width * 0.34, bottom: 14)
                }
                .buttonStyle(.plain).accessibilityLabel(PFmt.join([t.name, t.real?.says], ", "))
            }
            under(hero[at])
            HeroDots(count: hero.count, page: at).padding(.top, 10)
        }
        if !res.isEmpty {
            Line(title: "Continua a guardare") { ForEach(res) { r in ResumeCard(s: s, r: r) } }
        }
        PRealRows(s: s, titleFont: .system(size: 17, weight: .semibold), skip: unfit) { x in row(x) }
        if let first = res.first {
            let l = s.data.similar(to: first.title, limit: 15)
            if !l.isEmpty { Line(title: "Perché hai guardato «\(first.title.name)»") { ForEach(l) { Card(s: s, t: $0) } } }
        }
        own
        ForEach(s.data.genres.prefix(5)) { g in
            // La Home resta aperta, con il filtro su quel genere.
            Line(title: g.name, action: { filter = "Serie TV"; genre = g.name }) { ForEach(g.titles.prefix(20)) { Card(s: s, t: $0) } }
        }
        PRealRows(s: s, part: .rest, titleFont: .system(size: 17, weight: .semibold), skip: unfit) { x in row(x) }
        if filter == "Serie TV" { grid(s.data.series, "Tutte le serie") }
    }
    /// Con il filtro «Serie TV» restano solo le serie, anche fra i titoli ufficiali.
    private func fits(_ t: PTitle) -> Bool { filter != "Serie TV" || t.isSeries }
    private var unfit: Set<String> { filter.isEmpty ? [] : Set(s.shows.filter { !$0.titles.contains { fits($0) } }.map { $0.id }) }
    private func row(_ x: RealShow) -> some View {
        let l = x.titles.filter { fits($0) }
        return Line(title: x.title) {
            if x.ranked {
                ForEach(Array(l.enumerated()), id: \.element.id) { i, t in Ranked(s: s, t: t, number: t.rank ?? i + 1) }
            } else { ForEach(l) { Card(s: s, t: $0) } }
        }
    }
    /// File fatte con le liste dell'utente.
    @ViewBuilder private var own: some View {
        let movies = Array(s.data.movies.prefix(30)), series = Array(s.data.series.prefix(30)), best = s.data.top10.filter { fits($0) }
        if !movies.isEmpty, filter.isEmpty { Line(title: "Ultimi film arrivati nelle tue liste", action: { filter = "Film" }) { ForEach(movies) { Card(s: s, t: $0) } } }
        if !series.isEmpty { Line(title: "Ultime serie TV arrivate nelle tue liste") { ForEach(series) { Card(s: s, t: $0) } } }
        if best.count > 2, s.data.ranked { Line(title: "I più votati nelle tue liste") { ForEach(best) { Card(s: s, t: $0) } } }
    }
    /// Sotto l'immagine grande: che cosa dice la fonte e dove si guarda.
    private func under(_ t: PTitle) -> some View {
        let says = t.real?.says ?? ""
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                if s.place(t) != nil {
                    Text("TOP 10").font(.system(size: 11, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 3))
                }
                Text(says.isEmpty ? "In evidenza" : says).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0x56e08f)).lineLimit(1).minimumScaleFactor(0.8)
            }
            if s.outside(t) {
                // Alto 44 per il dito, ma occupa quanto l'altra riga: la pagina non salta da un titolo all'altro.
                Button { s.play(t) } label: {
                    HStack(spacing: 6) { PIcon("play", 13); Text(s.playLabel(t, "Riproduci")).font(.system(size: 14, weight: .medium)) }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).frame(height: 17)
            } else { Included().frame(height: 17) }
        }
        .padding(.horizontal, 16).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func grid(_ l: [PTitle], _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Look.head).padding(.horizontal, 16)
            Grid3(s: s, titles: l)
        }
        .padding(.top, 10)
    }
    private var events: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Text("In diretta").font(.system(size: 17, weight: .semibold)).foregroundStyle(Look.head).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
            ForEach(s.data.channels) { c in
                let p = s.now(c)
                Button { s.play(c, in: s.data.channels) } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            LinearGradient(colors: [Color(hex: 0x1a3a63), Color(hex: 0x0b1424)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            PLogo(channel: c).padding(16)
                        }
                        .overlay(alignment: .bottomLeading) {
                            PIcon("play", 11).foregroundStyle(.black).padding(.leading, 1).frame(width: 24, height: 24).background(.white, in: Circle()).padding(7)
                        }
                        .overlay(alignment: .bottom) { if let p { PBar(value: p.progress()) } }
                        .frame(width: 155, height: 87).clipShape(RoundedRectangle(cornerRadius: Look.radius))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p?.title ?? c.name).font(.system(size: 16, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(PFmt.join([p == nil ? nil : c.name, p.map { "\(Fmt.clock($0.start)) - \(Fmt.clock($0.stop))" }], ", "))
                                .font(.system(size: 14)).foregroundStyle(Look.mute).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        PIcon("next", 20).frame(width: 40, height: 44)
                    }
                    .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 8.5).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.98)).pMenu(c, s, in: s.data.channels)
            }
        }
    }
}

/// Puntini dell'immagine grande: quello attivo è una pillola.
private struct HeroDots: View {
    let count: Int
    let page: Int
    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<max(count, 0), id: \.self) { i in
                Capsule().fill(Color.white.opacity(i == page ? 1 : 0.38)).frame(width: i == page ? 13 : 6, height: 6)
            }
        }
        .animation(.easeOut(duration: 0.2), value: page).accessibilityHidden(true)
    }
}

private struct Included: View {
    var body: some View {
        HStack(spacing: 6) {
            PIcon("check", 13).padding(2).background(Look.check, in: Circle())
            Text("Incluso nel tuo abbonamento").font(.system(size: 14, weight: .medium))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ResumeCard: View {
    let s: PlatformSession
    let r: PResume
    var body: some View {
        VStack(spacing: 0) {
            HoldButton(tap: { s.play(r) }, hold: { openMenu(s, r.title, resume: r) }) {
                Wide(t: r.title, bottom: 14)
                    .overlay(alignment: .bottom) { PBar(value: r.fraction) }
                    .frame(width: 176, height: 99).clipShape(RoundedRectangle(cornerRadius: Look.radius))
            }
            .accessibilityLabel("\(r.title.name), \(r.leftLabel)")
            HStack(spacing: 0) {
                Text(PFmt.join([r.leftLabel, r.episodeLabel])).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                Spacer(minLength: 0)
                PIconButton("dots", "Altre azioni", size: 20) { openMenu(s, r.title, resume: r) }
            }
            .padding(.trailing, -10)
        }
        .frame(width: 176)
    }
}

private struct Grid3: View {
    let s: PlatformSession
    let titles: [PTitle]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 12) {
            ForEach(titles) { Card(s: s, t: $0, width: nil) }
        }
        .padding(.horizontal, 16)
    }
}

private struct GridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    let titles: [PTitle]
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s) { HeadTitle(text: name) }
            PScroll {
                if titles.isEmpty { PEmpty(title: "Niente da mostrare") } else { Grid3(s: s, titles: titles).padding(.top, 10) }
            }
        }
    }
}

// MARK: - La mia lista, Piattaforme, Scarica

private struct MineTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s) { HeadTitle(text: "La mia lista") }
            PScroll(top: s.scrollTop) {
                let l = s.myList
                if l.isEmpty { PEmpty(title: "La lista è vuota", text: "Apri un titolo e tocca «La mia lista».") }
                LazyVStack(spacing: 0) { ForEach(l) { Row(s: s, t: $0) } }
            }
        }
    }
}

private struct AppsTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            Head(s: s) { HeadTitle(text: "Piattaforme") }
            PScroll(top: s.scrollTop) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 16) {
                    ForEach(s.store.platforms.filter { $0.id != .prime }) { p in PlatformButton(id: p.id) { PlatformGridLabel(id: p.id) } }
                }
                .padding(.horizontal, 12).padding(.top, 14)
            }
        }
    }
}

private struct DownloadTab: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    /// "12 video  9 h 36 min  6,1 GB". La durata solo se è nota per tutti: un totale parziale ingannerebbe.
    private func summary(_ l: [PDownloadGroup], _ n: Int) -> String {
        let minutes: [Int] = l.flatMap { $0.items }.compactMap { $0.ref?.minutes }
        let bytes: Int64 = l.reduce(0) { $0 + $1.bytes }
        let time: String? = minutes.count == n ? PFmt.minutes(minutes.reduce(0, +)) : nil
        return PFmt.join(["\(n) video", time, s.downloads.formatBytes(bytes)])
    }
    var body: some View {
        let l = s.downloadGroups, n = l.reduce(0) { $0 + $1.items.count }
        VStack(spacing: 0) {
            Head(s: s) { HeadTitle(text: "Scarica") }
            PScroll(top: s.scrollTop) {
                if l.isEmpty { PEmpty(title: "Nessun video scaricato") } else {
                    HStack {
                        Text(summary(l, n)).font(.system(size: 14)).foregroundStyle(Color(hex: 0xc8ced6))
                        Spacer()
                        Pill(text: editing ? "Fatto" : "Modifica") { editing.toggle() }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                }
                LazyVStack(spacing: 0) {
                    ForEach(l) { g in
                        HStack(spacing: 0) {
                            if editing {
                                PIconButton("ban", "Elimina") { s.askDelete(g.items.map { $0.item }, name: g.title.name) }.foregroundStyle(Color(hex: 0xff6b6b)).padding(.leading, 8)
                            }
                            Row(s: s, t: g.title, title: g.season.map { "\(g.title.name) - \($0 == 0 ? "Speciali" : "Stagione \($0)")" },
                                note: g.season == nil ? PFmt.join([g.items.first?.stateLabel, s.downloads.formatBytes(g.bytes)])
                                    : PFmt.join([PFmt.episodes(g.items.count), s.downloads.formatBytes(g.bytes)])) {
                                    s.present([.medium, .large]) { GroupSheet(s: s, id: g.id) }
                                }
                        }
                    }
                }
                Button { s.go("find") } label: {
                    Text("Scarica altri video").font(.system(size: 16, weight: .semibold)).padding(.horizontal, 22).frame(height: 48)
                        .background(Look.pill, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(PPress()).padding(.vertical, 18)
            }
        }
    }
}

private struct Pill: View {
    let text: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 18).frame(minHeight: 40).background(Look.pill, in: Capsule())
        }
        .buttonStyle(PPress()).frame(minHeight: 44)
    }
}

/// Le puntate scaricate di una stagione (o il film).
private struct GroupSheet: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        ScrollView {
            if let g = s.downloadGroups.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PFmt.join([g.title.name, g.season.map { $0 == 0 ? "Speciali" : "Stagione \($0)" }], " - ")).font(.system(size: 19, weight: .bold))
                        .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 10)
                    ForEach(g.items) { d in
                        HStack(spacing: 14) {
                            Button { s.play(d, of: g.title) } label: {
                                HStack(spacing: 14) {
                                    PIcon("play", 13).foregroundStyle(.black).padding(.leading, 2).frame(width: 32, height: 32).background(.white, in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(d.ref.map { PFmt.join(["\($0.number).", $0.name], " ") } ?? g.title.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                        Text(PFmt.join([d.stateLabel, s.downloads.formatBytes(d.item.receivedBytes)])).font(.system(size: 13)).foregroundStyle(Look.mute)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PPress(scale: 0.98))
                            if d.item.state == .paused || d.item.state == .failed {
                                PIconButton("restart", "Riprendi il download") { s.downloads.resume(id: d.id) }
                            } else if d.item.state != .completed {
                                PIconButton("pause", "Metti in pausa il download", size: 18) { s.downloads.pause(id: d.id) }
                            }
                            PIconButton("x", "Elimina") { s.askDelete([d.item], name: d.item.title) }
                        }
                        .padding(.leading, 20).padding(.trailing, 8).frame(minHeight: 60)
                    }
                }
            } else { PEmpty(title: "Nessun video scaricato") }
        }
        .foregroundStyle(.white).background(Color(hex: 0x101216).ignoresSafeArea())
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    @State private var all = false
    /// Voce scelta in «Filtra»: un genere dei risultati (o serie / film).
    @State private var pick = "Tutto"
    @FocusState private var focus: Bool

    var body: some View {
        VStack(spacing: 0) {
            Head(s: s, buttons: false) { HeadTitle(text: "Cerca") }
            HStack(spacing: 8) {
                PIcon("search", 20)
                TextField("", text: $q, prompt: Text("Attore, titolo o genere").foregroundColor(Color(hex: 0x5b6470)))
                    .font(.system(size: 17)).foregroundStyle(Color(hex: 0x0a0f18)).tint(Look.check)
                    .focused($focus).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !q.isEmpty { PIconButton("x", "Cancella", size: 18) { q = "" }.padding(.trailing, -10) }
            }
            .foregroundStyle(Color(hex: 0x4a525e)).padding(.horizontal, 16).frame(height: 50).background(.white, in: Capsule())
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
            .contentShape(Rectangle()).onTapGesture { focus = true }
            PScroll(top: s.scrollTop) { if PText.key(q).trimmingCharacters(in: .whitespaces).isEmpty { explore } else { results } }
        }
        .onChange(of: q) { _ in pick = "Tutto" }
    }

    private var explore: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("Altro da esplorare")
            link("Ultime serie nelle tue liste") { s.push(.grid("Ultime serie nelle tue liste", Array(s.data.series.prefix(20)))) }
            link("Video da scaricare") { s.push(.grid("Video da scaricare", s.data.titles)) }
            if s.data.ranked { link("I più votati nelle tue liste") { s.push(.grid("I più votati nelle tue liste", s.data.top10)) } }
            if !s.data.genres.isEmpty {
                title("Generi")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(all ? s.data.genres : Array(s.data.genres.prefix(6))) { g in
                        Button { focus = false; q = g.name } label: {
                            Text(g.name).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center).padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 52).background(Look.tile, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(PPress())
                    }
                }
                .padding(.horizontal, 16)
                if !all, s.data.genres.count > 6 {
                    Button { withAnimation { all = true } } label: { HStack(spacing: 6) { Text("Mostra altro"); PIcon("drop", 15) } }
                        .font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 48).padding(.top, 6)
                }
            }
        }
    }
    private func title(_ t: String) -> some View {
        Text(t).font(.system(size: 19, weight: .bold)).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
    }
    private func link(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(t).font(.system(size: 14, weight: .medium)); Spacer(); PIcon("next", 17) }
                .frame(minHeight: 46).overlay(alignment: .bottom) { Color(hex: 0x252a33).frame(height: 1) }
                .padding(.horizontal, 16).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }

    /// Le scelte di «Filtra» per questi risultati.
    private func options(_ l: [PTitle]) -> [String] {
        let two = l.contains { $0.isSeries } && l.contains { $0.kindLabel == "Film" }
        let genres = Set(l.flatMap { $0.genres }).sorted()
        return ["Tutto"] + (two ? ["Serie TV", "Film"] : []) + genres
    }
    private func matches(_ t: PTitle) -> Bool {
        switch pick {
        case "Tutto": return true
        case "Serie TV": return t.isSeries
        case "Film": return t.kindLabel == "Film"
        default: return t.genres.contains(pick)
        }
    }

    @ViewBuilder private var results: some View {
        let found = s.find(q)
        let l = found.filter { matches($0) }
        let o = options(found)
        HStack {
            Text("Risultati").font(.system(size: 18, weight: .bold))
            Spacer()
            Pill(text: pick == "Tutto" ? "Filtra" : pick) { focus = false; s.choose("Filtra", o, selected: pick) { pick = $0 } }
                .disabled(o.count < 2).opacity(o.count < 2 ? 0.5 : 1)
        }
        .padding(.horizontal, 16).frame(minHeight: 44)
        if l.isEmpty { PEmpty(title: "Nessun risultato", text: "Controlla come è scritto, oppure prova con una parola sola.") }
        LazyVStack(spacing: 0) { ForEach(l) { Row(s: s, t: $0) } }
    }
}

// MARK: - scheda del titolo

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var tab = ""
    /// Scesi oltre il titolo: il nome compare in testata.
    @State private var down = false
    /// La pagina si apre sulla stagione della ripresa; poi comanda la scelta fatta qui.
    @State private var placed = false

    private var t: PTitle { m.title }
    private var current: String { tab.isEmpty ? (t.isSeries ? "ep" : "rel") : tab }

    var body: some View {
        let artHeight = PScreen.width * 9 / 16
        VStack(spacing: 0) {
            Head(s: s) {
                Text(t.name).font(.system(size: 17, weight: .bold)).lineLimit(1).padding(.horizontal, 6).frame(maxWidth: .infinity)
                    .opacity(down ? 1 : 0).animation(.easeOut(duration: 0.2), value: down).accessibilityHidden(!down)
                    .layoutPriority(1)
            }
            // Cambia stato solo alla soglia: la pagina non si ridisegna a ogni punto di scorrimento.
            PScroll(offset: Binding(get: { down ? 1 : 0 }, set: { v in if (v > artHeight + 60) != down { down.toggle() } })) {
                PImage(url: m.backdrop ?? m.poster, size: "w780") { PTone.color(t.name) }
                    .overlay { LinearGradient(colors: [.clear, Look.bg], startPoint: .center, endPoint: .bottom) }
                    .frame(height: artHeight)
                VStack(alignment: .leading, spacing: 0) { info }.padding(.horizontal, 16)
                tabs
                switch current {
                case "ep": episodes
                case "det": details
                default: related
                }
            }
        }
        .task {
            if m.loaded, !placed { placed = true; follow(resumed) }     // scheda già in memoria: non si aspetta il server
            await m.load(app: s.app)
            guard m.loaded, !placed else { return }
            placed = true
            follow(resumed)
        }
        // Finita una stagione guardando, si passa a quella dopo.
        .onChange(of: resumed) { n in follow(n) }
    }

    /// Stagione della puntata da riprendere.
    private var resumed: Int? { s.resume(of: t)?.ref?.season }
    private func follow(_ n: Int?) {
        if let n, n != m.season, m.seasons.contains(where: { $0.number == n }) { m.season = n }
    }

    /// La ripresa, solo se è della stagione scelta: pulsante bianco, «Restano» e «Ricomincia» seguono quella.
    private var resumeHere: PResume? {
        guard let r = s.resume(of: t) else { return nil }
        guard let ref = r.ref, !m.seasons.isEmpty else { return r }
        return ref.season == m.season ? r : nil
    }
    private func playHere() {
        if t.isSeries, resumeHere == nil, let e = m.episodes.first { s.play(e, of: t) } else { s.play(t) }
    }

    @ViewBuilder private var info: some View {
        let r = resumeHere
        if let n = s.place(t) { Text("N. \(n) nella Top 10 in Italia").font(.system(size: 13)).foregroundStyle(Look.mute) }
        else if s.isFresh(t) { Text("Novità di Prime Video").font(.system(size: 13)).foregroundStyle(Look.mute) }
        else if t.isNew { Text("Tra gli ultimi arrivi nelle tue liste").font(.system(size: 13)).foregroundStyle(Look.mute) }
        Text(t.name).font(.system(size: 30, weight: .heavy)).lineLimit(3).minimumScaleFactor(0.7).padding(.top, 8).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
        if m.seasons.count > 1 {
            Button { s.chooseSeason(m, background: Color(hex: 0x101216), picked: { tab = "ep" }) } label: {
                HStack(spacing: 7) { Text(seasonLabel); PIcon("drop", 16) }.font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 12).frame(minHeight: 44).background(Look.tile, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(PPress())
        } else if m.seasons.count == 1 { Text(seasonLabel).font(.system(size: 16, weight: .semibold)) }
        Included().padding(.top, 8).padding(.bottom, 12)
        Button { playHere() } label: { big(icon: "play", playLabel(r), light: true, size: 16) }.buttonStyle(PPress(scale: 0.98))
        if let r, r.fraction > 0 {
            HStack(spacing: 10) {
                PBar(value: r.fraction, rounded: true)
                Text(PFmt.capital(r.leftLabel)).font(.system(size: 13)).foregroundStyle(Color(hex: 0xc2cad6)).fixedSize()
            }
            .padding(.top, 10)
        }
        if t.isSeries {
            if let season = m.seasons.first(where: { $0.number == m.season }) {
                Button { s.toggleSeason(season, of: t) } label: { big(icon: s.seasonState(season) == .done ? "check" : "tray", seasonButton(season)) }
                    .buttonStyle(PPress(scale: 0.98)).padding(.top, 9)
            }
        } else {
            Button { s.toggleDownload(t) } label: {
                HStack(spacing: 9) { PDownloadIcon(item: s.download(t.id), size: 20); Text(movieButton) }.font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 48).background(Look.pill, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(PPress(scale: 0.98)).padding(.top, 9)
        }
        actions(r)
        about
    }
    @ViewBuilder private var about: some View {
        if let p = m.plot { PPlot(text: p, color: Color(hex: 0xd3dae5)) }
        if !m.genres.isEmpty { Text(m.genres.joined(separator: " • ")).font(.system(size: 14)).foregroundStyle(Look.mute).padding(.top, 9) }
        HStack(spacing: 12) {
            if let v = PFmt.rating(m.rating) { Stars(value: m.rating / 10); Text(v) }
            if let y = m.year { Text(y) }
            if !t.isSeries, let n = m.minutes { Text(PFmt.minutes(n)) }
        }
        .font(.system(size: 14)).foregroundStyle(Look.mute).padding(.top, 9)
    }

    private var seasonLabel: String { m.seasons.first { $0.number == m.season }?.label ?? "Stagioni" }
    private func playLabel(_ r: PResume?) -> String {
        if !t.isSeries { return r == nil ? "Riproduci film" : "Riprendi" }
        if let ref = r?.ref { return "\((r?.fraction ?? 0) > 0 ? "Riprendi" : "Riproduci") S\(ref.season) E\(ref.number)" }
        if let e = m.episodes.first { return "Riproduci S\(e.season) E\(e.number)" }
        return "Riproduci"
    }
    private var movieButton: String {
        guard let d = s.download(t.id) else { return "Scarica" }
        return PDownload(item: d, ref: nil).stateLabel
    }
    private func seasonButton(_ x: PSeason) -> String {
        switch s.seasonState(x) {
        case .done: return "\(x.label) scaricata"
        case .busy: return "\(x.label) in download"
        default: return "Scarica la \(x.label.lowercased())"
        }
    }
    private func big(icon: String, _ text: String, light: Bool = false, size: CGFloat = 20) -> some View {
        HStack(spacing: 9) { PIcon(icon, size); Text(text) }.font(.system(size: 16, weight: .semibold)).foregroundStyle(light ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 48).background(light ? .white : Look.pill, in: RoundedRectangle(cornerRadius: 8))
    }

    private func actions(_ r: PResume?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                if let r, r.fraction > 0 { act("restart", "Ricomincia") { s.play(t, fromStart: true) } }
                if let u = m.trailer { Link(destination: u) { actLabel("trailer", "Trailer", false) } }
                act(s.inList(t) ? "check" : "plus", "La mia lista", on: s.inList(t)) { s.toggleList(t) }
                act("like", "Mi piace", on: s.like(t) > 0) { s.setLike(t, 1) }
                act("nope", "Non fa per me", on: s.like(t) < 0) { s.setLike(t, -1) }
                PShare(title: t) { actLabel("share", "Condividi", false) }
            }
            .padding(.horizontal, 8).frame(minWidth: PScreen.width)
        }
        .padding(.horizontal, -16).padding(.top, 12).padding(.bottom, 10)
    }
    private func act(_ icon: String, _ label: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { actLabel(icon, label, on) }.buttonStyle(PPress()).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func actLabel(_ icon: String, _ label: String, _ on: Bool) -> some View {
        VStack(spacing: 5) { PIcon(icon, 24); Text(label).font(.system(size: 13)).lineLimit(1).fixedSize() }
            .foregroundStyle(on ? Look.check : Color(hex: 0xdbe1ea)).padding(.horizontal, 6).frame(minWidth: 74, minHeight: 58).contentShape(Rectangle())
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            if t.isSeries { pick("ep", m.episodes.isEmpty ? "Episodi" : "Episodi (\(m.episodes.count))") }
            pick("rel", "Correlati")
            pick("det", "Altri dettagli")
        }
        .background(alignment: .bottom) { Color(hex: 0x6d737d).frame(height: 2) }
        .padding(.top, 20)
    }
    private func pick(_ id: String, _ label: String) -> some View {
        Button { tab = id } label: {
            Text(label).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(id == current ? .white : Color(hex: 0x8e95a0)).frame(maxWidth: .infinity, minHeight: 48)
                .overlay(alignment: .bottom) { if id == current { Color.white.frame(height: 3) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(id == current ? .isSelected : [])
    }

    private var episodes: some View {
        LazyVStack(spacing: 4) {
            PLoadState(model: m, app: s.app)
            ForEach(m.episodes) { e in EpisodeRow(s: s, t: t, e: e) }
        }
    }
    private var related: some View {
        let l = s.data.similar(to: t, limit: 18)
        return Group { if l.isEmpty { PEmpty(title: "Nessun titolo simile") } else { Grid3(s: s, titles: l).padding(.top, 14) } }
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 16) {
            PLoadState(model: m, app: s.app)
            field("Regia", m.director); field("Con", m.cast)
            field("Generi", m.genres.isEmpty ? nil : m.genres.joined(separator: ", ")); field("Anno", m.year)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func field(_ name: String, _ value: String?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 15, weight: .bold))
                Text(value).font(.system(size: 15)).foregroundStyle(Look.mute)
            }
        }
    }
}

private struct EpisodeRow: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let e: PEpisode
    /// Trama aperta, con la pressione lunga.
    @State private var open = false
    private var time: String {
        PFmt.join([s.minutesLeft(e).map { "restano \($0) min" } ?? e.minutes.map { "\($0) min" }, s.isWatched(e) ? "già visto" : nil])
    }
    private var plot: String {
        let p = PFmt.join([e.dateLabel, e.plot], "\n")
        return p.isEmpty ? "Trama non disponibile" : p
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                HoldButton(scale: 0.99, holdName: open ? "Nascondi la trama" : "Mostra la trama", tap: { s.play(e, of: t) },
                           hold: { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } }) { content }
                    .accessibilityLabel(PFmt.join(["Riproduci l'episodio \(e.number)", e.name, time], ", "))
                Button { s.toggleDownload(e, of: t) } label: { PDownloadIcon(item: s.download(e.key)).frame(width: 44, height: 44) }
                    .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(s.download(e.key))), episodio \(e.number)")
            }
            .frame(minHeight: 80)
            if open {
                Text(plot).font(.system(size: 14)).foregroundStyle(Color(hex: 0xc2cad6)).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 46).padding(.trailing, 8).padding(.bottom, 14)
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).background(Color(hex: 0x17191e))
    }
    private var content: some View {
        HStack(spacing: 14) {
            VStack(spacing: 7) {
                PIcon("play", 13).foregroundStyle(.black).padding(.leading, 2).frame(width: 32, height: 32).background(.white, in: Circle())
                PBar(value: s.progress(e), track: Color(hex: 0x4a4f58), height: 3, rounded: true).frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(e.number). \(e.name)").font(.system(size: 16, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(time).font(.system(size: 14)).foregroundStyle(Look.mute)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 80).contentShape(Rectangle())
    }
}

private struct Stars: View {
    /// 0...1
    let value: Double
    var body: some View {
        let row = HStack(spacing: 2) { ForEach(0..<5, id: \.self) { _ in Image(systemName: "star.fill").font(.system(size: 13)) } }
        row.foregroundStyle(Color(hex: 0x3b414c))
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    row.foregroundStyle(Color(hex: 0xc9ced6)).frame(width: g.size.width, alignment: .leading)
                        .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * CGFloat(min(max(value, 0), 1))) }
                }
            }
            .accessibilityHidden(true)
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
                    Text(c.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if let d = c.detail { Text(d).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
                PCtl("air2", "AirPlay", action: c.airPlay)
                PCtl("cc", "Audio e sottotitoli", action: c.tracks)
                if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(.system(size: 15, weight: .bold)) } }
                PMore(c: c) { PIcon("gear", 26) }
            }
        } middle: {
            PCenter(c: c, size: 30, fill: Color(hex: 0x787e8a, 0.62))
        } bottom: {
            VStack(spacing: 0) {
                HStack {
                    if c.live, c.behindLive { PText2("Torna alla diretta", icon: "skipn", action: c.goLive) }
                    if c.live, c.canRestartLive { PText2("Dall’inizio", icon: "restart", action: c.restart) }
                    Spacer()
                    if c.hasNext { PText2("Prossimo episodio", icon: "skipn", action: c.next) }
                }
                .frame(minHeight: 44)
                if c.position != nil {
                    PSeek(c: c)
                    HStack { Text(c.elapsed); Spacer(); Text(c.live ? c.total : c.remaining) }
                        .font(.system(size: 13)).monospacedDigit().padding(.top, -12)
                }
            }
        }
    }
}
