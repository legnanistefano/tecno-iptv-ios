import SwiftUI
import XtreamKit

/// Fila orizzontale "Continua a guardare" (film o episodi lasciati a metà).
struct ContinueWatchingRail: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    /// "movie" oppure "ep"
    let kind: String

    @State private var playing: ResumeLaunch?

    private var entries: [(key: String, meta: ResumeMeta)] { app.continueWatching(kind: kind) }

    var body: some View {
        // Il player è agganciato a un contenitore che esiste SEMPRE: se la fila si
        // svuota durante la visione (titoli di coda, download in corso) il player resta aperto.
        VStack(alignment: .leading, spacing: 8) {
            if !entries.isEmpty {
                Text("Continua a guardare")
                    .font(.headline)
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(entries, id: \.key) { e in
                            card(e.key, e.meta)
                                .onTapGesture { play(e.key, e.meta) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .contextMenu {
                                    Button(role: .destructive) { app.forgetResume(e.key) } label: {
                                        Label("Togli da Continua a guardare", systemImage: "xmark.circle")
                                    }
                                }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .padding(.top, entries.isEmpty ? 0 : 6)
        .padding(.bottom, entries.isEmpty ? 0 : 14)
        .fullScreenCover(item: $playing) { p in
            PlayerView(url: p.url, title: p.title, live: false, resumeKey: p.key)
        }
    }

    private func card(_ key: String, _ m: ResumeMeta) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottom) {
                AsyncImage(url: ImageSizing.url(m.poster, tmdb: "w342")) { phase in
                    switch phase {
                    case .success(let img): img.resizable().interpolation(.high).scaledToFill()
                    default:
                        Color.secondary.opacity(0.15)
                            .overlay(Image(systemName: kind == "ep" ? "rectangle.stack" : "film")
                                .foregroundStyle(.secondary))
                    }
                }
                .frame(width: 150, height: 86)
                .clipped()
                .overlay(
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white.opacity(0.9))
                        .shadow(radius: 4)
                )
                if m.duration > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.5))
                            Rectangle().fill(Color.accentColor)
                                .frame(width: g.size.width * min(max(m.seconds / m.duration, 0), 1))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .frame(width: 150, height: 86)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            Text(m.title).font(.caption).lineLimit(2)
                .frame(width: 150, alignment: .leading)
            Text(m.remainingLabel).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func play(_ key: String, _ m: ResumeMeta) {
        if let local = downloads.localURL(for: key) {
            playing = ResumeLaunch(key: key, url: local, title: m.title); return
        }
        guard let c = app.client else { return }
        let id = String(key.split(separator: ":", maxSplits: 1).last ?? "")
        let url = kind == "ep" ? c.seriesURL(episodeId: id, ext: m.ext) : c.movieURL(streamId: id, ext: m.ext)
        if let url { playing = ResumeLaunch(key: key, url: url, title: m.title) }
    }
}

struct ResumeLaunch: Identifiable {
    let key: String
    let url: URL
    let title: String
    var id: String { key }
}
