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
        return Text(title)
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(isOn ? Color.accentColor : Color.secondary.opacity(0.18))
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .clipShape(Capsule())
            .onTapGesture { selected = id }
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
        AsyncImage(url: url.flatMap { URL(string: $0) }) { phase in
            switch phase {
            case .success(let img):
                img.resizable().aspectRatio(contentMode: contentMode)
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

/// Vista di stato comune (loading / errore / vuoto) con pulsante riprova.
struct StatusView: View {
    let message: String
    var isError: Bool = false
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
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
