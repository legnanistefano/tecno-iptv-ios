import SwiftUI
import XtreamKit

/// Scheda "Download": spazio occupato e libero, elenco dei contenuti offline con
/// stato, avanzamento, pausa/ripresa, eliminazione e riproduzione dal file locale;
/// sotto, le registrazioni delle dirette (Documents/Recordings).
/// Menu in alto a destra: "Solo Wi-Fi" ed "Elimina tutti i guardati".
struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var downloads: DownloadManager
    @ObservedObject private var recordings = RecordingStore.shared
    @State private var playing: PlayTarget?
    @State private var usage: DownloadManager.StorageUsage?
    @State private var askDeleteWatched = false
    @Environment(\.dismiss) private var dismiss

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

    /// Download completati e già guardati fino in fondo.
    private var watched: [DownloadItem] {
        downloads.items.filter { $0.state == .completed && app.isWatched($0.id) }
    }

    /// Cambia quando un file compare o sparisce (non a ogni punto percentuale).
    private var completedSignature: [String] {
        downloads.items.filter { $0.state == .completed }.map(\.id)
    }

    var body: some View {
        NavigationStack {
            Group {
                if sorted.isEmpty && recordings.items.isEmpty {
                    StatusView(message: "Nessun download.\nTocca \"Scarica\" su un film o un episodio per vederlo qui, anche offline.\nAnche le registrazioni delle dirette compaiono qui.")
                } else {
                    List {
                        Section {
                            StorageHeader(usage: usage)
                        }
                        if !sorted.isEmpty {
                            Section {
                                ForEach(sorted) { item in
                                    DownloadRow(item: item, watched: app.isWatched(item.id)) {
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Toggle(isOn: $downloads.wifiOnly) {
                            Label("Solo Wi-Fi", systemImage: "wifi")
                        }
                        Button(role: .destructive) { askDeleteWatched = true } label: {
                            Label("Elimina tutti i guardati", systemImage: "eye.slash")
                        }
                        .disabled(watched.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Opzioni download")
                }
            }
            .confirmationDialog(deleteWatchedTitle, isPresented: $askDeleteWatched, titleVisibility: .visible) {
                Button("Elimina \(watched.count)", role: .destructive) {
                    downloads.remove(ids: watched.map(\.id))
                    refreshUsage()
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Libera circa \(downloads.formatBytes(watchedBytes)). I file vengono tolti dal telefono; potrai riscaricarli quando vuoi.")
            }
        }
        .onAppear {
            // Nessun player è aperto qui: si possono recuperare registrazioni rimaste a metà.
            recordings.recoverInterrupted()
            downloads.setServerConnectionLimit(app.userInfo?.maxConnections)
            refreshUsage()
        }
        .onChange(of: completedSignature) { _ in refreshUsage() }
        .onChange(of: recordings.items) { _ in refreshUsage() }
        .fullScreenCover(item: $playing, onDismiss: { refreshUsage() }) { target in
            // Riproduce il FILE LOCALE: nessuna rete.
            switch target {
            case .download(let item):
                PlayerView(url: item.fileURL, title: item.title, live: false, resumeKey: item.id)
            case .recording(let rec):
                PlayerView(url: rec.url, title: rec.name, live: false)
            }
        }
    }

    private var deleteWatchedTitle: String {
        watched.count == 1 ? "Eliminare 1 download già guardato?"
                           : "Eliminare \(watched.count) download già guardati?"
    }

    private var watchedBytes: Int64 {
        watched.reduce(Int64(0)) { $0 + max(0, $1.totalBytes) }
    }

    private func refreshUsage() {
        usage = downloads.storageUsage()
    }
}

/// Testata: spazio occupato (download + registrazioni), spazio libero, coda e Wi-Fi.
private struct StorageHeader: View {
    @EnvironmentObject var downloads: DownloadManager
    let usage: DownloadManager.StorageUsage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                stat("Download", usage?.downloads, icon: "arrow.down.circle", color: .accentColor)
                stat("Registrazioni", usage?.recordings, icon: "record.circle", color: .red)
                stat("Liberi", usage?.free, icon: "internaldrive", color: .green)
            }
            if let u = usage, let free = u.free, u.total + free > 0 {
                // Quota occupata dall'app rispetto allo spazio ancora disponibile.
                GeometryReader { geo in
                    let frac = Double(u.total) / Double(u.total + free)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.25))
                        Capsule().fill(Color.accentColor)
                            .frame(width: max(4, geo.size.width * CGFloat(frac)))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
            if let line = queueLine {
                Label(line, systemImage: downloads.waitingForWiFi ? "wifi.exclamationmark" : "list.bullet")
                    .font(.caption)
                    .foregroundStyle(downloads.waitingForWiFi ? Color.orange : Color.secondary)
            } else if downloads.wifiOnly {
                Label("Solo Wi-Fi: i nuovi download partono solo in Wi-Fi", systemImage: "wifi")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    /// "2 in corso · 5 in coda" (+ "in attesa del Wi-Fi" se la rete non va bene).
    private var queueLine: String? {
        let active = downloads.activeCount, queued = downloads.queuedCount
        guard active + queued > 0 else { return nil }
        var parts: [String] = []
        if active > 0 { parts.append("\(active) in corso") }
        if queued > 0 { parts.append("\(queued) in coda") }
        if queued > 0 && downloads.heldByPlayback { parts.append("in pausa durante la visione (una sola connessione)") }
        if downloads.waitingForWiFi { parts.append("in attesa del Wi-Fi") }
        else if downloads.wifiOnly { parts.append("solo Wi-Fi") }
        return parts.joined(separator: " · ")
    }

    private func stat(_ title: String, _ bytes: Int64?, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(color)
                .lineLimit(1)
            Text(bytes.map { downloads.formatBytes($0) } ?? "—")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// Riga di un download: locandina, titolo, stato/avanzamento, dimensione e azioni.
private struct DownloadRow: View {
    @EnvironmentObject var downloads: DownloadManager
    let item: DownloadItem
    let watched: Bool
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

    /// Fermo perché è partito "solo Wi-Fi" e adesso il Wi-Fi non c'è.
    private var waitingWiFi: Bool {
        item.state == .downloading && item.wifiOnly == true
            && (!downloads.networkOnline || downloads.networkExpensive)
    }

    @ViewBuilder private var statusLine: some View {
        switch item.state {
        case .completed:
            HStack(spacing: 8) {
                Label(downloads.formatBytes(item.totalBytes), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if watched {
                    Label("Visto", systemImage: "eye")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        case .downloading:
            Text(waitingWiFi ? "In attesa del Wi-Fi · \(progressText)" : progressText)
                .font(.caption)
                .foregroundStyle(waitingWiFi ? Color.orange : Color.secondary)
                .lineLimit(1)
        case .paused:
            Text(pausedText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        case .queued:
            Text(downloads.waitingForWiFi ? "In coda · in attesa del Wi-Fi"
                 : downloads.heldByPlayback ? "In coda · parte quando chiudi il lettore (una sola connessione)"
                 : (item.errorMessage ?? "In coda…"))
                .font(.caption).foregroundStyle(.secondary)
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

    private var pausedText: String {
        var s = "In pausa · \(Int(item.fractionCompleted * 100))%"
        if item.totalBytes > 0 {
            s += " · \(downloads.formatBytes(item.receivedBytes)) / \(downloads.formatBytes(item.totalBytes))"
        }
        return s
    }

    @ViewBuilder private var action: some View {
        switch item.state {
        case .completed:
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.accentColor)
        case .downloading, .queued:
            // Anche un elemento in coda si può mettere in pausa (così non parte da solo).
            Button { downloads.pause(id: item.id) } label: {
                Image(systemName: "pause.circle").font(.title2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pausa")
        case .paused, .failed:
            Button { downloads.resume(id: item.id) } label: {
                Image(systemName: "arrow.clockwise.circle").font(.title2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Riprendi")
        }
    }
}
