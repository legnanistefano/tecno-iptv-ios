import SwiftUI
import Combine
import AVFoundation
import XtreamKit

// Apple TV per iPhone. Schede: Home, Apple TV, Generi (al posto dello Store), Libreria, Cerca.
// Immagini grandi verticali da bordo a bordo, tondi di vetro fermi in alto, tutto su fondo nero.

private enum Look {
    static let blue = Color(hex: 0x2ea3ff)
    static let link = Color(hex: 0x4db1ff)
    static let mute = Color(hex: 0xa1a1a8)
    static let soft = Color(hex: 0xcfcfd6)
    static let light = Color(hex: 0xf5f5f5)
    static let sheet = Color(hex: 0x1a1a1e)
    static let card = Color(hex: 0x1c1c1e)
    static let glass = Color(hex: 0x303136, 0.78)
    static let play = Color(hex: 0x26262a, 0.75)
    static let hair = Color.white.opacity(0.22)
    static let radius: CGFloat = 11
    static let tints: [Color] = [Color(hex: 0x7b2fd6), Color(hex: 0x4f9a24), Color(hex: 0xe2375c), Color(hex: 0x3a6fd0),
                                 Color(hex: 0xd98a12), Color(hex: 0x12908a), Color(hex: 0xc0392f), Color(hex: 0x5b52d6)]
}

enum AppleApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "apple-home"),
        PTab(id: "tv", label: "Apple TV", icon: "apple-tv"),
        PTab(id: "gen", label: "Generi", icon: "apple-gen"),
        PTab(id: "lib", label: "Libreria", icon: "apple-lib"),
        PTab(id: "find", label: "Cerca", icon: "apple-find")
    ]
    static let background = Color.black
    static let tint = Color.white
    /// La pillola scende un poco dentro l'area sicura (o si alza, se l'area non c'è).
    private static var lift: CGFloat { max(PScreen.bottom - 13, 12) - PScreen.bottom }
    static var barHeight: CGFloat { 60 + lift }

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, floating: 20, height: 60, background: Color(hex: 0x1e1e20, 0.62), blur: true,
                        on: Look.blue, off: .white, onFill: Color(hex: 0x08080a, 0.72), iconSize: 27, spacing: 1,
                        font: .system(size: 10.5, weight: .medium))
            .padding(.bottom, lift))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "tv": return AnyView(TVTab(s: s))
        case "gen": return AnyView(GenreTab(s: s))
        case "lib": return AnyView(LibraryTab(s: s))
        case "find": return AnyView(FindTab(s: s))
        default: return AnyView(HomeTab(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(TitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(GridPage(s: s, name: name, kind: .fixed(l)))
        case .genre(let g): return AnyView(GridPage(s: s, name: g, kind: .fixed(s.data.titles(in: g))))
        case .page("cw"): return AnyView(ResumePage(s: s))
        case .page("top"): return AnyView(GridPage(s: s, name: topName(s.data), kind: .top))
        case .page("mine"): return AnyView(GridPage(s: s, name: "La mia lista", kind: .mine))
        case .page("dl"): return AnyView(DownloadsPage(s: s))
        case .page(let p) where p.hasPrefix("real|"):       // "real|<sezione ufficiale>"
            let id = String(p.dropFirst(5))
            return AnyView(GridPage(s: s, name: s.show(id)?.title ?? s.id.name, kind: .real(id)))
        case .page(let p): return AnyView(DownloadGroupPage(s: s, id: String(p.dropFirst(3))))      // "dl|<gruppo>"
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(Controls(c: c)) }
}

// MARK: - testi

/// I voti li dà il fornitore: non è una classifica, quindi niente numeri.
private func topName(_ d: PlatformData) -> String { d.ranked ? "I più votati nelle tue liste" : "In evidenza nelle tue liste" }
private let recentName = "Ultimi arrivi nelle tue liste"
private func allName(_ d: PlatformData) -> String { d.movies.isEmpty ? "Tutte le serie" : "Tutti i titoli" }
/// "Serie TV" o "Film"; vuoto se la fonte non lo dice.
private func kindName(_ t: PTitle) -> String { t.isSeries && !t.kindLabel.isEmpty ? "Serie TV" : t.kindLabel }
/// "Serie TV · Dramma · Avventura"
private func kindLine(_ t: PTitle, _ genres: [String]? = nil) -> String {
    var parts: [String?] = [kindName(t)]
    for g in (genres ?? t.genres).prefix(2) { parts.append(g) }
    return PFmt.join(parts, " · ")
}
/// Scritte di un titolo ufficiale nell'immagine grande: "Arrivato il…" o "Numero 1 in Italia", poi la trama.
private func realNote(_ t: PTitle) -> (tag: String?, text: String?) {
    (tag: PText.clean(t.real?.says).map { PFmt.capital($0) }, text: firstSentence(t.plot))
}
/// "S1, E7 · 12 min"
private func leftLabel(_ r: PResume) -> String {
    let l = PFmt.join([r.ref.map { "S\($0.season), E\($0.number)" }, r.minutesLeft.map { "\($0) min" }], " · ")
    return l.isEmpty ? "Riprendi" : l
}
private func firstSentence(_ s: String?) -> String? {
    guard let s else { return nil }
    guard let r = s.range(of: ". ") else { return s }
    return String(s[..<r.lowerBound]) + "."
}
private func seasonName(_ n: Int) -> String { n == 0 ? "Speciali" : "Stagione \(n)" }
private func groupNote(_ g: PDownloadGroup) -> String {
    let ready = g.items.filter { $0.item.state == .completed }.count
    if ready == g.items.count { return g.season == nil ? "Scaricato" : PFmt.episodes(ready) }
    return g.items.count == 1 ? g.items[0].stateLabel : "\(ready) di \(g.items.count) scaricati"
}

/// Un genere con il titolo che gli dà l'immagine: ogni genere ne prende uno diverso.
private struct Face: Identifiable {
    let genre: PGenre
    let title: PTitle
    let index: Int
    var id: String { genre.name }
}
private func faces(_ genres: [PGenre]) -> [Face] {
    var used = Set<String>()
    var out: [Face] = []
    for g in genres {
        guard let t = g.titles.first(where: { !used.contains($0.id) && $0.poster != nil }) ?? g.titles.first else { continue }
        used.insert(t.id)
        out.append(Face(genre: g, title: t, index: out.count))
    }
    return out
}

/// La pagina dice solo quando si passa una soglia: 0 in cima, 1 sceso, 2 testo sotto i tondi.
/// Così non si ridisegna tutto a ogni punto di scorrimento.
private func zoneBinding(_ zone: Binding<Int>, soft: CGFloat, hard: CGFloat) -> Binding<CGFloat> {
    Binding<CGFloat>(get: { -1_000_000 }, set: { v in
        let n: Int = v > hard ? 2 : (v > soft ? 1 : 0)
        if zone.wrappedValue != n { zone.wrappedValue = n }
    })
}

// MARK: - pezzi

private extension View {
    /// Vetro scuro con il bordo sottile.
    func appleGlass<S: InsettableShape>(_ shape: S, _ color: Color = Look.glass) -> some View {
        background(color, in: shape)
            .overlay(shape.strokeBorder(Look.hair, lineWidth: 0.5).allowsHitTesting(false))
    }
    func appleCard(_ radius: CGFloat = Look.radius) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Look.hair, lineWidth: 0.5).allowsHitTesting(false))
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

private struct Round: View {
    let icon: String
    let label: String
    var size: CGFloat = 44
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            PIcon(icon, 23).offset(x: icon == "back" ? -1 : 0).frame(width: size, height: size).appleGlass(Circle()).contentShape(Circle())
        }
        .buttonStyle(PPress()).accessibilityLabel(label)
    }
}

private struct BackButton: View {
    let s: PlatformSession
    var body: some View { Round(icon: "back", label: s.path.isEmpty ? "Torna a Tecno" : "Indietro") { s.back() } }
}

private struct Avatar: View {
    let s: PlatformSession
    var body: some View {
        Button { s.openSettings() } label: {
            Text("T").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(hex: 0x3a2400)).frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Color(hex: 0xffd98a), Color(hex: 0xf0a93c)], startPoint: .top, endPoint: .bottom), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1)).frame(width: 46, height: 46)
        }
        .buttonStyle(PPress()).accessibilityLabel("Impostazioni")
    }
}

