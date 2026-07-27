import Foundation
import simd

struct AircraftState {
    var position: SIMD2<Double>
    var altitudeFt: Double
    var headingDeg: Double
    var speedKt: Double
    var verticalSpeedFpm: Double = 0
    var bankDeg: Double = 0
    var fuelPct: Double = 100
    var simTime: Double = 0

    var pitchDeg: Double { clamp(verticalSpeedFpm / 280, -15, 15) }

    func snapshot(warnings: WarningFlags, stormOffsets: [SIMD2<Double>]) -> AircraftSnapshot {
        AircraftSnapshot(
            simTime: simTime,
            x: position.x,
            y: position.y,
            altitudeFt: altitudeFt,
            headingDeg: headingDeg,
            speedKt: speedKt,
            verticalSpeedFpm: verticalSpeedFpm,
            warnings: warnings,
            stormOffsetX: stormOffsets.map(\.x),
            stormOffsetY: stormOffsets.map(\.y)
        )
    }
}

struct ManualFlightControls: Equatable {
    /// -1 = left, +1 = right
    var roll: Double = 0
    /// -1 = descend, +1 = climb
    var pitch: Double = 0
    /// 0 = minimum power, 1 = maximum power
    var throttle: Double = 0.57
}

/// Cockpit configuration items the pilot deploys via side-drawer levers
struct AircraftSystems: Equatable {
    var gearDown = false
    var flapsLanding = false
    var landingLights = false

    var isLandingConfigured: Bool {
        gearDown && flapsLanding
    }
}

/// Runs only on the pilot device (authoritative for own aircraft)
final class FlightSimulator {
    struct TickOutput {
        var events: [GameEventWire] = []
        var outcome: GameOutcome?
        var warnings: WarningFlags = []
        var stormOffsetsAnimating = false
    }

    private(set) var state: AircraftState
    var controls = ManualFlightControls()
    var systems = AircraftSystems()
    var clearedToLand = false
    let mission: Mission

    private(set) var nearMissCount = 0
    private(set) var stormOffsets: [SIMD2<Double>]
    private var stormOffsetTargets: [SIMD2<Double>]
    private(set) var turbulenceRemaining: Double = 0

    private var trafficInProximity: Set<String> = []
    private var turbulencePhase = 0.0

    private let maxTurnRateDegSec = 3.0
    private let maxVerticalSpeedFpm = 3600.0
    private let speedAccelKtSec = 3.0
    /// Base endurance ~9 minutes at cruise
    private let baseBurnPctSec = 100.0 / 540.0
    private let stormOffsetSpeedMps = 850.0

    var isTurbulenceActive: Bool { turbulenceRemaining > 0 }

    init(mission: Mission) {
        self.mission = mission
        let zeros = Array(repeating: SIMD2<Double>.zero, count: mission.storms.count)
        stormOffsets = zeros
        stormOffsetTargets = zeros
        state = AircraftState(
            position: mission.startPosition,
            altitudeFt: mission.startAltitudeFt,
            headingDeg: mission.startHeadingDeg,
            speedKt: mission.startSpeedKt,
            fuelPct: mission.startFuelPct
        )
    }

    func stormCenter(_ storm: Storm, index: Int, at t: Double) -> SIMD2<Double> {
        let offset = index < stormOffsets.count ? stormOffsets[index] : .zero
        return storm.center(at: t) + offset
    }

    /// Random idle event: nudge one storm cell in a random direction.
    @discardableResult
    func nudgeRandomStorm() -> Bool {
        guard !mission.storms.isEmpty else { return false }
        let index = Int.random(in: 0..<mission.storms.count)
        let distance = Double.random(in: 2_400...4_200)
        let bearing = Double.random(in: 0..<360)
        stormOffsetTargets[index] += Geo.headingVector(bearing) * distance
        return true
    }

    /// Short burst of light turbulence (skipped inside approach if requested by caller).
    func triggerTurbulence(duration: Double = 5.0) {
        turbulenceRemaining = max(turbulenceRemaining, duration)
    }

