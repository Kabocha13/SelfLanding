import Foundation
import simd

/// SplitMix64: deterministic across devices for a given seed
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        Double.random(in: range, using: &self)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }
}

struct Runway {
    let threshold: SIMD2<Double>
    let headingDeg: Double
    let lengthM: Double

    init(threshold: SIMD2<Double>, headingDeg: Double, lengthM: Double = 2800) {
        self.threshold = threshold
        self.headingDeg = headingDeg
        self.lengthM = lengthM
    }

    /// Unit vector of the landing direction
    var direction: SIMD2<Double> { Geo.headingVector(headingDeg) }

    var name: String {
        var n = Int((headingDeg / 10).rounded())
        if n == 0 { n = 36 }
        return String(format: "RWY %02d", n)
    }
}

struct Mountain: Identifiable {
    let id: Int
    let center: SIMD2<Double>
    let radiusM: Double
    let peakFt: Double
}

struct Storm: Identifiable {
    let id: Int
    let center0: SIMD2<Double>
    let driftMps: SIMD2<Double>
    let radiusM: Double

    func center(at t: Double) -> SIMD2<Double> {
        center0 + driftMps * t
    }
}

struct TrafficState: Identifiable {
    let id: String
    let position: SIMD2<Double>
    let altitudeFt: Double
    let headingDeg: Double
    let speedKt: Double
}

struct TrafficPlan {
    let callsign: String
    let entryTime: Double
    let entryPos: SIMD2<Double>
    let velocityMps: SIMD2<Double>
    let altitudeFt: Double
    let speedKt: Double
    let headingDeg: Double
    let lifetime: Double

    func state(at t: Double) -> TrafficState? {
        let dt = t - entryTime
        guard dt >= 0, dt <= lifetime else { return nil }
        return TrafficState(
            id: callsign,
            position: entryPos + velocityMps * dt,
            altitudeFt: altitudeFt,
            headingDeg: headingDeg,
            speedKt: speedKt
        )
    }
}

struct LandingCriteria {
    static let captureRadiusM = 1500.0
    static let maxAltFt = 1200.0
    static let maxSpeedKt = 175.0
    static let headingToleranceDeg = 25.0
}

struct Mission {
    let seed: UInt64
    let difficulty: Difficulty
    let callsign: String
    /// Arrival / landing runway (co-op and solo)
    let runway: Runway
    let mountains: [Mountain]
    let storms: [Storm]
    let traffic: [TrafficPlan]
    let startPosition: SIMD2<Double>
    let startHeadingDeg: Double
    let startAltitudeFt: Double
    let startSpeedKt: Double
    /// Drawing/culling bounds (map is a square of ±worldRadiusM around origin)
    let worldRadiusM: Double
    /// Starting fuel percentage
    let startFuelPct: Double
    /// Outside approachSafeRadiusM from the runway, altitude must stay at or above this
    let minEnrouteAltitudeFt: Double
    /// Within this radius of the runway, descent below minEnrouteAltitudeFt is allowed for landing
    let approachSafeRadiusM: Double

    // Solo / scenario fields (nil / defaults for co-op)
    let scenarioID: ScenarioID?
    let departureRunway: Runway?
    let departureAirport: AirportRef?
    let arrivalAirport: AirportRef?
    let requiresLandingClearance: Bool
    let startOnGround: Bool
    let birdStrikeZones: [BirdStrikeZone]
    /// Seconds to burn 100% fuel at baseline cruise (solo uses longer endurance)
    let fuelEnduranceSec: Double
    /// Tutorial flight: the sim recovers instead of ending the game, so a
    /// mistake never costs the player their progress through the steps.
    let isPractice: Bool

    var isSoloScenario: Bool { scenarioID != nil }

    /// Half-extent the ATC scope has to cover. Co-op start points can sit
    /// farther out than the default range, which left the aircraft off screen
    /// for the opening minute — the scope zooms out to hold it instead.
    var radarRangeM: Double {
        let extents = [
            abs(startPosition.x), abs(startPosition.y),
            abs(runway.threshold.x), abs(runway.threshold.y),
        ]
        return max(28_000, (extents.max() ?? 0) + 2_000)
    }
    /// Calm practice flight: hazards are suppressed so the coaching stays readable.
    var isTutorial: Bool { scenarioID == .tutorial }