/// Fascia che si scurisce dietro l'ora e i pulsanti.
private struct Band: View {
    let zone: Int
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: PScreen.top + 30).opacity(zone > 0 ? 1 : 0)
            LinearGradient(stops: [.init(color: .black.opacity(0.96), location: 0), .init(color: .black.opacity(0.9), location: 0.68),
                                   .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: PScreen.top + 78).opacity(zone > 1 ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .offset(y: -PScreen.top)
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.2), value: zone)
    }
}

/// Pagina che passa sotto l'ora, con la freccia (e gli altri pulsanti) fermi in alto.
private struct Stage<R: View, C: View>: View {
    @ObservedObject var s: PlatformSession
    /// Scheda a cui appartiene: un secondo tocco sulla sua voce la riporta in cima.
    var tab: String?
    var soft: CGFloat = 6
    var hard: CGFloat = 6
    @ViewBuilder var right: () -> R
    @ViewBuilder var content: () -> C
    @State private var zone = 0
    @State private var top = 0

    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: zoneBinding($zone, soft: soft, hard: hard), top: top, content: content)
                .ignoresSafeArea(edges: .top)
            Band(zone: zone)
            HStack(spacing: 0) {
                BackButton(s: s)
                Spacer(minLength: 0)
                right()
            }
            .padding(.horizontal, 16).padding(.top, 6)
        }
        .onChange(of: s.scrollTop) { v in if let tab, tab == s.tab { top = v } }
    }
}

/// Nome della scheda e profilo: scorrono con la pagina.
private struct BigHead: View {
    let s: PlatformSession
    let title: String
    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(.system(size: 32, weight: .bold)).tracking(-0.2).lineLimit(1).shadow(color: .black.opacity(0.35), radius: 7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Avatar(s: s)
        }
        .padding(.leading, 70).padding(.trailing, 14).frame(height: 56).padding(.top, PScreen.top)
    }
}

/// Titolo grande delle pagine interne.
private struct InnerTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 32, weight: .bold)).tracking(-0.2).lineLimit(2).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Fila con il titolo e, se si può aprire, la freccina.
private struct Line<C: View>: View {
    let title: String
    var note: String?
    var action: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if let action {
                        Button(action: action) {
                            HStack(spacing: 3) {
                                Text(title).multilineTextAlignment(.leading)
                                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(hex: 0x94959a))
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PPress(scale: 0.99)).padding(.vertical, -10)
                    } else { Text(title) }
                }
                .font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let note { Text(note).font(.system(size: 14)).foregroundStyle(Look.mute) }
            }
            .padding(.horizontal, 20)
            PLine(spacing: 12, inset: 20, content: content)
        }
        .padding(.top, 26).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Sleeve: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var number: Int?
    var width: CGFloat? = 104
    /// La riga ufficiale ("Stagione 2") sta già in fondo alla locandina: lì niente genere né sfumatura.
    private var noted: Bool { !(t.note ?? "").isEmpty }
    /// Il segno «si può guardare» di `PArt` sta nello stesso angolo del marchio.
    private var marked: Bool { t.real?.mine == true }
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t)
                .overlay {
                    if number != nil, !noted {
                        LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let number {
                        Text("\(number)").font(.system(size: 26, weight: .bold)).shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                            .padding(.leading, 9).padding(.top, 3)
                    }
                }
                .overlay(alignment: .bottom) {
                    if number != nil, !noted, let g = t.genres.first {
                        Text(g).font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Color(hex: 0xd6d6db))
                            .shadow(color: .black, radius: 2).padding(.horizontal, 4).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topTrailing) { if number == nil, !marked { PMark(id: .apple, size: 17, radius: 5).padding(7) } }
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(width: width)
                .appleCard()
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join([number.map { "Numero \($0)" }, t.name, t.note, marked ? "nelle tue liste" : nil], ", "))
        .pMenu(t, s)
    }
}

/// Tre per riga sull'iPhone, di più quando c'è posto.
private struct PosterGrid: View {
    let s: PlatformSession
    let titles: [PTitle]
    var numbered = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            ForEach(Array(titles.enumerated()), id: \.element.id) { i, t in
                Sleeve(s: s, t: t, number: numbered ? t.rank ?? i + 1 : nil, width: nil)
            }
        }
        .padding(.horizontal, 20).padding(.top, 4)
    }
}

/// Lineetta corta di quanto si è visto.
private struct Cap: View {
    let value: Double
    var tint: Color = .white
    var body: some View {
        PBar(value: max(value, 0.15), tint: tint, track: Color(hex: 0x96969b, 0.7), height: 5, rounded: true).frame(width: 26)
    }
}

/// I tre puntini: il menu di Tecno.
private struct Dots: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var resume: PResume?
    var body: some View {
        Menu {
            Button { s.play(t) } label: { Label(s.resume(of: t) == nil ? "Riproduci" : "Riprendi", systemImage: "play.fill") }
            Button { s.toggleList(t) } label: {
                Label(s.inList(t) ? "Togli da La mia lista" : "Aggiungi a La mia lista", systemImage: s.inList(t) ? "minus.circle" : "plus.circle")
            }
            if !t.isSeries {
                Button { s.toggleDownload(t) } label: { Label(PDownloadIcon.label(s.download(t.id)), systemImage: "arrow.down.circle") }
            } else {
                Button { s.toggleMenuSeason(t) } label: { Label(s.seasonMenuLabel(t), systemImage: "arrow.down.circle") }
            }
            Button { s.show(t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
            if let resume {
                Button(role: .destructive) { s.removeResume(resume) } label: { Label("Togli da Continua a guardare", systemImage: "xmark.circle") }
            } else {
                Button { s.hide(t) } label: { Label("Nascondi", systemImage: "eye.slash") }
            }
        } label: {
            PIcon("apple-dots", 18).foregroundStyle(Color(hex: 0xc9c9ce)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Altre azioni per \(t.name)")
    }
}

/// Riquadro largo di «Continua a guardare», con tutto dentro.
private struct ResumeCard: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    let width: CGFloat
    var body: some View {
        Button { s.play(r) } label: {
            PArt(title: r.title, shape: .wide, showName: false)
                .overlay {
                    LinearGradient(colors: [Color(hex: 0x101012, 0), Color(hex: 0x101012, 0.9)], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: UnitPoint(x: 0.5, y: 0.92))
                }
                .overlay(alignment: .trailing) {
                    Text(r.title.name).font(.system(size: 19, weight: .heavy)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.65)
                        .shadow(color: .black.opacity(0.75), radius: 4).frame(width: width * 0.49).padding(.trailing, width * 0.04).padding(.bottom, 10)
                }
                .overlay(alignment: .topTrailing) { PMark(id: .apple, size: 17, radius: 5).padding(7) }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 6) {
                        PIcon("play", 11)
                        if r.fraction > 0 { Cap(value: r.fraction, tint: Color(hex: 0xdcdce0)) }
                        Text(leftLabel(r)).font(.system(size: 14)).lineLimit(1)
                    }
                    .foregroundStyle(Color(hex: 0xdcdce0)).padding(.leading, 13).padding(.bottom, 12)
                }
                .frame(width: width, height: width / 1.43)
                .appleCard(15)
        }
        .buttonStyle(PPress())
        .accessibilityLabel("Riprendi \(r.title.name), \(leftLabel(r))")
        .pMenu(r.title, s, resume: r)
        .overlay(alignment: .bottomTrailing) { Dots(s: s, t: r.title, resume: r) }
    }
}

/// Riquadro alto di un genere.
private struct TallTile: View {
    let s: PlatformSession
    let face: Face
    let width: CGFloat
    var body: some View {
        Button { s.push(.genre(face.genre.name)) } label: {
            PArt(title: face.title, size: "w500")
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    Text(face.genre.name).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.leading).lineLimit(2)
                        .padding(.leading, 11).padding(.trailing, 6).padding(.bottom, 10)
                }
                .frame(width: width, height: width * 540 / 303)
                .appleCard()
        }
        .buttonStyle(PPress()).accessibilityLabel(face.genre.name)
    }
}

