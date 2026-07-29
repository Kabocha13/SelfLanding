import Foundation
import simd

enum Role: String, Codable, Equatable {
    case pilot
    case atc

    var displayName: String {
        switch self {
        case .pilot: return "パイロット"
        case .atc: return "管制官"
        }
    }

    var opposite: Role { self == .pilot ? .atc : .pilot }
}

enum Difficulty: String, Codable, CaseIterable, Equatable {
    case easy
    case normal
    case hard
    /// Solo-only tier for players who have cleared the other three.
    case oni

    /// 鬼 is a solo reward tier — co-op keeps three levels.
    static var coopCases: [Difficulty] { [.easy, .normal, .hard] }
    static var soloCases: [Difficulty] { allCases }

    var displayName: String {
        switch self {
        case .easy: return "かんたん"
        case .normal: return "ふつう"
        case .hard: return "むずかしい"
        case .oni: return "鬼"
        }
    }

    var summary: String {
        switch self {
        case .easy: return "他機・雷雲が少なく、着陸しやすい"
        case .normal: return "標準的な混雑と天候"
        case .hard: return "他機・雷雲が多く、着陸が難しい"
        case .oni: return "全クリした人向け。逃げ場がない"
        }
    }

    var soloSummary: String {
        switch self {
        case .easy: return "空港が近く、雷雲も他機も少ない。燃料に余裕あり"
        case .normal: return "標準。雷雲5・他機10、燃料は30分ぶん"
        case .hard: return "遠い空港、雷雲7・他機14。鳥と強風も増える"
        case .oni: return "雷雲9・他機18。燃料は20分ぶんしかない"
        }
    }
}

struct WarningFlags: OptionSet, Codable, Equatable {
    let rawValue: Int
    static let traffic = WarningFlags(rawValue: 1 << 0)
    static let terrain = WarningFlags(rawValue: 1 << 1)
    static let storm = WarningFlags(rawValue: 1 << 2)
    static let fuel = WarningFlags(rawValue: 1 << 3)
    static let altitude = WarningFlags(rawValue: 1 << 4)
    static let gearSpeed = WarningFlags(rawValue: 1 << 5)
    static let turbulence = WarningFlags(rawValue: 1 << 6)
    static let birdStrike = WarningFlags(rawValue: 1 << 7)
    static let windShear = WarningFlags(rawValue: 1 << 8)
    static let damage = WarningFlags(rawValue: 1 << 9)
}

/// Pilot device -> ATC device, ~10Hz. Sim time included so the ATC device can
/// deterministically compute traffic and storm positions without syncing clocks.
struct AircraftSnapshot: Codable, Equatable {
    var simTime: Double
    var x: Double
    var y: Double
    var altitudeFt: Double
    var headingDeg: Double
    var speedKt: Double
    var verticalSpeedFpm: Double
    var warnings: WarningFlags
    /// Idle-event storm displacement (meters), parallel to mission.storms
    var stormOffsetX: [Double] = []
    var stormOffsetY: [Double] = []

    var position: SIMD2<Double> { SIMD2(x, y) }

    func stormOffset(at index: Int) -> SIMD2<Double> {
        guard index < stormOffsetX.count, index < stormOffsetY.count else { return .zero }
        return SIMD2(stormOffsetX[index], stormOffsetY[index])
    }
}

enum InstructionKind: String, Codable, CaseIterable {
    case heading
    case altitude
    case speed
    case clearedToLand

    /// Flight directives shown in the pilot instruction inbox.
    static var flightDirectives: [InstructionKind] { [.heading, .altitude, .speed] }

    var isFlightDirective: Bool {
        self != .clearedToLand
    }

    var label: String {
        switch self {
        case .heading: return "針路"
        case .altitude: return "高度"
        case .speed: return "速度"
        case .clearedToLand: return "着陸許可"
        }
    }
}

struct Instruction: Codable, Equatable, Identifiable {
    let id: UUID
    let kind: InstructionKind
    let value: Int

    init(kind: InstructionKind, value: Int) {
        self.id = UUID()
        self.kind = kind
        self.value = value
    }

    /// Full text shown on the pilot's datalink inbox
    var text: String {
        switch kind {
        case .heading: return "針路 \(headingLabel(Double(value)))° にせよ"
        case .altitude: return "高度 \(value) ft にせよ"
        case .speed: return "速度 \(value) kt にせよ"
        case .clearedToLand: return "着陸を許可する"
        }
    }

    /// Compact text for the ATC log
    var shortText: String {
        switch kind {
        case .heading: return "針路 \(headingLabel(Double(value)))°"
        case .altitude: return "高度 \(value) ft"
        case .speed: return "速度 \(value) kt"
        case .clearedToLand: return "着陸許可"
        }
    }
}

enum PilotResponse: String, Codable {
    case wilco
    case unable

    var label: String { self == .wilco ? "了解" : "指示を拒否" }
}

