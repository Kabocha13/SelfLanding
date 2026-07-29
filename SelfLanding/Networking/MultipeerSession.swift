import Foundation
import MultipeerConnectivity
import os.log

private let log = Logger(subsystem: "com.shimoda.RadarContact", category: "mc")

/// Offline peer-to-peer link. ATC advertises a 4-digit pair code; the pilot
/// browses and invites only matching advertisers.
@MainActor
final class MultipeerSession: NSObject, ObservableObject, GameTransport {
    enum ConnectionState: Equatable {
        case waitingForCode
        case searching
        case connecting
        case connected
        case lost
    }

    static let serviceType = "radar-contact"
    static let pairCodeLength = 4

    @Published private(set) var connectionState: ConnectionState = .waitingForCode
    @Published private(set) var pairCode: String?
    var onMessage: ((GameMessage) -> Void)?

    let role: Role
    private let myPeerID: MCPeerID
    private let session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    init(role: Role) {
        self.role = role
        let name = (role == .pilot ? "PILOT-" : "ATC-") + String(format: "%04d", Int.random(in: 0...9999))
        myPeerID = MCPeerID(displayName: name)
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    /// Validates and begins advertising (ATC) or browsing (pilot) with the pair code.
    @discardableResult
    func startMatching(withCode rawCode: String) -> Bool {
        let code = Self.normalizedPairCode(rawCode)
        guard code.count == Self.pairCodeLength else { return false }
        guard connectionState == .waitingForCode || connectionState == .searching else { return false }

        stopDiscovery()
        pairCode = code
        connectionState = .searching

        if role == .atc {
            let adv = MCNearbyServiceAdvertiser(
                peer: myPeerID,
                discoveryInfo: [
                    "role": Role.atc.rawValue,
                    "code": code,
                ],
                serviceType: Self.serviceType
            )
            adv.delegate = self
            adv.startAdvertisingPeer()
            advertiser = adv
            log.info("advertising as \(self.myPeerID.displayName) code=\(code)")
        } else {
            let br = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
            br.delegate = self
            br.startBrowsingForPeers()
            browser = br
            log.info("browsing as \(self.myPeerID.displayName) code=\(code)")
        }
        return true
    }

    /// ATC: pick a random 4-digit code and start advertising immediately.
    @discardableResult
    func startMatchingWithRandomCode() -> String? {
        let code = Self.randomPairCode()
        guard startMatching(withCode: code) else { return nil }
        return code
    }

    /// Clears the code and returns to the input-wait state.
    func resetPairCode() {
        guard connectionState != .connected, connectionState != .connecting else { return }
        stopDiscovery()
        pairCode = nil
        connectionState = .waitingForCode
    }

    static func randomPairCode() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    func send(_ message: GameMessage, reliable: Bool) {
        guard !session.connectedPeers.isEmpty, let data = MessageCodec.encode(message) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: reliable ? .reliable : .unreliable)
        } catch {
            log.error("send failed: \(error.localizedDescription)")
        }
    }

    func shutdown() {
        stopDiscovery()
        session.disconnect()
        onMessage = nil
        pairCode = nil
        connectionState = .waitingForCode
    }

    static func normalizedPairCode(_ raw: String) -> String {
        String(raw.filter(\.isNumber).prefix(pairCodeLength))
    }

    static func isValidPairCode(_ raw: String) -> Bool {
        normalizedPairCode(raw).count == pairCodeLength
    }

    private func stopDiscovery() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
    }

    private func resumeDiscoveryIfNeeded() {
        guard let code = pairCode else {
            connectionState = .waitingForCode
            return
        }
        connectionState = .searching
        if role == .atc {
            if let advertiser {
                advertiser.startAdvertisingPeer()
            } else {
                _ = startMatching(withCode: code)
            }
        } else if let browser {
            browser.startBrowsingForPeers()
        } else {
            _ = startMatching(withCode: code)
        }
    }

    private func handlePeerStateChange(_ peerState: MCSessionState, peer: MCPeerID) {
        log.info("peer \(peer.displayName) state \(peerState.rawValue)")
        switch peerState {
        case .connecting:
            connectionState = .connecting
        case .connected:
            connectionState = .connected
            stopDiscovery()
        case .notConnected:
            if connectionState == .connected {
                connectionState = .lost
            } else if pairCode != nil {
                // Invitation failed or was dropped; keep looking with the same code.
                resumeDiscoveryIfNeeded()
            } else {
                connectionState = .waitingForCode
            }
        @unknown default:
            break
        }
    }

    private func inviteContextData() -> Data? {
        guard let code = pairCode else { return nil }
        return "\(Role.pilot.rawValue)|\(code)".data(using: .utf8)
    }

    private func parseInviteContext(_ data: Data?) -> (role: String, code: String)? {
        guard let raw = data.flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }
}

extension MultipeerSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            self.handlePeerStateChange(state, peer: peerID)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let message = MessageCodec.decode(data) else { return }
        Task { @MainActor in
            self.onMessage?(message)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension MultipeerSession: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        Task { @MainActor in
            let parsed = self.parseInviteContext(context)
            let accept =
                parsed?.role == Role.pilot.rawValue
                && parsed?.code == self.pairCode
                && self.session.connectedPeers.isEmpty
            log.info(
                "invitation from \(peerID.displayName) role=\(parsed?.role ?? "?") code=\(parsed?.code ?? "?") accept=\(accept)"
            )
            invitationHandler(accept, accept ? self.session : nil)
        }
    }
}

extension MultipeerSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        Task { @MainActor in
            guard
                info?["role"] == Role.atc.rawValue,
                info?["code"] == self.pairCode,
                self.session.connectedPeers.isEmpty,
                let context = self.inviteContextData()
            else { return }

            log.info("found ATC peer \(peerID.displayName) code=\(self.pairCode ?? "?"), inviting")
            self.connectionState = .connecting
            browser.invitePeer(peerID, to: self.session, withContext: context, timeout: 20)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
