import SwiftUI
import XtreamKit

// Pezzi comuni alle schede di dettaglio di film e serie: testata con sfondo,
// riga dei metadati, trama espandibile, crediti (regia/cast) e pulsante Trailer.

/// Testo ripulito: `nil` se mancante, vuoto o "null".
fileprivate func cleaned(_ s: String?) -> String? {
    guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines),
          !t.isEmpty, t.lowercased() != "null" else { return nil }
    return t
}

// MARK: - Formattazione metadati

enum DetailFormat {

    /// Riga "2023 · 1 h 52 min · Azione, Thriller · ★ 7.4". Le parti mancanti vengono saltate.
    /// `extra` va subito dopo l'anno (es. "3 stagioni"); `perEpisode` aggiunge "/ep" alla durata.
    static func meta(year: String?, extra: [String] = [], durationSecs: Int?, perEpisode: Bool = false,
                     genre: String?, rating: Double?) -> String {
        var parts: [String] = []
        if let y = cleaned(year) { parts.append(y) }
        parts.append(contentsOf: extra.compactMap { cleaned($0) })
        if let d = durationSecs, d >= 60 { parts.append(duration(d) + (perEpisode ? "/ep" : "")) }
        if let g = genres(genre) { parts.append(g) }
        if let r = rating, r > 0 { parts.append("★ " + String(format: "%.1f", r)) }
        return parts.joined(separator: " · ")
    }

    /// 6720 → "1 h 52 min", 2700 → "45 min", 7200 → "2 h".
    static func duration(_ secs: Int) -> String {
        let total = (secs + 30) / 60
        let h = total / 60, m = total % 60
        if h == 0 { return "\(total) min" }
        if m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }

    /// "Action / Thriller" o "Azione,Thriller" → "Azione, Thriller" (separatori uniformi).
    static func genres(_ s: String?) -> String? {
        guard let s = cleaned(s) else { return nil }
        let parts = s.components(separatedBy: CharacterSet(charactersIn: ",/|"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Voto della lista (testo, su 10) → numero; `nil` se assente o 0.
    static func rating(_ s: String?) -> Double? {
        guard let t = cleaned(s)?.replacingOccurrences(of: ",", with: "."),
              let r = t.range(of: "[0-9]+(\\.[0-9]+)?", options: .regularExpression),
              let v = Double(t[r]), v > 0 else { return nil }
        if v > 10 && v <= 100 { return v / 10 }
        return v <= 10 ? v : nil
    }
}

// MARK: - Testata con sfondo

/// Testata grande: immagine di sfondo 16:9 sfumata verso lo sfondo della pagina,
/// con locandina, titolo e metadati sovrapposti in basso.
/// Il riquadro ha dimensioni fisse: quando l'immagine arriva il layout non salta.
struct DetailHero: View {
    let title: String
    /// Prima immagine di sfondo (orizzontale). Se manca si usa la locandina sfocata.
    let backdrop: String?
    let poster: String?
    /// Riga dei metadati già formattata (può essere vuota).
    let meta: String

    // TMDB: sfondo a w780 e locandina sfocata a w342 (non "original": meno memoria).
    private var backdropURL: URL? { ImageSizing.url(cleaned(backdrop), tmdb: "w780") }
    private var posterURL: URL? { ImageSizing.url(cleaned(poster), tmdb: "w342") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            backdropLayer

            HStack(alignment: .bottom, spacing: 14) {
                Poster(url: poster, width: 104, height: 156, corner: 10)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.title2.bold())
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 4)

                Spacer(minLength: 0)
            }
            .padding(.horizontal)
            .padding(.top, -72)   // la locandina "sale" sopra la parte sfumata dello sfondo
        }
        .accessibilityElement(children: .combine)
    }

    private var backdropLayer: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay(backdropImage)
            .clipped()
            .overlay(
                LinearGradient(stops: [
                    .init(color: Color(.systemBackground).opacity(0), location: 0.35),
                    .init(color: Color(.systemBackground).opacity(0.75), location: 0.78),
                    .init(color: Color(.systemBackground), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            )
            .accessibilityHidden(true)
    }

    @ViewBuilder private var backdropImage: some View {
        if let url = backdropURL {
            remoteImage(url, blurred: false)
        } else if let url = posterURL {
            // Niente sfondo orizzontale: la locandina, sfocata, fa da sfondo.
            remoteImage(url, blurred: true)
        } else {
            LinearGradient(colors: [Color.accentColor.opacity(0.35), Color.secondary.opacity(0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func remoteImage(_ url: URL, blurred: Bool) -> some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.25))) { phase in
            switch phase {
            case .success(let img):
                img.resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .blur(radius: blurred ? 22 : 0)
                    .scaleEffect(blurred ? 1.2 : 1)   // evita i bordi trasparenti della sfocatura
            default:
                Color.clear
            }
        }
    }
}

// MARK: - Trama espandibile

/// Trama limitata a poche righe con "Altro" / "Meno". Il pulsante compare solo
/// se il testo è davvero più lungo del limite (misurato, non stimato).
struct ExpandableText: View {
    let text: String
    var collapsedLines: Int = 4

    @State private var expanded = false
    @State private var limitedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isTruncated: Bool { fullHeight > limitedHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : collapsedLines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(measurer)

            if isTruncated {
                Button(expanded ? "Meno" : "Altro") {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)   // dentro una riga di List: solo il pulsante è toccabile
            }
        }
    }

    // Due copie invisibili del testo (limitata e completa) per sapere se è troncato.
    private var measurer: some View {
        ZStack(alignment: .topLeading) {
            Text(text)
                .font(.subheadline)
                .lineLimit(collapsedLines)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { limitedHeight = g.size.height }
                        .onChange(of: g.size.height) { h in limitedHeight = h }
                })
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { fullHeight = g.size.height }
                        .onChange(of: g.size.height) { h in fullHeight = h }
                })
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Crediti e trailer

/// Riga "Regia  Nome Cognome" / "Cast  A, B, C".
struct CreditRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Pulsante "Trailer": apre YouTube (app se installata, altrimenti Safari).
struct TrailerButton: View {
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            Label("Trailer", systemImage: "play.rectangle")
        }
        .buttonStyle(.bordered)
    }
}

/// Blocco informativo sotto i pulsanti: trama espandibile, poi Regia, Cast e Paese.
/// Mentre la scheda si carica mostra righe segnaposto; se non c'è nulla non mostra niente
/// (es. account M3U senza API dei dettagli).
struct DetailInfoBlock: View {
    let plot: String?
    let director: String?
    let cast: String?
    let country: String?
    let loading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let p = cleaned(plot) {
                ExpandableText(text: p)
            } else if loading {
                Text(String(repeating: "Trama del contenuto in caricamento. ", count: 6))
                    .font(.subheadline)
                    .lineLimit(3)
                    .redacted(reason: .placeholder)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Caricamento dei dettagli")
            }

            if cleaned(director) != nil || cleaned(cast) != nil || cleaned(country) != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let d = cleaned(director) { CreditRow(label: "Regia", value: d) }
                    if let c = cleaned(cast) { CreditRow(label: "Cast", value: c) }
                    if let p = cleaned(country) { CreditRow(label: "Paese", value: p) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
