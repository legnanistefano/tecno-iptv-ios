import SwiftUI
import UIKit
import XtreamKit

// Mediaset Infinity per iPhone. Schede: Home, Dirette, Catalogo, Serie TV, Le tue liste.
// Foto a tutta larghezza sotto un velo grigio, file con la freccia viola, dirette a schede colorate.

private enum Look {
    static let bg = Color(hex: 0x0a1014)
    static let mute = Color(hex: 0x888d91)
    static let grey = Color(hex: 0xa4a9ac)
    static let soft = Color(hex: 0xb4b9bc)
    static let light = Color(hex: 0xdfe2e4)
    static let violet = Color(hex: 0xa65cec)
    static let yellow = Color(hex: 0xffaf00)
    static let green = Color(hex: 0x03bbad)
    static let panel = Color(hex: 0x1f2730)
    static let line = Color(hex: 0x2c3236)
    static let side: CGFloat = 15
    /// Altezza della testata, sotto l'orologio.
    static let head: CGFloat = 49

    static func font(_ size: CGFloat, _ weight: String = "Medium") -> Font { .custom("AvenirNext-\(weight)", size: size) }
    @MainActor static var width: CGFloat { PScreen.width }
    /// Larghezza a telefono dritto, anche mentre il lettore sta girando lo schermo.
    @MainActor static var portrait: CGFloat {
        let b = PScreen.window?.bounds.size ?? UIScreen.main.bounds.size
        return min(b.width, b.height)
    }
}

enum MediasetApp: PlatformApp {
    static let tabs = [
        PTab(id: "home", label: "Home", icon: "mediaset-home"),
        PTab(id: "live", label: "Dirette", icon: "mediaset-live"),
        PTab(id: "cat", label: "Catalogo", icon: "mediaset-cat"),
        PTab(id: "ser", label: "Serie TV", icon: "mediaset-ser"),
        PTab(id: "mine", label: "Le tue liste", icon: "mediaset-mine")
    ]
    static let background = Look.bg
    static let tint = Color.white
    static let barHeight: CGFloat = 51

    static func bar(_ s: PlatformSession) -> AnyView {
        AnyView(PTabBar(s: s, tabs: tabs, height: 51, background: Color(hex: 0x171c20), line: Color(hex: 0x33393d),
                        off: Look.mute, font: Look.font(11), tracking: 0.1))
    }
    static func tab(_ id: String, _ s: PlatformSession) -> AnyView {
        switch id {
        case "live": return AnyView(MsLiveTab(s: s))
        case "cat": return AnyView(MsCatalog(s: s))
        case "ser": return AnyView(MsSeriesTab(s: s))
        case "mine": return AnyView(MsMine(s: s))
        default: return AnyView(MsHome(s: s))
        }
    }
    static func page(_ r: PRoute, _ s: PlatformSession) -> AnyView {
        switch r {
        case .title(let t): return AnyView(MsTitlePage(s: s, m: s.store.model(for: t)))
        case .grid(let name, let l): return AnyView(MsGridPage(s: s, name: name, titles: l))
        case .genre(let g): return AnyView(MsGridPage(s: s, name: g, titles: s.data.titles(in: g)))
        case .page(let id): return named(id, s)
        }
    }
    /// "r|<fila>", "eps|<titolo>", "guide", "menu", "find".
    private static func named(_ id: String, _ s: PlatformSession) -> AnyView {
        if id.hasPrefix("r|"), let row = MsRow(rawValue: String(id.dropFirst(2))) {
            return AnyView(MsGridPage(s: s, name: row.title, text: row.text, row: row, titles: []))
        }
        if id.hasPrefix("eps|"), let t = s.store.find(String(id.dropFirst(4))) {
            return AnyView(MsEpisodesPage(s: s, m: s.store.model(for: t)))
        }
        switch id {
        case "guide": return AnyView(MsGuide(s: s))
        case "menu": return AnyView(MsMenuPage(s: s))
        default: return AnyView(MsFindPage(s: s))
        }
    }
    static func controls(_ c: PlayerSkinContext) -> AnyView { AnyView(MsControls(c: c)) }
}

// MARK: - file del catalogo

/// Le file con una pagina propria.
private enum MsRow: String {
    case best, fresh, moment, all, crime, love, doc, kids, list

    /// Senza i voti del fornitore non si può parlare di «più votati».
    @MainActor private var voted: Bool { PlatformStore.shared.data(.mediaset)?.ranked ?? false }
    @MainActor var title: String {
        switch self {
        case .best: return voted ? "I più votati nelle tue liste" : "Dalle tue liste"
        case .fresh: return "Ultimi arrivi nelle tue liste"
        case .moment: return "I più nuovi nelle tue liste"
        case .all: return "Tutti i titoli nelle tue liste"
        case .crime: return "Gialli e thriller"
        case .love: return "Storie d'amore e commedie"
        case .doc: return "Documentari"
        case .kids: return "Kids"
        case .list: return "I tuoi programmi e serie TV"
        }
    }
    @MainActor var text: String? {
        switch self {
        case .best: return voted ? "L'ordine è quello dei voti dati dal tuo fornitore: non è la classifica degli ascolti." : nil
        case .fresh: return "Gli ultimi titoli aggiunti dal tuo fornitore."
        case .moment: return "In ordine di anno, dal più nuovo."
        case .crime: return "Indagini, segreti e colpi di scena: le serie da guardare con la luce accesa."
        case .love: return "Incontri, famiglie e commedie leggere, dalle storie di sempre a quelle più nuove."
        case .doc: return "Persone, mestieri e natura raccontati da vicino."
        case .kids: return "Cartoni e avventure per i più piccoli."
        case .list: return "Tutte le serie che hai salvato."
        default: return nil
        }
    }
    var genres: [String] {
        switch self {
        case .crime: return ["Crime", "Misteri", "Thriller", "Giallo", "Gialli"]
        case .love: return ["Romantico", "Commedie", "Soap"]
        case .doc: return ["Documentari"]
        case .kids: return ["Bambini", "Animazione", "Per la famiglia"]
        default: return []
        }
    }
    @MainActor func titles(_ s: PlatformSession) -> [PTitle] {
        switch self {
        case .best: return s.data.top10
        case .fresh: return s.data.recent
        case .all: return s.data.titles
        case .list: return s.myList
        case .moment:
            let l = s.data.titles.sorted { a, b in
                let x = a.year ?? "", y = b.year ?? ""
                return x != y ? x > y : a.rating > b.rating
            }
            return Array(l.prefix(12))
        default: return s.data.titles(inAny: genres)
        }
    }
    var route: PRoute { .page("r|\(rawValue)") }
}

// MARK: - cornice delle pagine

/// Quanto si è scesi: oggetto a parte, così scorrendo si ridisegna solo la testata.
private final class MsScroll: ObservableObject {
    @Published var y: CGFloat = 0
    var binding: Binding<CGFloat> {
        Binding(get: { self.y }, set: { v in
            let q = (v / 4).rounded() * 4
            if q != self.y { self.y = q }
        })
    }
}

/// `pic` = velo trasparente sopra la foto, `flat` = fondo quasi nero, `live` = sfumatura di Dirette.
private enum MsVeilStyle { case pic, flat, live }

