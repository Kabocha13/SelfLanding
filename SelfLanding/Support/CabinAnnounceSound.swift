import AVFoundation
import Foundation

/// Plays the cabin PA chime when solo announce buttons are pressed.
enum CabinAnnounceSound {
    private static var player: AVAudioPlayer?

    static func playChime() {
        guard let url = Bundle.main.url(forResource: "CabinChime", withExtension: "mp3") else {
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let next = try AVAudioPlayer(contentsOf: url)
            next.prepareToPlay()
            player = next
            next.play()
        } catch {
            // Sound is optional feedback; ignore playback failures.
        }
    }
}
