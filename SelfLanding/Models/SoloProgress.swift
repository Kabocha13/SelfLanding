import Foundation

/// Solo level clears, kept in UserDefaults. 鬼 opens once the other three are done.
enum SoloProgress {
    static let clearedKey = "soloClearedDifficulties"

    static let oniRequirement: [Difficulty] = [.easy, .normal, .hard]

    static func parse(_ raw: String) -> Set<Difficulty> {
        Set(raw.split(separator: ",").compactMap { Difficulty(rawValue: String($0)) })
    }

    static func cleared() -> Set<Difficulty> {
        parse(UserDefaults.standard.string(forKey: clearedKey) ?? "")
    }

    static func markCleared(_ difficulty: Difficulty) {
        var set = cleared()
        guard !set.contains(difficulty) else { return }
        set.insert(difficulty)
        let raw = set.map(\.rawValue).sorted().joined(separator: ",")
        UserDefaults.standard.set(raw, forKey: clearedKey)
    }

    static func isUnlocked(_ difficulty: Difficulty, cleared: Set<Difficulty>) -> Bool {
        guard difficulty == .oni else { return true }
        return cleared.isSuperset(of: oniRequirement)
    }

    /// Levels still needed before 鬼 opens.
    static func remainingForOni(cleared: Set<Difficulty>) -> [Difficulty] {
        oniRequirement.filter { !cleared.contains($0) }
    }
}