private struct MsVeil: View {
    @ObservedObject var scroll: MsScroll
    let style: MsVeilStyle
    let from: CGFloat
    var body: some View {
        ZStack {
            switch style {
            case .live:
                LinearGradient(colors: [Color(hex: 0x15191c), Color(hex: 0x20262a)], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
            case .flat: Color(hex: 0x101619)
            case .pic:
                VStack(spacing: 0) {
                    Color(hex: 0x0d1216, 0.82).frame(height: PScreen.top)
                    Color(hex: 0x1c2226, 0.72)
                }
                Color(hex: 0x101619).opacity(scroll.y > from ? 1 : 0).animation(.easeOut(duration: 0.2), value: scroll.y > from)
            }
        }
        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
    }
}

/// Pagina che passa sotto l'orologio e sotto la testata.
private struct MsPage<Head: View, Content: View>: View {
    let scroll: MsScroll
    var style: MsVeilStyle = .flat
    var from: CGFloat = 40
    var top = 0
    @ViewBuilder var head: () -> Head
    @ViewBuilder var content: () -> Content
    var body: some View {
        ZStack(alignment: .top) {
            PScroll(offset: scroll.binding, top: top) {
                // Con la foto il contenuto parte da sotto l'orologio.
                if style != .pic { Color.clear.frame(height: PScreen.top + Look.head) }
                content()
            }
            .ignoresSafeArea(edges: .top)
            head().padding(.horizontal, 4).padding(.bottom, 3).frame(height: Look.head)
                .background { MsVeil(scroll: scroll, style: style, from: from) }
        }
    }
}

/// Freccia, titolo al centro, lente.
private struct MsHead: View {
    let s: PlatformSession
    let title: String
    var search = true
    var body: some View {
        HStack(spacing: 0) {
            PIconButton("mediaset-back", s.path.isEmpty ? "Torna a Tecno" : "Indietro", size: 25) { s.back() }
            Text(title).font(Look.font(PScreen.width <= 350 ? 16 : 20, "Regular")).foregroundStyle(.white).lineLimit(1)
                .shadow(color: .black.opacity(0.7), radius: 2, y: 1).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            if search { PIconButton("search", "Cerca", size: 25) { s.push(.page("find")) } } else { Color.clear.frame(width: 44, height: 44) }
        }
        .foregroundStyle(Look.light)
    }
}

// MARK: - pezzi

private struct MsArrow: View {
    var size: CGFloat = 25
    var color: Color = Look.violet
    var body: some View { PIcon("mediaset-arrow", size).foregroundStyle(color) }
}

/// Fila con titolo e freccia viola (se c'è una pagina da aprire).
private struct MsLine<C: View>: View {
    let title: String
    var open: (() -> Void)?
    @ViewBuilder var content: () -> C
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MsTitle(title: title, open: open)
            PLine(spacing: Look.width * 0.043, inset: Look.side, content: content)
        }
        .padding(.top, 38).frame(maxWidth: .infinity, alignment: .leading)
    }
}
private struct MsTitle: View {
    @MainActor static var font: Font { Look.font(PScreen.width <= 350 ? 17 : 20) }
    let title: String
    var open: (() -> Void)?
    var body: some View {
        Group {
            if let open {
                Button(action: open) {
                    HStack(spacing: 11) { Text(title).lineLimit(1).minimumScaleFactor(0.8); MsArrow() }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).padding(.vertical, -9)
            } else { Text(title) }
        }
        .font(Self.font).padding(.horizontal, Look.side)
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Locandina verticale con titolo e una riga grigia.
private struct MsPoster: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var note: String?
    /// false = riempie la colonna.
    var fixed = true
    private var place: String? { t.rank.map { "Numero \($0) in Italia" } }
    private var line: String { [place, note, t.plot, t.genres.first, t.kindLabel].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? " " }
    var body: some View {
        Button { s.show(t) } label: {
            VStack(alignment: .leading, spacing: 0) {
                PArt(title: t).aspectRatio(2 / 3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                Text(t.name).font(Look.font(16)).lineLimit(1).padding(.top, 8)
                Text(line).font(Look.font(13, "Regular")).foregroundStyle(Look.mute).lineLimit(1).padding(.top, 3)
            }
            .frame(width: fixed ? Look.width * 0.378 : nil, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(PFmt.join([t.name, place, t.note], ", ")).pMenu(t, s, listName: "Le tue liste")
    }
}

/// Immagine orizzontale, senza scritte sotto.
private struct MsWide: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    var body: some View {
        Button { s.show(t) } label: {
            PArt(title: t, shape: .wide, nameFont: Look.font(17, "Bold")).aspectRatio(16 / 9, contentMode: .fit)
                .frame(width: Look.width * 0.648).clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(PPress()).accessibilityLabel(t.name).pMenu(t, s, listName: "Le tue liste")
    }
}

/// Fila del catalogo: se non ha titoli non si mostra.
private struct MsRowLine: View {
    @ObservedObject var s: PlatformSession
    let row: MsRow
    var wide = false
    var body: some View {
        let l = Array(row.titles(s).prefix(12))
        if !l.isEmpty {
            MsLine(title: row.title, open: { s.push(row.route) }) {
                ForEach(l) { t in if wide { MsWide(s: s, t: t) } else { MsPoster(s: s, t: t) } }
            }
        }
    }
}

/// Fila con i titoli ufficiali.
private struct MsRealLine: View {
    @ObservedObject var s: PlatformSession
    let x: RealShow
    var body: some View { MsLine(title: x.title) { ForEach(x.titles) { MsPoster(s: s, t: $0) } } }
}

private struct MsResumes: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        let l = s.resumes
        if !l.isEmpty { MsLine(title: "Continua a guardare") { ForEach(l) { MsResume(s: s, r: $0) } } }
    }
}
private struct MsResume: View {
    @ObservedObject var s: PlatformSession
    let r: PResume
    private var note: String { PFmt.join([r.ref.map { "Stagione \($0.season), ep. \($0.number)" }, r.leftLabel], ", ") }
    var body: some View {
        Button { s.play(r) } label: {
            VStack(alignment: .leading, spacing: 0) {
                PArt(title: r.title, shape: .wide, showName: false)
                    .overlay(alignment: .bottom) { PBar(value: r.fraction) }
                    .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                Text(r.title.name).font(Look.font(16)).lineLimit(1).padding(.top, 8)
                Text(note).font(Look.font(13, "Regular")).foregroundStyle(Look.mute).lineLimit(1).padding(.top, 3)
            }
            .frame(width: Look.width * 0.648, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel("\(r.title.name), \(note)").pMenu(r.title, s, resume: r, listName: "Le tue liste")
    }
}

/// Ogni tanto, un'immagine larga da sola.
private struct MsBanner: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle?
    var body: some View {
        if let t {
            Button { s.show(t) } label: {
                PArt(title: t, shape: .wide, nameFont: Look.font(36, "Bold")).aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(PPress(scale: 0.98)).accessibilityLabel(t.name).pMenu(t, s, listName: "Le tue liste")
            .padding(.horizontal, Look.side).padding(.top, 38)
        }
    }
}

/// Pulsante basso: bianco pieno oppure scuro con il bordo. L'area di tocco resta di 44.
private struct MsButton: View {
    let text: String
    var icon: String?
    var iconSize: CGFloat = 19
    var dark = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) { if let icon { PIcon(icon, iconSize) }; Text(text).lineLimit(1) }
                .font(Look.font(14, dark ? "Medium" : "DemiBold")).foregroundStyle(dark ? Color(hex: 0xd9dcde) : .black)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(dark ? Look.bg.opacity(0.72) : .white, in: RoundedRectangle(cornerRadius: 4))
                .overlay { if dark { RoundedRectangle(cornerRadius: 4).strokeBorder(Color(hex: 0x3c4246), lineWidth: 1) } }
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.98))
    }
}

/// Pallino giallo davanti ad anno e genere.
private struct MsDot: View {
    var body: some View { Circle().fill(Look.yellow).frame(width: 13, height: 13).accessibilityHidden(true) }
}

/// Icona con la scritta maiuscola sotto.
private struct MsAction: View {
    let icon: String
    let text: String
    var on = false
    var body: some View {
        VStack(spacing: 7) {
            PIcon(icon, 23)
            Text(text.uppercased()).font(Look.font(11)).tracking(0.3).lineLimit(1).fixedSize()
        }
        .foregroundStyle(on ? .white : Color(hex: 0xb9bec1)).padding(.horizontal, 8).frame(minWidth: 66, minHeight: 54).contentShape(Rectangle())
    }
}

private let fade = LinearGradient(stops: [
    .init(color: Look.bg.opacity(0), location: 0.38), .init(color: Look.bg.opacity(0.78), location: 0.72), .init(color: Look.bg, location: 0.97)
], startPoint: .top, endPoint: .bottom)

/// Foto grande in cima, con titolo, due righe di testo e due pulsanti.
private struct MsSlide: View {
    @ObservedObject var s: PlatformSession
    let t: PTitle
    static var height: CGFloat { PScreen.top + 354 }
    private var facts: String { PFmt.join([t.year, t.kindLabel, t.genres.first], " | ") }
    var body: some View {
        ZStack(alignment: .bottom) {
            Button { s.show(t) } label: {
                PImage(url: t.backdrop ?? t.poster, size: "w1280") { PTone.color(t.name) }.overlay(fade).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Apri \(t.name)")
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let w = t.real?.says, !w.isEmpty { Text(w).font(Look.font(15, "DemiBold")).lineLimit(1).shadow(color: .black.opacity(0.7), radius: 3) }
                    Text(t.name).font(Look.font(44, "Bold")).lineLimit(2).minimumScaleFactor(0.55).shadow(color: .black.opacity(0.5), radius: 5)
                        .padding(.trailing, Look.width * 0.2)
                    Text(t.plot ?? (facts.isEmpty ? " " : facts)).font(Look.font(20, "Regular")).lineLimit(2, reservesSpace: true).padding(.top, 12).padding(.bottom, 13)
                }
                .allowsHitTesting(false)
                HStack(spacing: 16) {
                    MsButton(text: s.playLabel(t, s.resume(of: t) == nil ? "Guarda" : "Riprendi")) { s.play(t) }
                    if !s.outside(t) { MsButton(text: "La mia lista", icon: s.inList(t) ? "check" : "plus", dark: true) { s.toggleList(t) } }
                }
            }
            .padding(.horizontal, Look.side).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Self.height)
        .task(id: t.id) { if let r = t.real, !r.ready { RealNews.shared.fill(r.platform, r.key) } }
    }
}

// MARK: - Home e Serie TV

