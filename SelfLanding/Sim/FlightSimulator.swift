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
    var damagePct: Double = 0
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
    private(set) var trafficApproachCount = 0
    private(set) var birdStrikeCount = 0
    private(set) var peakDamagePct: Double = 0
    /// Seconds spent in storm / turbulence / wind shear (ride comfort).
    private(set) var roughAirSec: Double = 0
    /// Weighted seconds of steep banking (ride comfort). 1.0 per second at full
    /// deflection, tapering to 0 at `comfortBankDeg`. Bank comes only from pilot
    /// roll input, so weather never inflates this.
    private(set) var harshBankSec: Double = 0
    /// Bank angle passengers stop noticing below.
    private let comfortBankDeg = 18.0
    private(set) var windShearEventCount = 0
    private(set) var stormOffsets: [SIMD2<Double>]
    private var stormOffsetTargets: [SIMD2<Double>]
    private(set) var turbulenceRemaining: Double = 0
    private(set) var windShearRemaining: Double = 0
    private(set) var instrumentGlitchRemaining: Double = 0
    private(set) var thrustPenaltyRemaining: Double = 0
    private(set) var hasLiftedOff = false

    private var trafficInApproach: Set<String> = []
    private var trafficInNearMiss: Set<String> = []
    private var turbulencePhase = 0.0
    private var birdStrikeCooldown = 55.0
    private var nextWindShearCheck = 55.0
    private var fuelLeakPctSec = 0.0
    private var windShearVSBias = 0.0

    private let maxTurnRateDegSec = 3.0
    private let maxVerticalSpeedFpm = 3600.0
    /// Altitude a practice flight is caught at instead of hitting the ground.
    private let practiceFloorFt = 200.0
    private let speedAccelKtSec = 3.0
    private let groundAccelKtSec = 9.0
    private let rotateSpeedKt = 125.0
    /// Displayed IAS stays as-is; world motion is slightly faster than IAS.
    private let groundspeedScale = 1.08
    private var stormOffsetSpeedMps: Double { mission.isSoloScenario ? 120 : 850 }

    /// Solo: continuous slow wander (m/s) per storm cell; speed/direction re-roll periodically.
    private var stormWanderVel: [SIMD2<Double>] = []
    private var nextStormWanderRerollSimTime: [Double] = []

    var isTurbulenceActive: Bool { turbulenceRemaining > 0 }
    var isWindShearActive: Bool { windShearRemaining > 0 }
    var isInstrumentGlitchActive: Bool { instrumentGlitchRemaining > 0 }
    var isOnGround: Bool { !hasLiftedOff }

    private var baseBurnPctSec: Double { 100.0 / max(mission.fuelEnduranceSec, 60) }

    init(mission: Mission) {
        self.mission = mission
        let zeros = Array(repeating: SIMD2<Double>.zero, count: mission.storms.count)
        stormOffsets = zeros
        stormOffsetTargets = zeros
        if mission.isSoloScenario {
            stormWanderVel = (0..<mission.storms.count).map { _ in Self.randomSlowStormWander() }
            nextStormWanderRerollSimTime = (0..<mission.storms.count).map { _ in Double.random(in: 35...90) }
        }
        state = AircraftState(
            position: mission.startPosition,
            altitudeFt: mission.startAltitudeFt,
            headingDeg: mission.startHeadingDeg,
            speedKt: mission.startSpeedKt,
            fuelPct: mission.startFuelPct
        )
        if mission.startOnGround {
            controls.throttle = 0.0
            systems.gearDown = true
            hasLiftedOff = false
        } else {
            hasLiftedOff = true
        }
    }

    private static func randomSlowStormWander() -> SIMD2<Double> {
        Geo.headingVector(Double.random(in: 0..<360)) * Double.random(in: 3.9...10.92)
    }

    func stormCenter(_ storm: Storm, index: Int, at t: Double) -> SIMD2<Double> {
        let offset = index < stormOffsets.count ? stormOffsets[index] : .zero
        return storm.center(at: t) + offset
    }

    /// Random idle event: nudge one storm cell in a random direction.
    @discardableResult
    func nudgeRandomStorm(distance: ClosedRange<Double> = 2_400...4_200) -> Bool {
        guard !mission.storms.isEmpty else { return false }
        let index = Int.random(in: 0..<mission.storms.count)
        let bearing = Double.random(in: 0..<360)
        stormOffsetTargets[index] += Geo.headingVector(bearing) * Double.random(in: distance)
        return true
    }

    /// Short burst of light turbulence (skipped inside approach if requested by caller).
    func triggerTurbulence(duration: Double = 5.0) {
        turbulenceRemaining = max(turbulenceRemaining, duration)
    }

    func triggerWindShear(duration: Double = 3.5) {
        windShearRemaining = max(windShearRemaining, duration)
        windShearVSBias = Double.random(in: 0...1) < 0.5 ? -1_400 : 1_100
    }

    @discardableResult
    func triggerBirdStrike() -> Bool {
        guard hasLiftedOff else { return false }
        birdStrikeCount += 1
        let hitDamage = Double.random(in: 12...20)
        state.damagePct = min(100, state.damagePct + hitDamage)
        peakDamagePct = max(peakDamagePct, state.damagePct)
        fuelLeakPctSec = min(0.08, fuelLeakPctSec + Double.random(in: 0.012...0.025))
        thrustPenaltyRemaining = max(thrustPenaltyRemaining, Double.random(in: 5...9))
        instrumentGlitchRemaining = max(instrumentGlitchRemaining, Double.random(in: 4...7))
        birdStrikeCooldown = Double.random(in: 140...220)
        return true
    }

    func tick(dt: Double) -> TickOutput {
        var out = TickOutput()
        state.simTime += dt

        out.stormOffsetsAnimating = updateStormOffsets(dt: dt)

        if turbulenceRemaining > 0 {
            turbulenceRemaining = max(0, turbulenceRemaining - dt)
        }
        if windShearRemaining > 0 {
            windShearRemaining = max(0, windShearRemaining - dt)
        }
        if instrumentGlitchRemaining > 0 {
            instrumentGlitchRemaining = max(0, instrumentGlitchRemaining - dt)
        }
        if thrustPenaltyRemaining > 0 {
            thrustPenaltyRemaining = max(0, thrustPenaltyRemaining - dt)
        }
        if birdStrikeCooldown > 0 {
            birdStrikeCooldown = max(0, birdStrikeCooldown - dt)
        }

        let damageNorm = clamp(state.damagePct / 100, 0, 1)
        // Soft early ramp — noticeable but still flyable even near 100%.
        let feel = damageNorm * damageNorm * 0.35 + damageNorm * 0.65
        let feelSq = feel * feel
        let inStorm = mission.storms.enumerated().contains { index, storm in
            Geo.distance(state.position, stormCenter(storm, index: index, at: state.simTime)) < storm.radiusM
        }
        let inTurbulence = turbulenceRemaining > 0
        let inWindShear = windShearRemaining > 0
        let onGround = !hasLiftedOff

        // Ground roll: gear must stay down (UI may try to stow — ignore until airborne).
        if onGround {
            systems.gearDown = true
        }

        // Damaged airframe: a bit sluggish / less crisp, not crippled.
        let bankLag = max(1.6, 4.2 * (1 - 0.4 * feel))
        let maxBank = 30 * (1 - 0.28 * feel)
        let targetBank = clamp(controls.roll, -1, 1) * maxBank
        state.bankDeg += (targetBank - state.bankDeg) * min(1, dt * bankLag)

        // Ride comfort: charge for bank held past the comfortable range.
        if !onGround, maxBank > comfortBankDeg {
            let excess = abs(state.bankDeg) - comfortBankDeg
            if excess > 0 {
                harshBankSec += dt * min(1, excess / (maxBank - comfortBankDeg))
            }
        }

        let turnAuthority = 1 - 0.32 * feel
        var turnRate = state.bankDeg / 30 * maxTurnRateDegSec * turnAuthority
        // Light wander / vibration — grows with damage, stays controllable.
        if feel > 0.08, !onGround {
            turbulencePhase += dt * (1.8 + 2.2 * feel)
            let bias = sin(state.simTime * 0.17 + 1.1) * (0.15 + 0.55 * feel)
            let shake = sin(turbulencePhase * 2.1) * (0.15 + 0.7 * feelSq)
                + sin(turbulencePhase * 5.3) * (0.35 * feelSq)
            turnRate += bias + shake
            if feel > 0.55, Int(state.simTime * 2) != Int((state.simTime - dt) * 2),
               Double.random(in: 0...1) < 0.06 + 0.12 * feel {
                turnRate += Double.random(in: -1...1) * (0.8 + 1.6 * feel)
            }
        }
        if onGround {
            turnRate *= state.speedKt < 40 ? 0.08 : 0.22
        }
        if inStorm || inTurbulence || inWindShear {
            turbulencePhase += dt * (inWindShear ? 7 : inStorm ? 5 : 4)
            let shake = inWindShear ? 2.4 : inStorm ? 1.2 : 0.85
            turnRate += sin(turbulencePhase * 1.7) * shake
        }
        state.headingDeg = Geo.normalizeDeg(state.headingDeg + turnRate * dt)

        var throttle = clamp(controls.throttle, 0, 1)
        if thrustPenaltyRemaining > 0 {
            throttle *= 0.62
        }
        // Mild airframe thrust loss.
        throttle *= (1 - 0.22 * feel)

        // Climb needs power; pitch stays mostly usable.
        let pitchAuthority = 1 - 0.28 * feel
        let maxClimbFpm = maxVerticalSpeedFpm * throttle * (1 - 0.2 * feel)
        var desiredVS = clamp(controls.pitch, -1, 1) * maxVerticalSpeedFpm * pitchAuthority
        if desiredVS > 0 {
            desiredVS = min(desiredVS, maxClimbFpm)
        }
        if feel > 0.15, !onGround {
            desiredVS += sin(turbulencePhase * 1.9) * (60 + 220 * feelSq)
        }

        // Rotate: speed + pitch-up + power. Must not zero VS on the same frame.
        let canRotate = onGround
            && state.speedKt >= rotateSpeedKt
            && controls.pitch >= 0.25
            && throttle > 0.45
        if onGround {
            if canRotate {
                desiredVS = max(desiredVS, 1_200)
            } else {
                desiredVS = 0
            }
        }
        if inStorm {
            desiredVS += sin(turbulencePhase * 2.3) * 500
        } else if inTurbulence {
            desiredVS += sin(turbulencePhase * 2.1) * 320
        }
        if inWindShear {
            desiredVS += windShearVSBias + sin(turbulencePhase * 3.1) * 400
        }
        let vsRate = 2400 * (1 - 0.25 * feel)
        let vsChange = clamp(desiredVS - state.verticalSpeedFpm, -vsRate * dt, vsRate * dt)
        state.verticalSpeedFpm += vsChange
        state.altitudeFt += state.verticalSpeedFpm / 60 * dt
        if state.altitudeFt < 0 {
            state.altitudeFt = 0
            state.verticalSpeedFpm = min(0, state.verticalSpeedFpm)
        }

        if onGround {
            if canRotate {
                // Allow climb-out; latch airborne once clear of the runway.
                if state.altitudeFt > 5 {
                    hasLiftedOff = true
                }
            } else {
                state.altitudeFt = 0
                state.verticalSpeedFpm = 0
            }
        } else if !hasLiftedOff, state.altitudeFt > 5 {
            hasLiftedOff = true
        }

        // Throttle maps to 140...280 kt airborne. Gear/flaps add drag when deployed early (co-op only).
        var dragKt = 0.0
        if !mission.isSoloScenario {
            if systems.gearDown { dragKt += 28 }
            if systems.flapsLanding { dragKt += 22 }
        }
        dragKt += 22 * feel
        let accel = onGround ? groundAccelKtSec : speedAccelKtSec * (1 - 0.28 * feel)
        let targetSpeedKt: Double
        if onGround {
            targetSpeedKt = throttle * 175
        } else {
            targetSpeedKt = max(110, 140 + throttle * 140 - dragKt)
        }
        let speedError = targetSpeedKt - state.speedKt
        state.speedKt += clamp(speedError, -accel * dt, accel * dt)
        if onGround, throttle < 0.05 {
            state.speedKt = max(0, state.speedKt - 6 * dt)
        }

        if !mission.isSoloScenario, systems.gearDown, state.speedKt > 230 {
            out.warnings.insert(.gearSpeed)
        }

        // Position — IAS on instruments; ground track a touch faster.
        let mps = state.speedKt * Geo.ktToMps * groundspeedScale
        state.position += Geo.headingVector(state.headingDeg) * (mps * dt)

        // Fuel — low altitude is inefficient (punishes hugging the ground early)
        var burn = baseBurnPctSec * (0.7 + 0.3 * state.speedKt / 220 + max(0, state.verticalSpeedFpm) / 3600 * 0.5)
        if state.altitudeFt < 3000, hasLiftedOff {
            burn *= 1.2 + (3000 - state.altitudeFt) / 3000 * 0.6
        }
        if inStorm { burn *= 1.7 }
        burn += fuelLeakPctSec
        state.fuelPct = max(0, state.fuelPct - burn * dt)

        // --- Solo hazards ---
        maybeBirdStrike(dt: dt, out: &out)
        maybeWindShear(out: &out)

        // --- Hazard checks ---
        if inStorm {
            out.warnings.insert(.storm)
        }
        if inTurbulence {
            out.warnings.insert(.turbulence)
        }
        if inWindShear {
            out.warnings.insert(.windShear)
        }
        if instrumentGlitchRemaining > 0 || thrustPenaltyRemaining > 0 {
            out.warnings.insert(.birdStrike)
        }
        if state.damagePct >= 12 {
            out.warnings.insert(.damage)
        }

        if inStorm || inTurbulence || inWindShear {
            roughAirSec += dt
        }

        for tr in mission.trafficStates(at: state.simTime) {
            let d = Geo.distance(state.position, tr.position)
            let dAlt = abs(state.altitudeFt - tr.altitudeFt)
            if d < 900 && dAlt < 900 {
                out.outcome = .crashed(.midair)
            } else if d < 4500 && dAlt < 1500 {
                out.warnings.insert(.traffic)
                if !trafficInApproach.contains(tr.id) {
                    trafficInApproach.insert(tr.id)
                    trafficApproachCount += 1
                    out.events.append(.nearMiss(
                        total: trafficApproachCount,
                        callsign: tr.id,
                        distanceM: d,
                        altDiffFt: dAlt
                    ))
                }
                // Tighter band counts as a near miss for scoring.
                if d < 2_200 && dAlt < 1_000, !trafficInNearMiss.contains(tr.id) {
                    trafficInNearMiss.insert(tr.id)
                    nearMissCount += 1
                }
            } else {
                if d > 6_000 || dAlt > 2_000 {
                    trafficInApproach.remove(tr.id)
                }
                if d > 3_200 || dAlt > 1_400 {
                    trafficInNearMiss.remove(tr.id)
                }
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

        if !mission.isSoloScenario {
            let distToRunway = Geo.distance(state.position, mission.runway.threshold)
            let distToDeparture = mission.departureRunway.map {
                Geo.distance(state.position, $0.threshold)
            } ?? .infinity
            let inDepartureClimb = mission.startOnGround && distToDeparture < mission.approachSafeRadiusM
            if hasLiftedOff, distToRunway > mission.approachSafeRadiusM, !inDepartureClimb {
                if state.altitudeFt < mission.minEnrouteAltitudeFt {
                    out.outcome = .crashed(.unsafeAltitude)
                } else if state.altitudeFt < mission.minEnrouteAltitudeFt + 500 {
                    out.warnings.insert(.altitude)
                }
            }
        }

        if mission.isPractice {
            // Practice never runs dry, so the fuel warning never fires either.
            state.fuelPct = max(state.fuelPct, 30)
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

            let clearanceOK = !mission.requiresLandingClearance || clearedToLand
            if clearanceOK, inCapture, state.altitudeFt < LandingCriteria.maxAltFt, hasLiftedOff {
                if mission.isSoloScenario {
                    out.outcome = .landed
                } else if !systems.gearDown {
                    out.outcome = .crashed(.gearUp)
                } else if !systems.flapsLanding {
                    out.outcome = .crashed(.flaps)
                } else {
                    out.outcome = .landed
                }
            } else if state.altitudeFt <= 0, hasLiftedOff {
                out.outcome = .crashed(.ground)
            }
        }

        if mission.isPractice {
            // A tutorial must never end on a mistake: level off just above the
            // ground and drop any crash the checks above produced. Landing
            // still needs every criterion met, so nothing is handed to the
            // player — they just get to keep trying.
            if state.altitudeFt < practiceFloorFt, hasLiftedOff {
                state.altitudeFt = practiceFloorFt
                state.verticalSpeedFpm = max(state.verticalSpeedFpm, 0)
                out.warnings.insert(.terrain)
            }
            if case .crashed = out.outcome {
                out.outcome = nil
            }
        }

        return out
    }

    private func maybeBirdStrike(dt: Double, out: inout TickOutput) {
        guard mission.isSoloScenario, !mission.isTutorial, hasLiftedOff, birdStrikeCooldown <= 0 else { return }
        let birdRisk = SoloHazardField.intensity(
            .bird,
            at: state.position,
            mission: mission,
            simTime: state.simTime,
            stormOffsets: stormOffsets
        )
        // Base is rare; high-contour zones are more dangerous but still uncommon.
        let chancePerSec = (0.0007 + 0.005 * clamp(birdRisk, 0, 1.2)) * mission.soloHazardRate
        guard Double.random(in: 0...1) < chancePerSec * dt else { return }
        if triggerBirdStrike() {
            out.events.append(.birdStrike)
            out.warnings.insert(.birdStrike)
        }
    }

    private func maybeWindShear(out: inout TickOutput) {
        guard mission.isSoloScenario, !mission.isTutorial, hasLiftedOff else { return }
        guard state.simTime >= nextWindShearCheck else { return }
        nextWindShearCheck = state.simTime + Double.random(in: 55...95)

        let gustRisk = SoloHazardField.intensity(
            .gust,
            at: state.position,
            mission: mission,
            simTime: state.simTime,
            stormOffsets: stormOffsets
        )
        let chance = (0.05 + 0.35 * clamp(gustRisk, 0, 1)) * mission.soloHazardRate
        guard Double.random(in: 0...1) < chance else { return }

        triggerWindShear(duration: Double.random(in: 2.8...4.5))
        windShearEventCount += 1
        out.events.append(.windShear)
        out.warnings.insert(.windShear)
    }

    private func updateStormOffsets(dt: Double) -> Bool {
        if mission.isSoloScenario {
            advanceSoloStormWander(dt: dt)
        }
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
        // Solo wander always moves the field slowly.
        if mission.isSoloScenario, !stormWanderVel.isEmpty {
            animating = true
        }
        return animating
    }

    private func advanceSoloStormWander(dt: Double) {
        let t = state.simTime
        while stormWanderVel.count < mission.storms.count {
            stormWanderVel.append(Self.randomSlowStormWander())
            nextStormWanderRerollSimTime.append(t + Double.random(in: 35...90))
        }
        for i in 0..<mission.storms.count {
            if t >= nextStormWanderRerollSimTime[i] {
                stormWanderVel[i] = Self.randomSlowStormWander()
                nextStormWanderRerollSimTime[i] = t + Double.random(in: 35...90)
            }
            let step = stormWanderVel[i] * dt
            stormOffsetTargets[i] += step
            stormOffsets[i] += step
        }
    }
}