/// Locandina colorata di un genere (`tint` nil = immagine normale, per «Tutte le serie»).
private struct Tile: View {
    let name: String
    let title: PTitle
    let tint: Color?
    var width: CGFloat? = 104
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                if let tint {
                    tint
                    PArt(title: title).blendMode(.luminosity)
                } else { PArt(title: title) }
            }
            .compositingGroup()
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                Text(name).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.8)
                    .padding(.leading, 8).padding(.trailing, 6).padding(.bottom, 8)
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .frame(width: width)
            .appleCard()
        }
        .buttonStyle(PPress()).accessibilityLabel(name)
    }
}

// MARK: - immagine grande

/// Locandina a tutta pagina, scura in basso dove stanno i testi.
private struct TallArt: View {
    let t: PTitle
    var link: String?
    var bottom: Color = Color(hex: 0x0c0c0e)
    var body: some View {
        PImage(url: t.poster ?? link ?? t.backdrop, size: "w780") { PTone.color(t.name) }
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.34), location: 0), .init(color: .clear, location: 0.17),
                                       .init(color: bottom.opacity(0), location: 0.36), .init(color: bottom.opacity(0.78), location: 0.66),
                                       .init(color: bottom.opacity(0.95), location: 0.85)], startPoint: .top, endPoint: .bottom)
            }
    }
}

private struct BigName: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 42, weight: .black)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.5)
            .shadow(color: .black.opacity(0.55), radius: 7).frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Hero: View {
    @ObservedObject var s: PlatformSession
    let tab: String
    let titles: [PTitle]
    let size: CGSize
    /// Pulsante «Altre info» al posto di «Riproduci».
    var info = false
    /// Etichetta sopra il nome e frase sotto il genere.
    let note: (PTitle, Int) -> (tag: String?, text: String?)
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.accessibilityVoiceOverEnabled) private var voice

    static func height(_ size: CGSize) -> CGFloat { max(size.height * 0.775, 420) }
    /// Scorrimento a cui i testi arrivano sotto i tondi.
    @MainActor static func limit(_ size: CGSize) -> CGFloat { max(height(size) - 306 - PScreen.top - 64, 40) }

    private var running: Bool {
        !calm && !voice && titles.count > 1 && s.tab == tab && s.path.isEmpty && s.sheet == nil && s.playing == nil && s.opening == nil
    }

    var body: some View {
        // I titoli ufficiali arrivano a pagina aperta: l'elenco può accorciarsi.
        let go = running, now = min(page, max(titles.count - 1, 0))
        PCarousel(items: titles, height: Self.height(size), page: Binding(get: { min(page, max(titles.count - 1, 0)) }, set: { page = $0 })) { t in slide(t) }
            .overlay(alignment: .bottom) { TimerDots(count: titles.count, page: now, running: go).padding(.bottom, 21) }
            // Il puntino pieno porta all'immagine dopo.
            .task(id: "\(now)|\(go)|\(titles.count)") {
                guard go else { return }
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                if !Task.isCancelled, !titles.isEmpty { withAnimation { page = (now + 1) % titles.count } }
            }
            .onChange(of: titles.count) { n in if page >= n { page = 0 } }
    }

    private func slide(_ t: PTitle) -> some View {
        let n = note(t, titles.firstIndex(of: t) ?? 0), kind = kindLine(t)
        return ZStack(alignment: .bottom) {
            Button { s.show(t) } label: { TallArt(t: t) }.buttonStyle(.plain).accessibilityLabel("Apri \(t.name)")
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    if let tag = n.tag { Tag(text: tag).padding(.bottom, 9) }
                    BigName(text: t.name)
                    HStack(spacing: 7) {
                        PMark(id: .apple, size: 21, radius: 10.5)
                        if !kind.isEmpty { Text(kind).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8) }
                    }
                    .padding(.top, 12)
                    if let text = n.text {
                        Text(text).font(.system(size: 15)).foregroundStyle(Look.soft).multilineTextAlignment(.center).lineLimit(2)
                            .frame(maxWidth: 340).padding(.top, 4)
                    }
                }
                .allowsHitTesting(false)
                buttons(t).padding(.top, 15)
            }
            .padding(.horizontal, 20).padding(.bottom, 56)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Le pagine del carosello non devono restringersi sotto l'orologio.
        .ignoresSafeArea()
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }

    private func buttons(_ t: PTitle) -> some View {
        let r = s.resume(of: t)
        return HStack(spacing: 12) {
            if info {
                Pill(icon: "info", text: "Altre info") { s.show(t) }
            } else {
                Pill(icon: "play", text: s.playLabel(t, r == nil ? "Riproduci" : PFmt.join(["Riprendi", r?.ref.map { "S\($0.season), E\($0.number)" }], " "))) { s.play(t) }
            }
            if !s.outside(t) { ListButton(s: s, t: t) }
        }
    }
}

private struct Tag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 9).padding(.vertical, 3)
            .background(Color(hex: 0x161618, 0.78), in: RoundedRectangle(cornerRadius: 7))
    }
}

/// Pulsante bianco a pillola; con `value` mostra anche quanto si è visto.
private struct Pill: View {
    let icon: String
    let text: String
    var value: Double?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                PIcon(icon, icon == "play" ? 15 : 20)
                if let value { Cap(value: value, tint: .black) }
                Text(text).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.black).padding(.horizontal, 22).frame(minWidth: 156).frame(height: 47)
            .background(Look.light, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PPress(scale: 0.97))
    }
}

private struct ListButton: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var body: some View {
        Round(icon: s.inList(t) ? "check" : "plus", label: s.inList(t) ? "Togli da La mia lista" : "Aggiungi a La mia lista", size: 46) { s.toggleList(t) }
    }
}

/// Puntini sotto l'immagine grande: quello attivo si riempie come un timer.
private struct TimerDots: View {
    let count: Int
    let page: Int
    let running: Bool
    var body: some View {
        HStack(spacing: 9.5) {
            ForEach(0..<max(count, 0), id: \.self) { i in
                if i == page {
                    Filling(running: running).id("\(page)|\(running)")
                } else {
                    Circle().fill(Color(hex: 0x8a8a8e)).frame(width: 7, height: 7).scaleEffect(scale(i))
                }
            }
        }
        .opacity(count > 1 ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
    }
    /// I puntini dal lato dove ce ne sono altri si rimpiccioliscono.
    private func scale(_ i: Int) -> CGFloat {
        guard count > 4 else { return 1 }
        let edge = page < 4 ? count - 1 - i : i
        return edge == 0 ? 0.45 : (edge == 1 ? 0.75 : 1)
    }
    private struct Filling: View {
        let running: Bool
        @State private var full = false
        var body: some View {
            Capsule().fill(Color(hex: 0x8a8a8e)).frame(width: 26, height: 7)
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: full ? 26 : 7.3, height: 7) }
                .onAppear { if running { withAnimation(.linear(duration: 9)) { full = true } } }
        }
    }
}

// MARK: - Home, Apple TV, Generi

private struct ResumeLine: View {
    @ObservedObject var s: PlatformSession
    let title: String
    let size: CGSize
    var body: some View {
        let l = s.resumes
        if !l.isEmpty {
            Line(title: title, action: { s.push(.page("cw")) }) {
                ForEach(l.prefix(12)) { r in ResumeCard(s: s, r: r, width: min(size.width * 0.62, 270)) }
            }
        }
    }
}
/// Fila di locandine; dal titolo si apre l'elenco intero.
private struct PosterLine: View {
    let s: PlatformSession
    let title: String
    let titles: [PTitle]
    var note: String?
    var numbered = false
    var route: PRoute?
    var body: some View {
        if !titles.isEmpty {
            Line(title: title, note: note, action: { s.push(route ?? .grid(title, titles)) }) {
                ForEach(Array(titles.prefix(20).enumerated()), id: \.element.id) { i, t in Sleeve(s: s, t: t, number: numbered ? t.rank ?? i + 1 : nil) }
            }
        }
    }
}