private struct MsHome: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var page = 0
    @State private var top = 0

    var body: some View {
        let real = s.hero, stars = real.isEmpty ? Array(s.data.top10.prefix(5)) : real
        MsPage(scroll: scroll, style: .pic, top: top) { head } content: {
            if stars.isEmpty { MsNothing(s: s) } else {
                // I titoli ufficiali arrivano dopo e possono essere di meno.
                PCarousel(items: stars, height: MsSlide.height, page: Binding(get: { min(page, stars.count - 1) }, set: { page = $0 })) { MsSlide(s: s, t: $0).ignoresSafeArea() }     // le pagine non devono restringersi sotto l'orologio
            }
            Group {
                MsResumes(s: s)
                PRealRows(s: s, inset: Look.side, titleFont: MsTitle.font) { MsRealLine(s: s, x: $0) }
                MsRowLine(s: s, row: .best)
                MsRowLine(s: s, row: .fresh)
                MsBanner(s: s, t: s.data.top10.count > 6 ? s.data.top10[6] : nil)
            }
            Group {
                MsRowLine(s: s, row: .crime)
                MsRowLine(s: s, row: .love)
                MsRowLine(s: s, row: .doc, wide: true)
                MsRowLine(s: s, row: .kids)
                PRealRows(s: s, part: .rest, inset: Look.side, titleFont: MsTitle.font) { MsRealLine(s: s, x: $0) }
            }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "home" { top = v } }
    }
    private var head: some View {
        HStack(spacing: 0) {
            PIconButton("mediaset-back", "Torna a Tecno", size: 25) { s.back() }
            HStack(spacing: 8) {
                PMark(id: .mediaset, size: 32, radius: 8)
                VStack(alignment: .leading, spacing: -2) {
                    Text("Mediaset").font(Look.font(11, "DemiBold"))
                    Text("Infinity").font(Look.font(18, "DemiBold"))
                }
                .foregroundStyle(.white)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button { s.push(.page("menu")) } label: {
                HStack(spacing: 8) {
                    Text("T").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 33, height: 33)
                        .background(Color(hex: 0x5a4a86), in: Circle()).overlay(Circle().strokeBorder(Color(hex: 0xc9c6d2), lineWidth: 2))
                    PIcon("mediaset-tri", 13)
                }
                .frame(width: 64, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("Menu personale")
            PIconButton("search", "Cerca", size: 25) { s.push(.page("find")) }
        }
        .foregroundStyle(Look.light)
    }
}

/// Al posto della foto grande quando manca: spazio della testata e, senza titoli, un messaggio.
private struct MsNothing: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        Color.clear.frame(height: PScreen.top + Look.head)
        if s.data.titles.isEmpty { PEmpty(title: "Nessuna serie", text: "Nella lista del tuo fornitore non ci sono serie di Mediaset Infinity.") }
    }
}

/// Generi del fornitore che nessuna fila a tema comprende.
@MainActor
private func msOther(_ s: PlatformSession) -> [PGenre] {
    let used = Set([MsRow.crime, .love, .doc, .kids].flatMap { $0.genres })
    return s.data.genres.filter { !used.contains($0.name) }
}

private struct MsSeriesTab: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var top = 0
    var body: some View {
        MsPage(scroll: scroll, style: .pic, top: top) { MsHead(s: s, title: "Fiction e Serie TV") } content: {
            if let t = s.hero.first(where: { $0.kindLabel == "Serie" }) ?? MsRow.moment.titles(s).first { MsSlide(s: s, t: t) } else { MsNothing(s: s) }
            MsRowLine(s: s, row: .moment)
            MsRowLine(s: s, row: .all, wide: true)
            MsBanner(s: s, t: s.data.top10.count > 3 ? s.data.top10[3] : nil)
            MsRowLine(s: s, row: .crime, wide: true)
            MsRowLine(s: s, row: .love)
            MsRowLine(s: s, row: .doc)
            MsRowLine(s: s, row: .kids)
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "ser" { top = v } }
    }
}

// MARK: - canali

/// Colori della scheda e testo nel tondo di un canale.
private struct MsChannelLook {
    let dark: Color
    let light: Color
    let top: String
    let bottom: String

    private static let known: [String: (UInt32, UInt32, String, String)] = [
        "canale5": (0x1c1728, 0x41365c, "Canale", "5"), "italia1": (0x1b1c1e, 0x434446, "Italia", "1"),
        "rete4": (0x300f00, 0x74340f, "Rete", "4"), "20mediaset": (0x1a2411, 0x4f6a38, "", "20"),
        "mediaset20": (0x1a2411, 0x4f6a38, "", "20"), "iris": (0x2a200f, 0x7a5d23, "Iris", ""),
        "la5": (0x3a0e27, 0x8d2a5a, "La5", ""), "cine34": (0x3b0a0c, 0x86191d, "Cine34", ""),
        "focus": (0x07304a, 0x136389, "Focus", ""), "topcrime": (0x1d1f24, 0x4a4f5a, "Top", "Crime"),
        "italia2": (0x0b1f4d, 0x1d479c, "Italia", "2"), "italia2mediaset": (0x0b1f4d, 0x1d479c, "Italia", "2"),
        "mediasetitalia2": (0x0b1f4d, 0x1d479c, "Italia", "2"), "mediasetextra": (0x2b1240, 0x5f2f86, "Extra", ""),
        "tgcom24": (0x0d2440, 0x22507f, "TG", "COM24"), "boing": (0x0a3a5c, 0x14689a, "Boing", ""),
        "cartoonito": (0x4a1a4f, 0x8a3c90, "Cartoo", "nito")
    ]
    /// `name` già ripulito da qualità e parentesi.
    init(_ name: String) {
        let key = PText.key(name).filter { $0.isLetter || $0.isNumber }
        if let k = Self.known[key] {
            dark = Color(hex: k.0); light = Color(hex: k.1); top = k.2; bottom = k.3
        } else {
            let words = name.split(separator: " ", maxSplits: 1).map(String.init)
            dark = Color(hex: 0x15191c); light = PTone.color(name)
            top = words.first ?? name; bottom = words.count > 1 ? words[1] : ""
        }
    }
    var gradient: LinearGradient { LinearGradient(colors: [dark, light], startPoint: .leading, endPoint: .trailing) }
}

/// Tondo bianco con il nome del canale; `plain` = solo il testo.
private struct MsSign: View {
    let look: MsChannelLook
    var plain = false
    var body: some View {
        let number = !look.bottom.isEmpty && look.bottom.allSatisfy { $0.isNumber }
        VStack(spacing: number ? -2 : -1) {
            if !look.top.isEmpty { Text(look.top).font(.system(size: number ? 10 : 12, weight: .bold)) }
            if !look.bottom.isEmpty { Text(look.bottom).font(.system(size: number ? 20 : 12, weight: .bold)) }
        }
        .tracking(-0.3).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3).frame(width: 46, height: 46)
        .foregroundStyle(plain ? .white : Color(hex: 0x10171c))
        .background(plain ? Color.clear : Color.white, in: Circle())
        .accessibilityHidden(true)
    }
}

/// Di quale titolo del catalogo è il programma in onda (confronto sul nome).
@MainActor
private enum MsPrograms {
    private static var version = -1
    private static var names: [String: PTitle] = [:]
    private static let tail = PText.regex(#"\s*[-:,(]?\s*\b(s\d+|st\.?\s*\d+|stagione|ep\.?\s*\d+|puntata|episodio)\b.*$"#)

    static func title(_ p: EPGProgram?) -> PTitle? {
        guard let p else { return nil }
        let store = PlatformStore.shared
        if version != store.version {
            version = store.version
            let all = store.data(.mediaset)?.titles ?? []
            names = Dictionary(all.map { (PText.key($0.name), $0) }, uniquingKeysWith: { a, _ in a })
        }
        let key = PText.key(p.title).trimmingCharacters(in: .whitespaces)
        return names[key] ?? names[PText.remove(tail, key)]
    }
}

/// «Restart» toccato fuori dal lettore: i comandi ripartono dall'inizio del programma appena il canale si vede.
@MainActor
private enum MsRestart {
    /// Vale mezzo minuto: se il canale non parte, la richiesta decade.
    static var until: Date?
    static func open(_ c: PChannel, _ s: PlatformSession, restart: Bool = false) {
        until = restart ? Date().addingTimeInterval(30) : nil
        s.play(c, in: s.data.channels)
    }
    static func possible(_ c: PChannel, _ s: PlatformSession) -> Bool { c.stream.tvArchive && !s.app.isM3U && s.now(c) != nil }
}

/// Scheda colorata di un canale.
private struct MsLiveCard: View {
    @ObservedObject var s: PlatformSession
    let c: PChannel
    /// Cambia a ogni giro dell'orologio: senza, la scheda resterebbe ferma al programma di prima.
    var date = Date()
    var body: some View {
        let p = s.now(c), look = MsChannelLook(c.name)
        HStack(spacing: 10) {
            MsSign(look: look)
            VStack(alignment: .leading, spacing: 0) {
                top(p)
                Text(p?.title ?? c.name).font(Look.font(15)).lineLimit(1).padding(.trailing, 12)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    button("mediaset-live", "Diretta") { MsRestart.open(c, s) }
                    if MsRestart.possible(c, s) { button("restart", "Restart") { MsRestart.open(c, s, restart: true) } } else { Color.clear.frame(height: 44) }
                }
                .padding(.trailing, 12).padding(.bottom, 5)
            }
        }
        .padding(.leading, 9).frame(height: 112).background(look.gradient)
        .overlay(alignment: .bottom) { if let p { PBar(value: p.progress(), height: 3) } }
        .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(RoundedRectangle(cornerRadius: 6))
        .onTapGesture { MsRestart.open(c, s) }
        .accessibilityElement(children: .contain).accessibilityLabel(PFmt.join([c.name, p?.title], ", "))
        .pMenu(c, s, in: s.data.channels)
        .padding(.horizontal, 16).padding(.bottom, 16)
    }
    private func top(_ p: EPGProgram?) -> some View {
        HStack(spacing: 0) {
            Text(p.map { "\(Fmt.clock($0.start)) - \(Fmt.clock($0.stop))" } ?? "In onda adesso").font(Look.font(13)).tracking(0.4).foregroundStyle(Color(hex: 0xe0e2e6))
            Spacer(minLength: 4)
            if let t = MsPrograms.title(p) {
                Button { s.show(t) } label: {
                    HStack(spacing: 4) { Text("Vai alla pagina").font(Look.font(13, "DemiBold")); MsArrow(size: 16, color: Color(hex: 0xc795ff)) }
                        .padding(.leading, 14).padding(.trailing, 10).frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress())
            }
        }
        .frame(height: 38)
    }
    private func button(_ icon: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) { PIcon(icon, 17); Text(text).font(Look.font(13, "DemiBold")) }.frame(maxWidth: .infinity, minHeight: 26)
                .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 4)).padding(.vertical, 9).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }
}