enum CrashReason: String, Codable {
    case midair
    case terrain
    case fuel
    case unsafeAltitude
    case ground
    case gearUp
    case flaps
    case retired

    var title: String {
        switch self {
        case .midair: return "空中衝突"
        case .terrain: return "山岳に衝突"
        case .fuel: return "燃料切れ"
        case .unsafeAltitude: return "最低高度未満"
        case .ground: return "地表に衝突"
        case .gearUp: return "車輪未出"
        case .flaps: return "フラップ未設定"
        case .retired: return "リタイア"
        }
    }
}

enum GameOutcome: Codable, Equatable {
    case landed
    case crashed(CrashReason)

    var isWin: Bool { self == .landed }

    var title: String {
        switch self {
        case .landed: return "着陸成功"
        case .crashed(let r): return r.title
        }
    }
}

struct GameStats: Codable, Equatable {
    var flightTime: Double = 0
    var fuelRemaining: Double = 0
    var nearMisses: Int = 0
    /// Wider traffic proximity entries (他機接近).
    var trafficApproaches: Int = 0
    var instructionsTotal: Int = 0
    var wilcoCount: Int = 0
    var unableCount: Int = 0
    var compliedCount: Int = 0
    var difficulty: Difficulty = .normal
    /// Reconstructs the same Mission (traffic / storms) for result playback
    var missionSeed: UInt64 = 0
    var scenarioIDRaw: String? = nil
    var callsign: String = ""
    var runwayName: String = ""
    var runwayHeadingDeg: Double = 0
    var runwayX: Double = 0
    var runwayY: Double = 0
    var finalHeadingDeg: Double = 0
    var finalAltitudeFt: Double = 0
    var finalSpeedKt: Double = 0
    var distanceToAirportM: Double = 0
    var birdStrikeCount: Int = 0
    var peakDamagePct: Double = 0
    /// Seconds in storm / turbulence / wind shear.
    var roughAirSec: Double = 0
    var windShearEventCount: Int = 0
    var timeline: [FlightLogEntry] = []
    var trackPath: [TrackPoint] = []
    var mountains: [MapHazard] = []
    var storms: [MapHazard] = []
    /// Sampled storm idle-offsets for result playback
    var stormOffsetSamples: [StormOffsetSample] = []
    /// Cabin announcements (meal / seatbelt / landing call) net points.
    var announcePts: Double = 0

    var scenarioID: ScenarioID? {
        scenarioIDRaw.flatMap(ScenarioID.init(rawValue:))
    }

    var isSolo: Bool { scenarioID != nil }

    var playbackMission: Mission? {
        guard missionSeed != 0 else { return nil }
        if let scenarioID {
            return SoloScenario.makeMission(id: scenarioID, seed: missionSeed, difficulty: difficulty)
        }
        return Mission(seed: missionSeed, difficulty: difficulty)
    }

    func stormOffsets(at t: Double) -> [SIMD2<Double>] {
        guard !stormOffsetSamples.isEmpty else { return [] }
        if t <= stormOffsetSamples[0].t {
            return stormOffsetSamples[0].offsets
        }
        if let last = stormOffsetSamples.last, t >= last.t {
            return last.offsets
        }
        for i in 0..<(stormOffsetSamples.count - 1) {
            let a = stormOffsetSamples[i]
            let b = stormOffsetSamples[i + 1]
            if t >= a.t && t <= b.t {
                let span = max(b.t - a.t, 0.001)
                let u = (t - a.t) / span
                return zip(a.offsets, b.offsets).map { from, to in
                    SIMD2(from.x + (to.x - from.x) * u, from.y + (to.y - from.y) * u)
                }
            }
        }
        return stormOffsetSamples.last?.offsets ?? []
    }

    var unableOrPending: Int {
        max(0, instructionsTotal - wilcoCount - unableCount)
    }

    var complianceRatePct: Int {
        guard instructionsTotal > 0 else { return 0 }
        return Int((Double(wilcoCount) / Double(instructionsTotal) * 100).rounded())
    }

    func stars(outcome: GameOutcome) -> Int {
        guard outcome.isWin else { return 0 }
        var s = 1
        if nearMisses == 0 && trafficApproaches == 0 { s += 1 }
        if fuelRemaining >= 25 { s += 1 }
        return s
    }

    func starBreakdown(outcome: GameOutcome) -> [(label: String, earned: Bool)] {
        [
            ("着陸成功", outcome.isWin),
            ("他機接近なし", outcome.isWin && nearMisses == 0 && trafficApproaches == 0),
            ("残燃料 25%以上", outcome.isWin && fuelRemaining >= 25)
        ]
    }

