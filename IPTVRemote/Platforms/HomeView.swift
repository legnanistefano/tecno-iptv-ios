import SwiftUI
import XtreamKit

/// Home di Tecno: titoli iniziati, piattaforme, canali in onda, novità e lista.
struct HomeView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var store = PlatformStore.shared
    @ObservedObject var mini: MiniPlayerCenter
    let openDownloads: () -> Void
    @StateObject private var launcher = HomeLauncher()

    @AppStorage("home.platforms") private var layout = "grid"
    @State private var showSettings = false
    @State private var channels: [XtreamLiveStream] = []
    @State private var channelsAreFavorites = false
    @State private var replayCategory: String?
    /// Preferiti fuori dalle piattaforme: si aprono con la scheda normale di Tecno.
    @State private var others: [PTitle] = []
    @State private var detail: PTitle?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                Text("Home").font(.system(size: 34, weight: .bold)).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                resumeRow
                platformsRow
                liveRow
                recentRow
                listRow
                Color.clear.frame(height: 24)
            }
        }
        .foregroundStyle(.white)
        .background {
            ZStack(alignment: .top) {
                Color(hex: 0x050a14)
                RadialGradient(colors: [Color(hex: 0x17509c), Color(hex: 0x0b2347), Color(hex: 0x050a14, 0)],
                               center: UnitPoint(x: 0.3, y: -0.1), startRadius: 0, endRadius: 460)
                    .frame(height: 520)
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) { PToast(text: launcher.toast).padding(.bottom, 18) }
        .overlay {
            if launcher.opening {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView().tint(.white).scaleEffect(1.3)
                        Button("Annulla") { launcher.cancel() }.font(.system(size: 16, weight: .semibold)).frame(minHeight: 44)
                    }
                }
            }
        }
        .refreshable { await store.load(app: app, force: true); await loadChannels() }
        .task(id: reloadKey) { await store.load(app: app) }
        // Cartelle nascoste o filtro cambiati in un'altra scheda: se non è cambiato niente non costa nulla.
        .onAppear { if !store.platforms.isEmpty { Task { await store.load(app: app) } } }
        .task(id: app.favorites) { await loadChannels(); others = await store.otherFavorites(app: app) }
        .onChange(of: store.version) { _ in Task { others = await store.otherFavorites(app: app); await loadChannels() } }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await store.load(app: app) } }) { SettingsView(showsClose: true).environmentObject(app).environmentObject(downloads) }
        .sheet(item: $detail) { t in OtherDetail(title: t).environmentObject(app).environmentObject(downloads) }
        .fullScreenCover(item: $launcher.playing, onDismiss: { launcher.closed(app: app) }) { p in
            PPlayerCover(play: p, skin: p.title.flatMap { store.platform(of: $0.id) }).environmentObject(app)
        }
        // Video ridotto partendo da una scheda: il foglio coprirebbe il mini-lettore.
        .onChange(of: mini.isActive) { on in if on { showSettings = false; detail = nil } }
        // Promemoria, widget, Siri: i fogli non devono coprire la scheda richiesta.
        .onReceive(app.$pendingTab) { t in if t != nil { showSettings = false; detail = nil; launcher.cancel() } }
        .onReceive(app.$pendingSearch) { q in if q != nil { showSettings = false; detail = nil; launcher.cancel() } }
        .onReceive(app.$pendingLiveStreamID) { id in if id != nil { showSettings = false; detail = nil; launcher.cancel() } }
        .onDisappear { launcher.cancel() }      // altra scheda mentre si aspettano le puntate
    }

    /// Account, liste aggiornate, cartelle nascoste: qualunque cambio rifà i titoli.
    private var reloadKey: String {
        let dates = CatalogKind.allCases.map { app.catalogUpdated[$0].map { String(Int($0.timeIntervalSince1970)) } ?? "-" }
        return ([app.listScope] + dates).joined(separator: "|")
    }

    // MARK: testata

    private var header: some View {
        HStack(spacing: 10) {
            round("gear", "Impostazioni") { showSettings = true }
            Spacer()
            round("down", busy > 0 ? "Download, \(busy) in corso" : "Download", action: openDownloads)
                .overlay(alignment: .topTrailing) {
                    if busy > 0 {
                        Text("\(busy)").font(.system(size: 12, weight: .bold)).padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                            .background(Color(hex: 0xe5383b), in: Capsule()).offset(x: 3, y: -3).accessibilityHidden(true)
                    }
                }
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }
    private var busy: Int { downloads.items.filter { $0.state == .downloading || $0.state == .queued }.count }

    private func round(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PIcon(icon, 22).frame(width: 44, height: 44).background(.white.opacity(0.13), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(PPress()).accessibilityLabel(label)
    }

    private func section<C: View>(_ title: String, more: String? = nil, action: (() -> Void)? = nil,
                                  @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let more, let action {
                    Button(more, action: action).font(.system(size: 15)).foregroundStyle(Color(hex: 0x4b9bff)).frame(minHeight: 44).padding(.vertical, -10)
                }
            }
            .padding(.horizontal, 16)
            content()
        }
        .padding(.top, 26)
    }

    // MARK: continua a guardare

    private struct Started: Identifiable {
        let key: String
        let title: String
        let image: String?
        let sub: String
        let fraction: Double
        let date: Date
        let platform: PlatformID?
        let resume: PResume?
        let meta: ResumeMeta?
        var id: String { key }
    }

    private var started: [Started] {
        let own = store.resumes(app: app)
        var out = own.map { r in
            Started(key: r.id, title: r.title.name, image: r.ref?.image ?? r.title.backdrop ?? r.title.poster,
                    sub: PFmt.join([r.episodeLabel, r.leftLabel], ", "), fraction: r.fraction, date: r.date,
                    platform: store.platform(of: r.id), resume: r, meta: nil)
        }
        // Film e serie delle altre cartelle. Le puntate delle piattaforme sono già sopra, una per serie.
        // Mai quelli nascosti o per adulti: finché le liste non ci sono, non si sa quali siano.
        let rest = store.ready ? app.continueWatching(kind: "movie") + app.continueWatching(kind: "ep") : []
        for e in rest {
            if store.title(e.key) != nil || store.isBlocked(e.key) { continue }
            if let ref = store.ref(e.key), store.title("series:\(ref.seriesID)") != nil { continue }
            out.append(Started(key: e.key, title: e.meta.title, image: e.meta.poster, sub: e.meta.remainingLabel,
                               fraction: e.meta.duration > 0 ? e.meta.seconds / e.meta.duration : 0, date: e.meta.updatedAt,
                               platform: nil, resume: nil, meta: e.meta))
        }
        return Array(out.sorted { $0.date > $1.date }.prefix(20))
    }

    @ViewBuilder private var resumeRow: some View {
        let list = started
        if !list.isEmpty {
            section("Continua a guardare") {
                PLine(spacing: 10) {
                    ForEach(list) { r in
                        Button { resume(r) } label: { resumeCard(r) }
                            .buttonStyle(PPress())
                            .accessibilityLabel(PFmt.join([r.title, r.sub], ", "))
                            .contextMenu {
                                Button { resume(r) } label: { Label("Riprendi", systemImage: "play.fill") }
                                if let t = r.resume?.title, let p = r.platform {
                                    Button { store.show(p, title: t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
                                }
                                Button(role: .destructive) {
                                    if let x = r.resume { store.removeResume(x, app: app) } else { app.forgetResume(r.key) }
                                } label: { Label("Togli da Continua a guardare", systemImage: "xmark.circle") }
                            }
                    }
                }
            }
        }
    }
    private func resume(_ r: Started) {
        if let x = r.resume { launcher.play(x, app: app) } else if let m = r.meta { launcher.play(key: r.key, m, app: app) }
    }
    private func resumeCard(_ r: Started) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PImage(url: r.image, size: "w780") { PTone.color(r.title) }
                .overlay(alignment: .topTrailing) { if let p = r.platform { PMark(id: p, size: 24, radius: 6).padding(6) } }
                .overlay(alignment: .bottomTrailing) {
                    PIcon("play", 15).padding(.leading, 2).frame(width: 34, height: 34).background(.black.opacity(0.5), in: Circle())
                        .padding(.trailing, 9).padding(.bottom, 13)
                }
                .overlay(alignment: .bottom) { PBar(value: r.fraction, tint: Color(hex: 0x4b9bff)) }
                .frame(width: 250, height: 141).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(r.title).font(.system(size: 14, weight: .medium)).lineLimit(1).padding(.top, 7)
            Text(r.sub).font(.system(size: 13)).lineLimit(1).foregroundStyle(Color(hex: 0xa6b0c2))
        }
        .frame(width: 250, alignment: .leading)
    }

    // MARK: piattaforme

    @ViewBuilder private var platformsRow: some View {
        // Ci sono sempre tutte: novità, classifiche e partite ufficiali non dipendono dalle liste.
        section("Piattaforme") {
            if !store.hasTitles {
                if store.loading {
                    HStack(spacing: 10) { ProgressView().tint(.white); Text("Leggo le tue liste…").font(.system(size: 14)).foregroundStyle(Color(hex: 0xa6b0c2)) }.padding(.horizontal, 16)
                } else if let e = store.errorMessage {
                    HStack(spacing: 12) {
                        Text(e).font(.system(size: 14)).foregroundStyle(Color(hex: 0xa6b0c2))
                        Spacer(minLength: 0)
                        Button("Riprova") { Task { await store.load(app: app, force: true) } }.buttonStyle(.bordered).tint(.white)
                    }
                    .padding(.horizontal, 16)
                }
            }
            if layout == "strip" {
                PLine {
                    ForEach(PlatformID.allCases) { p in
                        PlatformButton(id: p) {
                            HStack(spacing: 12) {
                                PMark(id: p, size: 52)
                                Text(p.name).font(.system(size: 16, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10).frame(width: 190)
                            .background(Color(hex: 0x131b2a), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
                        }
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 16) {
                    ForEach(PlatformID.allCases) { p in PlatformButton(id: p) { PlatformGridLabel(id: p) } }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    // MARK: in onda

    private func loadChannels() async {
        guard let l = try? await app.live() else { return }
        let blocked = app.excludedCategoryIDs(l.cats, kind: .live).union(l.cats.filter { app.isAdultCategory($0) }.map { $0.id })
        replayCategory = l.cats.first { !blocked.contains($0.id) && $0.name.localizedCaseInsensitiveContains("replay") }?.id
        let ok = l.items.filter { !blocked.contains($0.categoryId ?? "") }
        let fav = ok.filter { app.isFavorite("live", $0.streamId) }
        channelsAreFavorites = !fav.isEmpty
        if !fav.isEmpty { channels = fav; return }
        let recent = app.recentChannelIDs.compactMap { id in ok.first { $0.streamId == id } }
        // Senza preferiti né canali già visti: le reti principali.
        channels = !recent.isEmpty ? recent
            : [PlatformID.rai, .mediaset, .sky].flatMap { store.data($0)?.channels.prefix(2).map { $0.stream } ?? [] }
    }

    private var liveRow: some View {
        section("In onda adesso", more: "Tutti i canali", action: { app.pendingTab = "live" }) {
            VStack(spacing: 10) {
                if !channels.isEmpty {
                    TimelineView(.everyMinute) { ctx in
                        VStack(spacing: 0) {
                            ForEach(Array(channels.prefix(4).enumerated()), id: \.element.streamId) { i, c in
                                if i > 0 { Color.white.opacity(0.12).frame(height: 0.5) }
                                Button { launcher.play(c, in: channels, app: app) } label: { airRow(c, ctx.date) }
                                    .buttonStyle(PPress(scale: 0.98))
                            }
                        }
                    }
                    .background(Color(hex: 0x0f1826), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack(spacing: 10) {
                    quick("guide", "Guida TV") { app.pendingTab = "guida" }
                    if let r = replayCategory { quick("again", "Riguarda") { app.pendingTab = "live"; app.pendingLiveCategory = r } }
                    quick("last", "Ultimo canale") { Task { await DeepLinkRouter.playLastChannel(app: app) } }
                }
            }
            .padding(.horizontal, 16)
        }
    }
    private func airRow(_ c: XtreamLiveStream, _ now: Date) -> some View {
        let p = app.epg.current(for: c.epgChannelId, at: now)
        let name = PlatformBuilder.channelName(c.name)
        return HStack(spacing: 12) {
            PImage(url: c.icon, size: "w185", mode: .fit) {
                Text(name).font(.system(size: 11, weight: .bold)).multilineTextAlignment(.center).minimumScaleFactor(0.6).padding(2)
            }
            .padding(4).frame(width: 54, height: 42).background(Color(hex: 0x1b2638), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(p?.title ?? name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    if let p { Text(Fmt.clock(p.stop)).font(.system(size: 13)).foregroundStyle(Color(hex: 0xa6b0c2)).lineLimit(1).fixedSize() }
                }
                if let p { PBar(value: p.progress(at: now), tint: Color(hex: 0x4b9bff), track: .white.opacity(0.17), rounded: true).padding(.top, 4) }
            }
        }
        .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 10).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PFmt.join([name, p?.title, p.map { "fino alle \(Fmt.clock($0.stop))" }], ", "))
    }
    private func quick(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                PIcon(icon, 22).foregroundStyle(Color(hex: 0x7db6ff))
                Text(label).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).frame(height: 68)
            .background(Color(hex: 0x0f1826), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PPress())
    }

    // MARK: novità e lista

    /// Le due novità più recenti di ogni piattaforma, alternate.
    private var recents: [(p: PlatformID, t: PTitle)] {
        var seen = Set<String>(), out: [(p: PlatformID, t: PTitle)] = []
        for n in 0..<2 {
            for p in store.platforms where p.titles.count > n && seen.insert(p.titles[n].id).inserted { out.append((p: p.id, t: p.titles[n])) }
        }
        return out
    }
    @ViewBuilder private var recentRow: some View {
        let l = recents
        if !l.isEmpty {
            section("Ultimi arrivi nelle tue liste") { PLine { ForEach(l, id: \.t.id) { x in poster(x.t, mark: x.p) } } }
        }
    }
    @ViewBuilder private var listRow: some View {
        let l = store.list(app: app) + others.filter { app.isFavorite($0.kind.rawValue, $0.rawID) && store.title($0.id) == nil }
        if !l.isEmpty {
            section("La mia lista") { PLine { ForEach(l) { t in poster(t, mark: nil) } } }
        }
    }
    private func poster(_ t: PTitle, mark: PlatformID?) -> some View {
        Button { open(t) } label: {
            PArt(title: t)
                .overlay(alignment: .topTrailing) { if let mark { PMark(id: mark, size: 24, radius: 6).padding(6) } }
                .frame(width: 112, height: 168).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PPress()).accessibilityLabel(t.name)
        .contextMenu {
            if store.platform(of: t.id) != nil {
                Button { launcher.play(t, app: app) } label: { Label(store.resume(of: t, app: app) == nil ? "Riproduci" : "Riprendi", systemImage: "play.fill") }
            }
            Button { launcher.say(store.toggleList(t, app: app) ? "Aggiunto alla lista" : "Tolto dalla lista") } label: {
                Label(store.inList(t, app: app) ? "Togli dalla lista" : "Aggiungi alla lista", systemImage: store.inList(t, app: app) ? "minus.circle" : "plus.circle")
            }
            Button { open(t) } label: { Label("Apri la scheda", systemImage: "info.circle") }
        }
    }
    private func open(_ t: PTitle) {
        if let p = store.platform(of: t.id) { store.show(p, title: t) } else { detail = t }
    }
}

/// Pulsante che apre una piattaforma ingrandendola dal punto toccato. Usato anche da "Piattaforme" di Prime Video.
struct PlatformButton<L: View>: View {
    let id: PlatformID
    @ViewBuilder var label: () -> L
    @State private var frame: CGRect = .zero
    var body: some View {
        Button {
            let s = PScreen.window?.bounds.size ?? UIScreen.main.bounds.size
            PlatformStore.shared.show(id, from: UnitPoint(x: frame.midX / max(s.width, 1), y: frame.midY / max(s.height, 1)))
        } label: { label() }
        .buttonStyle(PPress())
        .background(GeometryReader { g in
            Color.clear.onAppear { frame = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { frame = $0 }
        })
        .accessibilityLabel(id.name)
    }
}

struct PlatformGridLabel: View {
    let id: PlatformID
    var body: some View {
        VStack(spacing: 7) {
            PMark(id: id, size: 58, radius: 14).shadow(color: .black.opacity(0.35), radius: 7, y: 6)
            Text(id.name).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                .foregroundStyle(Color(hex: 0xd5deec)).frame(maxWidth: .infinity, minHeight: 28, alignment: .top)
        }
        .contentShape(Rectangle())
    }
}

/// Fa partire i titoli dalla Home, senza aprire la piattaforma.
@MainActor
final class HomeLauncher: ObservableObject {
    @Published var playing: PPlay?
    @Published private(set) var opening = false
    @Published private(set) var toast: String?
    private var last: PPlay?
    private var starting = false
    private var task: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?

    func play(_ r: PResume, app: AppState) { play(r.title, app: app) }
    func play(_ t: PTitle, app: AppState) {
        guard !starting, playing == nil else { return }
        starting = true
        opening = PLauncher.mustWait(t)
        task = Task { @MainActor in
            let p = await PLauncher.prepare(t, app: app)
            if Task.isCancelled { return }
            opening = false; starting = false
            if let p { launch(p) } else { say(PlatformStore.shared.model(for: t).errorMessage ?? "Video non disponibile") }
        }
    }
    /// Film o puntata di una cartella qualunque.
    func play(key: String, _ m: ResumeMeta, app: AppState) {
        guard !starting, playing == nil else { return }
        let id = String(key.split(separator: ":", maxSplits: 1).last ?? "")
        let url = DownloadManager.shared.localURL(for: key)
            ?? (m.kind == "ep" ? app.client?.seriesURL(episodeId: id, ext: m.ext) : app.client?.movieURL(streamId: id, ext: m.ext))
        guard let url else { say("Video non disponibile"); return }
        launch(PPlay(url: url, name: m.title, resumeKey: key))
    }
    func play(_ c: XtreamLiveStream, in list: [XtreamLiveStream], app: AppState) {
        guard !starting, playing == nil else { return }
        guard let url = app.client?.playbackURL(live: c) else { say("Canale non disponibile"); return }
        app.noteRecentChannel(c.streamId)
        launch(PPlay(url: url, name: c.name, channels: list, channelIndex: list.firstIndex { $0.streamId == c.streamId } ?? 0, live: true))
    }
    private func launch(_ p: PPlay) { last = p; playing = p }
    func closed(app: AppState) {
        if let last { PlatformStore.shared.playerClosed(last, app: app) }
        last = nil
    }
    func cancel() { task?.cancel(); opening = false; starting = false }
    func say(_ t: String) {
        toast = t
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }
}

/// Scheda normale di Tecno per un preferito fuori dalle piattaforme.
private struct OtherDetail: View {
    let title: PTitle
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let s = title.series { SeriesDetailView(series: s) } else if let m = title.movie { MovieDetailView(movie: m) }
            }
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("Chiudi") { dismiss() } } }
        }
    }
}

struct HomeSettingsSection: View {
    @AppStorage("home.platforms") private var layout = "grid"
    @AppStorage("home.start") private var start = "home"
    var body: some View {
        Section("Home") {
            Picker("Piattaforme", selection: $layout) {
                Text("Griglia").tag("grid")
                Text("Fila").tag("strip")
            }
            Picker("L'app si apre su", selection: $start) {
                Text("Home").tag("home")
                Text("Live TV").tag("live")
            }
        }
    }
}
