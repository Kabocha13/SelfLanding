import Foundation

/// In-process paired transports for single-device demo / simulator testing.
@MainActor
final class LocalLoopbackHub {
    private weak var a: LocalLoopbackTransport?
    private weak var b: LocalLoopbackTransport?

    func attach(_ transport: LocalLoopbackTransport) {
        if a == nil {
            a = transport
        } else {
            b = transport
        }
    }

    func forward(_ message: GameMessage, from sender: LocalLoopbackTransport) {
        let peer = sender === a ? b : a
        peer?.deliver(message)
    }
}

@MainActor
final class LocalLoopbackTransport: GameTransport {
    var onMessage: ((GameMessage) -> Void)?
    private let hub: LocalLoopbackHub
    private var closed = false

    init(hub: LocalLoopbackHub) {
        self.hub = hub
        hub.attach(self)
    }

    func send(_ message: GameMessage, reliable: Bool) {
        guard !closed else { return }
        // Mimic network latency so UI reacts like real Multipeer
        let delay = reliable ? 0.05 : 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.closed else { return }
            self.hub.forward(message, from: self)
        }
    }

    func deliver(_ message: GameMessage) {
        guard !closed else { return }
        onMessage?(message)
    }

    func shutdown() {
        closed = true
        onMessage = nil
    }
}