private struct MsLiveTab: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var net = "Reti Mediaset"
    @State private var top = 0

    var body: some View {
        let kids = s.data.channels(.bambini), main = s.data.channels.filter { $0.group != .bambini }
        let both = !kids.isEmpty && !main.isEmpty
        let shown = both ? (net == "Reti Mediaset" ? main : kids) : s.data.channels
        MsPage(scroll: scroll, style: .live, top: top) { MsHead(s: s, title: "Dirette", search: false) } content: {
            if shown.isEmpty {
                PEmpty(title: "Nessun canale in diretta", text: "Nella lista del tuo fornitore non ci sono canali Mediaset.")
            } else {
                bar(both)
                TimelineView(.periodic(from: Date(), by: 30)) { clock in
                    LazyVStack(spacing: 0) { ForEach(shown) { MsLiveCard(s: s, c: $0, date: clock.date) } }
                }
            }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "live" { top = v } }
    }
    private func bar(_ both: Bool) -> some View {
        HStack {
            if both {
                Button { s.choose("Canali", ["Reti Mediaset", "Canali per bambini"], selected: net, background: Look.panel) { net = $0 } } label: {
                    HStack(spacing: 9) { Text(net); PIcon("mediaset-tri", 13) }.padding(.leading, 16).padding(.trailing, 13).frame(height: 33)
                        .background(Color(hex: 0x050608), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line, lineWidth: 1)).frame(minHeight: 44).contentShape(Rectangle())
                }
            } else { Text("Reti Mediaset").frame(minHeight: 44) }
            Spacer()
            Button { s.push(.page("guide")) } label: {
                HStack(spacing: 6) { Text("Guida TV"); PIcon("next", 15) }.frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(PPress()).font(Look.font(14, "DemiBold")).foregroundStyle(Color(hex: 0xccd0d2))
        .padding(.horizontal, 16).padding(.top, 19).padding(.bottom, 5)
    }
}

/// In onda e dopo, canale per canale.
private struct MsGuide: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    var body: some View {
        MsPage(scroll: scroll) { MsHead(s: s, title: "Guida TV", search: false) } content: {
            if s.data.channels.isEmpty { PEmpty(title: "Nessun canale in diretta") }
            TimelineView(.periodic(from: Date(), by: 30)) { _ in
                LazyVStack(spacing: 0) { ForEach(s.data.channels) { row($0) } }
            }
        }
    }
    private func row(_ c: PChannel) -> some View {
        let now = s.now(c), next = s.next(c)
        return Button { MsRestart.open(c, s) } label: {
            HStack(spacing: 14) {
                MsSign(look: MsChannelLook(c.name))
                VStack(alignment: .leading, spacing: 0) {
                    Text(now.map { "\(Fmt.clock($0.start))  \($0.title)" } ?? c.name).font(Look.font(15)).lineLimit(1)
                    Text(next.map { "\(Fmt.clock($0.start))  \($0.title)" } ?? "Programmi non disponibili").font(Look.font(14)).foregroundStyle(Look.grey).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .overlay(alignment: .bottom) { Color(hex: 0x20272c).frame(height: 1) }.contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99)).accessibilityLabel(PFmt.join([c.name, now?.title], ", ")).pMenu(c, s, in: s.data.channels)
    }
}

// MARK: - Catalogo e ricerca

private struct MsField: View {
    @Binding var q: String
    var auto = false
    @FocusState private var focus: Bool
    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: $q, prompt: Text("Cerca").foregroundColor(Color(hex: 0xa9aeb2)))
                .font(Look.font(17, "Regular")).foregroundStyle(.white).focused($focus).submitLabel(.search)
                .autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityLabel("Cerca in Mediaset Infinity")
            if q.isEmpty { PIcon("search", 21) } else { PIconButton("x", "Cancella", size: 20) { q = ""; focus = true }.padding(.trailing, -12) }
        }
        .foregroundStyle(Color(hex: 0xcfd3d6)).padding(.horizontal, 12).frame(height: 46)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focus ? Color.white : Color(hex: 0x4a5156), lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle()).onTapGesture { focus = true }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
        .onAppear { if auto && q.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { focus = true } } }
    }
}

/// Titoli ufficiali che l'utente non ha.
@MainActor
private func msOutside(_ q: String, _ s: PlatformSession) -> [PTitle] {
    s.official(q, besides: Set(s.data.search(q).map { $0.id }))
}
private func msBlank(_ q: String) -> Bool { PText.key(q).trimmingCharacters(in: .whitespaces).isEmpty }

private struct MsResults: View {
    @ObservedObject var s: PlatformSession
    let q: String
    var body: some View {
        let key = PText.key(q).trimmingCharacters(in: .whitespaces)
        let real = msOutside(q, s), l = s.data.search(q) + real
        let ch = s.data.channels.filter { PText.key(PFmt.join([$0.name, s.now($0)?.title])).contains(key) }
        if !l.isEmpty {
            MsTitle(title: s.data.movies.isEmpty && real.isEmpty ? "Serie TV" : "Titoli").padding(.top, 38).padding(.bottom, 14)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 17), GridItem(.flexible())], spacing: 24) {
                ForEach(l) { MsPoster(s: s, t: $0, note: $0.genres.first ?? $0.year, fixed: false) }
            }
            .padding(.horizontal, Look.side)
        }
        if !ch.isEmpty {
            MsTitle(title: "Dirette").padding(.top, 38).padding(.bottom, 14)
            LazyVStack(spacing: 0) { ForEach(ch) { MsLiveCard(s: s, c: $0) } }
        }
        if l.isEmpty, ch.isEmpty { PEmpty(title: "Nessun risultato", text: "Prova con una parola sola, il nome di un genere o quello di un canale.") }
    }
}

private struct MsCatalog: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var q = ""
    @State private var top = 0
    var body: some View {
        MsPage(scroll: scroll, top: top) { MsHead(s: s, title: "Catalogo", search: false) } content: {
            MsField(q: $q)
            if msBlank(q) { voices } else { MsResults(s: s, q: q) }
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "cat" { top = v } }
    }
    private var voices: some View {
        LazyVStack(spacing: 0) {
            voice("Le tue liste") { s.go("mine") }
            voice("Fiction e Serie Tv") { s.go("ser") }
            ForEach([MsRow.crime, .love, .doc, .kids].filter { !$0.titles(s).isEmpty }, id: \.rawValue) { r in
                voice(r.title) { s.push(r.route) }
            }
            ForEach(msOther(s)) { g in voice(g.name) { s.push(.genre(g.name)) } }
            if !s.data.channels.isEmpty { voice("Dirette") { s.go("live") } }
        }
        .padding(.top, 18)
    }
    private func voice(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(Look.font(19)).frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle()) }
            .buttonStyle(PPress(scale: 0.98))
    }
}

private struct MsFindPage: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var q = ""
    var body: some View {
        MsPage(scroll: scroll) { MsHead(s: s, title: "Cerca", search: false) } content: {
            MsField(q: $q, auto: true)
            if msBlank(q) { PEmpty(title: "Cerca una serie o un canale", text: "Vanno bene anche un genere o il nome di un attore.") } else { MsResults(s: s, q: q) }
        }
    }
}

// MARK: - menu personale

private struct MsMenuPage: View {
    @ObservedObject var s: PlatformSession
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); PIconButton("x", "Chiudi", size: 26) { s.back() } }.padding(.trailing, 8).padding(.top, 2)
            HStack(spacing: 15) {
                Text("T").font(.system(size: 24, weight: .bold)).frame(width: 58, height: 58).background(Color(hex: 0x5a4a86), in: Circle())
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2)).accessibilityHidden(true)
                Text("Tecno").font(Look.font(17, "DemiBold"))
                Spacer()
            }
            .padding(.horizontal, 20).padding(.bottom, 22).overlay(alignment: .bottom) { rule }
            item("Le tue liste") { s.go("mine") }
            item("Impostazioni di Tecno") { s.openSettings() }
            item("Tutti i download di Tecno") { s.openDownloads() }
            item("Torna alle altre piattaforme") { s.exit() }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.panel.ignoresSafeArea())
    }
    private var rule: some View { Color(hex: 0x38424c).frame(height: 1) }
    private func item(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(text).font(Look.font(16, "DemiBold")); Spacer(); PIcon("next", 17) }.padding(.horizontal, 20).frame(minHeight: 58)
                .overlay(alignment: .bottom) { rule }.contentShape(Rectangle())
        }
        .buttonStyle(PPress(scale: 0.99))
    }
}

// MARK: - pagina con la griglia

