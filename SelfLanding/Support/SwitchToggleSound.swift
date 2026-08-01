import AVFoundation
import Foundation

/// Relay click for the gear / flaps / landing-light switches.
/// Players are preloaded and cycled so a quick second flick doesn't cut the first one off.
@MainActor
enum SwitchToggleSound {
    private static let poolSize = 2
    private static var players: [AVAudioPlayer] = []
    private static var nextIndex = 0

    static func playClick() {
        if players.isEmpty {
            load()
        }
        guard !players.isEmpty else { return }

        let player = players[nextIndex]
        nextIndex = (nextIndex + 1) % players.count
        player.currentTime = 0
        player.play()
    }

    private static func load() {
        guard let url = Bundle.main.url(forResource: "SwitchToggle", withExtension: "mp3") else {
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            players = try (0..<poolSize).map { _ in
                let player = try AVAudioPlayer(contentsOf: url)
                player.prepareToPlay()
                return player
            }
        } catch {
            // Sound is optional feedback; ignore playback failures.
        }
    }
}
