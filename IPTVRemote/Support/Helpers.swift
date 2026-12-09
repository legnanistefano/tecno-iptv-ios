import SwiftUI
import XtreamKit

/// Stato di un caricamento asincrono.
enum LoadState<T> {
    case idle
    case loading
    case loaded(T)
    case failed(String)
}

/// Converte un errore in messaggio leggibile.
func errorText(_ error: Error) -> String {
    (error as? XtreamError)?.errorDescription ?? error.localizedDescription
}

/// Permette di usare una URL come item di .fullScreenCover / .sheet.
extension URL: Identifiable { public var id: String { absoluteString } }

/// Chip orizzontale per selezionare una categoria.
struct CategoryChips: View {
    let categories: [XtreamCategory]
    @Binding var selected: String?   // nil = "Tutte"

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Tutte", id: nil)
                ForEach(categories) { c in chip(title: c.name, id: c.id) }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
    }

    private func chip(title: String, id: String?) -> some View {
        let isOn = selected == id
        // Button (non onTapGesture): VoiceOver lo legge come pulsante, con lo stato selezionato.
        return Button { selected = id } label: {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.18))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? AccessibilityTraits.isSelected : [])
    }
}

/// Miniatura/locandina con fallback.
/// `contentMode`: usa `.fit` per i loghi dei canali (larghi: altrimenti la "R"
/// di Rai viene tagliata), `.fill` per le locandine di film e serie.
struct Poster: View {
    let url: String?
    var width: CGFloat = 54
    var height: CGFloat = 54
    var corner: CGFloat = 8
    var contentMode: ContentMode = .fill

    var body: some View {
        // Locandine TMDB alla misura della cella (non "original": meno memoria e decodifica).
        AsyncImage(url: ImageSizing.url(url, tmdb: max(width, height) > 200 ? "w500" : "w342")) { phase in
            switch phase {
            case .success(let img):
                img.resizable().interpolation(.high).aspectRatio(contentMode: contentMode)
            default:
                Color.secondary.opacity(0.15)
                    .overlay(Image(systemName: "tv").foregroundStyle(.secondary))
            }
        }
        .frame(width: width, height: height)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: corner))
    }
}

/// URL delle immagini alla misura giusta: per image.tmdb.org si sostituisce la misura
/// nel percorso (…/t/p/original/x.jpg → …/t/p/w342/x.jpg). Le altre restano invariate.
enum ImageSizing {
    static func url(_ s: String?, tmdb size: String) -> URL? {
        guard let s, !s.isEmpty else { return nil }
        if s.contains("image.tmdb.org"), let r = s.range(of: "/t/p/") {
            let rest = s[r.upperBound...]
            if let slash = rest.firstIndex(of: "/") {
                return URL(string: String(s[..<r.upperBound]) + size + String(rest[slash...]))
            }
        }
        return URL(string: s)
    }
}

/// Vista di stato comune (loading / errore / vuoto) con pulsante riprova.
struct StatusView: View {
    let message: String
    var isError: Bool = false
    /// Caricamento in corso: mostra la rotellina sopra il testo.
    var loading: Bool = false
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            if loading {
                ProgressView().controlSize(.large)
            }
            if isError {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
            }
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let retry { Button("Riprova", action: retry).buttonStyle(.bordered) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Riga "Aggiornata 2 ore fa · 1.234 canali" sotto i filtri delle liste.
struct CatalogStatusLine: View {
    @EnvironmentObject var app: AppState
    let kind: CatalogKind
    let count: Int
    let noun: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 6) {
                if app.refreshing.contains(kind) {
                    ProgressView().controlSize(.mini)
                    Text("Aggiornamento in corso…")
                } else if let d = app.catalogUpdated[kind] {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Aggiornata \(Fmt.ago(d, now: ctx.date))")
                }
                if app.refreshFailed.contains(kind) && !app.refreshing.contains(kind) {
                    Text("· aggiornamento non riuscito").foregroundStyle(.orange)
                }
                Spacer(minLength: 4)
                Text("\(count) \(noun)")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal)
            .padding(.bottom, 4)
        }
    }
}

/// Pulsante ↻ della barra in alto: riscarica la lista dal server.
struct RefreshButton: View {
    @EnvironmentObject var app: AppState
    let kind: CatalogKind
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            if app.refreshing.contains(kind) {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(app.refreshing.contains(kind))
        .accessibilityLabel("Aggiorna lista")
    }
}

/// Ingranaggio in alto a sinistra che apre le Impostazioni (le schede in basso
/// sono 5: Live, Film, Serie, Cerca, Download). Accanto, se il controllo VPN è
/// acceso, uno scudo verde (VPN attiva) o rosso (spenta: toccalo per attivarla).
struct SettingsToolbar: ViewModifier {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    @ObservedObject private var vpn = VPNMonitor.shared
    @State private var show = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button { show = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Impostazioni")
                    if vpn.mode != .off {
                        Button {
                            if vpn.isActive { vpn.refresh() } else { vpn.activate() }
                        } label: {
                            Image(systemName: vpn.isActive ? "checkmark.shield.fill" : "xmark.shield.fill")
                                .foregroundStyle(vpn.isActive ? Color.green : Color.red)
                        }
                        .tint(vpn.isActive ? Color.green : Color.red)
                        .accessibilityLabel(vpn.isActive ? "VPN attiva" : "VPN non attiva, tocca per attivarla")
                    }
                }
            }
            .sheet(isPresented: $show) {
                SettingsView(showsClose: true)
                    .environmentObject(app)
                    .environmentObject(downloads)
            }
            // Tocco su un promemoria: chiudi le Impostazioni, Live TV deve poter aprire il player.
            .onReceive(app.$pendingLiveStreamID) { id in if id != nil { show = false } }
            // Link tecno://tab/… o ricerca (widget, Siri): chiudi, la scheda richiesta deve vedersi.
            .onReceive(app.$pendingTab) { t in if t != nil { show = false } }
            .onReceive(app.$pendingSearch) { q in if q != nil { show = false } }
    }
}

extension View {
    func settingsToolbar() -> some View { modifier(SettingsToolbar()) }
}

/// Menu "Ordina" per le liste (scelta salvata con @AppStorage dal chiamante).
struct SortMenu: View {
    @Binding var selection: Int
    let options: [String]

    var body: some View {
        Menu {
            Picker("Ordina", selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i]).tag(i) }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Ordina")
    }
}

/// Ordinamenti comuni (i numeri crescono con l'aggiunta al catalogo: id alto = recente).
/// La chiave di ordinamento si calcola UNA volta per elemento (non a ogni confronto):
/// con decine di migliaia di film l'ordinamento resta istantaneo.
enum CatalogSort {
    static func byName<T>(_ items: [T], _ name: (T) -> String) -> [T] {
        items.map { (key: name($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil), item: $0) }
            .sorted { $0.key < $1.key }
            .map { $0.item }
    }
    static func byRecent<T>(_ items: [T], _ id: (T) -> String) -> [T] {
        items.map { (key: Int(id($0)) ?? 0, item: $0) }
            .sorted { $0.key > $1.key }
            .map { $0.item }
    }
    static func byRating<T>(_ items: [T], _ rating: (T) -> String?) -> [T] {
        items.map { (key: Double(rating($0) ?? "") ?? 0, item: $0) }
            .sorted { $0.key > $1.key }
            .map { $0.item }
    }
}