/// Fila di una sezione ufficiale: numerata se è una classifica.
private struct RealLine: View {
    let s: PlatformSession
    let x: RealShow
    var source = false
    var body: some View {
        PosterLine(s: s, title: x.title, titles: x.titles, note: source && !x.src.isEmpty ? "Fonte: \(x.src)" : nil, numbered: x.ranked, route: .page("real|" + x.id))
    }
}

private struct HomeTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let real = s.hero
        Sized { size in
            Stage(s: s, tab: "home", hard: Hero.limit(size)) { EmptyView() } content: {
                ZStack(alignment: .top) {
                    Hero(s: s, tab: "home", titles: real.isEmpty ? fresh : real, size: size) { t, _ in
                        t.real == nil ? (tag: recentName, text: firstSentence(t.plot)) : realNote(t)
                    }
                    BigHead(s: s, title: "Home")
                }
                rows(size)
            }
        }
    }
    private var fresh: [PTitle] {
        let l = s.data.recent.filter { $0.poster != nil && $0.plot != nil }
        return Array((l.isEmpty ? s.data.recent : l).prefix(7))
    }
    @ViewBuilder private func rows(_ size: CGSize) -> some View {
        let all = faces(s.data.genres)
        ResumeLine(s: s, title: "Continua a guardare", size: size)
        PRealRows(s: s, inset: 20, titleFont: .system(size: 20, weight: .semibold)) { x in RealLine(s: s, x: x) }
        PosterLine(s: s, title: recentName, titles: s.data.recent)
        PosterLine(s: s, title: topName(s.data), titles: s.data.top10, route: .page("top"))
        if !all.isEmpty {
            Line(title: "Esplora i generi") {
                ForEach(all) { f in TallTile(s: s, face: f, width: min(size.width * 0.39, 166)) }
            }
        }
        PosterLine(s: s, title: s.data.movies.isEmpty ? "Altre serie nelle tue liste" : "Altri titoli nelle tue liste", titles: Array(s.data.titles.dropFirst(20)),
                   route: .grid(allName(s.data), s.data.titles))
        PRealRows(s: s, part: .rest, inset: 20, titleFont: .system(size: 20, weight: .semibold)) { x in RealLine(s: s, x: x) }
    }
}

private struct TVTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let real = heads
        Sized { size in
            Stage(s: s, tab: "tv", hard: Hero.limit(size)) { EmptyView() } content: {
                ZStack(alignment: .top) {
                    Hero(s: s, tab: "tv", titles: real.isEmpty ? Array(s.data.top10.prefix(8)) : real, size: size) { t, _ in
                        t.real == nil ? (tag: nil, text: topName(s.data)) : realNote(t)
                    }
                    BigHead(s: s, title: "Apple TV")
                }
                rows(size)
            }
        }
    }
    private var charts: [RealShow] { ["topfilm", "topserie"].compactMap { s.show($0) }.filter { !$0.titles.isEmpty } }
    /// I primi delle classifiche ufficiali; senza classifiche, gli stessi titoli della Home.
    private var heads: [PTitle] {
        var seen = Set<String>()
        let l = charts.flatMap { $0.titles.prefix(4) }.filter { seen.insert($0.id).inserted }
        return l.isEmpty ? s.hero : l
    }
    @ViewBuilder private func rows(_ size: CGSize) -> some View {
        ResumeLine(s: s, title: "Continua a guardare su Apple TV", size: size)
        ForEach(charts) { x in RealLine(s: s, x: x, source: true) }
        PosterLine(s: s, title: "Da non perdere", titles: s.data.titles.filter { $0.rating >= 8 }, note: "Voto 8 o più nelle tue liste")
        PosterLine(s: s, title: topName(s.data), titles: s.data.top10, route: .page("top"))
        PosterLine(s: s, title: "Per te", titles: you, note: "Più guardi, più questi consigli ti somigliano.")
        tiles
        PosterLine(s: s, title: "Fantascienza con i piedi per terra", titles: s.data.titles(inAny: ["Fantascienza e fantasy", "Fantascienza"]))
        PosterLine(s: s, title: "Notti in bianco", titles: s.data.titles(inAny: ["Thriller", "Crime", "Misteri"]))
    }
    /// Titoli non iniziati che hanno un genere in comune con quelli iniziati.
    private var you: [PTitle] {
        let seen = s.resumes.map { $0.title }
        let g = Set(seen.flatMap { $0.genres })
        guard !g.isEmpty else { return [] }
        return s.data.titles.filter { t in !seen.contains(t) && t.genres.contains { g.contains($0) } }
    }
    @ViewBuilder private var tiles: some View {
        let l = faces(s.data.genres)
        if !l.isEmpty {
            Line(title: s.data.movies.isEmpty ? "Sfoglia tutte le serie" : "Sfoglia tutti i titoli", action: { s.push(.grid(allName(s.data), s.data.titles)) }) {
                ForEach(l) { f in
                    Tile(name: f.genre.name, title: f.title, tint: Look.tints[f.index % Look.tints.count]) { s.push(.genre(f.genre.name)) }
                }
            }
        }
    }
}

/// Prende il posto dello Store e ne tiene la forma: immagine grande, i più votati, una fila per genere.
private struct GenreTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        Sized { size in
            Stage(s: s, tab: "gen", hard: heads.isEmpty ? 6 : Hero.limit(size)) { EmptyView() } content: {
                ZStack(alignment: .top) {
                    if !heads.isEmpty {
                        Hero(s: s, tab: "gen", titles: heads, size: size, info: true) { t, _ in
                            (tag: nil, text: PFmt.join([t.year, PFmt.rating(t.rating).map { "Voto \($0)" }], " · "))
                        }
                    }
                    BigHead(s: s, title: "Generi")
                }
                PosterLine(s: s, title: topName(s.data), titles: s.data.top10, route: .page("top"))
                ForEach(s.data.genres) { g in PosterLine(s: s, title: g.name, titles: g.titles, route: .genre(g.name)) }
            }
        }
    }
    /// Un titolo per genere, diverso da quello delle altre schede.
    private var heads: [PTitle] {
        var seen = Set<String>()
        return Array(s.data.genres.compactMap { g -> PTitle? in
            let l = g.titles.filter { $0.poster != nil && !seen.contains($0.id) }
            guard let t = l.count > 2 ? l[1] : l.first else { return nil }
            seen.insert(t.id)
            return t
        }.prefix(7))
    }
}

// MARK: - pagine interne

private struct GridPage: View {
    enum Kind { case fixed([PTitle]), real(String), top, mine }
    @ObservedObject var s: PlatformSession
    let name: String
    let kind: Kind
    private var titles: [PTitle] {
        switch kind {
        case .fixed(let l): return l
        case .real(let id): return s.show(id)?.titles ?? []
        case .top: return s.data.top10
        case .mine: return s.myList
        }
    }
    private var numbered: Bool { if case .real(let id) = kind { return s.show(id)?.ranked == true } else { return false } }
    private var mine: Bool { if case .mine = kind { return true } else { return false } }
    var body: some View {
        let l = titles
        Stage(s: s) { EmptyView() } content: {
            InnerTitle(text: name).padding(.top, PScreen.top + 58)
            if l.isEmpty {
                PEmpty(title: mine ? "La lista è vuota" : "Niente da mostrare", text: mine ? "Apri un titolo e tocca il tondo con il più." : nil)
            } else { PosterGrid(s: s, titles: l, numbered: numbered) }
        }
    }
}

private struct ResumePage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        Sized { size in
            Stage(s: s) { EmptyView() } content: {
                let l = s.resumes
                InnerTitle(text: "Continua a guardare").padding(.top, PScreen.top + 58)
                if l.isEmpty { PEmpty(title: "Niente da riprendere") }
                LazyVStack(spacing: 14) { ForEach(l) { r in ResumeCard(s: s, r: r, width: max(min(size.width - 40, 380), 100)) } }.padding(.top, 4)
            }
        }
    }
}

// MARK: - Libreria e Scaricati

