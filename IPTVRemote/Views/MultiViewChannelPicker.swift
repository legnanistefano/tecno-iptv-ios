import SwiftUI
import XtreamKit

/// Scelta del canale per un riquadro del multischermo:
/// ricerca, prima i preferiti, poi i visti di recente, poi tutti i canali.
struct MultiViewChannelPicker: View {
    /// Un solo timer condiviso (creato nel body ripartirebbe a ogni aggiornamento).
    private static let minuteTick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let channels: [XtreamLiveStream]
    /// Canali già visibili negli altri riquadri.
    let onScreen: Set<String>
    /// Canale attuale del riquadro.
    let current: String
    let onPick: (XtreamLiveStream) -> Void

    @State private var search = ""
    @State private var now = Date()

    private var matches: [XtreamLiveStream] {
        search.isEmpty ? channels : channels.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var favorites: [XtreamLiveStream] {
        matches.filter { app.isFavorite("live", $0.streamId) }
    }

    /// Visti di recente (senza i preferiti, già in cima).
    private var recents: [XtreamLiveStream] {
        let ids = app.recentChannelIDs
        guard !ids.isEmpty else { return [] }
        var byId: [String: XtreamLiveStream] = [:]
        for ch in matches where byId[ch.streamId] == nil { byId[ch.streamId] = ch }
        return ids.compactMap { byId[$0] }.filter { !app.isFavorite("live", $0.streamId) }
    }

    var body: some View {
        NavigationStack {
            List {
                if matches.isEmpty {
                    Text(search.isEmpty ? "Nessun canale disponibile." : "Nessun canale trovato.")
                        .foregroundStyle(.secondary)
                } else {
                    let favs = favorites
                    if !favs.isEmpty {
                        Section("Preferiti") {
                            ForEach(favs) { ch in row(ch) }
                        }
                    }
                    let rec = recents
                    if !rec.isEmpty {
                        Section("Visti di recente") {
                            ForEach(rec) { ch in row(ch) }
                        }
                    }
                    Section("Tutti i canali") {
                        ForEach(matches) { ch in row(ch) }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Cerca un canale")
            .navigationTitle("Cambia canale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
            }
        }
        .onReceive(Self.minuteTick) { now = $0 }
    }

    private func row(_ ch: XtreamLiveStream) -> some View {
        Button {
            onPick(ch)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Poster(url: ch.icon, width: 44, height: 44, corner: 8, contentMode: .fit)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ch.name).foregroundStyle(.primary).lineLimit(1)
                    if let p = app.epg.current(for: ch.epgChannelId, at: now) {
                        Text(p.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if ch.streamId == current {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                } else if onScreen.contains(ch.streamId) {
                    // Già in un altro riquadro: sceglierlo scambia i due riquadri.
                    Image(systemName: "rectangle.split.2x2")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Già nel multischermo")
                }
                if app.isFavorite("live", ch.streamId) {
                    Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                }
            }
            .contentShape(Rectangle())
        }
    }
}
