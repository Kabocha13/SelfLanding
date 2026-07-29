import Foundation

@MainActor
protocol GameTransport: AnyObject {
    var onMessage: ((GameMessage) -> Void)? { get set }
    func send(_ message: GameMessage, reliable: Bool)
    func shutdown()
}

extension GameTransport {
    func send(_ message: GameMessage) {
        send(message, reliable: true)
    }
}

enum MessageCodec {
    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()

    static func encode(_ message: GameMessage) -> Data? {
        try? encoder.encode(message)
    }

    static func decode(_ data: Data) -> GameMessage? {
        try? decoder.decode(GameMessage.self, from: data)
    }
}
