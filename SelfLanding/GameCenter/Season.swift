import Foundation

/// One month of ranking. Scores only ever compete inside a season, which is what
/// makes a balance change safe: ship it in the last days of a month and the
/// running ranking is never rescored under a player's feet.
///
/// Game Center cannot do this on its own. A recurring leaderboard is capped at a
/// fixed 30-day cycle, so it drifts off the calendar within a couple of months —
/// each season is therefore its own plain leaderboard, created ahead of time in
/// App Store Connect and addressed by ID. Rollover needs no code change: the ID
/// is derived from the date.
struct Season: Equatable, Identifiable, Comparable {
    let year: Int
    let month: Int

    /// Every player changes season at the same instant, wherever they are. A
    /// device-local calendar would split the hours either side of a month change
    /// across two boards depending on where the phone happens to be.
    static let timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Season.timeZone
        return calendar
    }()

    /// Leaderboard IDs are `<prefix>.<season id>` — see README for the App Store
    /// Connect setup. Changing this orphans every board already created.
    static let leaderboardPrefix = "com.shimoda.SelfLanding.solo.season"

    /// `2026-08`. Sorts chronologically as a string. Also the suffix on every
    /// UserDefaults key for this season, so changing the format resets a
    /// player's stored bests — it is not just a display string.
    var id: String { String(format: "%04d-%02d", year, month) }

    var displayName: String { "\(year)年\(month)月" }

    /// `…season.2026_08`. Underscored rather than reusing `id`: Game Center
    /// leaderboard IDs take alphanumerics, underscores and periods only, so the
    /// hyphen is not available here.
    var leaderboardID: String {
        String(format: "%@.%04d_%02d", Season.leaderboardPrefix, year, month)
    }

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    /// Round-trips `id`, so a season can be parked in storage as a plain string.
    init?(id: String) {
        let parts = id.split(separator: "-")
        guard parts.count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              (1...12).contains(month)
        else { return nil }
        self.init(year: year, month: month)
    }

    static func current(_ now: Date = Date()) -> Season {
        let parts = Season.calendar.dateComponents([.year, .month], from: now)
        guard let year = parts.year, let month = parts.month else {
            return Season(year: 1970, month: 1)
        }
        return Season(year: year, month: month)
    }

    var next: Season {
        month == 12 ? Season(year: year + 1, month: 1) : Season(year: year, month: month + 1)
    }

    var startDate: Date {
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = 1
        parts.hour = 0
        parts.minute = 0
        parts.second = 0
        return Season.calendar.date(from: parts) ?? .distantPast
    }

    /// Exclusive — this instant already belongs to `next`.
    var endDate: Date { next.startDate }

    /// Coarse on purpose: the exact second a season ends is never actionable,
    /// and a live-ticking countdown on the lobby would only ask to be animated.
    func remainingText(at now: Date = Date()) -> String {
        let seconds = endDate.timeIntervalSince(now)
        guard seconds > 0 else { return "終了" }
        let days = Int(seconds / 86_400)
        if days >= 1 { return "あと\(days)日" }
        let hours = Int(seconds / 3_600)
        if hours >= 1 { return "あと\(hours)時間" }
        return "まもなく終了"
    }

    static func < (lhs: Season, rhs: Season) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}