private struct LibraryTab: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        Stage(s: s, tab: "lib") { EmptyView() } content: {
            BigHead(s: s, title: "Libreria")
            VStack(spacing: 0) {
                row("ring", "La mia lista", s.myList.count) { s.push(.page("mine")) }
                row("down", "Scaricati", s.downloadGroups.reduce(0) { $0 + $1.items.count }) { s.push(.page("dl")) }
            }
            .padding(.horizontal, 20).padding(.top, 6)
        }
    }
    private func row(_ icon: String, _ label: String, _ n: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                PIcon(icon, 24).foregroundStyle(Look.blue)
                Text(label).font(.system(size: 17))
                Spacer(minLength: 0)
                if n > 0 { Text("\(n)").font(.system(size: 17)).foregroundStyle(Look.mute) }
                PIcon("next", 17).foregroundStyle(Color(hex: 0x7c7c82))
            }
            .frame(minHeight: 50).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Color.white.opacity(0.26).frame(height: 0.5).padding(.leading, 37) }
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

/// Miniatura verticale delle righe.
private struct Thumb: View {
    let t: PTitle
    /// A questa misura la riga sull'immagine non si leggerebbe.
    private var plain: PTitle { var x = t; x.note = nil; return x }
    var body: some View {
        PArt(title: plain, size: "w185").frame(width: 43, height: 64.5).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
/// Immagine di una puntata, 16:9.
private struct EpisodeArt: View {
    let link: String?
    let t: PTitle
    var body: some View { PImage(url: link ?? t.backdrop ?? t.poster, size: "w500") { PTone.color(t.name) } }
}

/// Elenco con lo scorrimento a sinistra di iOS per eliminare, sotto una riga di pulsanti ferma.
private struct SwipeList<R: View, C: View>: View {
    let s: PlatformSession
    @ViewBuilder var right: () -> R
    @ViewBuilder var rows: () -> C
    @Environment(\.pBarSpace) private var space
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { BackButton(s: s); Spacer(minLength: 0); right() }.padding(.horizontal, 16).padding(.vertical, 6)
            List {
                Group {
                    rows()
                    Color.clear.frame(height: space + 16)
                }
                .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 1)
        }
    }
}

