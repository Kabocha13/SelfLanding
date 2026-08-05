import Foundation
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "credits")

/// How many solo flights the player has left.
///
/// Everyone starts with a couple on the house; after that a flight costs one
/// rewarded ad. Credits stockpile without limit, which is the point: the player
/// can bank a few while they have signal and then fly the whole trip in airplane
/// mode, the way the rest of the game already works. Owners of a solo unlock
/// never touch this — `isExempt` short-circuits every path.
@MainActor
final class SoloPlayCredits: ObservableObject {
    static let shared = SoloPlayCredits()

    /// Free flights every player is given once, on first launch.
    static let initialGrant = 2
    /// Flights earned per rewarded ad watched to the end.
    static let creditsPerAd = 1

    @Published private(set) var remaining: Int

    /// Paid out of the ad system entirely. Read live rather than cached: a
    /// purchase or a restore has to take effect without relaunching.
    var isExempt: Bool { Store.shared.unlocksSolo }

    /// Tutorials are never charged — they are how the game teaches itself, and
    /// a player who cannot get through the tutorial never becomes a customer.
    func canStart(scenario: ScenarioID) -> Bool {
        scenario == .tutorial || isExempt || remaining > 0
    }

    /// Called once a solo flight actually begins, not when it is chosen: backing
    /// out of the briefing has to be free.
    func consume(scenario: ScenarioID) {
        guard scenario != .tutorial, !isExempt, remaining > 0 else { return }
        remaining -= 1
        defaults.set(remaining, forKey: Self.creditsKey)
        log.info("solo credit spent, \(self.remaining) left")
    }

    func grantForAd() {
        remaining += Self.creditsPerAd
        defaults.set(remaining, forKey: Self.creditsKey)
        log.info("ad reward granted, \(self.remaining) left")
    }

    private init() {
        let store = UserDefaults.standard
        // The seed flag is what stops a player who has spent both starter
        // flights from being handed two more on the next launch.
        if !store.bool(forKey: Self.seededKey) {
            store.set(true, forKey: Self.seededKey)
            store.set(Self.initialGrant, forKey: Self.creditsKey)
        }
        remaining = store.integer(forKey: Self.creditsKey)
    }

    private var defaults: UserDefaults { .standard }
    private static let creditsKey = "soloPlayCredits"
    private static let seededKey = "soloPlayCreditsSeeded"
}
