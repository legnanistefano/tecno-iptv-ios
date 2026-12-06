import SwiftUI

/// Elenco dei canali preferiti e visti di recente. Un tocco avvia quel canale sull'iPhone.
struct ChannelListView: View {
    @EnvironmentObject var conn: WatchConnector

    private var favorites: [WatchChannel] { conn.channels.filter(\.fav) }
    private var recents: [WatchChannel] { conn.channels.filter { !$0.fav } }

    var body: some View {
        Group {
            if conn.channels.isEmpty {
                emptyState
            } else {
                List {
                    if !favorites.isEmpty {
                        Section("Preferiti") {
                            ForEach(favorites) { row($0) }
                        }
                    }
                    if !recents.isEmpty {
                        Section("Visti di recente") {
                            ForEach(recents) { row($0) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Tecno")
    }

    private func row(_ channel: WatchChannel) -> some View {
        Button {
            conn.play(channel)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: channel.fav ? "star.fill" : "clock")
                    .font(.caption2)
                    .foregroundStyle(channel.fav ? Color.yellow : Color.secondary)
                Text(channel.name).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "tv").font(.title2).foregroundStyle(.secondary)
            Text("Nessun canale")
                .font(.headline)
            Text(conn.reachable
                 ? "Aggiungi dei preferiti o guarda qualcosa sull'iPhone: appariranno qui."
                 : "Apri l'app Tecno sull'iPhone per sincronizzare i canali.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}
