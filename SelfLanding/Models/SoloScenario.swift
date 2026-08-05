import Foundation
import simd

enum ScenarioID: String, Codable, CaseIterable, Equatable {
    case solo
    case tutorial

    var title: String {
        switch self {
        case .solo: return "ソロモード"
        case .tutorial: return "チュートリアル"
        }
    }

    var shortTitle: String {
        switch self {
        case .solo: return "ソロ"
        case .tutorial: return "練習"
        }
    }

    var briefingSummary: String {
        switch self {
        case .solo:
            return "管制なしで、ランダム配置の空港へ自力着陸するソロフライト。"
        case .tutorial:
            return "飛びながら操作を覚える練習フライト。画面の指示どおりに操作する。"
        }
    }

    var hazardNotes: [String] {
        switch self {
        case .solo:
            return [
                "着陸滑走路の向きに最終進入を合わせる必要がある",
                "地図の等高線はハザードの発生しやすさ（雷雲・鳥・強風）",
                "雷雲は移動する / 他機あり",
            ]
        case .tutorial:
            return [
                "天候は穏やか・他機なし・燃料は十分",
                "画面右下のカードに次にやることが出る",
                "光っているパネルが、そのとき使う操作",
            ]
        }
    }
}

struct AirportRef: Equatable {
    let code: String
    let name: String
    let position: SIMD2<Double>
}

struct BirdStrikeZone: Identifiable, Equatable {
    let id: Int
    let center: SIMD2<Double>
    let radiusM: Double
    let minAltFt: Double
    let maxAltFt: Double
}

/// Solo missions built as Mission instances (shared sim / landing rules).
enum SoloScenario {
    /// 日本の有名空港10 + 世界の有名空港10（表示名は日本語）
    private static let airportPool: [(code: String, name: String)] = [
        // Japan
        ("HND", "羽田"),
        ("NRT", "成田"),
        ("KIX", "関西"),
        ("ITM", "伊丹"),
        ("NGO", "中部"),
        ("FUK", "福岡"),
        ("CTS", "新千歳"),
        ("OKA", "那覇"),
        ("HIJ", "広島"),
        ("SDJ", "仙台"),
        // World
        ("LAX", "ロサンゼルス"),
        ("JFK", "ニューヨーク"),
        ("LHR", "ロンドン"),
        ("CDG", "パリ"),
        ("DXB", "ドバイ"),
        ("SIN", "シンガポール"),
        ("HKG", "香港"),
        ("ICN", "仁川"),
        ("SYD", "シドニー"),
        ("FRA", "フランクフルト"),
    ]

    static func makeMission(
        id: ScenarioID,
        seed: UInt64 = Mission.newSeed(),
        difficulty: Difficulty = .normal
    ) -> Mission {
        switch id {
        case .solo:
            return randomSolo(seed: seed, difficulty: difficulty)
        case .tutorial:
            return tutorial(seed: seed)
        }
    }

    /// Per-level knobs for the random solo flight.
    private struct Tuning {
        let stormCount: Int
        let stormRadius: ClosedRange<Double>
        let stormDrift: ClosedRange<Double>
        /// Lateral spread of storm cells around the route.
        let stormScatter: Double
        /// Minimum gap between two cells; tighter levels let them crowd.
        let stormGap: Double
        let trafficCount: Int
        let startDistance: ClosedRange<Double>
        let startAltitude: ClosedRange<Double>
        let fuelEnduranceSec: Double
        let worldRadiusM: Double

