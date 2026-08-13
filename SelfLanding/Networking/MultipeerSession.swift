import Foundation
import MultipeerConnectivity
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "mc")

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

    static let serviceType = "self-landing"
    static let pairCodeLength = 4
    private static let inviteTimeout: TimeInterval = 20
    /// MCSession reports `.connected` before the transport has settled. A peer
    /// that drops inside this window is a failed handshake, not a lost flight,
    /// so the state is published only after it holds.
    private static let connectConfirmDelay: Duration = .milliseconds(1200)

    @Published private(set) var connectionState: ConnectionState = .waitingForCode
    @Published private(set) var pairCode: String?
    /// Set when the OS refuses to advertise or browse at all. There is no API
    /// for reading the Wi-Fi switch, so this failure is the only hard signal
    /// available that discovery cannot work on this device right now.
    @Published private(set) var discoveryError: String?
    var onMessage: ((GameMessage) -> Void)?

    let role: Role
    private let myPeerID: MCPeerID
    private let session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    /// Peers with an invitation in flight. Inviting the same peer twice makes
    /// the advertiser see a second invitation from a peer it is already talking
    /// to, and that tears the live session down.
    private var invitedPeers: Set<MCPeerID> = []
    private var inviteExpiryTasks: [MCPeerID: Task<Void, Never>] = [:]
    private var connectConfirmTask: Task<Void, Never>?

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
        discoveryError = nil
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
        connectConfirmTask?.cancel()
        connectConfirmTask = nil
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

    /// `releasing: false` keeps the advertiser/browser alive so discovery can be
    /// resumed if the freshly connected peer turns out not to stick.
    private func stopDiscovery(releasing: Bool = true) {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        if releasing {
            advertiser = nil
            browser = nil
        }
        invitedPeers.removeAll()
        inviteExpiryTasks.values.forEach { $0.cancel() }
        inviteExpiryTasks.removeAll()
    }

    /// Rebuilds discovery from scratch. Restarting an advertiser/browser that
    /// was never stopped is a no-op, and a browser will not re-report a peer it
    /// still considers found — so after a failed handshake the pilot would sit
    /// on "searching" forever without a full teardown.
    private func resumeDiscoveryIfNeeded() {
        guard let code = pairCode else {
            connectionState = .waitingForCode
            return
        }
        stopDiscovery()
        connectionState = .searching
        log.info("rebuilding discovery for code=\(code)")
        _ = startMatching(withCode: code)
    }

    private func handlePeerStateChange(_ peerState: MCSessionState, peer: MCPeerID) {
        log.info("peer \(peer.displayName) state \(peerState.rawValue)")
        switch peerState {
        case .connecting:
            if connectionState != .connected { connectionState = .connecting }
        case .connected:
            cancelInviteExpiry(for: peer)
            // Keep the advertiser/browser objects: the link is not confirmed yet.
            stopDiscovery(releasing: false)
            connectConfirmTask?.cancel()
            connectConfirmTask = Task { [weak self] in
                try? await Task.sleep(for: Self.connectConfirmDelay)
                guard !Task.isCancelled, let self, !self.session.connectedPeers.isEmpty else { return }
                self.connectionState = .connected
            }
        case .notConnected:
            cancelInviteExpiry(for: peer)
            invitedPeers.remove(peer)
            connectConfirmTask?.cancel()
            connectConfirmTask = nil
            if connectionState == .connected {
                connectionState = .lost
            } else if pairCode != nil {
                // Invitation failed, or the link dropped before it settled;
                // keep looking with the same code.
                resumeDiscoveryIfNeeded()
            } else {
                connectionState = .waitingForCode
            }
        @unknown default:
            break
        }
    }

    /// An invitation that is never answered leaves no session callback behind,
    /// so the peer has to be released on a timer or the pilot stops retrying.
    private func scheduleInviteExpiry(for peer: MCPeerID) {
        inviteExpiryTasks[peer]?.cancel()
        inviteExpiryTasks[peer] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.inviteTimeout + 2))
            guard !Task.isCancelled, let self else { return }
            self.inviteExpiryTasks[peer] = nil
            guard self.invitedPeers.remove(peer) != nil,
                  self.session.connectedPeers.isEmpty,
                  self.connectionState != .connected
            else { return }
            log.info("invitation to \(peer.displayName) expired, resuming discovery")
            self.resumeDiscoveryIfNeeded()
        }
    }

    private func cancelInviteExpiry(for peer: MCPeerID) {
        inviteExpiryTasks[peer]?.cancel()
        inviteExpiryTasks[peer] = nil
    }

    private func handleDiscoveryFailure(_ error: Error) {
        log.error("discovery failed to start: \(error.localizedDescription)")
        discoveryError = "近くの端末を探せませんでした。Wi-Fi が ON になっているか、"
            + "「設定」→「SELF LAND」→「ローカルネットワーク」が許可されているか確認してください。"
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
            // A repeat invitation from the peer already in the session: MPC
            // treats a refusal as a reason to drop that peer, so hand back the
            // same session instead of tearing down a live link.
            if self.session.connectedPeers.contains(peerID) {
                log.info("repeat invitation from connected peer \(peerID.displayName), keeping session")
                invitationHandler(true, self.session)
                return
            }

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

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didNotStartAdvertisingPeer error: Error
    ) {
        Task { @MainActor in self.handleDiscoveryFailure(error) }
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
                // Multiple interfaces (Wi-Fi and AWDL) re-report the same peer.
                // Inviting it again would make the ATC drop the link it is
                // already negotiating with us.
                !self.invitedPeers.contains(peerID),
                let context = self.inviteContextData()
            else { return }

            log.info("found ATC peer \(peerID.displayName) code=\(self.pairCode ?? "?"), inviting")
            self.connectionState = .connecting
            self.invitedPeers.insert(peerID)
            self.scheduleInviteExpiry(for: peerID)
            browser.invitePeer(peerID, to: self.session, withContext: context, timeout: Self.inviteTimeout)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        didNotStartBrowsingForPeers error: Error
    ) {
        Task { @MainActor in self.handleDiscoveryFailure(error) }
    }
}