    /// Bird strike / wind shear frequency multiplier for solo levels.
    var soloHazardRate: Double {
        switch difficulty {
        case .easy: return 0.5
        case .normal: return 1.0
        case .hard: return 1.5
        case .oni: return 2.2
        }
    }

    /// Co-op random mission
    init(seed: UInt64, difficulty: Difficulty = .normal) {
        self.seed = seed
        self.difficulty = difficulty
        self.scenarioID = nil
        self.departureRunway = nil
        self.departureAirport = nil
        self.arrivalAirport = nil
        self.requiresLandingClearance = true
        self.startOnGround = false
        self.birdStrikeZones = []
        self.fuelEnduranceSec = 540
        self.isPractice = false
        self.startSpeedKt = 220
        self.worldRadiusM = 32_000

        var rng = SeededRNG(seed: seed)

        callsign = "JL" + String(rng.int(in: 100...899))

        let mountainCount: Int
        let stormCount: Int
        let trafficCount: Int
        let startDistanceM: Double
        let altitudeFt: Double
        let minEnroute: Double
        let approachRadius: Double

        switch difficulty {
        case .easy:
            mountainCount = 1
            stormCount = 1
            trafficCount = 3
            startDistanceM = 18_000
            altitudeFt = 4500
            minEnroute = 2200
            approachRadius = 10_000
        case .normal:
            mountainCount = 3
            stormCount = 3
            trafficCount = 8
            startDistanceM = 25_000
            altitudeFt = 6000
            minEnroute = 2500
            approachRadius = 10_000
        case .hard:
            mountainCount = 4
            stormCount = 5
            trafficCount = 12
            startDistanceM = 30_000
            altitudeFt = 7000
            minEnroute = 2800
            approachRadius = 10_000
        case .oni:
            // Solo-only tier; kept sane here so co-op stays playable if it ever reaches this.
            mountainCount = 5
            stormCount = 7
            trafficCount = 16
            startDistanceM = 34_000
            altitudeFt = 7500
            minEnroute = 3000
            approachRadius = 10_000
        }
        startAltitudeFt = altitudeFt
        startFuelPct = 100
        minEnrouteAltitudeFt = minEnroute
        approachSafeRadiusM = approachRadius

        let rwyPos = SIMD2(rng.double(in: -5000...5000), rng.double(in: -5000...5000))
        let rwyHeading = Double(rng.int(in: 0...35)) * 10
        let runway = Runway(threshold: rwyPos, headingDeg: rwyHeading)
        self.runway = runway

        let startBearing = rng.double(in: 0...360)
        let start = rwyPos + Geo.headingVector(startBearing) * startDistanceM
        startPosition = start
        startHeadingDeg = Geo.normalizeDeg(
            Geo.bearing(from: start, to: rwyPos) + rng.double(in: -20...20)
        ).rounded(toMultiple: 5)

        // Approach corridor: 14 km of final, kept clear of mountains
        let approachEnd = rwyPos - runway.direction * 14_000

        var mountains: [Mountain] = []
        var attempts = 0
        while mountains.count < mountainCount && attempts < 80 {
            attempts += 1
            let c = SIMD2(rng.double(in: -20000...20000), rng.double(in: -20000...20000))
            let radius = rng.double(in: 2200...3600)
            let peak = rng.double(in: 3500...7000).rounded(toMultiple: 100)
            guard Geo.distance(c, start) > 9000 + radius,
                  Geo.distance(c, rwyPos) > 6000 + radius,
                  Geo.distanceToSegment(c, rwyPos, approachEnd) > 4500 + radius
            else { continue }
            mountains.append(Mountain(id: mountains.count, center: c, radiusM: radius, peakFt: peak))
        }
        self.mountains = mountains

        var storms: [Storm] = []
        attempts = 0
        let midpoint = (start + rwyPos) / 2
        while storms.count < stormCount && attempts < 80 {
            attempts += 1
            let c = midpoint + SIMD2(rng.double(in: -12000...12000), rng.double(in: -12000...12000))
            let radius = rng.double(in: 2800...4200)
            guard Geo.distance(c, rwyPos) > 7000 + radius,
                  Geo.distance(c, start) > 6000 + radius,
                  simd_length(c) < 26_000
            else { continue }
            let driftDir = rng.double(in: 0...360)
            let drift = Geo.headingVector(driftDir) * rng.double(in: 3...6)
            storms.append(Storm(id: storms.count, center0: c, driftMps: drift, radiusM: radius))
        }
        self.storms = storms

        let prefixes = ["NH", "BA", "UA", "AF", "SQ", "DL", "KE", "CX"]
        var traffic: [TrafficPlan] = []
        for i in 0..<trafficCount {
            let entryTime = i < min(3, trafficCount) ? 0.0 : rng.double(in: 20...360)
            let target = SIMD2(rng.double(in: -9000...9000), rng.double(in: -9000...9000))
            let entryBearing = rng.double(in: 0...360)
            let entryPos = target + Geo.headingVector(entryBearing) * 36_000
            let speedKt = rng.double(in: 200...260).rounded(toMultiple: 10)
            let heading = Geo.bearing(from: entryPos, to: target)
            let velocity = Geo.headingVector(heading) * (speedKt * Geo.ktToMps)
            let altitude = Double(rng.int(in: 2...7)) * 1000 + 500
            traffic.append(TrafficPlan(
                callsign: prefixes[rng.int(in: 0...prefixes.count - 1)] + String(rng.int(in: 10...99)) + String(i),
                entryTime: entryTime,
                entryPos: entryPos,
                velocityMps: velocity,
                altitudeFt: altitude,
                speedKt: speedKt,
                headingDeg: heading,
                lifetime: 72_000 / (speedKt * Geo.ktToMps)
            ))
        }
        self.traffic = traffic
    }

