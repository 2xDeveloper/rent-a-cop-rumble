import Foundation
import MultipeerConnectivity

// MultipeerConnectivity wrapper: one MCSession, an advertiser (host) or a browser (client). All delegate callbacks
// arrive on MPC's own queues; they are forwarded to the closures below on that same queue: the receiver must not
// block and must hop threads itself.

final class NetTransport: NSObject {
    static let serviceType = "rentacop"
    static let maxClients = 3
    private static let sep = "\u{1F}"

    let peerID: MCPeerID
    let session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private let lock = NSLock()
    private var found: [MCPeerID] = []
    private var foundVersion: [MCPeerID: Int] = [:]     // Codec.hostCompat of each host's "v" (-1 = unknown)
    private var connected: [MCPeerID] = []
    private var pending: Set<MCPeerID> = []
    private var accepting = true

    var onData: ((MCPeerID, Data) -> Void)?
    var onState: ((MCPeerID, MCSessionState) -> Void)?
    var onHosts: (([String]) -> Void)?
    /// Host name -> the protocol version it advertises (Codec.version); a mismatch = "UPDATE THE APP".
    var onHostVersions: (([String: Int]) -> Void)?
    var onError: ((String) -> Void)?

    /// Full unique MPC display name (tag + separator + per-device suffix).
    var fullName: String { peerID.displayName }

    init(tag: String) {
        peerID = NetTransport.peer(for: tag)
        session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .none)
        super.init()
        session.delegate = self
    }

    // MARK: peer id (persisted so it stays stable across launches)

    static func clean(_ tag: String) -> String {
        let t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((t.isEmpty ? "ROOKIE" : t).prefix(14))
    }
    /// Name to show for a full MPC display name.
    static func shown(_ full: String) -> String { full.components(separatedBy: sep).first ?? full }

    private static func peer(for tag: String) -> MCPeerID {
        let d = UserDefaults.standard
        let suffix: String
        if let s = d.string(forKey: "mpcSuffix") { suffix = s } else {
            suffix = String(format: "%04x", UInt32.random(in: 0...0xFFFF))
            d.set(suffix, forKey: "mpcSuffix")
        }
        let name = clean(tag) + sep + suffix
        let key = "mpcPeer." + name
        if let data = d.data(forKey: key),
           let p = try? NSKeyedUnarchiver.unarchivedObject(ofClass: MCPeerID.self, from: data), p.displayName == name { return p }
        let p = MCPeerID(displayName: name)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: p, requiringSecureCoding: true) { d.set(data, forKey: key) }
        return p
    }

    // MARK: host

    func startHosting() {
        stopBrowsing()
        guard advertiser == nil else { return }
        // "<version>:<schema hash>:<build>": another build shows UPDATE THE APP in the join list
        let a = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: ["v": Codec.advertised(build: NetTransport.build)],
                                          serviceType: NetTransport.serviceType)
        a.delegate = self
        advertiser = a
        a.startAdvertisingPeer()
    }
    func stopHosting() { advertiser?.stopAdvertisingPeer(); advertiser = nil }
    /// This app's build number (CFBundleVersion; 0 when unknown).
    static let build: Int = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    /// Host: drop a peer (another app version) after `delay` s, so the bye we just sent can arrive first.
    func kick(_ peer: MCPeerID, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.session.connectedPeers.contains(peer) else { return }
            self.session.cancelConnectPeer(peer)
        }
    }
    /// Host: false once the match started (new invitations are declined).
    func setAccepting(_ on: Bool) { lock.lock(); accepting = on; lock.unlock() }

    // MARK: client

    func startBrowsing() {
        stopHosting()
        guard browser == nil else { return }
        let b = MCNearbyServiceBrowser(peer: peerID, serviceType: NetTransport.serviceType)
        b.delegate = self
        browser = b
        b.startBrowsingForPeers()
    }
    func stopBrowsing() {
        browser?.stopBrowsingForPeers(); browser = nil
        lock.lock(); found.removeAll(); foundVersion.removeAll(); lock.unlock()
    }
    func invite(hostNamed shown: String) -> MCPeerID? {
        lock.lock()
        let p = found.first { NetTransport.shown($0.displayName) == shown }
        lock.unlock()
        guard let peer = p, let b = browser else { return nil }
        b.invitePeer(peer, to: session, withContext: nil, timeout: 20)
        return peer
    }

    // MARK: send / state

    var connectedPeers: [MCPeerID] { lock.lock(); defer { lock.unlock() }; return connected }

    func send(_ data: Data, to peers: [MCPeerID], reliable: Bool) {
        let targets = peers.filter { session.connectedPeers.contains($0) }
        guard !targets.isEmpty else { return }
        do { try session.send(data, toPeers: targets, with: reliable ? .reliable : .unreliable) } catch { /* peer gone: the state callback handles it */ }
    }
    func sendAll(_ data: Data, reliable: Bool) { send(data, to: connectedPeers, reliable: reliable) }

    func disconnect() {
        stopHosting(); stopBrowsing()
        session.delegate = nil
        session.disconnect()
        lock.lock(); connected.removeAll(); pending.removeAll(); lock.unlock()
        onData = nil; onState = nil; onHosts = nil; onError = nil; onHostVersions = nil
    }

    private func publishHosts() {
        lock.lock()
        let names = found.map { NetTransport.shown($0.displayName) }
        var vers: [String: Int] = [:]
        for p in found { vers[NetTransport.shown(p.displayName)] = foundVersion[p] ?? -1 }
        lock.unlock()
        onHostVersions?(vers)
        onHosts?(names)
    }
}

extension NetTransport: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        lock.lock()
        switch state {
        case .connected: if !connected.contains(peerID) { connected.append(peerID) }; pending.remove(peerID)
        case .notConnected: connected.removeAll { $0 == peerID }; pending.remove(peerID)
        default: break
        }
        lock.unlock()
        onState?(peerID, state)
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) { onData?(peerID, data) }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) { certificateHandler(true) }
}

extension NetTransport: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        lock.lock()
        let ok = accepting && connected.count + pending.count < NetTransport.maxClients
        if ok { pending.insert(peerID) }
        lock.unlock()
        invitationHandler(ok, ok ? session : nil)
    }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        onError?("Couldn't start hosting: \(error.localizedDescription)")
    }
}

extension NetTransport: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        lock.lock()
        if !found.contains(peerID) { found.append(peerID) }
        foundVersion[peerID] = Codec.hostCompat(info?["v"], myBuild: NetTransport.build)
        lock.unlock()
        publishHosts()
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        lock.lock(); found.removeAll { $0 == peerID }; foundVersion[peerID] = nil; lock.unlock()
        publishHosts()
    }
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        onError?("Couldn't look for hosts: \(error.localizedDescription)")
    }
}
