import SwiftUI
import XtreamKit

// MARK: - Ricerca manuale ("Cerca online…" nel pannello Audio e sottotitoli)

/// Risultati di OpenSubtitles per il film/episodio in riproduzione: toccando una riga
/// il file viene scaricato e caricato nel lettore.
struct OnlineSubtitlesView: View {
    @ObservedObject var vlc: VLCController
    let request: OnlineSubtitleRequest

    @Environment(\.dismiss) private var dismiss
    @State private var language = OpenSubtitlesSettings.language
    @State private var results: [OpenSubtitleResult] = []
    @State private var loading = false
    @State private var errorText: String?
    @State private var downloadingID: Int?
    @State private var searchedTitle = ""
    @State private var loadedID: Int?

    var body: some View {
        List {
            Section {
                Picker("Lingua", selection: $language) {
                    ForEach(OpenSubtitlesSettings.languages, id: \.code) { l in
                        Text(l.name).tag(l.code)
                    }
                }
            } footer: {
                if !searchedTitle.isEmpty { Text("Ricerca: \(searchedTitle)") }
            }

            if !OpenSubtitlesSettings.hasKey {
                Section {
                    Text(OpenSubtitlesError.missingKey.errorDescription ?? "")
                        .foregroundStyle(.secondary)
                }
            } else if loading {
                Section {
                    HStack { ProgressView(); Text("Ricerca in corso…").foregroundStyle(.secondary) }
                }
            } else if let errorText {
                Section {
                    Text(errorText).foregroundStyle(.orange)
                    Button { Task { await search() } } label: { Label("Riprova", systemImage: "arrow.clockwise") }
                }
            } else {
                Section {
                    ForEach(results) { r in
                        Button { Task { await choose(r) } } label: { row(r) }
                            .disabled(downloadingID != nil)
                    }
                } header: {
                    Text("Risultati")
                } footer: {
                    Text("Ogni sottotitolo scelto consuma un download: senza accesso a OpenSubtitles i download al giorno sono pochi.")
                }
            }
        }
        .navigationTitle("Sottotitoli online")
        .navigationBarTitleDisplayMode(.inline)
        // Cambiando lingua la ricerca precedente si annulla (niente lista della lingua sbagliata).
        .task(id: language) { await search() }
    }

