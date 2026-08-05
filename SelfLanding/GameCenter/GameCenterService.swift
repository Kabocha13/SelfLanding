import Foundation
import GameKit
import UIKit
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "rank")

/// Solo score ranking, one Game Center leaderboard per calendar month.
///
/// The game is built to be played offline, so nothing here is on the critical
/// path of a flight: the season best is kept on the device and pushed to Game
/// Center whenever it can be, which may be days and a season rollover later. A
/// player with Game Center switched off still gets a season best to beat.
@MainActor
final class GameCenterService: ObservableObject {
    static let shared = GameCenterService()

    struct Submission: Equatable {
        let season: Season
        let score: Int
        let seasonBest: Int
        let isNewRecord: Bool
    }

    @Published private(set) var season = Season.current()
    @Published private(set) var isAuthenticated = false
    /// A lookup came back with no board for this season: it has not been created
    /// in App Store Connect yet. Assumed fine until proven otherwise, so a phone
    /// that has never been online does not report a problem it cannot know about.
    /// The flight still scores either way — it just cannot rank yet.
    @Published private(set) var boardMissing = false
    /// Best solo score this season on this device.
    @Published private(set) var seasonBest: Int?
    /// Standing on the season board, once it has been read back.
    @Published private(set) var seasonRank: Int?
    @Published private(set) var seasonPlayerCount: Int?
    /// This season holds scores from more than one version of the score formula —
    /// a balance change went out mid-month instead of at the rollover.
    @Published private(set) var rulesChangedMidSeason = false
    /// This season's best has not been accepted by Game Center yet.
    @Published private(set) var hasPendingSubmission = false

    private var didStartAuthentication = false
    /// Handed over by the authenticate handler when the player is signed out.
    /// Held rather than presented: a sign-in sheet on top of a cold launch is a
    /// poor first impression, so it waits until they ask for the ranking.
    private var signInViewController: UIViewController?