    /// Scenario / solo factory
    init(
        seed: UInt64,
        difficulty: Difficulty,
        callsign: String,
        runway: Runway,
        mountains: [Mountain],
        storms: [Storm],
        traffic: [TrafficPlan],
        startPosition: SIMD2<Double>,
        startHeadingDeg: Double,
        startAltitudeFt: Double,
        startSpeedKt: Double,
        worldRadiusM: Double,
        startFuelPct: Double,
        minEnrouteAltitudeFt: Double,
        approachSafeRadiusM: Double,
        scenarioID: ScenarioID?,
        departureRunway: Runway?,
        departureAirport: AirportRef?,
        arrivalAirport: AirportRef?,
        requiresLandingClearance: Bool,
        startOnGround: Bool,
        birdStrikeZones: [BirdStrikeZone],
        fuelEnduranceSec: Double,
        isPractice: Bool = false
    ) {
        self.seed = seed
        self.difficulty = difficulty
        self.callsign = callsign
        self.runway = runway
        self.mountains = mountains
        self.storms = storms
        self.traffic = traffic
        self.startPosition = startPosition
        self.startHeadingDeg = startHeadingDeg
        self.startAltitudeFt = startAltitudeFt
        self.startSpeedKt = startSpeedKt
        self.worldRadiusM = worldRadiusM
        self.startFuelPct = startFuelPct
        self.minEnrouteAltitudeFt = minEnrouteAltitudeFt
        self.approachSafeRadiusM = approachSafeRadiusM
        self.scenarioID = scenarioID
        self.departureRunway = departureRunway
        self.departureAirport = departureAirport
        self.arrivalAirport = arrivalAirport
        self.requiresLandingClearance = requiresLandingClearance
        self.startOnGround = startOnGround
        self.birdStrikeZones = birdStrikeZones
        self.fuelEnduranceSec = fuelEnduranceSec
        self.isPractice = isPractice
    }

    func trafficStates(at t: Double) -> [TrafficState] {
        traffic.compactMap { plan in
            guard let s = plan.state(at: t) else { return nil }
            guard abs(s.position.x) < worldRadiusM + 4000, abs(s.position.y) < worldRadiusM + 4000 else { return nil }
            return s
        }
    }

    static func newSeed() -> UInt64 {
        UInt64.random(in: 1...UInt64.max)
    }
}
