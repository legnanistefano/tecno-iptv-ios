import SwiftUI
import XtreamKit

/// Scheda "Download": elenco dei contenuti offline con stato, avanzamento,
/// pausa/ripresa, eliminazione e riproduzione dal file locale.
struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    @State private var playing: DownloadItem?

    private var sorted: [DownloadItem] {
        downloads.items.sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sorted.isEmpty {
                    StatusView(message: "Nessun download.\nTocca \"Scarica\" su un film o un episodio per vederlo qui, anche offline.")
                } else {
                    List {
                        ForEach(sorted) { item in
                            DownloadRow(item: item) {
                                app.noteWatching(item.id, title: item.title, poster: item.poster,
                                                 kind: item.id.hasPrefix("ep:") ? "ep" : "movie",
                                                 ext: item.fileURL.pathExtension)
                                playing = item
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Download")
            .settingsToolbar()
        }
        .fullScreenCover(item: $playing) { item in
            // Riproduce il FILE LOCALE: nessuna rete.
            PlayerView(url: item.fileURL, title: item.title, live: false, resumeKey: item.id)
        }
    }
}

/// Riga di un download: locandina, titolo, stato/avanzamento e azioni.
private struct DownloadRow: View {
    @EnvironmentObject var downloads: DownloadManager
    let item: DownloadItem
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Poster(url: item.poster, width: 46, height: 66, corner: 6)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.subheadline).lineLimit(2)
                statusLine
                if item.state == .downloading || item.state == .paused {
                    ProgressView(value: max(0, min(item.fractionCompleted, 1)))
                        .tint(item.state == .paused ? .secondary : .accentColor)
                }
            }

            Spacer(minLength: 8)
            action
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if item.state == .completed { onPlay() } }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { downloads.remove(id: item.id) } label: {
                Label("Elimina", systemImage: "trash")
            }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch item.state {
        case .completed:
            Label(downloads.formatBytes(item.totalBytes), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .downloading:
            Text(progressText).font(.caption).foregroundStyle(.secondary)
        case .paused:
            Text("In pausa · \(Int(item.fractionCompleted * 100))%").font(.caption).foregroundStyle(.secondary)
        case .queued:
            Text("In coda…").font(.caption).foregroundStyle(.secondary)
        case .failed:
            Text(item.errorMessage ?? "Errore").font(.caption).foregroundStyle(.orange).lineLimit(2)
        }
    }

    private var progressText: String {
        let pct = Int(item.fractionCompleted * 100)
        if item.totalBytes > 0 {
            return "\(pct)% · \(downloads.formatBytes(item.receivedBytes)) / \(downloads.formatBytes(item.totalBytes))"
        }
        return "\(downloads.formatBytes(item.receivedBytes)) scaricati"
    }

    @ViewBuilder private var action: some View {
        switch item.state {
        case .completed:
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
        case .downloading:
            Button { downloads.pause(id: item.id) } label: {
                Image(systemName: "pause.circle").font(.title2)
            }.buttonStyle(.plain)
        case .paused, .failed:
            Button { downloads.resume(id: item.id) } label: {
                Image(systemName: "arrow.clockwise.circle").font(.title2)
            }.buttonStyle(.plain)
        case .queued:
            ProgressView()
        }
    }
}
