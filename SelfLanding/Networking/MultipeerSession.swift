import Foundation
import MultipeerConnectivity
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "mc")

/// Offline peer-to-peer link. Both sides advertise and browse; a 4-digit pair
/// code carried in the discovery info and in the invitation context decides
/// which two devices are allowed to talk.
@MainActor
final class MultipeerSession: NSObject, ObservableObject, GameTransport {
    enum ConnectionState: Equatable {
        case waitingForCode
        case searching
        case connecting
        case connected
        /// The link dropped after it had settled. Discovery is running again
        /// underneath the flight, which keeps going until the window expires.
        case reconnecting
        case lost
    }

    static let serviceType = "self-landing"
    static let pairCodeLength = 4
    private static let inviteTimeout: TimeInterval = 20
    /// How long a dropped link keeps trying before the flight is called off.
    /// Peer-to-peer Wi-Fi drops for a few seconds all the time — a notification,
    /// a Wi-Fi scan, another app reaching for the same radio — so treating the
    /// first `notConnected` as the end of the game ends most flights early.
    private static let reconnectWindow: TimeInterval = 45
    /// The pilot invites as soon as it sees the ATC. Both sides advertise and
    /// browse, so the ATC can rescue a pairing where that direction never
    /// lands — but only after a wait long enough that the two cannot normally
    /// be inviting each other at the same moment.
    private static let atcFallbackInviteDelay: Duration = .seconds(6)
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
    /// Counts down while `.reconnecting` so the UI can say how long the flight
    /// has left before it is given up on.
    @Published private(set) var reconnectSecondsRemaining: Int?

    /// Assigning a handler drains whatever arrived before it existed, so the
    /// gap between the link coming up and the game being built costs nothing.
    var onMessage: ((GameMessage) -> Void)? {
        get { messageHandler }
        set {
            messageHandler = newValue
            guard newValue != nil else {
                pendingInbound.removeAll()
                return
            }
            guard !pendingInbound.isEmpty else { return }
            // Next turn of the main loop rather than here: the handler is
            // installed from `GameCoordinator.init`, and handing it a message
            // mid-initialisation would have it mutating an object that is not
            // finished being built.
            Task { @MainActor [weak self] in self?.drainPendingInbound() }
        }
    }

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
    private var fallbackInviteTasks: [MCPeerID: Task<Void, Never>] = [:]
    private var connectConfirmTask: Task<Void, Never>?
    private var reconnectDeadlineTask: Task<Void, Never>?
    private var messageHandler: ((GameMessage) -> Void)?
    /// Messages that landed before anyone was listening. `GameCoordinator` is
    /// built when `.connected` is published — up to `connectConfirmDelay` after
    /// the link actually came up, and the two devices reach that point at
    /// different moments. Whatever the peer said in that gap used to be dropped
    /// on the floor, which is enough to leave the handshake half-finished with
    /// both sides waiting on each other forever.
    private var pendingInbound: [GameMessage] = []
    /// Reliable messages written while no peer was connected. `MCSession.send`
    /// to an empty peer list is a silent no-op, so a link that blips at the
    /// wrong moment used to lose whichever one-shot was in flight.
    private var pendingOutbound: [GameMessage] = []
    private static let maxQueuedMessages = 32

    init(role: Role) {
        self.role = role
        let name = (role == .pilot ? "PILOT-" : "ATC-") + String(format: "%04d", Int.random(in: 0...9999))
        myPeerID = MCPeerID(displayName: name)
        // `.optional` rather than `.required`: nothing here is worth protecting
        // — a pair code and an aircraft position — and requiring encryption
        // makes the handshake fail outright on links that would otherwise work.
        session = MCSession(peer: myPeerID, securityIdentity: nil, encryptionPreference: .optional)
        super.init()
        session.delegate = self
    }

    /// Validates the pair code and starts discovery with it.
    @discardableResult
    func startMatching(withCode rawCode: String) -> Bool {
        let code = Self.normalizedPairCode(rawCode)
        guard code.count == Self.pairCodeLength else { return false }
        guard connectionState == .waitingForCode || connectionState == .searching else { return false }

        stopDiscovery()
        pairCode = code
        discoveryError = nil
        connectionState = .searching
        startDiscovery(code: code)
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
        guard connectionState != .connected,
              connectionState != .connecting,
              connectionState != .reconnecting
        else { return }
        stopDiscovery()
        pairCode = nil
        connectionState = .waitingForCode
    }

    /// Multipeer tears its links down when the app leaves the foreground, and
    /// nothing re-reports the peers on the way back, so returning to the app
    /// has to rebuild discovery by hand.
    func refreshAfterForeground() {
        // The hint sends the player to Settings for Wi-Fi or the local-network
        // permission. Coming back is the one moment the old failure is worth
        // forgetting — the delegates re-report it at once if it still holds.
        discoveryError = nil
        switch connectionState {
        case .searching, .connecting:
            guard session.connectedPeers.isEmpty else { return }
            connectionState = .searching
            rebuildDiscovery()
        case .connected, .reconnecting:
            guard session.connectedPeers.isEmpty else { return }
            beginReconnecting()
        case .waitingForCode, .lost:
            break
        }
    }