private struct MsGridPage: View {
    @ObservedObject var s: PlatformSession
    let name: String
    var text: String?
    /// Fila a tema: i titoli si rileggono a ogni cambio (la lista può accorciarsi).
    var row: MsRow?
    let titles: [PTitle]
    @State private var scroll = MsScroll()
    @State private var order = "In evidenza"

    private func sorted(_ l: [PTitle]) -> [PTitle] {
        switch order {
        case "Più recenti":
            return l.sorted { a, b in
                let x = a.year ?? "", y = b.year ?? ""
                return x != y ? x > y : a.added > b.added
            }
        case "Dalla A alla Z":
            return l.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        default:
            return l
        }
    }
    var body: some View {
        let all = row?.titles(s) ?? titles
        MsPage(scroll: scroll, style: all.isEmpty ? .flat : .pic) { MsHead(s: s, title: name) } content: {
            if let first = all.first {
                PImage(url: first.backdrop ?? first.poster, size: "w1280") { PTone.color(first.name) }.overlay(fade).frame(height: PScreen.top + 236)
                Text(text ?? "Dalle tue liste: scegli una copertina per aprire la sua pagina.")
                    .font(Look.font(15, "Regular")).lineSpacing(1).padding(.horizontal, 20).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
                sort
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 16) {
                    ForEach(sorted(all)) { t in
                        Button { s.show(t) } label: {
                            PArt(title: t, shape: .wide, nameFont: Look.font(14, "Bold")).aspectRatio(182 / 97, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(PPress()).accessibilityLabel(t.name).pMenu(t, s, listName: "Le tue liste")
                    }
                }
                .padding(.horizontal, 10)
            } else {
                PEmpty(title: row == .list ? "La tua lista è vuota" : "Niente da mostrare",
                       text: row == .list ? "Apri una serie e tocca «La tua lista»." : nil)
            }
        }
    }
    private var sort: some View {
        Button { s.choose("Ordina", ["In evidenza", "Più recenti", "Dalla A alla Z"], selected: order, background: Look.panel) { order = $0 } } label: {
            HStack(spacing: 6) { PIcon("mediaset-sort", 14); Text("Ordina") }.font(Look.font(12, "DemiBold")).foregroundStyle(Color(hex: 0xccd0d2))
                .padding(.horizontal, 11).frame(height: 24).background(Color(hex: 0x050608), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Look.line, lineWidth: 1)).padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).padding(.top, 12).padding(.bottom, 7).accessibilityLabel("Ordina, \(order)")
    }
}

// MARK: - Le tue liste

private struct MsMine: View {
    @ObservedObject var s: PlatformSession
    @State private var scroll = MsScroll()
    @State private var top = 0
    var body: some View {
        MsPage(scroll: scroll, top: top) { MsHead(s: s, title: "Le tue liste", search: false) } content: {
            list
            MsResumes(s: s)
            downloads
        }
        .onChange(of: s.scrollTop) { v in if s.tab == "mine" { top = v } }
    }
    @ViewBuilder private var list: some View {
        let l = s.myList
        if l.isEmpty {
            MsTitle(title: MsRow.list.title).padding(.top, 38).padding(.bottom, 14)
            HStack(spacing: 18) {
                Button { s.go("cat") } label: {
                    PIcon("plus", 26).frame(width: Look.width * 0.31, height: Look.width * 0.465).background(Color(hex: 0x050a0d))
                        .overlay(Rectangle().strokeBorder(Color(hex: 0x6c7276), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).contentShape(Rectangle())
                }
                .buttonStyle(PPress()).accessibilityLabel("Aggiungi dal catalogo")
                VStack(alignment: .leading, spacing: 8) {
                    Text("La tua lista è vuota").font(Look.font(16, "DemiBold"))
                    Text("I programmi e le serie TV salvati nelle tue liste saranno mostrati qui.").font(Look.font(14)).foregroundStyle(Look.soft)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        } else {
            MsLine(title: MsRow.list.title, open: { s.push(MsRow.list.route) }) {
                ForEach(l.prefix(6)) { MsPoster(s: s, t: $0, note: $0.genres.first ?? $0.year) }
                Button { s.push(MsRow.list.route) } label: {
                    VStack(spacing: 8) { Text("Vedi tutti").font(Look.font(15, "DemiBold")); MsArrow() }.foregroundStyle(Color(hex: 0xcfd3d6))
                        .frame(width: Look.width * 0.378, height: Look.width * 0.567).background(Color(hex: 0x242d36), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(PPress())
            }
        }
    }
    @ViewBuilder private var downloads: some View {
        let l = s.downloadGroups
        MsTitle(title: "Download").padding(.top, 38).padding(.bottom, 14)
        if l.isEmpty {
            Text("Nessun download. Nella pagina Episodi tocca la freccia accanto a una puntata.").font(Look.font(15)).foregroundStyle(Look.soft)
                .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
        }
        LazyVStack(spacing: 23) { ForEach(l) { MsGroupRow(s: s, g: $0) } }
    }
}

/// Riga con miniatura, tre scritte e un pulsante: Episodi e Download.
private struct MsThumbRow<Art: View, End: View>: View {
    let over: String
    let title: String
    let note: String
    let action: () -> Void
    @ViewBuilder var art: () -> Art
    @ViewBuilder var end: () -> End
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Button(action: action) {
                HStack(alignment: .top, spacing: 11) {
                    art()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(over.uppercased()).font(Look.font(13, "Regular")).tracking(1.2).foregroundStyle(Look.mute).lineLimit(1)
                        Text(title).font(Look.font(16)).multilineTextAlignment(.leading).lineLimit(2)
                        Text(note).font(Look.font(14, "Regular")).foregroundStyle(Look.mute).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PPress(scale: 0.98)).accessibilityLabel(PFmt.join([over, title, note], ", "))
            end().frame(minHeight: 86)
        }
        .padding(.leading, 14).padding(.trailing, 6)
    }
}

private struct MsGroupRow: View {
    let s: PlatformSession
    let g: PDownloadGroup
    private var ready: Bool { g.items.allSatisfy { $0.item.state == .completed } }
    var body: some View {
        MsThumbRow(over: g.title.name,
                   title: g.season.map { "Stagione \($0), \(PFmt.episodes(g.items.count))" } ?? "Film",
                   note: ready ? "Download effettuato, \(s.downloads.formatBytes(g.bytes))" : waiting,
                   action: { s.present { MsGroupSheet(s: s, id: g.id) } }) {
            PArt(title: g.title, shape: .wide, showName: false).frame(width: 130, height: 73).clipShape(Rectangle())
        } end: {
            PIconButton("mediaset-bin", "Elimina il download di \(g.title.name)") { s.askDelete(g.items.map { $0.item }, name: g.title.name) }
                .foregroundStyle(Color(hex: 0xd3d6d8))
        }
    }
    private var waiting: String {
        if g.items.count == 1 { return g.items[0].stateLabel }
        let n = g.items.filter { $0.item.state == .completed }.count
        return n == 1 ? "1 pronto su \(g.items.count)" : "\(n) pronti su \(g.items.count)"
    }
}

/// Le puntate scaricate di una stagione: si guardano anche senza rete.
private struct MsGroupSheet: View {
    @ObservedObject var s: PlatformSession
    let id: String
    var body: some View {
        ScrollView {
            if let g = s.downloadGroups.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PFmt.join([g.title.name, g.season.map { "Stagione \($0)" }], " - ")).font(Look.font(19, "DemiBold"))
                        .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 10)
                    ForEach(g.items) { d in row(d, g.title) }
                    if g.title.isSeries {
                        Button { s.closeSheet { s.push(.page("eps|\(g.title.id)")) } } label: {
                            HStack(spacing: 9) { Text("Tutti gli episodi"); MsArrow(size: 21) }.font(Look.font(16)).padding(.horizontal, 20).frame(minHeight: 52)
                        }
                        .buttonStyle(PPress())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else { PEmpty(title: "Nessun download") }
        }
        .foregroundStyle(.white).background(Look.panel.ignoresSafeArea())
    }
    private func row(_ d: PDownload, _ t: PTitle) -> some View {
        HStack(spacing: 4) {
            Button { s.play(d, of: t) } label: {
                HStack(spacing: 14) {
                    PIcon("play", 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.ref.map { PFmt.join(["Ep. \($0.number)", $0.name], " - ") } ?? t.name).font(Look.font(16)).lineLimit(1)
                        Text(PFmt.join([d.stateLabel, s.downloads.formatBytes(d.item.receivedBytes)], ", ")).font(Look.font(13, "Regular")).foregroundStyle(Look.grey).lineLimit(1)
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
            PIconButton("mediaset-bin", "Elimina") { s.askDelete([d.item], name: d.item.title) }
        }
        .padding(.leading, 20).padding(.trailing, 8).frame(minHeight: 60)
    }
}

// MARK: - pagina di una serie

/// Stagione con il triangolino; con una stagione sola è solo testo.
private struct MsSeasonButton: View {
    let s: PlatformSession
    @ObservedObject var m: PTitleModel
    var body: some View {
        let name = m.seasons.first { $0.number == m.season }?.label ?? " "
        Group {
            if m.seasons.count > 1 {
                Button { s.chooseSeason(m, background: Look.panel) } label: {
                    HStack(spacing: 13) { Text(name); PIcon("mediaset-tri", 13) }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PPress())
            } else { Text(name).frame(minHeight: 44) }
        }
        .font(Look.font(15)).tracking(0.3).foregroundStyle(Look.light).shadow(color: .black.opacity(0.7), radius: 2, y: 1)
    }
}

private struct MsTitlePage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var scroll = MsScroll()
    @State private var open = false
    @State private var opened = false

    private var t: PTitle { m.title }

    var body: some View {
        MsPage(scroll: scroll, style: .pic, from: 180) { MsHead(s: s, title: t.name) } content: {
            VStack(alignment: .leading, spacing: 0) {
                name
                MsButton(text: play.text, icon: "play", iconSize: 14) { play.run() }.padding(.top, 2)
                if let r = s.resume(of: t), r.fraction > 0, r.ref == nil || r.ref?.season == m.season { PBar(value: r.fraction, height: 3).padding(.top, 2) }
                actions
                info
            }
            .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                PImage(url: m.backdrop ?? m.poster, size: "w1280") { PTone.color(t.name) }.overlay(fade).frame(height: PScreen.top + 268)
            }
            PLoadState(model: m, app: s.app)
            episodes
            similar
        }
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

    private var name: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t.name).font(Look.font(43, "Bold")).lineLimit(3).minimumScaleFactor(0.55).shadow(color: .black.opacity(0.5), radius: 5)
                .padding(.trailing, Look.width * 0.12).accessibilityAddTraits(.isHeader)
            if t.isSeries { MsSeasonButton(s: s, m: m).padding(.vertical, 2) } else { Color.clear.frame(height: 14) }
        }
        .frame(maxWidth: .infinity, minHeight: 161, alignment: .bottomLeading).padding(.top, PScreen.top + Look.head)
    }

    /// Pulsante bianco: riprende se si è nella stagione lasciata a metà, altrimenti la prima puntata di quella scelta.
    private var play: (text: String, run: () -> Void) {
        let s = self.s, t = self.t
        let r = s.resume(of: t)
        guard t.isSeries else { return (text: r == nil ? "Guarda" : "Riprendi", run: { s.play(t) }) }
        if let r, let ref = r.ref, !m.loaded || ref.season == m.season {
            return (text: "\(r.fraction > 0 ? "Riprendi" : "Guarda") ep. \(ref.number)", run: { s.play(t) })
        }
        if let e = m.episodes.first { return (text: "Prima puntata", run: { s.play(e, of: t) }) }
        return (text: "Prima puntata", run: { s.play(t) })
    }

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button { s.toggleList(t, name: "La tua lista") } label: { MsAction(icon: s.inList(t) ? "check" : "plus", text: "La tua lista", on: s.inList(t)) }
                    .accessibilityAddTraits(s.inList(t) ? .isSelected : [])
                Button { s.setLike(t, 1); s.say(s.like(t) > 0 ? "Hai messo «Mi piace»" : "Voto tolto") } label: { MsAction(icon: "like", text: "Valuta", on: s.like(t) > 0) }
                    .accessibilityAddTraits(s.like(t) > 0 ? .isSelected : [])
                PShare(title: t) { MsAction(icon: "mediaset-share", text: "Condividi") }
                if let u = m.trailer { Link(destination: u) { MsAction(icon: "trailer", text: "Trailer") } }
                if !t.isSeries {
                    Button { s.toggleDownload(t) } label: { MsAction(icon: s.isDownloaded(t.id) ? "check" : "mediaset-down", text: movieDownload, on: s.isDownloaded(t.id)) }
                }
            }
            .buttonStyle(PPress())
        }
        .padding(.leading, -9).padding(.top, 9)
    }
    private var movieDownload: String { s.download(t.id).map { PDownload(item: $0, ref: nil).stateLabel } ?? "Scarica" }

    @ViewBuilder private var info: some View {
        HStack(spacing: 9) {
            MsDot()
            Text(PFmt.join([m.year, m.genres.first, t.isSeries ? nil : m.minutes.map { PFmt.minutes($0) }], " | ")).font(Look.font(15)).foregroundStyle(Look.grey)
        }
        .padding(.top, 13)
        if let p = m.plot {
            Text(p).font(Look.font(15, "Regular")).lineSpacing(1).lineLimit(open ? nil : 3).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
        }
        if open {
            VStack(alignment: .leading, spacing: 10) {
                detail("Regia", m.director)
                detail("Cast", m.cast)
                detail("Tag", m.genres.isEmpty ? nil : m.genres.joined(separator: ", "))
                detail("Voto", PFmt.rating(m.rating))
            }
            .padding(.top, 10)
        }
        Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
            Text(open ? "Nascondi info" : "Mostra info").font(Look.font(13)).foregroundStyle(Look.mute)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).overlay(alignment: .bottom) { Color(hex: 0x4b5155).frame(height: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, 8)
    }
    @ViewBuilder private func detail(_ label: String, _ value: String?) -> some View {
        if let value { Text("\(label): \(value)").font(Look.font(14, "Regular")).foregroundStyle(Look.grey).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private var episodes: some View {
        if !m.episodes.isEmpty {
            MsLine(title: "Puntate intere", open: { s.push(.page("eps|\(t.id)")) }) {
                ForEach(m.episodes) { e in
                    Button { s.play(e, of: t) } label: {
                        MsEpisodeCard(image: e.image, title: t, name: "Ep. \(e.number) - \(e.name)", minutes: e.minutes, progress: s.progress(e))
                    }
                    .buttonStyle(PPress())
                }
            }
            .id(m.season)
        }
    }
    @ViewBuilder private var similar: some View {
        let l = s.data.similar(to: t)
        if !l.isEmpty { MsLine(title: "Potrebbero piacerti") { ForEach(l) { MsPoster(s: s, t: $0) } } }
    }
}

/// Puntata nella fila: immagine larga con i minuti, nome sotto.
private struct MsEpisodeCard: View {
    let image: String?
    let title: PTitle
    let name: String
    let minutes: Int?
    let progress: Double
    var current = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PImage(url: image) { PArt(title: title, shape: .wide, showName: false) }
                .overlay(alignment: .topTrailing) {
                    if let minutes {
                        Text("\(minutes) MIN").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 6).frame(height: 21)
                            .background(Look.bg.opacity(0.78), in: RoundedRectangle(cornerRadius: 3)).padding(7)
                    }
                }
                .overlay(alignment: .bottom) { if progress > 0 { PBar(value: progress) } }
                .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay { if current { RoundedRectangle(cornerRadius: 4).strokeBorder(.white, lineWidth: 2) } }
            Text(name).font(Look.font(16)).lineLimit(1)
        }
        .frame(width: Look.portrait * 0.56, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(PFmt.join([name, minutes.map { "\($0) minuti" }], ", "))
    }
}