    private init() {
        loadSeasonState()
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshSeasonIfNeeded()
                await self.flushPending()
            }
        }
    }

    // MARK: - Authentication

    /// Safe to call more than once; only the first call installs the handler.
    func start() {
        guard !didStartAuthentication else { return }
        didStartAuthentication = true
        GKLocalPlayer.local.authenticateHandler = { [weak self] viewController, error in
            Task { @MainActor in
                guard let self else { return }
                self.signInViewController = viewController
                self.isAuthenticated = GKLocalPlayer.local.isAuthenticated
                if let error {
                    log.info("game center unavailable: \(error.localizedDescription)")
                }
                guard self.isAuthenticated else { return }
                log.info("game center signed in")
                await self.flushPending()
                await self.refreshStanding()
            }
        }
    }

    /// True if the standard Game Center sign-in could be put on screen.
    @discardableResult
    func presentSignIn() -> Bool {
        guard let signInViewController, let host = Self.topViewController() else { return false }
        self.signInViewController = nil
        host.present(signInViewController, animated: true)
        return true
    }

    // MARK: - Submitting

    /// Records a finished solo flight. The returned value is resolved from the
    /// device's own history, so the result screen can say "新記録" without
    /// waiting on the network.
    @discardableResult
    func submit(score: Int, difficulty: Difficulty) -> Submission {
        refreshSeasonIfNeeded()
        noteRulesVersion()

        let isNewRecord = score > (seasonBest ?? Int.min)
        if isNewRecord {
            seasonBest = score
            defaults.set(score, forKey: Self.bestKey(season))
            markPending(season)
        }

        log.info("solo score \(score) season=\(self.season.id) level=\(difficulty.rawValue) record=\(isNewRecord)")
        Task { await flushPending() }

        return Submission(
            season: season,
            score: score,
            seasonBest: seasonBest ?? score,
            isNewRecord: isNewRecord
        )
    }

    /// Pushes each season's best, not individual flights — Game Center keeps the
    /// best anyway, and this is what lets a week of offline play settle in one
    /// go. Past seasons stay in the queue: a leaderboard still accepts scores
    /// after its month is over, and refusing to send one would quietly punish
    /// exactly the offline play this game is designed for.
    private func flushPending() async {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        isAuthenticated = true

        for id in pendingSeasonIDs {
            guard let pending = Season(id: id) else {
                clearPending(id)
                continue
            }
            guard let best = defaults.object(forKey: Self.bestKey(pending)) as? Int else {
                clearPending(id)
                continue
            }
            do {
                try await GKLeaderboard.submitScore(
                    best,
                    // Stamped on the entry so a season can be audited later for
                    // which version of the score formula produced it.
                    context: SoloScoreRules.version,
                    player: GKLocalPlayer.local,
                    leaderboardIDs: [pending.leaderboardID]
                )
                clearPending(id)
                if pending == season { boardMissing = false }
                log.info("submitted \(best) to \(pending.leaderboardID)")
            } catch {
                // Left queued on purpose — the next foreground retries it.
                log.error("submit failed season=\(id): \(error.localizedDescription)")
            }
        }

        if !hasPendingSubmission {
            await refreshStanding()
        }
    }

    // MARK: - Reading back

    private func refreshStanding() async {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        do {
            let boards = try await GKLeaderboard.loadLeaderboards(IDs: [season.leaderboardID])
            guard let board = boards.first else {
                boardMissing = true
                log.error("no leaderboard \(self.season.leaderboardID) — create it in App Store Connect")
                return
            }
            boardMissing = false
            let (local, _, total) = try await board.loadEntries(
                for: .global,
                timeScope: .allTime,
                range: NSRange(location: 1, length: 1)
            )
            seasonPlayerCount = total
            guard let local else {
                seasonRank = nil
                return
            }
            seasonRank = local.rank
            // Game Center wins once it has an entry: it also carries scores the
            // player set on their other devices.
            if local.score > (seasonBest ?? Int.min) {
                seasonBest = local.score
                defaults.set(local.score, forKey: Self.bestKey(season))
            }
        } catch {
            log.error("standing failed season=\(self.season.id): \(error.localizedDescription)")
        }
    }

    // MARK: - Season state

    /// Rolls over the moment the calendar does — the app is often left open.
    func refreshSeasonIfNeeded() {
        let current = Season.current()
        guard current != season else { return }
        log.info("season rollover \(self.season.id) -> \(current.id)")
        season = current
        loadSeasonState()
        Task { await flushPending() }
    }

    private func loadSeasonState() {
        season = Season.current()
        seasonBest = defaults.object(forKey: Self.bestKey(season)) as? Int
        hasPendingSubmission = pendingSeasonIDs.contains(season.id)
        seasonRank = nil
        seasonPlayerCount = nil
        let recorded = defaults.object(forKey: Self.rulesKey(season)) as? Int
        rulesChangedMidSeason = recorded != nil && recorded != SoloScoreRules.version
    }

    /// The first score of a season fixes the rules it is played under. A later
    /// flight arriving on a different version means a balance change shipped
    /// mid-season instead of at the rollover.
    private func noteRulesVersion() {
        let key = Self.rulesKey(season)
        guard let recorded = defaults.object(forKey: key) as? Int else {
            defaults.set(SoloScoreRules.version, forKey: key)
            return
        }
        guard recorded != SoloScoreRules.version else { return }
        rulesChangedMidSeason = true
        log.error("score rules v\(recorded) -> v\(SoloScoreRules.version) inside season \(self.season.id)")
    }

    // MARK: - Pending queue

    /// Oldest first. Capped so a phone that never goes online does not grow the
    /// queue without end — anything older has no realistic chance of mattering.
    private static let pendingLimit = 12

    private var pendingSeasonIDs: [String] {
        defaults.stringArray(forKey: Self.pendingKey) ?? []
    }

    private func markPending(_ season: Season) {
        var ids = pendingSeasonIDs.filter { $0 != season.id }
        ids.append(season.id)
        defaults.set(Array(ids.suffix(Self.pendingLimit)), forKey: Self.pendingKey)
        hasPendingSubmission = true
    }

    private func clearPending(_ id: String) {
        defaults.set(pendingSeasonIDs.filter { $0 != id }, forKey: Self.pendingKey)
        if id == season.id { hasPendingSubmission = false }
    }

    // MARK: - Storage

    private var defaults: UserDefaults { .standard }

    private static let pendingKey = "seasonPendingSubmissions"
    private static func bestKey(_ season: Season) -> String { "seasonBest.\(season.id)" }
    private static func rulesKey(_ season: Season) -> String { "seasonRules.\(season.id)" }

    // MARK: - Presentation

    static func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else {
            return nil
        }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}
