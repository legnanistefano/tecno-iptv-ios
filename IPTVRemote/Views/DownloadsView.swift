import SwiftUI
import XtreamKit

/// Scheda "Download": elenco dei contenuti offline con stato, avanzamento,
/// pausa/ripresa, eliminazione e riproduzione dal file locale; sotto, le
/// registrazioni delle dirette (Documents/Recordings).
struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    @ObservedObject private var recordings = RecordingStore.shared
    @State private var playing: PlayTarget?

    /// Cosa riprodurre: un download o una registrazione (sempre file locali).
    private enum PlayTarget: Identifiable {
        case download(DownloadItem)
        case recording(Recording)

        var id: String {
            switch self {
            case .download(let d): return "d:" + d.id
            case .recording(let r): return "r:" + r.id
            }
        }
    }

    private var sorted: [DownloadItem] {
        downloads.items.sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if sorted.isEmpty && recordings.items.isEmpty {
                    StatusView(message: "Nessun download.\nTocca \"Scarica\" su un film o un episodio per vederlo qui, anche offline.\nAnche le registrazioni delle dirette compaiono qui.")
                } else {
                    List {
                        if !sorted.isEmpty {
                            Section {
                                ForEach(sorted) { item in
                                    DownloadRow(item: item) {
                                        app.noteWatching(item.id, title: item.title, poster: item.poster,
                                                         kind: item.id.hasPrefix("ep:") ? "ep" : "movie",
                                                         ext: item.fileURL.pathExtension)
                                        playing = .download(item)
                                    }
                                }
                            } header: {
                                if !recordings.items.isEmpty { Text("Film ed episodi") }
                            }
                        }
                        if !recordings.items.isEmpty {
                            Section("Registrazioni") {
                                ForEach(recordings.items) { rec in
                                    RecordingRow(recording: rec) { playing = .recording(rec) }
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Download")
            .settingsToolbar()
        }
        .onAppear {
            // Nessun player è aperto qui: si possono recuperare registrazioni rimaste a metà.
            recordings.recoverInterrupted()
        }
        .fullScreenCover(item: $playing) { target in
            // Riproduce il FILE LOCALE: nessuna rete.
            switch target {
            case .download(let item):
                PlayerView(url: item.fileURL, title: item.title, live: false, resumeKey: item.id)
            case .recording(let rec):
                PlayerView(url: rec.url, title: rec.name, live: false)
            }
        }
    }
}

/// Riga di una registrazione: nome, data, dimensione, condivisione.
private struct RecordingRow: View {
    let recording: Recording
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle")
                .font(.title2)
                .foregroundStyle(.red)
                .frame(width: 46)

            VStack(alignment: .leading, spacing: 4) {
                Text(recording.name).font(.subheadline).lineLimit(2)
                Text("\(Fmt.day(recording.date)) · \(Fmt.clock(recording.date)) · \(ByteCountFormatter.string(fromByteCount: recording.size, countStyle: .file))")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            ShareLink(item: recording.url) {
                Image(systemName: "square.and.arrow.up").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Condividi")
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { onPlay() }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { RecordingStore.shared.delete(recording) } label: {
                Label("Elimina", systemImage: "trash")
            }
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
