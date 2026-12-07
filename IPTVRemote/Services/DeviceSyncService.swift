import Foundation
import UIKit
import MultipeerConnectivity

// >>> onda5-social (file nuovo): sincronizzazione iPhone ↔ iPad senza iCloud
//
// MultipeerConnectivity (Wi-Fi/Bluetooth fra dispositivi vicini, nessuna entitlement):
// i due dispositivi aprono "Sincronizza con un altro dispositivo", si vedono, l'utente
// tocca l'altro, sull'altro conferma, e ognuno invia all'altro i propri dati
// (BackupService.makeSyncFile: preferiti, "Continua a guardare", recenti, categorie;
// mai account e password). Chi riceve controlla e unisce (BackupService.mergeSync).

/// Invito in arrivo da confermare.
struct DeviceSyncInvitation: Identifiable {
    let id = UUID()
    let name: String
}

@MainActor
final class DeviceSyncService: NSObject, ObservableObject {

    /// Max 15 caratteri, solo minuscole/numeri/trattino (Bonjour: _tecno-sync._tcp / _udp).
    static let serviceType = "tecno-sync"

    enum Status: Equatable {
        case idle
        case searching
        case inviting(String)
        case connecting(String)
        case exchanging(String)
        case done(String)
        case failed(String)

        var text: String {
            switch self {
            case .idle: return "Fermo"
            case .searching: return "Cerco dispositivi vicini con Tecno aperta su questa schermata…"
            case .inviting(let n): return "Richiesta inviata a «\(n)»: conferma sull'altro dispositivo."
            case .connecting(let n): return "Collegamento con «\(n)»…"
            case .exchanging(let n): return "Scambio dei dati con «\(n)»…"
            case .done(let n): return "Sincronizzato con «\(n)»."
            case .failed(let m): return m
            }
        }

        var isBusy: Bool {
            switch self {
            case .inviting, .connecting, .exchanging: return true
            default: return false
            }
        }
    }

    @Published private(set) var peers: [MCPeerID] = []
    @Published private(set) var status: Status = .idle
    /// Invito da confermare (avviso). La risposta passa da `respond(accept:)`.
    @Published var invitation: DeviceSyncInvitation?
    /// Riepilogo dei dati ricevuti e uniti (avviso).
    @Published var report: DeviceSyncReport?

    private let me: MCPeerID
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private weak var app: AppState?

    /// Invito in attesa della conferma dell'utente.
    private var invitationHandler: ((Bool, MCSession?) -> Void)?
    private var invitingPeer: MCPeerID?
    /// Dispositivo con cui si sta sincronizzando (solo i suoi dati vengono accettati).
    private var partner: MCPeerID?
    private var sent = false
    private var received = false
    private var merged = false

    override init() {
        var name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
        // displayName: al massimo 63 byte in UTF-8.
        while name.utf8.count > 60 { name.removeLast() }
        me = MCPeerID(displayName: name)
        super.init()
    }

    // MARK: avvio / arresto

