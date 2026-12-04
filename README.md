# Tecno — app IPTV per iPhone (SwiftUI)

Player IPTV **Xtream Codes** completo, costruito sul client **XtreamKit** (incluso).
Compila su GitHub Actions (runner macOS) e produce un **`.ipa` non firmato** da
sideloadare (Sideloadly / AltStore). iOS 16+.

## Funzioni
- **Login** Xtream con salvataggio in **Keychain** + accesso automatico ai riavvii.
- **Live TV**: categorie, ricerca, **preferiti**, scheda canale con **EPG** (in onda / a seguire) e **catchup** (rivedi i programmi passati sui canali con archivio).
- **Film**: griglia locandine, scheda con **trama/cast/regia**, **ripresa visione**.
- **Serie**: stagioni ed episodi, ripresa per episodio.
- **Cerca**: ricerca unica su canali, film e serie.
- **Impostazioni**: stato account, scadenza, connessioni, **formato live HLS/MPEG-TS**, logout.
- Player a schermo intero (AVPlayer, HLS nativo).

## Come ottenere il .ipa (senza un Mac)

La build gira da sola su **GitHub Actions** a ogni push su `main` (o manualmente
da *Actions ▸ Build IPA ▸ Run workflow*). Al termine:

1. Apri il run più recente in **Actions**.
2. Scarica l'artifact **`Tecno-unsigned-ipa`** → dentro c'è `Tecno-unsigned.ipa`.
3. È **non firmato**: firmalo e installalo con **Sideloadly** o **AltStore**
   (come per gli altri sideload), col tuo Apple ID.

> Nessun account sviluppatore a pagamento necessario: la firma la fa Sideloadly
> al momento dell'installazione (validità 7 giorni con Apple ID free).

## Compilare in locale (se hai un Mac)
```bash
brew install xcodegen
xcodegen generate
open IPTVRemote.xcodeproj
```

## Struttura
```
.
├─ .github/workflows/build-ipa.yml   CI: build + .ipa non firmato
├─ project.yml                       XcodeGen
├─ IPTVRemote/                       app SwiftUI (viste, AppState, Keychain, Assets)
└─ Packages/XtreamKit/               libreria client Xtream (login, liste, stream, EPG, catchup)
```

## Note
- I server IPTV sono spesso in HTTP: l'`Info.plist` abilita già l'ATS per permetterlo.
- **VPN**: il TecnoApp originale include OpenVPN; su iOS richiede una Network
  Extension separata e i server VPN del fornitore. Non inclusa.
- Materiale per un player personale / interoperabilità. Parla solo col server
  Xtream del tuo abbonamento.