/// Pagina «Episodi», con la freccia per scaricare.
private struct MsEpisodesPage: View {
    @ObservedObject var s: PlatformSession
    @ObservedObject var m: PTitleModel
    @State private var scroll = MsScroll()
    private var t: PTitle { m.title }

    var body: some View {
        MsPage(scroll: scroll) { MsHead(s: s, title: "Episodi") } content: {
            HStack {
                MsSeasonButton(s: s, m: m)
                Spacer()
                if let x = m.seasons.first(where: { $0.number == m.season }) { season(x) }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 2)
            PLoadState(model: m, app: s.app)
            LazyVStack(spacing: 23) { ForEach(m.episodes) { row($0) } }
        }
        .task { await m.load(app: s.app) }
    }
    private func season(_ x: PSeason) -> some View {
        let st = s.seasonState(x)
        return Button { s.toggleSeason(x, of: t) } label: {
            HStack(spacing: 7) {
                Text(st == .done ? "Stagione scaricata" : st == .busy ? "In download" : "Scarica tutti")
                PIcon(st == .done ? "check" : "mediaset-down", 20)
            }
            .font(Look.font(14, "DemiBold")).foregroundStyle(st == .done ? Look.green : Color(hex: 0xccd0d2)).padding(.trailing, 2).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress())
    }
    private func row(_ e: PEpisode) -> some View {
        let item = s.download(e.key), done = s.progress(e)
        let small = PScreen.width <= 350
        let note = s.minutesLeft(e).map { "Restano \($0) min" } ?? PFmt.join([m.genres.first, e.minutes.map { "\($0) min" }], ", ")
        return MsThumbRow(over: t.name, title: "Ep. \(e.number) - \(e.name)", note: note, action: { s.play(e, of: t) }) {
            PImage(url: e.image) { PArt(title: t, shape: .wide, showName: false) }
                .overlay(alignment: .topTrailing) { if !s.isWatched(e) { Circle().fill(Look.yellow).frame(width: 12, height: 12).padding(5) } }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        if done > 0 { PBar(value: done, height: 3) }
                        Text("PUNTATA INTERA").font(.system(size: small ? 10 : 11.5, weight: .bold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 15).background(Color(hex: 0xbebdbc))
                    }
                }
                .frame(width: small ? 112 : 130, height: 86).clipShape(Rectangle())
        } end: {
            Button { s.toggleDownload(e, of: t) } label: {
                PDownloadIcon(item: item, icon: "mediaset-down", tint: item?.state == .completed ? Look.green : Color(hex: 0xd3d6d8))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PPress()).accessibilityLabel("\(PDownloadIcon.label(item)), episodio \(e.number)")
        }
    }
}

// MARK: - lettore