    private func row(_ r: OpenSubtitleResult) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.fileName).foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 8) {
                    Text(OpenSubtitlesSettings.languageName(r.language))
                    Label("\(r.downloadCount)", systemImage: "arrow.down.circle")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if downloadingID == r.id {
                ProgressView()
            } else if loadedID == r.id {
                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
            }
        }
    }

    private func search() async {
        guard OpenSubtitlesSettings.hasKey else { return }
        loading = true
        errorText = nil
        // Una ricerca annullata (lingua cambiata) non spegne la rotellina di quella nuova.
        defer { if !Task.isCancelled { loading = false } }
        let ctx = await request.resolve()
        searchedTitle = ctx.isEpisode ? "\(ctx.title) · S\(ctx.season ?? 0) E\(ctx.episode ?? 0)"
                                      : (ctx.year.map { "\(ctx.title) (\($0))" } ?? ctx.title)
        do {
            let list = try await OpenSubtitlesService.search(ctx, language: language)
            guard !Task.isCancelled else { return }
            results = list
            if list.isEmpty { errorText = OpenSubtitlesError.noResults.errorDescription }
        } catch {
            if Task.isCancelled { return }
            results = []
            errorText = error.localizedDescription
        }
    }

    private func choose(_ r: OpenSubtitleResult) async {
        downloadingID = r.id
        defer { downloadingID = nil }
        do {
            let file = try await OpenSubtitlesService.download(r)
            vlc.addExternalSubtitle(file)
            loadedID = r.id
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Ricerca automatica all'avvio di un film/episodio

/// All'avvio di un film o episodio (se attivata e c'è la chiave): se dopo qualche secondo
/// VLC non ha trovato nessuna traccia di sottotitoli, scarica e carica il risultato più
/// scaricato nella lingua preferita. Una volta sola per contenuto.
final class AutoSubtitleLoader: ObservableObject {
    private var attempted = Set<String>()
    private var task: Task<Void, Never>?

    /// Da chiamare quando il lettore va in riproduzione.
    func contentStarted(_ request: OnlineSubtitleRequest, vlc: VLCController,
                        onMessage: @escaping (String) -> Void) {
        // Solo film ed episodi (non registrazioni o archivio della diretta).
        guard let key = request.resumeKey, key.hasPrefix("movie:") || key.hasPrefix("ep:") else { return }
        guard OpenSubtitlesSettings.autoSearch, OpenSubtitlesSettings.hasKey, !attempted.contains(key) else { return }
        attempted.insert(key)
        task?.cancel()
        task = Task { @MainActor [weak vlc] in
            // Le tracce dei sottotitoli interni arrivano qualche istante dopo l'avvio.
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let vlc else { return }
            vlc.refreshTracks()
            guard !vlc.hasSubtitleTracks, vlc.resumeKey == key else { return }
            let language = OpenSubtitlesSettings.language
            do {
                let ctx = await request.resolve()
                // onda5-fix: in automatico solo con un'identificazione affidabile (episodio con
                // stagione e numero, film con id TMDB o anno). Episodi aperti da "Continua a
                // guardare"/Download o dopo un riavvio hanno solo il titolo: lì resta "Cerca online…".
                if key.hasPrefix("ep:") && !ctx.isEpisode { return }
                if key.hasPrefix("movie:") && ctx.tmdbId == nil && ctx.year == nil { return }
                let list = try await OpenSubtitlesService.search(ctx, language: language)
                guard !Task.isCancelled, vlc.resumeKey == key else { return }
                guard let best = list.first else { return }      // nessun risultato: in silenzio
                let file = try await OpenSubtitlesService.download(best)
                guard !Task.isCancelled, vlc.resumeKey == key else { return }
                vlc.addExternalSubtitle(file)
                onMessage("Sottotitoli \(OpenSubtitlesSettings.languageName(language).lowercased()) caricati")
            } catch let e as OpenSubtitlesError {
                switch e {
                case .invalidKey, .downloadLimit, .missingKey: onMessage(e.errorDescription ?? "Sottotitoli non disponibili")
                default: break
                }
            } catch {}
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

// MARK: - Impostazioni

/// Impostazioni › Audio: "Volume uniforme".
struct PlayerAudioSettingsSection: View {
    @AppStorage(VLCController.audioNormalizeKey) private var normalize = false

    var body: some View {
        Section {
            Toggle(isOn: $normalize) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Volume uniforme")
                    Text("Riduce gli sbalzi di volume tra canali e pubblicità")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Audio")
        } footer: {
            Text("Vale dalla prossima apertura del lettore. Il suono può risultare un po' più compresso.")
        }
    }
}

/// Impostazioni › Sottotitoli: chiave OpenSubtitles, lingua, ricerca automatica.
struct SubtitleSettingsSection: View {
    @AppStorage(OpenSubtitlesSettings.languageKey) private var language = "it"
    @AppStorage(OpenSubtitlesSettings.autoSearchKey) private var autoSearch = true
    @State private var apiKey = ""
    @State private var loaded = false

    var body: some View {
        Section {
            SecureField("Chiave API OpenSubtitles", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onAppear {
                    if !loaded { apiKey = OpenSubtitlesSettings.apiKey; loaded = true }
                }
                .onChange(of: apiKey) { v in
                    guard loaded else { return }
                    OpenSubtitlesSettings.apiKey = v
                }
            Picker("Lingua preferita", selection: $language) {
                ForEach(OpenSubtitlesSettings.languages, id: \.code) { l in
                    Text(l.name).tag(l.code)
                }
            }
            Toggle("Cerca automaticamente all'avvio", isOn: $autoSearch)
                .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let u = URL(string: "https://www.opensubtitles.com/consumers") {
                Link(destination: u) {
                    Label("Crea la chiave gratis su opensubtitles.com", systemImage: "key")
                }
            }
        } header: {
            Text("Sottotitoli")
        } footer: {
            Text("Crea un account gratuito su opensubtitles.com, poi Profilo → API consumers → nuova chiave, e incollala qui. Nel lettore di film ed episodi: «…» › Audio e sottotitoli › Cerca online. La ricerca automatica scarica un sottotitolo solo se il film non ne ha già. Senza accesso a OpenSubtitles i download al giorno sono pochi.")
        }
    }
}
