import SwiftUI

/// App companion per Apple Watch: telecomando del lettore sull'iPhone.
/// NON riproduce video (watchOS non lo consente per i flussi IPTV in diretta):
/// mostra i canali e i comandi, la riproduzione resta sull'iPhone.
@main
struct TecnoWatchApp: App {
    @StateObject private var conn = WatchConnector.shared

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(conn)
                .onAppear { conn.start() }
        }
    }
}

/// Due schede: l'elenco dei canali e il telecomando "Ora in onda".
struct RootTabView: View {
    @EnvironmentObject var conn: WatchConnector

    var body: some View {
        // Su watchOS il TabView è già a pagine sfogliabili con la corona: niente
        // .tabViewStyle(.verticalPage) (disponibile solo da watchOS 10, qui si punta a 9.0).
        TabView {
            ChannelListView()
            NowPlayingView()
        }
        // Avviso quando un comando non parte (iPhone non raggiungibile).
        .alert("iPhone non raggiungibile", isPresented: $conn.unreachableNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Apri l'app Tecno sull'iPhone e riprova.")
        }
    }
}