        static func of(_ difficulty: Difficulty) -> Tuning {
            switch difficulty {
            case .easy:
                return Tuning(
                    stormCount: 3,
                    stormRadius: 2_400...3_400,
                    stormDrift: 4.0...10.0,
                    stormScatter: 8_000,
                    stormGap: 1_500,
                    trafficCount: 6,
                    startDistance: 22_000...30_000,
                    startAltitude: 4_000...5_500,
                    fuelEnduranceSec: 2_400,
                    worldRadiusM: 40_000
                )
            case .normal:
                return Tuning(
                    stormCount: 5,
                    stormRadius: 2_800...4_200,
                    stormDrift: 6.24...17.16,
                    stormScatter: 9_000,
                    stormGap: 1_200,
                    trafficCount: 10,
                    startDistance: 30_000...42_000,
                    startAltitude: 4_500...6_500,
                    fuelEnduranceSec: 1_800,
                    worldRadiusM: 48_000
                )
            case .hard:
                return Tuning(
                    stormCount: 7,
                    stormRadius: 3_000...4_600,
                    stormDrift: 8.0...20.0,
                    stormScatter: 11_000,
                    stormGap: 900,
                    trafficCount: 14,
                    startDistance: 36_000...48_000,
                    startAltitude: 5_000...7_000,
                    fuelEnduranceSec: 1_500,
                    worldRadiusM: 54_000
                )
            case .oni:
                return Tuning(
                    stormCount: 9,
                    stormRadius: 3_200...5_000,
                    stormDrift: 10.0...24.0,
                    stormScatter: 13_000,
                    stormGap: 600,
                    trafficCount: 18,
                    startDistance: 42_000...54_000,
                    startAltitude: 5_500...7_500,
                    fuelEnduranceSec: 1_200,
                    worldRadiusM: 62_000
                )
            }
        }
    }

    /// Fixed calm layout: no storms, no traffic, no hazards, generous fuel.
    /// Starts off the extended centerline so the player has a real turn to make.
    private static func tutorial(seed: UInt64) -> Mission {
        let arrPos = SIMD2<Double>(0, 0)
        let arrHeading = 90.0
        let arrival = Runway(threshold: arrPos, headingDeg: arrHeading, lengthM: 3_000)

        // 13 km out, approaching from the north-west, nose 40° off the airport.
        let startPos = arrPos + Geo.headingVector(315) * 13_000
        let startHeading = Geo.normalizeDeg(Geo.bearing(from: startPos, to: arrPos) + 40)
            .rounded(toMultiple: 5)

        return Mission(
            seed: seed,
            difficulty: .easy,
            callsign: "TRN001",
            runway: arrival,
            mountains: [],
            storms: [],
            traffic: [],
            startPosition: startPos,
            startHeadingDeg: startHeading,
            // Low enough that the descent step is a short hold on the yoke,
            // not a minute of pushing — it still has to cross 1,200 ft.
            startAltitudeFt: 2_200,
            startSpeedKt: 220,
            worldRadiusM: 30_000,
            startFuelPct: 100,
            minEnrouteAltitudeFt: 0,
            approachSafeRadiusM: 30_000,
            scenarioID: .tutorial,
            departureRunway: nil,
            departureAirport: nil,
            arrivalAirport: AirportRef(code: "HND", name: "羽田", position: arrPos),
            requiresLandingClearance: false,
            startOnGround: false,
            birdStrikeZones: [],
            fuelEnduranceSec: 5_400,
            isPractice: true
        )
    }