private struct DownloadsPage: View {
    @ObservedObject var s: PlatformSession
    @State private var editing = false
    var body: some View {
        let l = s.downloadGroups
        SwipeList(s: s) {
            if !l.isEmpty {
                Button { withAnimation { editing.toggle() } } label: {
                    Text(editing ? "Fine" : "Modifica").font(.system(size: 16, weight: .semibold)).padding(.horizontal, 17).frame(height: 44)
                        .appleGlass(Capsule()).contentShape(Capsule())
                }
                .buttonStyle(PPress())
            }
        } rows: {
            InnerTitle(text: "Scaricati").padding(.top, 2)
            if l.isEmpty {
                PEmpty(title: "Niente di scaricato", text: "Apri una serie e tocca la freccia in alto a destra.")
            } else {
                Text(total(l)).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 20).padding(.vertical, 6)
                ForEach(l) { g in
                    row(g).swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Elimina") { delete(g) }.tint(Color(hex: 0xd92d20))
                    }
                }
            }
        }
    }
    private func total(_ l: [PDownloadGroup]) -> String {
        let n = l.reduce(0) { $0 + $1.items.count }
        return "\(n) video · \(s.downloads.formatBytes(l.reduce(Int64(0)) { $0 + $1.bytes }))"
    }
    private func delete(_ g: PDownloadGroup) {
        s.askDelete(g.items.map { $0.item }, name: PFmt.join([g.title.name, g.season.map { seasonName($0) }], ", "))
    }
    private func row(_ g: PDownloadGroup) -> some View {
        HStack(spacing: 0) {
            Button { s.push(.page("dl|" + g.id)) } label: {
                HStack(spacing: 13) {
                    Thumb(t: g.title)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.title.name).font(.system(size: 16, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(PFmt.join([g.season.map { seasonName($0) }, groupNote(g), s.downloads.formatBytes(g.bytes)], " · "))
                            .font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !editing { PIcon("next", 17).foregroundStyle(Color(hex: 0x8a8a90)) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if editing {
                Button { delete(g) } label: {
                    Text("Elimina").font(.system(size: 16, weight: .semibold)).frame(width: 96, height: 81).background(Color(hex: 0xd92d20))
                }
                .buttonStyle(PPress(scale: 1)).padding(.leading, 12).padding(.trailing, -20)
            }
        }
        .padding(.leading, 20).padding(.trailing, 20).frame(minHeight: 82)
        .overlay(alignment: .bottom) { Look.hair.frame(height: 0.5).padding(.leading, 76).padding(.trailing, 20) }
        .clipped()
    }
}

private struct DownloadGroupPage: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        let g = s.downloadGroups.first { $0.id == id }
        SwipeList(s: s) { EmptyView() } rows: {
            if let g {
                InnerTitle(text: g.title.name).padding(.top, 2)
                if let n = g.season { Text(seasonName(n)).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 20).padding(.vertical, 4) }
                ForEach(g.items) { d in
                    row(d, g.title).swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Elimina") { s.askDelete([d.item], name: d.item.title) }.tint(Color(hex: 0xd92d20))
                    }
                }
            } else { PEmpty(title: "Nessun episodio scaricato") }
        }
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        let ready = d.item.state == .completed
        return HStack(spacing: 13) {
            Button { s.play(d, of: t) } label: {
                HStack(spacing: 13) {
                    EpisodeArt(link: d.ref?.image, t: t).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        if let r = d.ref { Text("EPISODIO \(r.number)").font(.system(size: 11.5)).tracking(0.2).foregroundStyle(Look.mute) }
                        Text(d.ref?.name ?? t.name).font(.system(size: 16, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(ready ? PFmt.join([d.ref?.minutes.map { "\($0) min" }, s.downloads.formatBytes(d.item.receivedBytes)], " · ") : d.stateLabel)
                            .font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if ready {
                PIcon("play", 15).foregroundStyle(Color(hex: 0x8a8a90)).frame(width: 30)
            } else if d.item.state == .paused || d.item.state == .failed {
                PIconButton("restart", "Riprendi il download", size: 20) { s.downloads.resume(id: d.id) }
            } else {
                PIconButton("pause", "Metti in pausa il download", size: 18) { s.downloads.pause(id: d.id) }
            }
        }
        .padding(.leading, 20).padding(.trailing, 14).frame(minHeight: 82)
        .overlay(alignment: .bottom) { Look.hair.frame(height: 0.5).padding(.leading, 129).padding(.trailing, 20) }
    }
}

/// Foglio «Scarica»: tutta la stagione oppure un episodio alla volta.
private struct DownloadSheet: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    private var season: PSeason? { m.seasons.first { $0.number == m.season } }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 44, height: 44)
                Text(PFmt.join([m.title.name, season?.label], ", ")).font(.system(size: 17, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                Button { s.closeSheet() } label: { PIcon("x", 20).frame(width: 44, height: 44).background(Color(hex: 0x34343a), in: Circle()) }
                    .buttonStyle(PPress()).accessibilityLabel("Chiudi")
            }
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    PLoadState(model: m, app: s.app)
                    if let season { all(season) }
                    ForEach(m.episodes) { e in row(e) }
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white).background(Look.sheet.ignoresSafeArea())
    }
    private func all(_ x: PSeason) -> some View {
        let st = s.seasonState(x)
        return HStack(spacing: 12) {
            Thumb(t: m.title).frame(width: 96)
            VStack(alignment: .leading, spacing: 1) {
                Text(x.label).font(.system(size: 16, weight: .medium))
                Text(PFmt.episodes(x.episodes.count)).font(.system(size: 13)).foregroundStyle(Look.mute)
            }
            Spacer(minLength: 0)
            Button { s.toggleSeason(x, of: m.title) } label: {
                HStack(spacing: 4) {
                    PIcon(st == .done ? "check" : "apple-arrow", 17)
                    Text(st == .done ? "Scaricata" : (st == .busy ? "In corso" : "Tutti")).font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(Look.link).padding(.horizontal, 16).frame(height: 34).background(Color(hex: 0x2e2e36), in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress())
            .accessibilityLabel(st == .done ? "Elimina la stagione scaricata" : "Scarica tutta la stagione")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
    private func row(_ e: PEpisode) -> some View {
        let d = s.download(e.key)
        return HStack(spacing: 12) {
            EpisodeArt(link: e.image, t: m.title).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text("EPISODIO \(e.number)").font(.system(size: 11.5)).tracking(0.2).foregroundStyle(Look.mute)
                Text(e.name).font(.system(size: 16, weight: .medium)).lineLimit(2)
                if let d, d.state != .completed {
                    Text(PDownload(item: d, ref: nil).stateLabel).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { s.toggleDownload(e, of: m.title) } label: {
                PDownloadIcon(item: d, icon: "apple-arrow", size: 17, tint: Look.link).frame(width: 30, height: 30)
                    .background(Color(hex: 0x2e2e36), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(d)), episodio \(e.number)")
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 76)
        .overlay(alignment: .top) { Look.hair.frame(height: 0.5).padding(.leading, 124).padding(.trailing, 16) }
    }
}

// MARK: - scheda del titolo

private struct TitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var open = false

    private var t: PTitle { m.title }

    var body: some View {
        Sized { size in
            Stage(s: s, soft: 40, hard: limit(size)) { corner } content: {
                head(size)
                if t.isSeries { EpisodeLine(s: s, m: m, width: min(size.width * 0.64, 280), page: size.width) } else { PLoadState(model: m, app: s.app) }
                PosterLine(s: s, title: "Correlati", titles: s.data.similar(to: t))
                facts
            }
        }
        .task { await m.load(app: s.app) }
    }

    /// Scorrimento a cui i testi arrivano sotto i tondi.
    private func limit(_ size: CGSize) -> CGFloat {
        let words: CGFloat = size.height * 0.72 - 334
        return max(words - PScreen.top - 64, 60)
    }

    /// Scarica e condividi, in alto a destra.
    private var corner: some View {
        HStack(spacing: 0) {
            if t.isSeries {
                let started = m.allEpisodes.contains { s.download($0.key) != nil }
                Button { s.present([.large]) { DownloadSheet(s: s, m: m) } } label: {
                    PIcon("apple-arrow", 23).foregroundStyle(started ? Look.link : .white).frame(width: 46, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("Scarica gli episodi")
            } else {
                let d = s.download(t.id)
                Button { s.toggleDownload(t) } label: {
                    PDownloadIcon(item: d, icon: "apple-arrow", size: 23, tint: d == nil ? .white : Look.link).frame(width: 46, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel(PDownloadIcon.label(d))
            }
            PShare(title: t) { PIcon("apple-share", 23).frame(width: 46, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Condividi")
        }
        .padding(.horizontal, 3).appleGlass(Capsule())
    }

    private func head(_ size: CGSize) -> some View {
        let r = s.resume(of: t)
        return VStack(spacing: 0) {
            if t.isNew { Tag(text: "Nuovo nelle tue liste").padding(.bottom, 9) }
            BigName(text: t.name)
            HStack(spacing: 7) {
                Text(kindLine(t, m.genres)).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8)
                PMark(id: .apple, size: 21, radius: 10.5)
            }
            .padding(.top, 12)
            HStack(spacing: 12) { playButton(r); ListButton(s: s, t: t) }.padding(.top, 15)
            if let p = m.plot { Plot(text: p, open: $open).padding(.top, 13) }
            Text(meta(r)).font(.system(size: 14)).foregroundStyle(Color(hex: 0xd2d2d8)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 11)
        }
        .padding(.horizontal, 20).padding(.bottom, 14).padding(.top, size.height * 0.34)
        .frame(maxWidth: .infinity, minHeight: max(size.height * 0.72, 440), alignment: .bottom)
        .background { TallArt(t: t, link: m.poster ?? m.backdrop, bottom: Color(hex: 0x121010)) }
    }

    /// La stagione mostrata è quella iniziata.
    private func here(_ r: PResume?) -> Bool { r?.ref != nil && r?.ref?.season == m.season }

    @ViewBuilder private func playButton(_ r: PResume?) -> some View {
        if let r, !t.isSeries {
            Pill(icon: "play", text: "Riprendi · \(leftLabel(r))", value: r.fraction) { s.play(t) }
        } else if let r, here(r) || !m.loaded {
            Pill(icon: "play", text: leftLabel(r), value: r.fraction > 0 ? r.fraction : nil) { s.play(t) }
                .accessibilityLabel("Riprendi, \(leftLabel(r))")
        } else if t.isSeries, let e = m.episodes.first {
            let first = m.seasons.first { $0.number > 0 }?.number == m.season
            Pill(icon: "play", text: first ? "Riproduci primo episodio" : "Riproduci S\(e.season), E\(e.number)") { s.play(e, of: t) }
        } else {
            Pill(icon: "play", text: "Riproduci") { s.play(t) }
        }
    }
    private func meta(_ r: PResume?) -> String {
        let one: Int? = here(r) ? r?.ref?.minutes : m.episodes.first?.minutes
        let time = (t.isSeries ? one ?? m.minutes : m.minutes).map { PFmt.minutes($0) }
        return PFmt.join([m.year, time, PFmt.rating(m.rating).map { "Voto \($0)" }], " · ")
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Informazioni").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
            fact("Genere", m.genres.isEmpty ? nil : m.genres.joined(separator: ", "))
            fact("Anno", m.year)
            fact("Stagioni", m.seasons.isEmpty ? nil : "\(m.seasons.count)")
            fact("Regia", m.director)
            fact("Con", m.cast)
        }
        .padding(.horizontal, 20).padding(.top, 26).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func fact(_ name: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .top, spacing: 12) {
                Text(name).foregroundStyle(Look.mute).frame(width: 82, alignment: .leading)
                Text(value).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 15)).accessibilityElement(children: .combine)
        }
    }
}

/// Due righe di trama con «ALTRO».
private struct Plot: View {
    let text: String
    @Binding var open: Bool
    private var long: Bool { text.count > 85 }
    var body: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
            Text(text).font(.system(size: 14.5)).foregroundStyle(Color(hex: 0xe3e3e8)).lineSpacing(2).multilineTextAlignment(.leading)
                .lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, open && long ? 26 : 0)
                .overlay(alignment: .bottomTrailing) { if long { pill } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(long)
        .accessibilityHint(long ? (open ? "Mostra meno" : "Mostra tutta la trama") : "")
    }
    private var pill: some View {
        Text(open ? "MENO" : "ALTRO").font(.system(size: 11.5, weight: .bold)).padding(.horizontal, 8).frame(height: 20)
            .background(Color(hex: 0x3a3a3e), in: RoundedRectangle(cornerRadius: 9))
            .padding(.leading, 34)
            .background {
                LinearGradient(colors: [Color(hex: 0x161414, 0), Color(hex: 0x161414)], startPoint: .leading, endPoint: UnitPoint(x: 0.36, y: 0.5))
                    .opacity(open ? 0 : 1)
            }
    }
}

private struct EpisodeLine: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    let width: CGFloat
    /// Larghezza della pagina: serve per portare a sinistra l'episodio da riprendere.
    let page: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.seasons.count > 1 {
                Button { s.chooseSeason(m, tint: Look.blue, background: Look.sheet) } label: {
                    HStack(spacing: 3) { Text(label); PIcon("drop", 18).foregroundStyle(Color(hex: 0x94959a)) }
                        .font(.system(size: 20, weight: .semibold)).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.99)).padding(.vertical, -10).padding(.horizontal, 20).accessibilityHint("Scegli la stagione")
            } else if !m.seasons.isEmpty {
                Text(label).font(.system(size: 20, weight: .semibold)).padding(.horizontal, 20).accessibilityAddTraits(.isHeader)
            }
            PLoadState(model: m, app: s.app)
            if !m.episodes.isEmpty { cards }
        }
        .padding(.top, 26).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var label: String { m.seasons.first { $0.number == m.season }?.label ?? "Episodi" }

    private var cards: some View {
        ScrollViewReader { r in
            PLine(spacing: 12, inset: 20) {
                ForEach(m.episodes) { e in EpisodeCard(s: s, t: m.title, e: e, link: e.image ?? m.backdrop, width: width) }
            }
            .onAppear { start(r) }
        }
        .id(m.season)       // stagione nuova: la fila riparte dall'inizio
    }
    /// L'episodio da riprendere per primo.
    private func start(_ r: ScrollViewProxy) {
        guard let k = s.resume(of: m.title)?.key, let e = m.episodes.first(where: { $0.key == k }), e != m.episodes.first else { return }
        let x: CGFloat = 20 / max(page - width, 1)
        Task { @MainActor in r.scrollTo(e.id, anchor: UnitPoint(x: x, y: 0.5)) }
    }
}

private struct EpisodeCard: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    let e: PEpisode
    let link: String?
    let width: CGFloat
    private func status(_ left: Int?) -> String {
        if let left { return "\(left) min" }
        if s.isWatched(e) { return "Visto" }
        return e.minutes.map { "\($0) min" } ?? "Riproduci"
    }
    var body: some View {
        let done = s.progress(e), left = s.minutesLeft(e), d = s.download(e.key)
        Button { s.play(e, of: t) } label: {
            VStack(alignment: .leading, spacing: 0) {
                EpisodeArt(link: link, t: t).frame(width: width, height: width * 9 / 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text("EPISODIO \(e.number)").font(.system(size: 11.5, weight: .semibold)).tracking(0.2).foregroundStyle(Look.mute)
                    Text(e.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).padding(.top, 1)
                    Text(e.plot ?? "").font(.system(size: 14)).foregroundStyle(Color(hex: 0xc6c6cc)).lineLimit(3).multilineTextAlignment(.leading).padding(.top, 3)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        PIcon("play", 10)
                        if left != nil { Cap(value: done, tint: Look.mute) }
                        Text(status(left))
                        Spacer(minLength: 0)
                        if d != nil { PDownloadIcon(item: d, icon: "apple-arrow", size: 14, tint: Look.link) }
                    }
                    .font(.system(size: 13)).foregroundStyle(Look.mute)
                }
                .padding(.horizontal, 13).padding(.top, 11).padding(.bottom, 12).frame(width: width, height: 152, alignment: .topLeading)
            }
            .background(Look.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PPress())
        .accessibilityLabel(PFmt.join(["Episodio \(e.number)", e.name, left.map { "restano \($0) minuti" }], ", "))
        .contextMenu {
            Button { s.play(e, of: t, fromStart: true) } label: { Label("Riproduci dall'inizio", systemImage: "arrow.counterclockwise") }
            Button { s.toggleDownload(e, of: t) } label: { Label(PDownloadIcon.label(d), systemImage: "arrow.down.circle") }
        }
    }
}

// MARK: - Cerca

private struct FindTab: View {
    @ObservedObject var s: PlatformSession
    @State private var q = ""
    /// Ricerca aperta: cercati di recente, suggerimenti e risultati.
    @State private var on = false
    /// Titoli aperti dalla ricerca (id separati da un a capo), l'ultimo per primo.
    @AppStorage("pf.apple.recenti") private var recent = ""
    @FocusState private var focus: Bool

    private var key: String { PText.key(q).trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            if !on {
                HStack(spacing: 10) {
                    BackButton(s: s)
                    Text("Cerca").font(.system(size: 32, weight: .bold)).tracking(-0.2).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Avatar(s: s)
                }
                .padding(.leading, 16).padding(.trailing, 14).frame(height: 56)
            }
            field
            if on {
                PScroll { if key.isEmpty { recents } else { results } }
            } else {
                PScroll { idle }
            }
        }
        .onChange(of: focus) { f in if f, !on { withAnimation(.easeOut(duration: 0.2)) { on = true } } }
        // Un tocco sulla scheda già attiva chiude la ricerca.
        .onChange(of: s.scrollTop) { _ in if s.tab == "find" { close() } }
    }
    private func close() {
        focus = false
        q = ""
        withAnimation(.easeOut(duration: 0.2)) { on = false }
    }

    private var field: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                PIcon("search", 20)
                TextField("", text: $q, prompt: Text(s.data.movies.isEmpty ? "Serie, generi e altro" : "Serie, film e altro").foregroundColor(Look.mute))
                    .font(.system(size: 17)).tint(Look.blue).focused($focus).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityLabel("Cerca in Apple TV")
                if !q.isEmpty {
                    Button { q = ""; focus = true } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color(hex: 0xc9c9ce)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Svuota il campo")
                }
            }
            .padding(.leading, 13).frame(height: 44).background(Color(hex: 0x1f1f23), in: Capsule())
            .contentShape(Capsule()).onTapGesture { focus = true }
            if on { Round(icon: "x", label: "Chiudi la ricerca") { close() } }
        }
        .padding(.horizontal, 20).padding(.top, on ? 6 : 4).padding(.bottom, on ? 8 : 14)
    }

    private var idle: some View {
        let best = s.data.top10
        let l = Array(faces(s.data.genres).prefix(5))
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            if let t = best.count > 3 ? best[3] : s.data.titles.first {
                Tile(name: allName(s.data), title: t, tint: nil, width: nil) { s.push(.grid(allName(s.data), s.data.titles)) }
            }
            ForEach(l) { f in
                Tile(name: f.genre.name, title: f.title, tint: Look.tints[f.index % Look.tints.count], width: nil) { s.push(.genre(f.genre.name)) }
            }
            ForEach(best) { t in Sleeve(s: s, t: t, width: nil) }
        }
        .padding(.horizontal, 20).padding(.top, 4)
    }

    private var recentTitles: [PTitle] {
        let own = Set(s.data.titles.map { $0.id })
        return recent.split(separator: "\n").map(String.init).filter { own.contains($0) }.compactMap { s.store.find($0) }
    }
    private func remember(_ t: PTitle) {
        let old = recent.split(separator: "\n").map(String.init).filter { $0 != t.id }
        recent = ([t.id] + old).prefix(6).joined(separator: "\n")
    }

    @ViewBuilder private var recents: some View {
        let l = recentTitles
        if l.isEmpty { PEmpty(title: "Nessuna ricerca recente", text: "Scrivi un titolo, un genere o il nome di un attore.") } else {
            HStack {
                Text("Cercati di recente").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { recent = "" } label: { Text("Cancella").font(.system(size: 15, weight: .semibold)).foregroundStyle(Look.blue).frame(minHeight: 44) }
            }
            .padding(.horizontal, 20)
            ForEach(l) { t in row(t) }
        }
    }

    @ViewBuilder private var results: some View {
        let k = key
        let found = s.data.search(k)
        // Prima i nomi che cominciano con quello che si è scritto.
        let l = found.filter { PText.key($0.name).hasPrefix(k) } + found.filter { !PText.key($0.name).hasPrefix(k) } + official(k)
        let genres = s.data.genres.filter { PText.key($0.name).contains(k) }.prefix(1)
        if l.isEmpty, genres.isEmpty {
            PEmpty(title: "Nessun risultato per «\(q.trimmingCharacters(in: .whitespaces))»", text: "Controlla come è scritto, oppure prova con una parola sola.")
        }
        ForEach(l.filter { PText.key($0.name).contains(k) }.prefix(2)) { t in
            suggestion(t.name.lowercased()) { q = t.name; focus = false }
        }
        ForEach(genres) { g in suggestion("genere: \(g.name.lowercased())") { focus = false; s.push(.genre(g.name)) } }
        LazyVStack(spacing: 0) { ForEach(l) { t in row(t) } }
    }
    /// Titoli ufficiali che l'utente non ha nelle liste.
    private func official(_ k: String) -> [PTitle] {
        s.official(k, besides: Set(s.data.search(k).map { $0.id }))
    }
    private func suggestion(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PIcon("search", 19).foregroundStyle(Look.blue)
                hot(text).font(.system(size: 16)).foregroundColor(Look.mute).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).frame(minHeight: 47).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
    /// La parte scritta è bianca, il resto grigio.
    private func hot(_ text: String) -> Text {
        guard let r = text.range(of: q.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) else { return Text(text) }
        let mid = Text(String(text[r])).foregroundColor(.white).fontWeight(.medium)
        return Text(String(text[..<r.lowerBound])) + mid + Text(String(text[r.upperBound...]))
    }
    private func row(_ t: PTitle) -> some View {
        let out = s.outside(t)
        return HStack(spacing: 0) {
            Button { focus = false; if let own = s.own(t) { remember(own) }; s.show(t) } label: {
                HStack(spacing: 13) {
                    Thumb(t: t)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name).font(.system(size: 16, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(PFmt.join([kindName(t), t.genres.first, t.year, out ? "non nelle tue liste" : nil], " · ")).font(.system(size: 13)).foregroundStyle(Look.mute).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.99))
            if !out { Dots(s: s, t: t) }
        }
        .padding(.leading, 20).padding(.trailing, 10).frame(minHeight: 82)
        .overlay(alignment: .bottom) { Look.hair.frame(height: 0.5).padding(.leading, 76).padding(.trailing, 20) }
    }
}