/// Il telefono è stato raddrizzato dal pulsante a destra: video in alto e pagina sotto.
@MainActor
private enum MsMode {
    static var upright = false
}

private struct MsControls: View {
    let c: PlayerSkinContext
    var body: some View {
        GeometryReader { g in
            if MsMode.upright && g.size.height > g.size.width {
                MsUpright(c: c, size: g.size)
            } else {
                MsAcross(c: c)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onAppear { if MsRestart.until != nil { c.hold(true) } }
        .task(id: c.waiting) {
            guard let until = MsRestart.until, !c.waiting else { return }
            MsRestart.until = nil
            if until > Date(), c.live, c.canRestartLive, !c.behindLive { c.restart() }
            c.hold(false)
        }
    }
}

/// Lettore in orizzontale.
private struct MsAcross: View {
    let c: PlayerSkinContext
    var body: some View {
        PControls(c: c, shade: 0.72) {
            HStack(spacing: 4) {
                PCtl("drop", "Chiudi il lettore", action: c.close)
                MsNames(c: c).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                MsTools(c: c)
            }
        } middle: {
            MsCenter(c: c, spacing: 34)
        } bottom: {
            VStack(spacing: 0) {
                HStack { Spacer(); MsNext(c: c) }
                if c.position != nil { PSeek(c: c, height: 3) }
                MsStrip(c: c).padding(.top, -10)
            }
        }
        .onAppear {
            // Lettore precedente chiuso in verticale: si riparte in orizzontale.
            if MsMode.upright { MsMode.upright = false }
            c.videoOnTop(false)
        }
    }
}

private struct MsNames: View {
    let c: PlayerSkinContext
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(c.name).font(Look.font(17, "DemiBold")).lineLimit(1)
            if let d = c.detail { Text(d).font(Look.font(13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
        }
        .shadow(color: .black.opacity(0.6), radius: 3)
    }
}
private struct MsTools: View {
    let c: PlayerSkinContext
    var body: some View {
        HStack(spacing: 2) {
            PCtl("mediaset-air", "AirPlay", action: c.airPlay)
            PCtl("cast", "Trasmetti alla TV", action: c.chromecast)
            PCtl("mediaset-bub", "Audio e sottotitoli", action: c.tracks)
            if !c.live { PSpeed(c: c) { Text(PlayerSkinContext.label(c.rate)).font(Look.font(15, "Bold")) } }
            PMore(c: c) { PIcon("dots", 24) }
        }
    }
}

/// Puntata prima, indietro, pausa, avanti, puntata dopo. In diretta: canale prima e dopo.
private struct MsCenter: View {
    let c: PlayerSkinContext
    let spacing: CGFloat
    /// Misure per il riquadro del video in verticale.
    var small = false
    var body: some View {
        HStack(spacing: spacing) {
            if c.live {
                if c.channels.count > 1 { side("mediaset-back", "Canale precedente", true) { c.zap(-1) } }
            } else {
                if c.episodes.count > 1 { side("mediaset-back", "Episodio precedente", c.hasPrevious, c.previous) }
                if c.seekable { side("mediaset-b2", "Indietro di 10 secondi", true) { c.skip(-10) } }
            }
            PPlayPause(c: c, size: small ? 48 : 46, area: small ? 52 : 74)
            if c.live {
                if c.channels.count > 1 { side("mediaset-arrow", "Canale successivo", true) { c.zap(1) } }
            } else {
                if c.seekable { side("mediaset-f2", "Avanti di 10 secondi", true) { c.skip(10) } }
                if c.episodes.count > 1 { side("mediaset-arrow", "Episodio successivo", c.hasNext, c.next) }
            }
        }
    }
    private func side(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        PCtl(icon, label, size: small ? 27 : 32, area: small ? 44 : 52, action: action).shadow(color: .black.opacity(0.6), radius: 4)
            .disabled(!on).opacity(on ? 1 : 0.38)
    }
}

/// Compare quando la puntata sta finendo.
private struct MsNext: View {
    let c: PlayerSkinContext
    var body: some View {
        if c.hasNext, (c.position ?? 0) >= 0.97 {
            Button(action: c.next) {
                Text("EPISODIO SUCCESSIVO").font(Look.font(13, "Bold")).foregroundStyle(.black).padding(.horizontal, 16).frame(minHeight: 44)
                    .background(.white, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(PPress())
        }
    }
}

/// Tempo, Restart, audio e orientamento, sotto la barra.
private struct MsStrip: View {
    let c: PlayerSkinContext
    var upright = false
    var body: some View {
        HStack(spacing: 5) {
            if c.position != nil { Text(c.live ? "\(c.elapsed) - \(c.total)" : "\(c.elapsed) / \(c.total)").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
            if c.live, c.behindLive { pill("mediaset-live", "Torna alla diretta", c.goLive) }
            else if c.live, c.canRestartLive { pill("restart", "Restart", c.restart) }
            Spacer(minLength: 0)
            MsVolume(c: c)
            // L'iPad non si può ruotare dall'app.
            if UIDevice.current.userInterfaceIdiom == .phone {
                PCtl(upright ? "mediaset-full" : "mediaset-unfull", upright ? "Schermo intero" : "Raddrizza e mostra la pagina", size: 25, area: 44) { turn() }
            }
        }
        .font(Look.font(14, "DemiBold")).frame(height: 44)
    }
    private func pill(_ icon: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { PIcon(icon, 16); Text(text).font(Look.font(13, "DemiBold")).lineLimit(1) }.padding(.horizontal, 12).frame(height: 30)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 1.5)).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).padding(.leading, 8)
    }
    private func turn() {
        MsMode.upright = !upright
        c.hold(false)
        if !upright { c.videoOnTop(true) }
        OrientationLock.set(upright ? .landscape : .portrait)
    }
}

/// Audio acceso o spento: usa il volume del telefono.
private struct MsVolume: View {
    let c: PlayerSkinContext
    @State private var off = SystemVolume.current < 0.001
    private static var last: Float = 0.4
    var body: some View {
        PCtl(off ? "mediaset-mute" : "mediaset-vol", off ? "Riaccendi l'audio" : "Spegni l'audio", size: 25, area: 44) {
            // Il volume può essere cambiato con i tasti: conta quello di adesso.
            let muted = SystemVolume.current < 0.001
            if muted { SystemVolume.set(max(Self.last, 0.1)) } else {
                Self.last = SystemVolume.current
                SystemVolume.set(0)
            }
            off = !muted
            c.say(muted ? "Audio acceso" : "Audio spento")
        }
        .onChange(of: c.shown) { on in if on { off = SystemVolume.current < 0.001 } }
    }
}

/// Lettore in verticale: video in alto con i comandi sopra, la pagina in tutto il resto.
@MainActor
private struct MsUpright: View {
    let c: PlayerSkinContext
    let size: CGSize
    /// Il video non parte da un po': la pagina si toglie, sotto ci sono l'avviso e il «Riprova» di PlayerView.
    @State private var stuck = false

    var body: some View {
        VStack(spacing: 0) {
            // Stesso riquadro che PlayerView dà al video con `videoOnTop`.
            ZStack {
                screen.opacity(c.shown ? 1 : 0).allowsHitTesting(c.shown).accessibilityHidden(!c.shown)
                if c.waiting, !stuck { ProgressView().tint(.white).scaleEffect(1.4) }
            }
            .frame(width: size.width, height: size.width * 9 / 16).padding(.top, c.insets.top)
            if stuck { Spacer(minLength: 0) } else { page }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // Pagina e video restano fermi; i comandi sopra il video si nascondono da soli (`c.shown`).
        .onAppear { c.videoOnTop(true) }
        .task(id: c.waiting) {
            stuck = false
            guard c.waiting else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { stuck = true }
        }
    }

    /// Comandi sopra il video. Il velo non prende i tocchi.
    private var screen: some View {
        ZStack {
            Color.black.opacity(0.52).allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 0) { PCtl("drop", "Chiudi il lettore", action: c.close); Spacer(minLength: 0); MsTools(c: c) }
                // Il fondo trasparente tiene il posto anche quando al centro non c'è niente.
                ZStack { Color.clear.allowsHitTesting(false); center }
                VStack(spacing: 0) {
                    if c.position != nil { PSeek(c: c, height: 3) }
                    MsStrip(c: c, upright: true).padding(.top, c.position == nil ? 0 : -10)
                }
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, 9)
        }
        .overlay(alignment: .bottomTrailing) { MsNext(c: c).padding(.trailing, 14).padding(.bottom, 66) }
    }
    @ViewBuilder private var center: some View {
        if !c.waiting { MsCenter(c: c, spacing: 9, small: true) }
    }
    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if c.live { MsBelowLive(c: c) } else if let t = c.title { MsBelowTitle(c: c, t: t, m: PlatformStore.shared.model(for: t)) }
                Color.clear.frame(height: c.insets.bottom + 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.bg)
    }
}

/// Sotto il video di un canale: i canali dello stesso gruppo, il programma, quello dopo e le serie più votate.
@MainActor
private struct MsBelowLive: View {
    let c: PlayerSkinContext
    private var program: EPGProgram? {
        guard c.channels.indices.contains(c.channelIndex) else { return nil }
        return c.app.epg.current(for: c.channels[c.channelIndex].epgChannelId)
    }
    /// Gruppo del canale in onda e posizioni dei suoi canali. Gruppo non noto: tutti, senza linguetta.
    private var net: (name: String?, list: [Int]) {
        var kids: [String: Bool] = [:]
        for ch in PlatformStore.shared.data(.mediaset)?.channels ?? [] {
            for v in ch.variants { kids[v.streamId] = ch.group == .bambini }
        }
        let all = Array(c.channels.indices)
        guard all.contains(c.channelIndex), let mine = kids[c.channels[c.channelIndex].streamId] else { return (name: nil, list: all) }
        return (name: mine ? "Canali per bambini" : "Reti Mediaset", list: all.filter { kids[c.channels[$0].streamId] == mine })
    }
    private var best: [PTitle] {
        let store = PlatformStore.shared
        let hidden = store.hiddenIDs(on: .mediaset)
        return Array((store.data(.mediaset)?.top10 ?? []).filter { !hidden.contains($0.id) }.prefix(6))
    }