    static func randomPairCode() -> String {
        String(format: "%04d", Int.random(in: 0...9999))
    }

    func send(_ message: GameMessage, reliable: Bool) {
        // Unreliable traffic is positional state that the next tick replaces,
        // so dropping it is right. A reliable message is a one-shot the game
        // has no way to reproduce, so it waits for the link instead.
        guard !session.connectedPeers.isEmpty else {
            if reliable { enqueueOutbound(message) }
            return
        }
        guard let data = MessageCodec.encode(message) else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: reliable ? .reliable : .unreliable)
        } catch {
            log.error("send failed: \(error.localizedDescription)")
            if reliable { enqueueOutbound(message) }
        }
    }

    func shutdown() {
        connectConfirmTask?.cancel()
        connectConfirmTask = nil
        clearReconnectCountdown()
        stopDiscovery()
        session.disconnect()
        pendingOutbound.removeAll()
        onMessage = nil
        pairCode = nil
        connectionState = .waitingForCode
    }

    private func drainPendingInbound() {
        guard let handler = messageHandler, !pendingInbound.isEmpty else { return }
        let queued = pendingInbound
        pendingInbound.removeAll()
        log.info("delivering \(queued.count) buffered message(s)")
        queued.forEach(handler)
    }

    private func enqueueInbound(_ message: GameMessage) {
        pendingInbound.append(message)
        if pendingInbound.count > Self.maxQueuedMessages {
            pendingInbound.removeFirst(pendingInbound.count - Self.maxQueuedMessages)
        }
    }

    private func enqueueOutbound(_ message: GameMessage) {
        pendingOutbound.append(message)
        if pendingOutbound.count > Self.maxQueuedMessages {
            pendingOutbound.removeFirst(pendingOutbound.count - Self.maxQueuedMessages)
        }
    }

    /// Called once the link is confirmed, in the order the messages were
    /// written. `send` re-queues anything that still cannot go out.
    private func flushPendingOutbound() {
        guard !pendingOutbound.isEmpty, !session.connectedPeers.isEmpty else { return }
        let queued = pendingOutbound
        pendingOutbound.removeAll()
        log.info("flushing \(queued.count) queued message(s)")
        queued.forEach { send($0, reliable: true) }
    }

    static func normalizedPairCode(_ raw: String) -> String {
        String(raw.filter(\.isNumber).prefix(pairCodeLength))
    }

    static func isValidPairCode(_ raw: String) -> Bool {
        normalizedPairCode(raw).count == pairCodeLength
    }

    /// Both roles advertise *and* browse. Which of the two directions a given
    /// pair of devices manages to carry is not something either side can know
    /// in advance, so running only one of them halves the chance of ever
    /// meeting.
    private func startDiscovery(code: String) {
        let adv = MCNearbyServiceAdvertiser(
            peer: myPeerID,
            discoveryInfo: [
                "role": role.rawValue,
                "code": code,
            ],
            serviceType: Self.serviceType
        )
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv

        let br = MCNearbyServiceBrowser(peer: myPeerID, serviceType: Self.serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br

        log.info("discovery up as \(self.myPeerID.displayName) role=\(self.role.rawValue) code=\(code)")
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
        fallbackInviteTasks.values.forEach { $0.cancel() }
        fallbackInviteTasks.removeAll()
    }

    /// Rebuilds discovery from scratch. Restarting an advertiser/browser that
    /// was never stopped is a no-op, and a browser will not re-report a peer it
    /// still considers found — so after a failed handshake the pilot would sit
    /// on "searching" forever without a full teardown.
    private func rebuildDiscovery() {
        guard let code = pairCode else {
            connectionState = .waitingForCode
            return
        }
        stopDiscovery()
        log.info("rebuilding discovery for code=\(code)")
        startDiscovery(code: code)
    }

    // MARK: - Reconnection

    /// A link that drops after it settled is almost always a transient radio
    /// blip, so the session object is kept and discovery restarted underneath
    /// the flight. The game is only called off once the window runs out.
    private func beginReconnecting() {
        guard pairCode != nil else {
            connectionState = .waitingForCode
            return
        }
        if connectionState != .reconnecting {
            log.info("link dropped, reconnecting for \(Int(Self.reconnectWindow))s")
            connectionState = .reconnecting
            startReconnectCountdown()
        }
        rebuildDiscovery()
    }

    private func startReconnectCountdown() {
        reconnectDeadlineTask?.cancel()
        let deadline = Date().addingTimeInterval(Self.reconnectWindow)
        reconnectSecondsRemaining = Int(Self.reconnectWindow)
        reconnectDeadlineTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.connectionState == .reconnecting else { return }
                let remaining = Int(deadline.timeIntervalSinceNow.rounded(.up))
                if remaining <= 0 {
                    self.giveUpReconnecting()
                    return
                }
                self.reconnectSecondsRemaining = remaining
            }
        }
    }

    private func clearReconnectCountdown() {
        reconnectDeadlineTask?.cancel()
        reconnectDeadlineTask = nil
        reconnectSecondsRemaining = nil
    }

    private func giveUpReconnecting() {
        log.info("reconnect window expired")
        clearReconnectCountdown()
        stopDiscovery()
        connectionState = .lost
    }

    // MARK: - Peer state

    private func handlePeerStateChange(_ peerState: MCSessionState, peer: MCPeerID) {
        log.info("peer \(peer.displayName) state \(peerState.rawValue)")
        switch peerState {
        case .connecting:
            if connectionState != .connected, connectionState != .reconnecting {
                connectionState = .connecting
            }
        case .connected:
            cancelInviteExpiry(for: peer)
            cancelFallbackInvite(for: peer)
            // Keep the advertiser/browser objects: the link is not confirmed yet.
            stopDiscovery(releasing: false)
            connectConfirmTask?.cancel()
            connectConfirmTask = Task { [weak self] in
                try? await Task.sleep(for: Self.connectConfirmDelay)
                guard !Task.isCancelled, let self, !self.session.connectedPeers.isEmpty else { return }
                self.clearReconnectCountdown()
                self.connectionState = .connected
                self.flushPendingOutbound()
            }
        case .notConnected:
            cancelInviteExpiry(for: peer)
            cancelFallbackInvite(for: peer)
            invitedPeers.remove(peer)
            connectConfirmTask?.cancel()
            connectConfirmTask = nil
            // Another peer is still on the link — nothing to recover from.
            guard session.connectedPeers.isEmpty else { return }
            switch connectionState {
            case .connected, .reconnecting:
                beginReconnecting()
            default:
                if pairCode != nil {
                    // Invitation failed, or the link dropped before it settled;
                    // keep looking with the same code.
                    connectionState = .searching
                    rebuildDiscovery()
                } else {
                    connectionState = .waitingForCode
                }
            }
        @unknown default:
            break
        }
    }

    // MARK: - Invitations

    private func invite(_ peer: MCPeerID) {
        guard let browser, let context = inviteContextData() else { return }
        log.info("inviting \(peer.displayName) code=\(self.pairCode ?? "?")")
        if connectionState != .reconnecting {
            connectionState = .connecting
        }
        invitedPeers.insert(peer)
        scheduleInviteExpiry(for: peer)
        browser.invitePeer(peer, to: session, withContext: context, timeout: Self.inviteTimeout)
    }

    /// The pilot is the side that invites. When that never completes — its
    /// invitation may not be reaching this device at all — the ATC takes over
    /// rather than leaving the two staring at each other.
    private func scheduleFallbackInvite(for peer: MCPeerID) {
        guard fallbackInviteTasks[peer] == nil else { return }
        fallbackInviteTasks[peer] = Task { [weak self] in
            try? await Task.sleep(for: Self.atcFallbackInviteDelay)
            guard !Task.isCancelled, let self else { return }
            self.fallbackInviteTasks[peer] = nil
            guard self.session.connectedPeers.isEmpty,
                  self.invitedPeers.isEmpty,
                  self.connectionState == .searching || self.connectionState == .reconnecting
            else { return }
            log.info("no invitation from \(peer.displayName), inviting it instead")
            self.invite(peer)
        }
    }

    private func cancelFallbackInvite(for peer: MCPeerID) {
        fallbackInviteTasks[peer]?.cancel()
        fallbackInviteTasks[peer] = nil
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
            if self.connectionState != .reconnecting {
                self.connectionState = .searching
            }
            self.rebuildDiscovery()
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
        return "\(role.rawValue)|\(code)".data(using: .utf8)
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
            if let handler = self.messageHandler {
                handler(message)
            } else {
                self.enqueueInbound(message)
            }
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
            // Both sides can end up inviting in the same instant. Accepting the
            // peer we just invited collapses that into one session; refusing it
            // would make the other side drop us and start over.
            let accept =
                parsed?.role == self.role.opposite.rawValue
                && parsed?.code == self.pairCode
                && self.session.connectedPeers.isEmpty
            if accept {
                self.cancelFallbackInvite(for: peerID)
            }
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
                let code = self.pairCode,
                info?["role"] == self.role.opposite.rawValue,
                info?["code"] == code,
                self.session.connectedPeers.isEmpty,
                // Multiple interfaces (Wi-Fi and AWDL) re-report the same peer.
                // Inviting it again would make the other side drop the link it
                // is already negotiating with us.
                !self.invitedPeers.contains(peerID)
            else { return }

            log.info("found \(peerID.displayName) code=\(code)")
            if self.role == .pilot {
                self.invite(peerID)
            } else {
                self.scheduleFallbackInvite(for: peerID)
            }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            // Without this the peer stays in `invitedPeers` and `foundPeer`
            // ignores it for the whole invitation timeout when it comes back.
            self.cancelFallbackInvite(for: peerID)
            guard self.invitedPeers.remove(peerID) != nil else { return }
            self.cancelInviteExpiry(for: peerID)
            log.info("lost \(peerID.displayName) before it connected")
        }
    }

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        didNotStartBrowsingForPeers error: Error
    ) {
        Task { @MainActor in self.handleDiscoveryFailure(error) }
    }
}