// MARK: - lettore

private struct Controls: View {
    let c: PlayerSkinContext
    private enum Panel { case info, episodes }
    @State private var panel: Panel?

    var body: some View {
        ZStack {
            PControls(c: c, shade: 0.72) { top } middle: { middle } bottom: { bottom }
                .opacity(panel == nil ? 1 : 0).allowsHitTesting(panel == nil)
            if let panel { sheet(for: panel) }
        }
    }
    private func open(_ p: Panel) { withAnimation(.easeOut(duration: 0.2)) { panel = p }; c.hold(true) }
    private func close() { withAnimation(.easeIn(duration: 0.15)) { panel = nil }; c.hold(false) }

    private var top: some View {
        HStack(spacing: 10) {
            PCtl("x", "Chiudi il lettore", size: 23, action: c.close).appleGlass(Circle(), Look.play)
            HStack(spacing: 0) {
                PCtl("apple-pip", "Finestra piccola", size: 23, action: c.pip)
                PCtl("air2", "AirPlay", size: 23, action: c.airPlay)
                if let t = c.title { PShare(title: t) { PIcon("apple-share", 23).frame(width: 46, height: 46).contentShape(Rectangle()) }.accessibilityLabel("Condividi") }
                PMore(c: c) { PIcon("apple-dots", 21) }
            }
            .padding(.horizontal, 5).appleGlass(Capsule(), Look.play)
            Spacer(minLength: 0)
            VolumePill(c: c)
        }
    }

