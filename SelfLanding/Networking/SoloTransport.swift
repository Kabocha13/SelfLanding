import Foundation

/// Single-device transport: echoes READY / RESTART so GameCoordinator can run without ATC.
@MainActor
final class SoloTransport: GameTransport {
    var onMessage: ((GameMessage) -> Void)?
    private var closed = false

    func send(_ message: GameMessage, reliable: Bool) {
        guard !closed else { return }
        switch message {
        case .ready:
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed else { return }
                self.onMessage?(.ready)
            }
        case .restart(let seed, let difficulty):
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed else { return }
                self.onMessage?(.restart(seed: seed, difficulty: difficulty))
            }
        default:
            break
        }
    }

    func shutdown() {
        closed = true
        onMessage = nil
    }
}