    /// Si rende visibile e cerca gli altri dispositivi (schermata aperta).
    func start(app: AppState) {
        self.app = app
        guard advertiser == nil else { return }
        newSession()
        let adv = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: Self.serviceType)
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        let br = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        status = .searching
    }

    /// Chiusura della schermata: invisibile, collegamento chiuso, invito in sospeso rifiutato.
    func stop() {
        advertiser?.stopAdvertisingPeer()
        advertiser?.delegate = nil
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser?.delegate = nil
        browser = nil
        if let h = invitationHandler { h(false, nil) }
        invitationHandler = nil
        invitingPeer = nil
        invitation = nil
        session?.delegate = nil
        session?.disconnect()
        session = nil
        partner = nil
        peers = []
        status = .idle
    }

    private func newSession() {
        session?.delegate = nil
        session?.disconnect()
        // Cifratura obbligatoria.
        let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        session = s
        partner = nil
        sent = false
        received = false
        merged = false
    }

    // MARK: invito

    /// Tocco su un dispositivo: gli chiede di sincronizzare (deve confermare lui).
    func invite(_ peer: MCPeerID) {
        guard browser != nil, !status.isBusy, invitationHandler == nil else { return }
        newSession()                       // eventuale sincronizzazione precedente chiusa
        guard let s = session, let br = browser else { return }
        partner = peer
        status = .inviting(peer.displayName)
        br.invitePeer(peer, to: s, withContext: nil, timeout: 30)
    }

    /// Risposta dell'utente all'invito in arrivo.
    func respond(accept: Bool) {
        invitation = nil
        guard let handler = invitationHandler, let peer = invitingPeer else { return }
        invitationHandler = nil
        invitingPeer = nil
        guard accept, !status.isBusy else {
            handler(false, nil)
            return
        }
        newSession()
        guard let s = session else { handler(false, nil); return }
        partner = peer
        status = .connecting(peer.displayName)
        handler(true, s)
    }

    private func receivedInvitation(from peer: MCPeerID, handler: @escaping (Bool, MCSession?) -> Void) {
        // Un invito alla volta, e niente inviti mentre si sincronizza.
        guard advertiser != nil, invitationHandler == nil, !status.isBusy else {
            handler(false, nil)
            return
        }
        invitationHandler = handler
        invitingPeer = peer
        invitation = DeviceSyncInvitation(name: peer.displayName)
    }

    // MARK: scambio

    private func stateChanged(_ peer: MCPeerID, _ state: MCSessionState) {
        guard let partner, peer == partner else { return }
        switch state {
        case .connected:
            status = .exchanging(peer.displayName)
            sendOwnData(to: peer)
        case .notConnected:
            if sent && merged { break }
            if case .inviting = status {
                status = .failed("«\(peer.displayName)» non ha accettato la richiesta (o non ha risposto).")
            } else {
                status = .failed("Collegamento con «\(peer.displayName)» interrotto prima della fine.")
            }
            self.partner = nil
        case .connecting:
            status = .connecting(peer.displayName)
        @unknown default:
            break
        }
    }

    private func sendOwnData(to peer: MCPeerID) {
        guard !sent, let app, let s = session else { return }
        do {
            let data = try BackupService.encode(BackupService.makeSyncFile(app: app))
            try s.send(data, toPeers: [peer], with: .reliable)
            sent = true
            finishIfComplete(peer)
        } catch {
            status = .failed("Invio a «\(peer.displayName)» non riuscito: \(error.localizedDescription)")
        }
    }

    private func receivedData(_ data: Data, from peer: MCPeerID) {
        // Solo dal dispositivo scelto/accettato, una volta per collegamento.
        guard let partner, peer == partner, !received, let app else { return }
        received = true
        guard data.count <= deviceSyncMaxBytes else {
            status = .failed("Dati di «\(peer.displayName)» troppo grandi: ignorati.")
            return
        }
        let file: BackupFile
        do {
            file = try BackupService.decodeSync(data)
        } catch {
            status = .failed("Dati di «\(peer.displayName)» non validi: \(error.localizedDescription)")
            return
        }
        let name = peer.displayName
        Task { @MainActor in
            let r = await BackupService.mergeSync(file, from: name, app: app)
            self.merged = true
            self.report = r
            self.finishIfComplete(peer)
        }
    }

    private func finishIfComplete(_ peer: MCPeerID) {
        guard sent, merged else { return }
        status = .done(peer.displayName)
    }

    private func peerFound(_ peer: MCPeerID) {
        guard peer != me, !peers.contains(peer) else { return }
        peers.append(peer)
    }

    private func peerLost(_ peer: MCPeerID) {
        peers.removeAll { $0 == peer }
    }

    private func failedToStart(_ error: Error) {
        status = .failed("Ricerca non avviata: \(error.localizedDescription). Controlla che Tecno possa usare la rete locale (Impostazioni › Privacy › Rete locale).")
    }
}

// MARK: - delegati (thread di MultipeerConnectivity → nonisolated, rientrano sul main actor)

extension DeviceSyncService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            guard self.session === session else { return }
            self.stateChanged(peerID, state)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard self.session === session else { return }
            self.receivedData(data, from: peerID)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream,
                             withName streamName: String, fromPeer peerID: MCPeerID) {
        stream.close()      // non usati
    }

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, with progress: Progress) {
        progress.cancel()   // non usati
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                             fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension DeviceSyncService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in self.peerFound(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in self.peerLost(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.failedToStart(error) }
    }
}

extension DeviceSyncService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                                didReceiveInvitationFromPeer peerID: MCPeerID,
                                withContext context: Data?,
                                invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor in self.receivedInvitation(from: peerID, handler: invitationHandler) }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.failedToStart(error) }
    }
}

// <<< onda5-social