    var body: some View {
        let group = net
        if c.channels.count > 1 { nets(group.name, group.list) }
        VStack(alignment: .leading, spacing: 0) {
            if c.position != nil { Text("\(c.elapsed) - \(c.total)").font(Look.font(14)).foregroundStyle(Look.grey) }
            Text(c.name).font(Look.font(20)).padding(.top, 2)
            actions
            if let d = program?.desc, !d.isEmpty { Text(d).font(Look.font(15, "Regular")).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
            if let n = c.nextProgram {
                HStack(spacing: 9) {
                    Text("A SEGUIRE").font(Look.font(13)).tracking(0.5).foregroundStyle(Look.mute).fixedSize()
                    MsArrow(size: 21, color: Look.mute)
                    Text("Ore \(Fmt.clock(n.start)) - \(n.title)").font(Look.font(15)).lineLimit(2)
                }
                .padding(.top, 22)
            }
        }
        .padding(.horizontal, 18).padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
        most
    }
    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                if c.canRestartLive { Button(action: c.restart) { MsAction(icon: "restart", text: "Restart") } }
                if let t = MsPrograms.title(program) { Button { c.leave(.title(t)) } label: { MsAction(icon: "tv", text: "Vai alla pagina") } }
                ShareLink(item: PFmt.join([c.name, c.detail], ", ")) { MsAction(icon: "mediaset-share", text: "Condividi") }
                Button { c.leave(.page("guide")) } label: { MsAction(icon: "info", text: "Guida TV") }
            }
            .buttonStyle(PPress())
        }
        .padding(.horizontal, -10).padding(.top, 14)
    }
    @ViewBuilder private var most: some View {
        let l = best
        if !l.isEmpty {
            MsLine(title: MsRow.best.title, open: { c.leave(MsRow.best.route) }) {
                ForEach(l) { t in
                    Button { c.leave(.title(t)) } label: { MsEpisodeCard(image: nil, title: t, name: t.name, minutes: nil, progress: 0) }
                        .buttonStyle(PPress())
                }
            }
        }
    }
    /// Linguetta con il gruppo (apre la lista di tutti i canali) e, sotto, i canali del gruppo.
    private func nets(_ name: String?, _ list: [Int]) -> some View {
        VStack(spacing: 0) {
            if let name {
                Button(action: c.showChannels) {
                    HStack(spacing: 8) { Text(name).font(Look.font(13, "DemiBold")); PIcon("mediaset-tri", 10) }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Look.bg, in: UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6))
                        .padding(.top, 8).contentShape(Rectangle())
                }
                .buttonStyle(PPress(scale: 0.99)).padding(.horizontal, 16).accessibilityLabel("\(name), apri la lista dei canali")
            }
            strip(list)
        }
        .padding(.bottom, 6).background(Color(hex: 0x1b2023))
    }
    private func strip(_ list: [Int]) -> some View {
        ScrollViewReader { r in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list, id: \.self) { i in button(i).id(i) }
                }
                .padding(.horizontal, 18).padding(.top, 11).padding(.bottom, 16)
            }
            .background(Look.bg)
            .onAppear { r.scrollTo(c.channelIndex, anchor: .center) }
            .onChange(of: c.channelIndex) { i in withAnimation { r.scrollTo(i, anchor: .center) } }
        }
    }
    private func button(_ i: Int) -> some View {
        let name = PlatformBuilder.channelName(c.channels[i].name), look = MsChannelLook(name), on = i == c.channelIndex
        return Button { if !on { c.zap(i - c.channelIndex) } } label: {
            MsSign(look: look, plain: true).opacity(on ? 1 : 0.65).frame(width: 67, height: 62)
                .background { if on { look.gradient } else { Color(hex: 0x1d2327) } }
                .clipShape(RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }
        .buttonStyle(PPress()).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Sotto il video di una serie: scheda breve e puntate della stagione.
private struct MsBelowTitle: View {
    let c: PlayerSkinContext
    let t: PTitle
    @ObservedObject var m: PTitleModel
    @ObservedObject private var store = PlatformStore.shared

    init(c: PlayerSkinContext, t: PTitle, m: PTitleModel) { self.c = c; self.t = t; self.m = m }

    private var current: PEpisode? {
        c.episodes.indices.contains(c.episodeIndex) ? m.episode(key: c.episodes[c.episodeIndex].resumeKey) : nil
    }
    private var line: String? { current.map { "Stagione \($0.season), ep. \($0.number) - \($0.name)" } ?? c.detail }
    private var plot: String { PFmt.join([current?.plot, m.plot], "\n\n") }
    /// Posizione nella coda e puntata, solo della stagione in corso.
    private var queue: [(index: Int, episode: PEpisode)] {
        guard let season = current?.season else { return [] }
        return c.episodes.indices.compactMap { i -> (index: Int, episode: PEpisode)? in
            guard let e = m.episode(key: c.episodes[i].resumeKey), e.season == season else { return nil }
            return (index: i, episode: e)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                PArt(title: t).frame(width: 76, height: 114).clipShape(RoundedRectangle(cornerRadius: 2))
                VStack(alignment: .leading, spacing: 5) {
                    Text(t.name).font(Look.font(20)).lineLimit(2)
                    if let line { Text(line).font(Look.font(14)).foregroundStyle(Color(hex: 0xc9cdd0)).lineLimit(2) }
                    HStack(spacing: 9) {
                        MsDot()
                        Text(PFmt.join([m.year, m.genres.first, (current?.minutes ?? m.minutes).map { "\($0) min" }], " | ")).font(Look.font(14)).foregroundStyle(Look.grey)
                    }
                }
                Spacer(minLength: 0)
            }
            actions
            if !plot.isEmpty { PPlot(text: plot, lines: 5, font: Look.font(15, "Regular")).padding(.top, 10) }
            if let d = m.director { Text("Regia: \(d)").font(Look.font(14)).foregroundStyle(Look.grey).padding(.top, 14) }
            if let a = m.cast { Text("Cast: \(a)").font(Look.font(14)).foregroundStyle(Look.grey).padding(.top, 6) }
        }
        .padding(.horizontal, 18).padding(.top, 24).frame(maxWidth: .infinity, alignment: .leading)
        row
    }
    /// 0...1 di una puntata, come `PlatformSession.progress`; per quella in onda, il punto del video.
    private func progress(_ i: Int, _ e: PEpisode) -> Double {
        if i == c.episodeIndex { return c.position ?? 0 }
        if c.app.isWatched(e.key) { return 1 }
        guard let r = c.app.resumeInfo(e.key), r.duration > 0, c.app.resumePosition(e.key) >= 5 else { return 0 }
        return min(max(r.seconds / r.duration, 0), 1)
    }
    private func openEpisodes() {
        if let n = current?.season { m.season = n }
        c.leave(.page("eps|\(t.id)"))
    }
    private var actions: some View {
        let listed = store.inList(t, app: c.app), liked = store.like(t) > 0
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                if let u = m.trailer { Link(destination: u) { MsAction(icon: "play", text: "Trailer") } }
                Button { c.say(store.toggleList(t, app: c.app) ? "Aggiunto a La tua lista" : "Tolto da La tua lista") } label: {
                    MsAction(icon: listed ? "check" : "plus", text: "La tua lista", on: listed)
                }
                Button { store.setLike(t, 1); c.say(store.like(t) > 0 ? "Hai messo «Mi piace»" : "Voto tolto") } label: { MsAction(icon: "like", text: "Valuta", on: liked) }
                PShare(title: t) { MsAction(icon: "mediaset-share", text: "Condividi") }
            }
            .buttonStyle(PPress())
        }
        .padding(.leading, -10).padding(.top, 16)
    }
    @ViewBuilder private var row: some View {
        let l = queue
        if l.count > 1 {
            ScrollViewReader { r in
                MsLine(title: "Puntate intere", open: { openEpisodes() }) {
                    ForEach(l, id: \.index) { x in
                        Button { c.playEpisode(x.index) } label: {
                            MsEpisodeCard(image: x.episode.image, title: t, name: "Ep. \(x.episode.number) - \(x.episode.name)", minutes: x.episode.minutes,
                                          progress: progress(x.index, x.episode), current: x.index == c.episodeIndex)
                        }
                        .buttonStyle(PPress()).id(x.index)
                    }
                }
                .onAppear { r.scrollTo(c.episodeIndex, anchor: .leading) }
                .onChange(of: c.episodeIndex) { i in withAnimation { r.scrollTo(i, anchor: .leading) } }
            }
        }
    }
}