    /// Mid-range airborne start → randomly placed arrival with misaligned runway.
    private static func randomSolo(seed: UInt64, difficulty: Difficulty) -> Mission {
        var rng = SeededRNG(seed: seed)

        let tuning = Tuning.of(difficulty)
        let world = tuning.worldRadiusM
        let arrPos = SIMD2(
            rng.double(in: -12_000...12_000),
            rng.double(in: -12_000...12_000)
        )
        let arrHeading = Double(rng.int(in: 0...35)) * 10

        // Start well out, but never on the final approach axis.
        let startDistance = rng.double(in: tuning.startDistance)
        var startBearing = rng.double(in: 0...360)
        // Keep start off the extended centerline (±35° of approach / reciprocal).
        for _ in 0..<12 {
            let alignedToFinal = abs(Geo.angleDiff(startBearing, arrHeading + 180)) < 35
                || abs(Geo.angleDiff(startBearing, arrHeading)) < 35
            if !alignedToFinal { break }
            startBearing = rng.double(in: 0...360)
        }
        let startPos = arrPos + Geo.headingVector(startBearing) * startDistance

        // Roughly face the airport, with error — still must turn onto final.
        let toAirport = Geo.bearing(from: startPos, to: arrPos)
        let startHeading = Geo.normalizeDeg(toAirport + rng.double(in: -25...25)).rounded(toMultiple: 5)
        let startAlt = rng.double(in: tuning.startAltitude).rounded(toMultiple: 100)

        let arrival = Runway(threshold: arrPos, headingDeg: arrHeading, lengthM: 3_000)

        let arrInfo = airportPool[rng.int(in: 0...airportPool.count - 1)]

        // No mountains in solo — hazards are shown as likelihood contours instead.
        let mountains: [Mountain] = []

        let midpoint = (startPos + arrPos) / 2
        let finalApproachPoint = arrPos - arrival.direction * 10_000
        var storms: [Storm] = []
        var attempts = 0
        while storms.count < tuning.stormCount && attempts < 40 * tuning.stormCount {
            attempts += 1
            // Bias toward the route corridor, with enough scatter to block shortcuts.
            let along = rng.double(in: 0.15...0.85)
            let base = startPos + (arrPos - startPos) * along
            let c = base + SIMD2(
                rng.double(in: -tuning.stormScatter...tuning.stormScatter),
                rng.double(in: -tuning.stormScatter...tuning.stormScatter)
            )
            let radius = rng.double(in: tuning.stormRadius)
            guard Geo.distance(c, arrPos) > 5_500 + radius,
                  Geo.distance(c, startPos) > 4_500 + radius
            else { continue }
            if storms.contains(where: {
                Geo.distance($0.center0, c) < $0.radiusM + radius + tuning.stormGap
            }) {
                continue
            }
            storms.append(Storm(
                id: storms.count,
                center0: c,
                driftMps: Geo.headingVector(rng.double(in: 0...360)) * rng.double(in: tuning.stormDrift),
                radiusM: radius
            ))
        }
        if storms.count < 3 {
            // Guaranteed cells along the mid-route if RNG was unlucky.
            let fallbacks: [SIMD2<Double>] = [
                midpoint,
                midpoint + SIMD2(5_000, -4_000),
                finalApproachPoint + SIMD2(-3_500, 4_500),
            ]
            for base in fallbacks where storms.count < 3 {
                let c = base + SIMD2(rng.double(in: -1_500...1_500), rng.double(in: -1_500...1_500))
                storms.append(Storm(
                    id: storms.count,
                    center0: c,
                    driftMps: Geo.headingVector(rng.double(in: 0...360)) * rng.double(in: 7.02...15.6),
                    radiusM: 3_200
                ))
            }
        }

        let prefixes = ["NH", "JL", "MM", "GK", "SQ", "CX"]
        var traffic: [TrafficPlan] = []
        let hotspots: [SIMD2<Double>] = [
            startPos + Geo.headingVector(startHeading) * 8_000,
            midpoint,
            finalApproachPoint,
            arrPos + Geo.headingVector(arrHeading + 90) * 7_000,
        ]
        for i in 0..<tuning.trafficCount {
            let target = hotspots[i % hotspots.count]
                + SIMD2(rng.double(in: -4_000...4_000), rng.double(in: -4_000...4_000))
            let entryBearing = rng.double(in: 0...360)
            let entryPos = target + Geo.headingVector(entryBearing) * rng.double(in: 22_000...38_000)
            let speedKt = rng.double(in: 200...260).rounded(toMultiple: 10)
            let heading = Geo.bearing(from: entryPos, to: target)
            let velocity = Geo.headingVector(heading) * (speedKt * Geo.ktToMps)
            let altitude = Double(rng.int(in: 3...8)) * 1000
            let entryTime = i < 3 ? 0.0 : rng.double(in: 20...380)
            traffic.append(TrafficPlan(
                callsign: prefixes[rng.int(in: 0...prefixes.count - 1)] + String(rng.int(in: 10...99)),
                entryTime: entryTime,
                entryPos: entryPos,
                velocityMps: velocity,
                altitudeFt: altitude,
                speedKt: speedKt,
                headingDeg: heading,
                lifetime: 90_000 / (speedKt * Geo.ktToMps)
            ))
        }

        return Mission(
            seed: seed,
            difficulty: difficulty,
            callsign: "RC" + String(rng.int(in: 100...899)),
            runway: arrival,
            mountains: mountains,
            storms: storms,
            traffic: traffic,
            startPosition: startPos,
            startHeadingDeg: startHeading,
            startAltitudeFt: startAlt,
            startSpeedKt: 220,
            worldRadiusM: world,
            startFuelPct: 100,
            minEnrouteAltitudeFt: 2_400,
            approachSafeRadiusM: 12_000,
            scenarioID: .solo,
            departureRunway: nil,
            departureAirport: nil,
            arrivalAirport: AirportRef(code: arrInfo.code, name: arrInfo.name, position: arrPos),
            requiresLandingClearance: false,
            startOnGround: false,
            birdStrikeZones: [],
            fuelEnduranceSec: tuning.fuelEnduranceSec
        )
    }
}
