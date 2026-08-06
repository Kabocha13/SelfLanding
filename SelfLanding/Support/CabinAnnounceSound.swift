import AVFoundation
import Foundation

/// Plays the cabin PA chime when solo announce buttons are pressed.
///
/// Players are preloaded and cycled rather than made one per chime. Replacing a
/// player that is still playing releases it mid-playback, and AVFoundation then
/// delivers the end-of-playback callback to freed memory — a crash in
/// `objc_msgSend` off the main run loop, far from anything in this file.
/// Overlap is the normal case here, not an edge one: the call light chimes and
/// the player answers it a fraction of a second later, and the PA buttons can
/// be pressed back to back.
@MainActor
enum CabinAnnounceSound {
    /// The chime is 0.86s; three covers the call light, its answer, and a PA
    /// press landing on top of both.
    private static let poolSize = 3
    private static var players: [AVAudioPlayer] = []
    private static var nextIndex = 0

    static func playChime() {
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
        guard let url = Bundle.main.url(forResource: "CabinChime", withExtension: "mp3") else {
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
