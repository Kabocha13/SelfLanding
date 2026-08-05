import AVFoundation
import Foundation

/// Continuous cabin/engine bed during `.playing`.
/// Uses two players with a soft crossfade so the baked fade-out / seek gap is hidden.
@MainActor
enum FlightAmbientSound {
    private static var players: [AVAudioPlayer] = []
    private static var activeIndex = 0
    private static var loopTimer: Timer?
    private static var crossfadeRemaining: TimeInterval = 0
    private static var throttle: Double = 0.57
    private static var paused = false

    /// Skip the end of the file where a fade-out may be baked in.
    private static let fadeTailSeconds: TimeInterval = 3.2
    private static let loopStartSeconds: TimeInterval = 0.35
    private static let crossfadeSeconds: TimeInterval = 0.85
    /// Idle floor — the engines are never silent.
    private static let baseVolume: Float = 0.16
    private static let throttleVolumeBoost: Float = 0.74
    /// >1 leans the ramp toward the top of the range, so the cruise setting
    /// still sits near the old level while the extremes pull far apart.
    private static let throttleVolumeCurve: Float = 1.7

    static func start() {
        stop()
        guard let url = Bundle.main.url(forResource: "FlightAmbient", withExtension: "mp3") else {
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            var loaded: [AVAudioPlayer] = []
            for _ in 0..<2 {
                let player = try AVAudioPlayer(contentsOf: url)
                player.numberOfLoops = 0
                player.volume = 0
                player.prepareToPlay()
                loaded.append(player)
            }
            players = loaded
            activeIndex = 0
            crossfadeRemaining = 0
            paused = false

            let first = players[0]
            first.currentTime = loopStartSeconds
            first.volume = targetVolume()
            first.play()
            startLoopWatch()
        } catch {
            // Ambient audio is optional.
        }
    }

    static func updateThrottle(_ value: Double) {
        throttle = clamp(value, 0, 1)
        guard !paused, crossfadeRemaining <= 0, !players.isEmpty else { return }
        players[activeIndex].volume = targetVolume()
    }

    static func pause() {
        paused = true
        crossfadeRemaining = 0
        for player in players {
            player.pause()
        }
    }

    static func resume() {
        guard paused else { return }
        paused = false
        guard !players.isEmpty else { return }
        let current = players[activeIndex]
        current.volume = targetVolume()
        if !current.isPlaying {
            current.play()
        }
    }

    static func stop() {
        loopTimer?.invalidate()
        loopTimer = nil
        crossfadeRemaining = 0
        paused = false
        for player in players {
            player.stop()
        }
        players = []
        activeIndex = 0
    }

    private static func targetVolume() -> Float {
        let t = Float(clamp(throttle, 0, 1))
        return baseVolume + throttleVolumeBoost * pow(t, throttleVolumeCurve)
    }

    private static func startLoopWatch() {
        loopTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { _ in
            Task { @MainActor in
                tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        loopTimer = timer
    }

    private static func tick() {
        guard !paused, players.count == 2 else { return }
        let current = players[activeIndex]
        let other = players[1 - activeIndex]
        let duration = current.duration
        guard duration > fadeTailSeconds + loopStartSeconds + crossfadeSeconds + 1 else { return }

        let loopEnd = duration - fadeTailSeconds
        let crossfadeStart = loopEnd - crossfadeSeconds
        let volume = targetVolume()

        if crossfadeRemaining > 0 {
            let step = 1.0 / 30.0
            crossfadeRemaining = max(0, crossfadeRemaining - step)
            let u = 1 - Float(crossfadeRemaining / crossfadeSeconds)
            current.volume = volume * (1 - u)
            other.volume = volume * u
            if crossfadeRemaining == 0 {
                current.stop()
                current.volume = 0
                activeIndex = 1 - activeIndex
                players[activeIndex].volume = volume
            }
            return
        }

        // Keep playback alive if the decoder hiccups.
        if !current.isPlaying {
            current.currentTime = max(loopStartSeconds, min(current.currentTime, crossfadeStart))
            current.volume = volume
            current.play()
        }

        if current.currentTime >= crossfadeStart {
            other.currentTime = loopStartSeconds
            other.volume = 0
            other.prepareToPlay()
            other.play()
            crossfadeRemaining = crossfadeSeconds
        }
    }
}