    /// Solo score 0…10000 from fuel, near misses, time, comfort, traffic approaches, announcements.
    func soloScore(outcome: GameOutcome) -> Int {
        guard isSolo else { return 0 }

        let fuelPts = clamp(fuelRemaining / 100, 0, 1) * 2_000

        let nearMissPts = max(0, 2_000 - Double(nearMisses) * 700)

        // Full at t=0, then fades out (0 by ~16 min).
        let timePts = max(0, 2_000 * (1 - flightTime / 960))

        let discomfort = clamp(
            peakDamagePct / 100 * 0.4
                + min(1, Double(birdStrikeCount) * 0.18)
                + min(1, roughAirSec / 90) * 0.25
                + min(1, Double(windShearEventCount) * 0.12) * 0.17,
            0,
            1
        )
        let comfortPts = (1 - discomfort) * 2_000

        let approachPts = max(0, 2_000 - Double(trafficApproaches) * 350)

        var total = fuelPts + nearMissPts + timePts + comfortPts + approachPts + announcePts
        if !outcome.isWin {
            total *= 0.35
        }
        return Int(clamp(total, 0, 10_000).rounded())
    }

    func soloScoreBreakdown(outcome: GameOutcome) -> [(label: String, points: Int)] {
        guard isSolo else { return [] }
        let fuelPts = Int((clamp(fuelRemaining / 100, 0, 1) * 2_000).rounded())
        let nearMissPts = Int(max(0, 2_000 - Double(nearMisses) * 700).rounded())
        let timePts = Int(max(0, 2_000 * (1 - flightTime / 960)).rounded())
        let discomfort = clamp(
            peakDamagePct / 100 * 0.4
                + min(1, Double(birdStrikeCount) * 0.18)
                + min(1, roughAirSec / 90) * 0.25
                + min(1, Double(windShearEventCount) * 0.12) * 0.17,
            0,
            1
        )
        let comfortPts = Int(((1 - discomfort) * 2_000).rounded())
        let approachPts = Int(max(0, 2_000 - Double(trafficApproaches) * 350).rounded())
        let announce = Int(announcePts.rounded())
        let rows: [(String, Int)] = [
            ("残り燃料", fuelPts),
            ("ニアミス", nearMissPts),
            ("飛行時間", timePts),
            ("乗り心地", comfortPts),
            ("他機接近", approachPts),
            ("アナウンス", announce),
        ]
        if outcome.isWin {
            return rows
        }
        return rows.map { ($0.0, Int((Double($0.1) * 0.35).rounded())) }
    }
}

struct TrackPoint: Codable, Equatable {
    var x: Double
    var y: Double
    /// Sim time when this sample was recorded (seconds)
    var t: Double = 0

    var position: SIMD2<Double> { SIMD2(x, y) }

    init(_ position: SIMD2<Double>, t: Double = 0) {
        x = position.x
        y = position.y
        self.t = t
    }
}

struct StormOffsetSample: Codable, Equatable {
    var t: Double
    var x: [Double]
    var y: [Double]

    var offsets: [SIMD2<Double>] {
        zip(x, y).map { SIMD2($0, $1) }
    }

    init(t: Double, offsets: [SIMD2<Double>]) {
        self.t = t
        self.x = offsets.map(\.x)
        self.y = offsets.map(\.y)
    }
}

struct MapHazard: Codable, Equatable, Identifiable {
    var id: Int
    var x: Double
    var y: Double
    var radiusM: Double

    var position: SIMD2<Double> { SIMD2(x, y) }

    init(id: Int, position: SIMD2<Double>, radiusM: Double) {
        self.id = id
        self.x = position.x
        self.y = position.y
        self.radiusM = radiusM
    }
}

enum FlightLogTone: String, Codable {
    case neutral
    case good
    case warn
    case bad
}

struct FlightLogEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let time: Double
    let title: String
    let detail: String
    let tone: FlightLogTone
    let x: Double?
    let y: Double?

    var position: SIMD2<Double>? {
        guard let x, let y else { return nil }
        return SIMD2(x, y)
    }

    init(
        time: Double,
        title: String,
        detail: String,
        tone: FlightLogTone = .neutral,
        position: SIMD2<Double>? = nil
    ) {
        self.id = UUID()
        self.time = time
        self.title = title
        self.detail = detail
        self.tone = tone
        self.x = position?.x
        self.y = position?.y
    }
}

/// One-shot notifications from the pilot device (edge-triggered events)
enum GameEventWire: Codable, Equatable {
    case nearMiss(total: Int, callsign: String, distanceM: Double, altDiffFt: Double)
    case stormShift
    case turbulence
    case birdStrike
    case windShear
}

enum GameMessage: Codable {
    case difficultyPreference(Difficulty)
    case missionProposal(seed: UInt64, difficulty: Difficulty)
    case ready
    case begin
    case state(AircraftSnapshot)
    case fuelReport(percent: Int)
    case instruction(Instruction)
    case response(id: UUID, response: PilotResponse)
    case event(GameEventWire)
    case gameOver(outcome: GameOutcome, stats: GameStats)
    case restart(seed: UInt64?, difficulty: Difficulty?)
}