    @ViewBuilder private var middle: some View {
        if c.live { PCenter(c: c, size: 34, fill: Look.play) } else {
            HStack(spacing: 46) {
                if c.seekable { PSkip(c: c, back: true, size: 34).appleGlass(Circle(), Look.play) }
                PPlayPause(c: c, size: 36, area: 82).appleGlass(Circle(), Look.play)
                if c.seekable { PSkip(c: c, back: false, size: 34).appleGlass(Circle(), Look.play) }
            }
        }
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    if let d = c.detail { Text(d).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                    Text(c.name).font(.system(size: 20, weight: .bold)).lineLimit(1)
                }
                .shadow(color: .black.opacity(0.6), radius: 4).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) {
                    if !c.live {
                        PSpeed(c: c) {
                            HStack(spacing: 3) {
                                PIcon("apple-gauge", 23)
                                if abs(c.rate - 1) > 0.01 { Text(PlayerSkinContext.label(c.rate)).font(.system(size: 11, weight: .bold)) }
                            }
                        }
                    }
                    PCtl("apple-wave", "Audio", size: 23, action: c.tracks)
                    PCtl("apple-sub", "Sottotitoli", size: 23, action: c.tracks)
                }
                .padding(.horizontal, 5).appleGlass(Capsule(), Look.play)
            }
            if c.position != nil {
                HStack(spacing: 14) {
                    Text(c.elapsed)
                    PSeek(c: c, track: Color(hex: 0x96969b, 0.7), height: 6, knob: 0)
                    Text(c.live ? c.total : c.remaining)
                }
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            HStack(spacing: 9) {
                if c.live, c.behindLive { chip("Torna alla diretta", c.goLive) }
                if c.title != nil { chip("Info") { open(.info) } }
                if c.hasNext { chip("Prossimo episodio", c.next) }
                if !c.live, c.episodes.count > 1 { chip("Episodi") { open(.episodes) } }
            }
        }
    }
    private func chip(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1).padding(.horizontal, 14).frame(height: 34).appleGlass(Capsule(), Look.play)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }

    private func sheet(for p: Panel) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture { close() }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(p == .info ? "Info" : "Episodi").font(.system(size: 18, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    PCtl("x", "Chiudi", size: 20, area: 44) { close() }
                }
                if let t = c.title {
                    if p == .info { InfoPanel(m: PlatformStore.shared.model(for: t)) } else {
                        EpisodePanel(c: c, m: PlatformStore.shared.model(for: t)) { i in panel = nil; c.playEpisode(i) }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 14)
            .appleGlass(RoundedRectangle(cornerRadius: 26, style: .continuous), Color(hex: 0x1c1c20, 0.96))
            .padding(.leading, c.insets.leading).padding(.trailing, c.insets.trailing).padding(.bottom, c.insets.bottom)
        }
        .foregroundStyle(.white).ignoresSafeArea().transition(.opacity)
    }
}

/// Volume di sistema: si trascina, e segue i tasti dell'iPhone.
private struct VolumePill: View {
    let c: PlayerSkinContext
    @State private var value: Double = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var dragging = false
    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { g in
                let w = max(g.size.width, 1)
                PBar(value: value, tint: .white, track: Color(hex: 0x96969b, 0.7), height: 6, rounded: true)
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                if !dragging { dragging = true; c.hold(true) }
                                value = min(max(Double(v.location.x / w), 0), 1)
                                SystemVolume.set(Float(value))
                            }
                            .onEnded { _ in dragging = false; c.hold(false) }
                    )
            }
            PIcon("apple-vol", 23)
        }
        .padding(.leading, 16).padding(.trailing, 14).frame(width: 172, height: 46).appleGlass(Capsule(), Look.play)
        .onReceive(AVAudioSession.sharedInstance().publisher(for: \.outputVolume).receive(on: RunLoop.main)) { v in if !dragging { value = Double(v) } }
        .accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(value * 100)) per cento")
        .accessibilityAdjustableAction { d in
            value = min(max(value + (d == .increment ? 0.1 : -0.1), 0), 1)
            SystemVolume.set(Float(value))
        }
    }
}

private struct InfoPanel: View {
    @ObservedObject var m: PTitleModel
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            PArt(title: m.title).frame(width: 96, height: 144).appleCard(8)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(m.title.name).font(.system(size: 17, weight: .semibold))
                    Text(PFmt.join([kindLine(m.title, m.genres), m.year], " · ")).font(.system(size: 13)).foregroundStyle(Look.mute)
                    if let p = m.plot { Text(p).font(.system(size: 14)).foregroundStyle(Look.soft).lineSpacing(2) }
                    if let a = m.cast { Text("Con: \(a)").font(.system(size: 13)).foregroundStyle(Look.mute) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 144)
        }
    }
}

private struct EpisodePanel: View {
    let c: PlayerSkinContext
    @ObservedObject var m: PTitleModel
    let pick: (Int) -> Void
    var body: some View {
        ScrollViewReader { r in
            PLine(spacing: 12, inset: 0) {
                ForEach(Array(c.episodes.enumerated()), id: \.element.id) { i, e in
                    Button { pick(i) } label: { card(e, i == c.episodeIndex) }.buttonStyle(PPress()).disabled(i == c.episodeIndex)
                        .accessibilityLabel(e.title)
                }
            }
            .onAppear {
                guard c.episodes.indices.contains(c.episodeIndex) else { return }
                let id = c.episodes[c.episodeIndex].id
                Task { @MainActor in r.scrollTo(id, anchor: .center) }
            }
        }
    }
    private func card(_ e: EpisodeQueueItem, _ now: Bool) -> some View {
        let link = m.allEpisodes.first { $0.id == e.id }?.image ?? m.backdrop
        return VStack(alignment: .leading, spacing: 6) {
            EpisodeArt(link: link, t: m.title).frame(width: 172, height: 97).clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { if now { RoundedRectangle(cornerRadius: 9).strokeBorder(Look.blue, lineWidth: 2.5) } }
            Text(e.title).font(.system(size: 13, weight: .medium)).foregroundStyle(now ? Look.blue : .white).lineLimit(2)
                .multilineTextAlignment(.leading).frame(width: 172, height: 34, alignment: .topLeading)
        }
    }
}