    func tick(dt: Double) -> TickOutput {
        var out = TickOutput()
        state.simTime += dt

        out.stormOffsetsAnimating = updateStormOffsets(dt: dt)

        if turbulenceRemaining > 0 {
            turbulenceRemaining = max(0, turbulenceRemaining - dt)
        }

        let inStorm = mission.storms.enumerated().contains { index, storm in
            Geo.distance(state.position, stormCenter(storm, index: index, at: state.simTime)) < storm.radiusM
        }
        let inTurbulence = turbulenceRemaining > 0

        // The virtual yoke directly commands bank and climb/descent.
        let targetBank = clamp(controls.roll, -1, 1) * 30
        state.bankDeg += (targetBank - state.bankDeg) * min(1, dt * 4)
        var turnRate = state.bankDeg / 30 * maxTurnRateDegSec
        if inStorm || inTurbulence {
            turbulencePhase += dt * (inStorm ? 5 : 4)
            let shake = inStorm ? 1.2 : 0.85
            turnRate += sin(turbulencePhase * 1.7) * shake
        }
        state.headingDeg = Geo.normalizeDeg(state.headingDeg + turnRate * dt)

        let throttle = clamp(controls.throttle, 0, 1)

        // Climb needs power; descent is always available.
        let maxClimbFpm = maxVerticalSpeedFpm * throttle
        var desiredVS = clamp(controls.pitch, -1, 1) * maxVerticalSpeedFpm
        if desiredVS > 0 {
            desiredVS = min(desiredVS, maxClimbFpm)
        }
        if inStorm {
            desiredVS += sin(turbulencePhase * 2.3) * 500
        } else if inTurbulence {
            desiredVS += sin(turbulencePhase * 2.1) * 320
        }
        let vsChange = clamp(desiredVS - state.verticalSpeedFpm, -2400 * dt, 2400 * dt)
        state.verticalSpeedFpm += vsChange
        state.altitudeFt += state.verticalSpeedFpm / 60 * dt
        if state.altitudeFt < 0 {
            state.altitudeFt = 0
            state.verticalSpeedFpm = min(0, state.verticalSpeedFpm)
        }

        // Throttle maps to 140...280 kt. Gear/flaps add drag when deployed early.
        var dragKt = 0.0
        if systems.gearDown { dragKt += 28 }
        if systems.flapsLanding { dragKt += 22 }
        let targetSpeedKt = max(120, 140 + throttle * 140 - dragKt)
        let speedError = targetSpeedKt - state.speedKt
        state.speedKt += clamp(speedError, -speedAccelKtSec * dt, speedAccelKtSec * dt)

        if systems.gearDown, state.speedKt > 230 {
            out.warnings.insert(.gearSpeed)
        }

        // Position
        let mps = state.speedKt * Geo.ktToMps
        state.position += Geo.headingVector(state.headingDeg) * (mps * dt)

        // Fuel — low altitude is inefficient (punishes hugging the ground early)
        var burn = baseBurnPctSec * (0.7 + 0.3 * state.speedKt / 220 + max(0, state.verticalSpeedFpm) / 3600 * 0.5)
        if state.altitudeFt < 3000 {
            burn *= 1.2 + (3000 - state.altitudeFt) / 3000 * 0.6
        }
        if inStorm { burn *= 1.7 }
        state.fuelPct = max(0, state.fuelPct - burn * dt)

        // --- Hazard checks ---
        if inStorm {
            out.warnings.insert(.storm)
        }
        if inTurbulence {
            out.warnings.insert(.turbulence)
        }

        for tr in mission.trafficStates(at: state.simTime) {
            let d = Geo.distance(state.position, tr.position)
            let dAlt = abs(state.altitudeFt - tr.altitudeFt)
            if d < 900 && dAlt < 900 {
                out.outcome = .crashed(.midair)
            } else if d < 4500 && dAlt < 1500 {
                out.warnings.insert(.traffic)
                if !trafficInProximity.contains(tr.id) {
                    trafficInProximity.insert(tr.id)
                    nearMissCount += 1
                    out.events.append(.nearMiss(total: nearMissCount))
                }
            } else if d > 6000 || dAlt > 2000 {
                trafficInProximity.remove(tr.id)
            }
        }

        for m in mission.mountains {
            let d = Geo.distance(state.position, m.center)
            if d < m.radiusM && state.altitudeFt < m.peakFt {
                out.outcome = .crashed(.terrain)
            } else if d < m.radiusM * 1.7 && state.altitudeFt < m.peakFt + 700 {
                out.warnings.insert(.terrain)
            }
        }

        let distToRunway = Geo.distance(state.position, mission.runway.threshold)
        if distToRunway > mission.approachSafeRadiusM {
            if state.altitudeFt < mission.minEnrouteAltitudeFt {
                out.outcome = .crashed(.unsafeAltitude)
            } else if state.altitudeFt < mission.minEnrouteAltitudeFt + 500 {
                out.warnings.insert(.altitude)
            }
        }

        if state.fuelPct <= 0 {
            out.outcome = .crashed(.fuel)
        } else if state.fuelPct < 25 {
            out.warnings.insert(.fuel)
        }

        // Landing capture / ground impact
        if out.outcome == nil {
            let rwy = mission.runway
            let inCapture = Geo.distance(state.position, rwy.threshold) < LandingCriteria.captureRadiusM
                && abs(Geo.angleDiff(state.headingDeg, rwy.headingDeg)) < LandingCriteria.headingToleranceDeg
                && state.speedKt < LandingCriteria.maxSpeedKt

            if clearedToLand, inCapture, state.altitudeFt < LandingCriteria.maxAltFt {
                if !systems.gearDown {
                    out.outcome = .crashed(.gearUp)
                } else if !systems.flapsLanding {
                    out.outcome = .crashed(.flaps)
                } else {
                    out.outcome = .landed
                }
            } else if state.altitudeFt <= 0 {
                out.outcome = .crashed(.ground)
            }
        }

        return out
    }

    private func updateStormOffsets(dt: Double) -> Bool {
        var animating = false
        for i in 0..<stormOffsets.count {
            let delta = stormOffsetTargets[i] - stormOffsets[i]
            let dist = simd_length(delta)
            guard dist > 1 else {
                stormOffsets[i] = stormOffsetTargets[i]
                continue
            }
            animating = true
            let step = min(dist, stormOffsetSpeedMps * dt)
            stormOffsets[i] += (delta / dist) * step
        }
        return animating
    }
}
