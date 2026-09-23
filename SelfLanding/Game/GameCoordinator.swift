import Foundation
import SwiftUI
import simd
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "game")

struct ATCLogEntry: Identifiable {
    enum Kind {
        case sent(Instruction)
        case notice(text: String, isAlert: Bool)
    }

    let id: UUID
    let time: Double
    let kind: Kind
    var response: PilotResponse?

    init(instruction: Instruction, time: Double) {
        self.id = instruction.id
        self.time = time
        self.kind = .sent(instruction)
        self.response = nil
    }

    init(notice text: String, isAlert: Bool, time: Double) {
        self.id = UUID()
        self.time = time
        self.kind = .notice(text: text, isAlert: isAlert)
        self.response = nil
    }

    var instruction: Instruction? {
        if case .sent(let instruction) = kind { return instruction }
        return nil
    }
}

/// Owns per-game state for both roles. The pilot device runs the simulation
/// and is authoritative; the ATC device renders received snapshots.
@MainActor
final class GameCoordinator: ObservableObject {
    enum Phase: Equatable {
        case waitingMission
        case briefing
        case playing
        case result
    }

    let role: Role
    let isDemo: Bool
    let isSolo: Bool
    let scenarioID: ScenarioID?
    private let transport: GameTransport
    private let localDifficultyPreference: Difficulty
    private var remoteDifficultyPreference: Difficulty?
    private var difficulty: Difficulty

    @Published private(set) var phase: Phase = .waitingMission
    @Published private(set) var mission: Mission?

    // Briefing
    @Published private(set) var localReady = false
    @Published private(set) var remoteReady = false

    // Pilot side
    @Published private(set) var pilotState: AircraftState?
    @Published private(set) var activeWarnings: WarningFlags = []
    @Published private(set) var inbox: [Instruction] = []
    @Published private(set) var clearedToLand = false
    @Published private(set) var lastResponse: (instruction: Instruction, response: PilotResponse)?
    @Published var flightControls = ManualFlightControls()
    @Published var aircraftSystems = AircraftSystems()
    @Published private(set) var lastSharedFuelPct: Int?
    /// Solo ground roll: false until rotate/liftoff. Co-op starts airborne.
    @Published private(set) var isAirborne = true
    /// Live storm nudge offsets for solo nav map.
    @Published private(set) var stormOffsets: [SIMD2<Double>] = []
    /// Solo: live score preview (0 and up, no cap), updated each tick.
    @Published private(set) var liveSoloScore = 0
    /// Solo: what the finished flight did to the season ranking. Nil until the
    /// flight is over, and for tutorials and co-op, which are never ranked.
    @Published private(set) var rankingSubmission: GameCenterService.Submission?
    /// Solo cabin: seatbelt fastened (着).
    @Published private(set) var seatbeltFastened = true
    /// Solo: “まもなく着陸” call is still within the 60s bonus window.
    @Published private(set) var landingAnnouncePending = false
    /// Solo: “まもなく着陸” PA uses left (max 1).
    @Published private(set) var landingAnnounceRemaining = 1
    /// Solo: meal PA uses left (max 3).
    @Published private(set) var mealAnnounceRemaining = 3
    /// Solo: meal PA is in its 3s judgment window.
    @Published private(set) var mealJudgmentPending = false
    /// Solo: cabin greeting uses left (max 1).
    @Published private(set) var greetingAnnounceRemaining = 1
    /// Solo: cabin greeting is in its 10s no-input window.
    @Published private(set) var greetingPending = false
    /// Solo: a passenger call light is lit and waiting to be answered.
    @Published private(set) var cabinCallActive = false
    /// Solo: calls answered / calls raised so far (drives the response-rate score).
    @Published private(set) var cabinCallsAnswered = 0
    @Published private(set) var cabinCallsTotal = 0
    /// Tutorial: index into SoloTutorial.steps.
    @Published private(set) var tutorialIndex = 0
    private var tutorialStartThrottle = ManualFlightControls().throttle

    // ATC side
    @Published private(set) var latestSnapshot: AircraftSnapshot?
    @Published private(set) var trail: [SIMD2<Double>] = []
    @Published private(set) var atcLog: [ATCLogEntry] = []
    @Published private(set) var nearMissTotal = 0
    @Published private(set) var landingClearanceAcknowledged = false
    @Published private(set) var sharedFuelPct: Int?
    @Published private(set) var radarContactLost = false

    /// True while the peer link is down but still being retried. The flight
    /// keeps running — the pilot is the source of truth and the ATC catches up
    /// from the state stream once the link is back — but nothing can be sent
    /// across in the meantime, so the transmit controls are held shut.
    @Published private(set) var linkInterrupted = false

    // Result
    @Published private(set) var outcome: GameOutcome?
    @Published private(set) var finalStats: GameStats?
    @Published private(set) var localRestartRequested = false
    @Published private(set) var remoteRestartRequested = false
    private var restartSeed: UInt64?

    private var simulator: FlightSimulator?
    private var tickTimer: Timer?
    private var lastTickDate: Date?
    private var tickCounter = 0
    private var contactTimeoutTask: Task<Void, Never>?
    private var handshakeKeepAliveTask: Task<Void, Never>?

    private var instructionsTotal = 0
    /// Directives the pilot has flown and acknowledged (read by the co-op tutorial).
    private(set) var wilcoCount = 0
    private var unableCount = 0
    private var compliedCount = 0
    @Published private(set) var flightLog: [FlightLogEntry] = []
    private var trackPath: [TrackPoint] = []
    private var wasInStorm = false
    private var fuelLowLogged = false
    private var wasTurbulence = false
    private var wasWindShear = false
    private var lastBirdStrikeCount = 0
    private var didLogLiftoff = false

    // Idle weather events (pilot-authoritative)
    private var lastFlightControls = ManualFlightControls()
    private var lastAircraftSystems = AircraftSystems()
    private var lastPilotActivitySimTime = 0.0
    private var lastAtcActivitySimTime = 0.0
    private var idleThresholdSec = Double.random(in: 7...10)
    private var nextIdleEventAfterSimTime = 25.0
    private var nextSoloStormNudgeSimTime = 6.0
    private var stormOffsetSamples: [StormOffsetSample] = []
    private var lastStormSampleSimTime = -1.0
    /// Solo cabin-announce score accumulator.
    private var announcePts = 0.0
    private var landingAnnounceAt: Double?
    private var landingAnnounceUsesLeft = 1
    private var mealAnnounceUsesLeft = 3
    private var mealJudgmentEndsAt: Double?
    private var mealJudgmentHadShake = false
    private var greetingAnnounceUsesLeft = 1
    private var greetingEndsAt: Double?
    /// Sim time the next call light comes on; scheduled 5–10s after the previous one clears.
    private var nextCabinCallAt: Double?
    /// Sim time the lit call light gives up and counts as ignored.
    private var cabinCallExpiresAt: Double?
    private let cabinCallGraceSec = 5.0
    private let cabinCallIntervalRange = 5.0...10.0
    /// How often an unanswered handshake step is restated.
    private static let handshakeResendInterval: Duration = .seconds(2)
    /// When true, the sim tick yields so modal UI stays responsive.
    private var isPausedForUI = false

    // Debug switches (set via launch arguments, e.g. -timeScale 4 -autopilot 1)
    private let timeScale: Double
    private let autoPilot: Bool
    private let autoReady: Bool

    init(
        role: Role,
        transport: GameTransport,
        mission: Mission? = nil,
        difficulty: Difficulty = .normal,
        isDemo: Bool = false,
        isSolo: Bool = false,
        scenarioID: ScenarioID? = nil
    ) {
        self.role = role
        self.transport = transport
        self.isDemo = isDemo
        self.isSolo = isSolo || mission?.isSoloScenario == true || scenarioID != nil
        self.scenarioID = scenarioID ?? mission?.scenarioID
        let preference = mission?.difficulty ?? difficulty
        self.localDifficultyPreference = preference
        self.difficulty = preference

        let defaults = UserDefaults.standard
        let ts = defaults.double(forKey: "timeScale")
        timeScale = ts > 0 ? clamp(ts, 0.25, 10) : 1
        autoPilot = defaults.bool(forKey: "autopilot")
        autoReady = defaults.bool(forKey: "autoReady")

        if let mission {
            self.mission = mission
            phase = .briefing
        } else if let scenarioID, role == .pilot {
            let m = SoloScenario.makeMission(id: scenarioID, difficulty: self.difficulty)
            self.mission = m
            phase = .briefing
        } else if role == .pilot, isDemo {
            let m = Mission(seed: Mission.newSeed(), difficulty: self.difficulty)
            self.mission = m
            phase = .briefing
        } else {
            phase = .waitingMission
        }

        transport.onMessage = { [weak self] message in
            self?.handle(message)
        }

        if !isDemo, !self.isSolo, mission == nil {
            after(0.3) { [weak self] in
                self?.sendDifficultyPreference()
            }
            // Only a peer session starts here with no mission in hand; the
            // single-device tutorial is handed one and has nothing to negotiate.
            startHandshakeKeepAlive()
        }

        if autoReady, phase == .briefing {
            after(1.0) { [weak self] in self?.setReady() }
        }
        log.info("coordinator init role=\(role.rawValue) demo=\(isDemo) solo=\(self.isSolo) difficulty=\(self.difficulty.rawValue)")
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        contactTimeoutTask?.cancel()
        handshakeKeepAliveTask?.cancel()
        handshakeKeepAliveTask = nil
        UIApplication.shared.isIdleTimerDisabled = false
        FlightAmbientSound.stop()
        transport.onMessage = nil
        transport.shutdown()
    }

    /// Pause / resume the flight loop while a blocking UI (e.g. retire confirm) is up.
    func setPausedForUI(_ paused: Bool) {
        guard isPausedForUI != paused else { return }
        isPausedForUI = paused
        if paused {
            // A paused flight stops sending snapshots — that must not be
            // reported as the aircraft dropping off the radar.
            contactTimeoutTask?.cancel()
            FlightAmbientSound.pause()
        } else {
            lastTickDate = Date()
            FlightAmbientSound.resume()
        }
    }

    /// Reported by whoever owns the transport when the peer link drops and
    /// again when it comes back. The flight is deliberately left running.
    func setLinkInterrupted(_ interrupted: Bool) {
        guard linkInterrupted != interrupted else { return }
        linkInterrupted = interrupted
        if interrupted {
            // Snapshots stop either way, but a dropped link is not the storm
            // blackout the watchdog would announce.
            contactTimeoutTask?.cancel()
            contactTimeoutTask = nil
        }
        log.info("link interrupted=\(interrupted)")
    }

    /// Abort the current flight without changing cockpit layout.
    func retire() {
        abortFlight(
            reason: .retired,
            title: "リタイア",
            detail: "フライトを中断した",
            broadcast: true
        )
    }

    /// Peer dropped mid-flight. Ends locally so the player still reaches the
    /// result screen instead of being dumped back to the lobby empty-handed.
    func finishDisconnected() {
        abortFlight(
            reason: .disconnected,
            title: "接続切断",
            detail: "相手との接続が切れた",
            broadcast: false
        )
    }

    private func abortFlight(
        reason: CrashReason,
        title: String,
        detail: String,
        broadcast: Bool
    ) {
        guard phase == .playing else { return }
        isPausedForUI = false
        let outcome = GameOutcome.crashed(reason)
        let stats: GameStats
        if let sim = simulator {
            let t = sim.state.simTime
            appendLog(time: t, title: title, detail: detail, tone: .bad, position: sim.state.position)
            finalizeLandingAnnounceBonus(outcome: outcome, flightTime: t)
            stats = makeStats(from: sim, flightTime: t)
        } else {
            appendLog(
                time: latestSnapshot?.simTime ?? 0,
                title: title,
                detail: detail,
                tone: .bad,
                position: latestSnapshot?.position
            )
            stats = makeRetireStatsForATC()
        }
        if broadcast {
            transport.send(.gameOver(outcome: outcome, stats: stats), reliable: true)
        }
        finishLocally(outcome: outcome, stats: stats)
    }

    private func makeRetireStatsForATC() -> GameStats {
        var stats = GameStats(
            flightTime: latestSnapshot?.simTime ?? 0,
            fuelRemaining: sharedFuelPct.map(Double.init) ?? 0,
            nearMisses: nearMissTotal,
            trafficApproaches: nearMissTotal,
            instructionsTotal: instructionsTotal,
            wilcoCount: wilcoCount,
            unableCount: unableCount,
            compliedCount: compliedCount,
            difficulty: difficulty,
            missionSeed: mission?.seed ?? 0,
            scenarioIDRaw: mission?.scenarioID?.rawValue,
            callsign: mission?.callsign ?? "",
            runwayName: mission?.runway.name ?? "",
            runwayHeadingDeg: mission?.runway.headingDeg ?? 0,
            runwayX: mission?.runway.threshold.x ?? 0,
            runwayY: mission?.runway.threshold.y ?? 0,
            finalHeadingDeg: latestSnapshot?.headingDeg ?? 0,
            finalAltitudeFt: latestSnapshot?.altitudeFt ?? 0,
            finalSpeedKt: latestSnapshot?.speedKt ?? 0,
            distanceToAirportM: {
                guard let mission, let snap = latestSnapshot else { return 0 }
                return Geo.distance(snap.position, mission.runway.threshold)
            }(),
            timeline: flightLog,
            trackPath: trail.map { TrackPoint($0, t: latestSnapshot?.simTime ?? 0) },
            mountains: (mission?.mountains ?? []).map {
                MapHazard(id: $0.id, position: $0.center, radiusM: $0.radiusM)
            },
            storms: (mission?.storms ?? []).enumerated().map { index, storm in
                MapHazard(id: index, position: storm.center(at: latestSnapshot?.simTime ?? 0), radiusM: storm.radiusM)
            }
        )
        return stats
    }

    // MARK: - Briefing

    func setReady() {
        guard phase == .briefing, !localReady else { return }
        localReady = true
        transport.send(.ready)
        tryBegin()
    }

    private func tryBegin() {
        guard phase == .briefing, localReady else { return }
        if isSolo {
            startPlaying()
            return
        }
        guard remoteReady else { return }
        if role == .pilot {
            transport.send(.begin)
            startPlaying()
        }
    }

    private func startPlaying() {
        guard let mission else { return }
        // Charged here rather than when the level is picked: a player who reads
        // the briefing and backs out has not flown anything.
        if isSolo, let scenarioID {
            SoloPlayCredits.shared.consume(scenario: scenarioID)
        }
        phase = .playing
        UIApplication.shared.isIdleTimerDisabled = true
        FlightAmbientSound.start()
        log.info("phase playing role=\(self.role.rawValue) seed=\(mission.seed) solo=\(self.isSolo)")
        guard role == .pilot else { return }

        let sim = FlightSimulator(mission: mission)
        simulator = sim
        flightControls = sim.controls
        aircraftSystems = sim.systems
        clearedToLand = false
        isAirborne = sim.hasLiftedOff
        pilotState = sim.state
        stormOffsets = sim.stormOffsets
        tutorialIndex = 0
        tutorialStartThrottle = sim.controls.throttle
        lastTickDate = Date()
        tickCounter = 0
        let startTitle = mission.startOnGround ? "離陸準備" : "離陸"
        let startDetail = mission.startOnGround
            ? "滑走路 — \(mission.callsign)"
            : "フライト開始 \(mission.callsign)\(mission.arrivalAirport.map { " → \($0.name)" } ?? "")"
        flightLog = [
            FlightLogEntry(
                time: 0,
                title: startTitle,
                detail: startDetail,
                tone: .neutral,
                position: mission.startPosition
            )
        ]
        trackPath = [TrackPoint(mission.startPosition, t: 0)]
        wasInStorm = false
        fuelLowLogged = false
        wasTurbulence = false
        wasWindShear = false
        lastBirdStrikeCount = 0
        didLogLiftoff = !mission.startOnGround
        lastFlightControls = flightControls
        lastAircraftSystems = aircraftSystems
        lastPilotActivitySimTime = 0
        lastAtcActivitySimTime = 0
        idleThresholdSec = Double.random(in: 7...10)
        nextIdleEventAfterSimTime = 25.0
        nextSoloStormNudgeSimTime = 6.0
        stormOffsetSamples = [StormOffsetSample(t: 0, offsets: Array(repeating: .zero, count: mission.storms.count))]
        lastStormSampleSimTime = 0
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    // MARK: - Pilot loop

    private func tick() {
        guard phase == .playing, let sim = simulator else { return }
        guard !isPausedForUI else { return }
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(lastTickDate ?? now)) * timeScale
        lastTickDate = now

        let pilotInputChanged = notePilotInputIfNeeded(simTime: sim.state.simTime)

        // Keep gear down on the runway (player cannot stow before liftoff).
        if !sim.hasLiftedOff {
            aircraftSystems.gearDown = true
        }

        sim.controls = flightControls
        sim.systems = aircraftSystems
        sim.clearedToLand = clearedToLand
        let out = sim.tick(dt: dt)
        // Sim may force gear down while on ground
        if !sim.hasLiftedOff {
            aircraftSystems.gearDown = true
        }
        pilotState = sim.state
        isAirborne = sim.hasLiftedOff
        activeWarnings = out.warnings

        tickCounter += 1
        let t = sim.state.simTime
        let inStorm = out.warnings.contains(.storm)
        if inStorm && !wasInStorm {
            appendLog(time: t, title: "雷雲進入", detail: "レーダー通信途絶・乱気流", tone: .warn, position: sim.state.position)
        } else if !inStorm && wasInStorm {
            appendLog(time: t, title: "雷雲離脱", detail: "レーダー通信が復帰", tone: .good, position: sim.state.position)
        }
        wasInStorm = inStorm

        let inTurbulence = out.warnings.contains(.turbulence)
        if inTurbulence && !wasTurbulence {
            appendLog(time: t, title: "乱気流", detail: "機体が揺れている — 針路と高度を保て", tone: .warn, position: sim.state.position)
        }
        wasTurbulence = inTurbulence

        let inWindShear = out.warnings.contains(.windShear)
        if inWindShear && !wasWindShear {
            appendLog(time: t, title: "強風", detail: "機体が煽られている — 姿勢を保て", tone: .bad, position: sim.state.position)
        }
        wasWindShear = inWindShear

        if sim.birdStrikeCount > lastBirdStrikeCount {
            lastBirdStrikeCount = sim.birdStrikeCount
            appendLog(
                time: t,
                title: "バードストライク",
                detail: String(format: "損傷 %.0f%% — 推力低下と燃料リーク", sim.state.damagePct),
                tone: .bad,
                position: sim.state.position
            )
        }

        if !didLogLiftoff, sim.hasLiftedOff {
            didLogLiftoff = true
            appendLog(
                time: t,
                title: "離陸",
                detail: "ギアアップ可 — \(mission?.arrivalAirport?.name ?? "到着空港")へ向かう",
                tone: .good,
                position: sim.state.position
            )
        }

        if out.warnings.contains(.fuel), !fuelLowLogged {
            fuelLowLogged = true
            appendLog(time: t, title: "燃料警告", detail: "残燃料 25% 未満", tone: .warn, position: sim.state.position)
        }

        maybeFireIdleWeatherEvent(sim: sim, inStorm: inStorm)
        maybeNudgeSoloStorms(sim: sim)
        sampleStormOffsetsIfNeeded(sim: sim, animating: out.stormOffsetsAnimating)
        stormOffsets = sim.stormOffsets
        if isSolo {
            updateSoloAnnounceScoring(
                sim: sim,
                dt: dt,
                shaking: inStorm || inTurbulence || inWindShear,
                pilotInputChanged: pilotInputChanged
            )
            refreshLiveSoloScore(from: sim)
        }
        if isTutorial {
            updateTutorial()
        }
        FlightAmbientSound.updateThrottle(flightControls.throttle)

        if tickCounter % 3 == 0, !inStorm {
            var sharedWarnings = out.warnings
            sharedWarnings.remove(.fuel)
            sharedWarnings.remove(.gearSpeed)
            transport.send(
                .state(sim.state.snapshot(warnings: sharedWarnings, stormOffsets: sim.stormOffsets)),
                reliable: false
            )
        }
        if !inStorm {
            for event in out.events {
                transport.send(.event(event), reliable: true)
                switch event {
                case .nearMiss(_, let callsign, let distanceM, let altDiffFt):
                    let distanceText: String
                    if distanceM >= 1000 {
                        distanceText = String(format: "距離 %.1f km", distanceM / 1000)
                    } else {
                        distanceText = String(format: "距離 %.0f m", distanceM)
                    }
                    appendLog(
                        time: t,
                        title: "他機接近 \(callsign)",
                        detail: String(format: "%@ · 高度差 %.0f ft", distanceText, altDiffFt),
                        tone: .bad,
                        position: sim.state.position
                    )
                case .stormShift, .turbulence, .birdStrike, .windShear:
                    break
                }
            }
        }

        recordTrack(sim.state.position, at: t)

        // Meeting a flight directive counts as WILCO — landing clearance is separate.
        let acknowledged = inbox.filter { $0.kind.isFlightDirective && satisfied($0, state: sim.state) }
        for instruction in acknowledged {
            respond(to: instruction, with: .wilco)
        }

        if let outcome = out.outcome {
            appendLog(
                time: t,
                title: outcome.title,
                detail: outcome.isWin ? "着陸成功" : "フライト終了",
                tone: outcome.isWin ? .good : .bad,
                position: sim.state.position
            )
            finalizeLandingAnnounceBonus(outcome: outcome, flightTime: t)
            let stats = makeStats(from: sim, flightTime: t)
            transport.send(.gameOver(outcome: outcome, stats: stats), reliable: true)
            finishLocally(outcome: outcome, stats: stats)
        }
    }

    private func notePilotInputIfNeeded(simTime: Double) -> Bool {
        let changed = Self.controlsMeaningfullyChanged(flightControls, lastFlightControls)
            || aircraftSystems != lastAircraftSystems
        if changed {
            lastPilotActivitySimTime = simTime
            lastFlightControls = flightControls
            lastAircraftSystems = aircraftSystems
        }
        return changed
    }

    private static func controlsMeaningfullyChanged(_ a: ManualFlightControls, _ b: ManualFlightControls) -> Bool {
        abs(a.roll - b.roll) > 0.06
            || abs(a.pitch - b.pitch) > 0.06
            || abs(a.throttle - b.throttle) > 0.035
    }

    private func maybeFireIdleWeatherEvent(sim: FlightSimulator, inStorm: Bool) {
        guard !isTutorial else { return }
        let t = sim.state.simTime
        guard t >= nextIdleEventAfterSimTime else { return }
        guard !inStorm else { return }

        let pilotIdle = (t - lastPilotActivitySimTime) >= idleThresholdSec
        let atcIdle = isSolo || (t - lastAtcActivitySimTime) >= idleThresholdSec
        guard pilotIdle && atcIdle else { return }

        let preferStorm = Bool.random()
        let nearApproach = Geo.distance(sim.state.position, sim.mission.runway.threshold) <= sim.mission.approachSafeRadiusM

        if preferStorm, !sim.mission.storms.isEmpty, sim.nudgeRandomStorm() {
            transport.send(.event(.stormShift), reliable: true)
            sampleStormOffsets(sim: sim, force: true)
        } else if !nearApproach {
            sim.triggerTurbulence(duration: Double.random(in: 4.0...6.0))
            appendLog(
                time: t,
                title: "乱気流",
                detail: "短い乱気流 — 針路と高度を保て",
                tone: .warn,
                position: sim.state.position
            )
            transport.send(.event(.turbulence), reliable: true)
        } else if !sim.mission.storms.isEmpty, sim.nudgeRandomStorm() {
            // Near approach: prefer storm shift over turbulence
            transport.send(.event(.stormShift), reliable: true)
            sampleStormOffsets(sim: sim, force: true)
        } else {
            return
        }

        lastPilotActivitySimTime = t
        lastAtcActivitySimTime = t
        idleThresholdSec = Double.random(in: 7...10)
        nextIdleEventAfterSimTime = t + 18
    }

    /// Solo: rare gentle course changes on top of continuous slow wander (in the sim).
    private func maybeNudgeSoloStorms(sim: FlightSimulator) {
        guard isSolo else { return }
        let t = sim.state.simTime
        guard t >= nextSoloStormNudgeSimTime else { return }
        nextSoloStormNudgeSimTime = t + Double.random(in: 45...75)
        guard !sim.mission.storms.isEmpty else { return }

        if sim.nudgeRandomStorm(distance: 400...1_200) {
            sampleStormOffsets(sim: sim, force: true)
        }
    }

    private func sampleStormOffsetsIfNeeded(sim: FlightSimulator, animating: Bool) {
        guard animating || sim.state.simTime - lastStormSampleSimTime >= 2.0 else { return }
        if animating || sim.stormOffsets.contains(where: { simd_length($0) > 1 }) {
            sampleStormOffsets(sim: sim, force: false)
        }
    }

    private func sampleStormOffsets(sim: FlightSimulator, force: Bool) {
        let t = sim.state.simTime
        if !force, t - lastStormSampleSimTime < 0.45 { return }
        stormOffsetSamples.append(StormOffsetSample(t: t, offsets: sim.stormOffsets))
        lastStormSampleSimTime = t
        if stormOffsetSamples.count > 120 {
            stormOffsetSamples.removeFirst(stormOffsetSamples.count - 120)
        }
    }

    private func makeStats(from sim: FlightSimulator, flightTime: Double) -> GameStats {
        let mission = sim.mission
        let midTime = flightTime * 0.5
        // Ensure the final position is on the track for playback
        if let last = trackPath.last {
            if Geo.distance(last.position, sim.state.position) > 1 || abs(last.t - flightTime) > 0.2 {
                trackPath.append(TrackPoint(sim.state.position, t: flightTime))
            }
        } else {
            trackPath.append(TrackPoint(sim.state.position, t: flightTime))
        }
        return GameStats(
            flightTime: flightTime,
            fuelRemaining: sim.state.fuelPct,
            nearMisses: sim.nearMissCount,
            trafficApproaches: sim.trafficApproachCount,
            instructionsTotal: instructionsTotal,
            wilcoCount: wilcoCount,
            unableCount: unableCount,
            compliedCount: compliedCount,
            difficulty: mission.difficulty,
            missionSeed: mission.seed,
            scenarioIDRaw: mission.scenarioID?.rawValue,
            callsign: mission.callsign,
            runwayName: mission.runway.name,
            runwayHeadingDeg: mission.runway.headingDeg,
            runwayX: mission.runway.threshold.x,
            runwayY: mission.runway.threshold.y,
            finalHeadingDeg: sim.state.headingDeg,
            finalAltitudeFt: sim.state.altitudeFt,
            finalSpeedKt: sim.state.speedKt,
            distanceToAirportM: Geo.distance(sim.state.position, mission.runway.threshold),
            birdStrikeCount: sim.birdStrikeCount,
            peakDamagePct: sim.peakDamagePct,
            roughAirSec: sim.roughAirSec,
            harshBankSec: sim.harshBankSec,
            windShearEventCount: sim.windShearEventCount,
            timeline: flightLog,
            trackPath: trackPath,
            mountains: mission.mountains.map {
                MapHazard(id: $0.id, position: $0.center, radiusM: $0.radiusM)
            },
            storms: mission.storms.enumerated().map { index, storm in
                MapHazard(id: index, position: storm.center(at: midTime), radiusM: storm.radiusM)
            },
            stormOffsetSamples: finalizedStormSamples(sim: sim),
            announcePts: announcePts,
            routeDistanceM: Geo.distance(mission.startPosition, mission.runway.threshold),
            startFuelPct: mission.startFuelPct,
            fuelEnduranceSec: mission.fuelEnduranceSec,
            cabinCallsAnswered: cabinCallsAnswered,
            cabinCallsTotal: cabinCallsTotal
        )
    }

    private func finalizedStormSamples(sim: FlightSimulator) -> [StormOffsetSample] {
        sampleStormOffsets(sim: sim, force: true)
        return stormOffsetSamples
    }

    private func satisfied(_ instruction: Instruction, state: AircraftState) -> Bool {
        switch instruction.kind {
        case .heading:
            return abs(Geo.angleDiff(Double(instruction.value), state.headingDeg)) <= 1
        case .altitude:
            return abs(Double(instruction.value) - state.altitudeFt) <= 200
        case .speed:
            return abs(Double(instruction.value) - state.speedKt) <= 10
        case .clearedToLand:
            return false
        }
    }

    // MARK: - Pilot actions

    func shareFuel() {
        guard !isSolo else { return }
        guard role == .pilot,
              phase == .playing,
              !activeWarnings.contains(.storm),
              let fuel = pilotState?.fuelPct
        else { return }
        let percent = clamp(Int(fuel.rounded()), 0, 100)
        lastSharedFuelPct = percent
        appendLog(
            time: pilotState?.simTime ?? 0,
            title: "燃料共有",
            detail: "管制官へ \(percent)% を送信",
            tone: .neutral,
            position: pilotState?.position
        )
        transport.send(.fuelReport(percent: percent))
        lastPilotActivitySimTime = pilotState?.simTime ?? lastPilotActivitySimTime
    }

    /// Solo cabin: answer the lit call light. Pressing with no call lit still counts
    /// as a raised call that went unanswered, so mashing the button lowers the rate.
    func answerCabinCall() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        if cabinCallActive {
            cabinCallsAnswered += 1
            cabinCallActive = false
            cabinCallExpiresAt = nil
            CabinAnnounceSound.playChime()
        } else {
            cabinCallsTotal += 1
        }
        scheduleNextCabinCall(after: t)
        if let sim = simulator { refreshLiveSoloScore(from: sim) }
    }

    private func scheduleNextCabinCall(after t: Double) {
        nextCabinCallAt = t + Double.random(in: cabinCallIntervalRange)
    }

    private func updateCabinCalls(sim: FlightSimulator) {
        let t = sim.state.simTime
        if cabinCallActive {
            if let expires = cabinCallExpiresAt, t >= expires {
                // Ignored — already counted in cabinCallsTotal when it lit up.
                cabinCallActive = false
                cabinCallExpiresAt = nil
                scheduleNextCabinCall(after: t)
            }
            return
        }
        guard let due = nextCabinCallAt else {
            scheduleNextCabinCall(after: t)
            return
        }
        if t >= due {
            cabinCallActive = true
            cabinCallsTotal += 1
            cabinCallExpiresAt = t + cabinCallGraceSec
            nextCabinCallAt = nil
            CabinAnnounceSound.playChime()
        }
    }

    /// Solo cabin PA: meal service (max 3). Score resolves after a 3s calm/shake check.
    func announceMeal() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        guard mealAnnounceUsesLeft > 0, mealJudgmentEndsAt == nil else { return }
        CabinAnnounceSound.playChime()
        mealAnnounceUsesLeft -= 1
        mealAnnounceRemaining = mealAnnounceUsesLeft
        mealJudgmentEndsAt = t + 3
        mealJudgmentHadShake = isCabinShaking
        mealJudgmentPending = true
        appendLog(
            time: t,
            title: "機内食 提供開始",
            detail: "3秒判定（残\(mealAnnounceUsesLeft)回）",
            tone: .neutral,
            position: pilotState?.position
        )
        if let sim = simulator { refreshLiveSoloScore(from: sim) }
    }

    /// Solo cabin PA: toggle seatbelt sign on/off.
    func toggleSeatbeltAnnounce() {
        if seatbeltFastened {
            announceSeatbeltOff()
        } else {
            announceSeatbeltOn()
        }
    }

    /// Solo cabin PA: fasten seatbelts.
    func announceSeatbeltOn() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        CabinAnnounceSound.playChime()
        seatbeltFastened = true
        appendLog(time: t, title: "着用指示", detail: "シートベルト", tone: .neutral, position: pilotState?.position)
    }

    /// Solo cabin PA: seatbelts may be removed.
    func announceSeatbeltOff() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        CabinAnnounceSound.playChime()
        seatbeltFastened = false
        appendLog(time: t, title: "任意着用", detail: "シートベルト", tone: .warn, position: pilotState?.position)
    }

    /// Solo cabin PA: prepare for landing (+900 within 60s, −900 if the window expires).
    func announceLandingSoon() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        guard landingAnnounceUsesLeft > 0 else { return }
        CabinAnnounceSound.playChime()
        landingAnnounceUsesLeft -= 1
        landingAnnounceRemaining = landingAnnounceUsesLeft
        landingAnnounceAt = t
        landingAnnouncePending = true
        appendLog(time: t, title: "まもなく着陸", detail: "1分以内の着陸で +900／超過で −900", tone: .neutral, position: pilotState?.position)
        if let sim = simulator { refreshLiveSoloScore(from: sim) }
    }

    /// Solo cabin PA: cabin greeting — hold controls still for 10s.
    func announceGreeting() {
        guard isSolo, phase == .playing, let t = pilotState?.simTime else { return }
        guard greetingAnnounceUsesLeft > 0, greetingEndsAt == nil else { return }
        CabinAnnounceSound.playChime()
        greetingAnnounceUsesLeft -= 1
        greetingAnnounceRemaining = greetingAnnounceUsesLeft
        greetingEndsAt = t + 10
        greetingPending = true
        // Lock the current stick/throttle as the baseline for “no operation”.
        lastFlightControls = flightControls
        lastAircraftSystems = aircraftSystems
        appendLog(
            time: t,
            title: "機内挨拶 開始",
            detail: "10秒操作禁止（残\(greetingAnnounceUsesLeft)回）",
            tone: .neutral,
            position: pilotState?.position
        )
        if let sim = simulator { refreshLiveSoloScore(from: sim) }
    }

    // MARK: - Tutorial

    var isTutorial: Bool { scenarioID == .tutorial }

    var tutorialStep: TutorialStep? {
        guard isTutorial, tutorialIndex < SoloTutorial.steps.count else { return nil }
        return SoloTutorial.steps[tutorialIndex]
    }

    var tutorialStepCount: Int { SoloTutorial.steps.count }

    /// Live line for the current step (e.g. remaining degrees / feet).
    var tutorialProgressText: String? {
        guard let step = tutorialStep, let progress = step.progress,
              let snapshot = tutorialSnapshot()
        else { return nil }
        return progress(snapshot)
    }

    /// Advances the steps that just wait for the player to read them.
    func advanceTutorial() {
        guard let step = tutorialStep, step.waitsForTap else { return }
        tutorialIndex += 1
    }

    private func tutorialSnapshot() -> TutorialSnapshot? {
        guard let state = pilotState, let mission else { return nil }
        return TutorialSnapshot(
            state: state,
            controls: flightControls,
            mission: mission,
            startThrottle: tutorialStartThrottle,
            landingAnnouncePending: landingAnnouncePending
        )
    }

    private func updateTutorial() {
        guard let step = tutorialStep, let isDone = step.isDone,
              let snapshot = tutorialSnapshot()
        else { return }
        if isDone(snapshot) {
            tutorialIndex += 1
        }
    }

    private var isCabinShaking: Bool {
        activeWarnings.contains(.turbulence)
            || activeWarnings.contains(.storm)
            || activeWarnings.contains(.windShear)
    }

    private func updateSoloAnnounceScoring(
        sim: FlightSimulator,
        dt: Double,
        shaking: Bool,
        pilotInputChanged: Bool
    ) {
        updateCabinCalls(sim: sim)

        if seatbeltFastened {
            // Calm: −0.5/s. Shaking: no seatbelt wear penalty.
            if !shaking {
                announcePts -= 0.5 * dt
            }
        } else if shaking {
            announcePts -= 5.0 * dt
        }

        if greetingEndsAt != nil {
            if pilotInputChanged {
                greetingEndsAt = nil
                greetingPending = false
                announcePts -= 200
                appendLog(
                    time: sim.state.simTime,
                    title: "機内挨拶 中断",
                    detail: "操作あり — −200",
                    tone: .bad,
                    position: sim.state.position
                )
            } else if let end = greetingEndsAt, sim.state.simTime >= end {
                greetingEndsAt = nil
                greetingPending = false
                announcePts += 250
                appendLog(
                    time: sim.state.simTime,
                    title: "機内挨拶 完了",
                    detail: "静止を維持 — +250",
                    tone: .good,
                    position: sim.state.position
                )
            }
        }

        if let end = mealJudgmentEndsAt {
            if shaking {
                mealJudgmentHadShake = true
            }
            if sim.state.simTime >= end {
                mealJudgmentEndsAt = nil
                mealJudgmentPending = false
                if mealJudgmentHadShake {
                    announcePts -= 100
                    appendLog(
                        time: sim.state.simTime,
                        title: "機内食提供ミス",
                        detail: "揺れあり — −100",
                        tone: .bad,
                        position: sim.state.position
                    )
                } else {
                    announcePts += 100
                    appendLog(
                        time: sim.state.simTime,
                        title: "機内食 提供完了",
                        detail: "穏やか — +100",
                        tone: .good,
                        position: sim.state.position
                    )
                }
            }
        }

        if let at = landingAnnounceAt {
            let elapsed = sim.state.simTime - at
            landingAnnouncePending = elapsed <= 60
            if elapsed > 60 {
                landingAnnounceAt = nil
                landingAnnouncePending = false
                announcePts -= 900
                appendLog(
                    time: sim.state.simTime,
                    title: "誤着陸アナウンス",
                    detail: "予告から1分超過 — −900",
                    tone: .bad,
                    position: sim.state.position
                )
            }
        } else {
            landingAnnouncePending = false
        }
    }

    private func finalizeLandingAnnounceBonus(outcome: GameOutcome, flightTime: Double) {
        guard outcome.isWin, let at = landingAnnounceAt, flightTime - at <= 60 else {
            landingAnnouncePending = false
            return
        }
        announcePts += 900
        landingAnnounceAt = nil
        landingAnnouncePending = false
        appendLog(
            time: flightTime,
            title: "まもなく着陸",
            detail: "予告どおり着陸 — +900",
            tone: .good,
            position: pilotState?.position
        )
    }

    private func refreshLiveSoloScore(from sim: FlightSimulator) {
        guard isSolo else {
            liveSoloScore = 0
            return
        }
        let mission = sim.mission
        let stats = GameStats(
            flightTime: sim.state.simTime,
            fuelRemaining: sim.state.fuelPct,
            nearMisses: sim.nearMissCount,
            trafficApproaches: sim.trafficApproachCount,
            difficulty: mission.difficulty,
            missionSeed: mission.seed,
            scenarioIDRaw: mission.scenarioID?.rawValue,
            birdStrikeCount: sim.birdStrikeCount,
            peakDamagePct: sim.peakDamagePct,
            roughAirSec: sim.roughAirSec,
            harshBankSec: sim.harshBankSec,
            windShearEventCount: sim.windShearEventCount,
            announcePts: announcePts,
            routeDistanceM: Geo.distance(mission.startPosition, mission.runway.threshold),
            startFuelPct: mission.startFuelPct,
            fuelEnduranceSec: mission.fuelEnduranceSec,
            cabinCallsAnswered: cabinCallsAnswered,
            cabinCallsTotal: cabinCallsTotal
        )
        liveSoloScore = stats.soloScore(outcome: .landed)
    }

    /// Manual reject for flight directives only.
    func rejectInstruction(_ instruction: Instruction) {
        guard !activeWarnings.contains(.storm) else { return }
        guard instruction.kind.isFlightDirective else { return }
        respond(to: instruction, with: .unable)
    }

    func respond(to instruction: Instruction, with response: PilotResponse) {
        guard !activeWarnings.contains(.storm) else { return }
        guard instruction.kind.isFlightDirective else { return }
        guard let idx = inbox.firstIndex(of: instruction) else { return }
        inbox.remove(at: idx)
        lastResponse = (instruction, response)
        lastPilotActivitySimTime = pilotState?.simTime ?? lastPilotActivitySimTime
        transport.send(.response(id: instruction.id, response: response))
        switch response {
        case .wilco:
            wilcoCount += 1
            compliedCount += 1
            appendLog(
                time: pilotState?.simTime ?? 0,
                title: "了解",
                detail: instruction.shortText,
                tone: .good,
                position: pilotState?.position
            )
        case .unable:
            unableCount += 1
            appendLog(
                time: pilotState?.simTime ?? 0,
                title: "指示を拒否",
                detail: instruction.shortText,
                tone: .warn,
                position: pilotState?.position
            )
        }
    }

    private func receiveLandingClearance(_ instruction: Instruction) {
        lastAtcActivitySimTime = pilotState?.simTime ?? lastAtcActivitySimTime
        guard !activeWarnings.contains(.storm) else { return }
        guard !clearedToLand else {
            transport.send(.response(id: instruction.id, response: .wilco))
            return
        }
        clearedToLand = true
        appendLog(
            time: pilotState?.simTime ?? 0,
            title: "着陸許可",
            detail: "管制官より着陸を許可された",
            tone: .good,
            position: pilotState?.position
        )
        transport.send(.response(id: instruction.id, response: .wilco))
    }

    // MARK: - ATC actions

    func sendInstruction(kind: InstructionKind, value: Int) {
        guard phase == .playing, !radarContactLost, !linkInterrupted else { return }
        if kind == .clearedToLand, landingClearanceSent { return }
        let instruction = Instruction(kind: kind, value: value)
        if kind.isFlightDirective {
            instructionsTotal += 1
        }
        atcLog.append(ATCLogEntry(instruction: instruction, time: latestSnapshot?.simTime ?? 0))
        transport.send(.instruction(instruction))
    }

    var landingClearanceSent: Bool {
        atcLog.contains { $0.instruction?.kind == .clearedToLand }
    }

    // MARK: - Result / restart

    func requestRestart() {
        guard phase == .result, !localRestartRequested else { return }
        localRestartRequested = true
        if role == .pilot { restartSeed = Mission.newSeed() }
        transport.send(.restart(
            seed: role == .pilot ? restartSeed : nil,
            difficulty: localDifficultyPreference
        ))
        tryRestart()
    }

    private func tryRestart() {
        guard phase == .result, localRestartRequested else { return }
        if !isSolo {
            guard remoteRestartRequested, let seed = restartSeed else { return }
            if let remote = remoteDifficultyPreference {
                difficulty = Self.resolvedDifficulty(localDifficultyPreference, remote, seed: seed)
            }
            resetForNewGame(seed: seed)
        } else {
            guard let seed = restartSeed else { return }
            resetForNewGame(seed: seed)
        }
    }

    /// Unlike the opening handshake — where only the pilot picks and then sends
    /// the answer over — a restart is resolved on both devices at once, so it has
    /// to come out the same on each. The coin flip is taken from the shared seed;
    /// each side's own generator used to take it, which handed the two players
    /// missions built from different difficulties half the time whenever their
    /// preferences disagreed. Order-independent, because the two roles hold the
    /// same pair the other way round.
    private static func resolvedDifficulty(
        _ a: Difficulty,
        _ b: Difficulty,
        seed: UInt64
    ) -> Difficulty {
        guard a != b else { return a }
        let order = Difficulty.allCases
        let pair = [a, b].sorted {
            (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0)
        }
        return seed.isMultiple(of: 2) ? pair[0] : pair[1]
    }

    private func resetForNewGame(seed: UInt64) {
        tickTimer?.invalidate()
        tickTimer = nil
        if let scenarioID {
            mission = SoloScenario.makeMission(id: scenarioID, seed: seed, difficulty: difficulty)
        } else {
            mission = Mission(seed: seed, difficulty: difficulty)
        }
        phase = .briefing
        localReady = false
        remoteReady = false
        localRestartRequested = false
        remoteRestartRequested = false
        restartSeed = nil
        remoteDifficultyPreference = nil
        simulator = nil
        pilotState = nil
        stormOffsets = []
        activeWarnings = []
        inbox = []
        clearedToLand = false
        lastResponse = nil
        lastSharedFuelPct = nil
        latestSnapshot = nil
        trail = []
        atcLog = []
        nearMissTotal = 0
        landingClearanceAcknowledged = false
        sharedFuelPct = nil
        radarContactLost = false
        contactTimeoutTask?.cancel()
        contactTimeoutTask = nil
        outcome = nil
        finalStats = nil
        instructionsTotal = 0
        wilcoCount = 0
        unableCount = 0
        compliedCount = 0
        flightLog = []
        trackPath = []
        wasInStorm = false
        fuelLowLogged = false
        wasTurbulence = false
        wasWindShear = false
        lastBirdStrikeCount = 0
        didLogLiftoff = false
        isAirborne = true
        lastFlightControls = ManualFlightControls()
        lastAircraftSystems = AircraftSystems()
        lastPilotActivitySimTime = 0
        lastAtcActivitySimTime = 0
        idleThresholdSec = Double.random(in: 7...10)
        nextIdleEventAfterSimTime = 25.0
        nextSoloStormNudgeSimTime = 6.0
        stormOffsetSamples = []
        lastStormSampleSimTime = -1
        announcePts = 0
        landingAnnounceAt = nil
        landingAnnounceUsesLeft = 1
        mealAnnounceUsesLeft = 3
        mealJudgmentEndsAt = nil
        mealJudgmentHadShake = false
        greetingAnnounceUsesLeft = 1
        greetingEndsAt = nil
        nextCabinCallAt = nil
        cabinCallExpiresAt = nil
        cabinCallActive = false
        cabinCallsAnswered = 0
        cabinCallsTotal = 0
        liveSoloScore = 0
        rankingSubmission = nil
        seatbeltFastened = true
        landingAnnouncePending = false
        landingAnnounceRemaining = 1
        mealAnnounceRemaining = 3
        mealJudgmentPending = false
        greetingAnnounceRemaining = 1
        greetingPending = false
        tutorialIndex = 0
        tutorialStartThrottle = ManualFlightControls().throttle
        flightControls = ManualFlightControls()
        aircraftSystems = AircraftSystems()
        if autoReady {
            after(1.0) { [weak self] in self?.setReady() }
        }
    }

    private func finishLocally(outcome: GameOutcome, stats: GameStats) {
        if isSolo, !isTutorial {
            if outcome.isWin {
                SoloProgress.markCleared(stats.difficulty)
            }
            // A crash still ranks — it already keeps only 60% of the score, and
            // dropping it entirely would make retiring a free reroll.
            rankingSubmission = GameCenterService.shared.submit(
                score: stats.soloScore(outcome: outcome),
                difficulty: stats.difficulty
            )
        }
        tickTimer?.invalidate()
        tickTimer = nil
        contactTimeoutTask?.cancel()
        FlightAmbientSound.stop()
        self.outcome = outcome
        finalStats = stats
        phase = .result
        UIApplication.shared.isIdleTimerDisabled = false
        log.info("OUTCOME \(outcome.title) stars=\(stats.stars(outcome: outcome)) time=\(Int(stats.flightTime))s fuel=\(Int(stats.fuelRemaining))%")
    }

    // MARK: - Inbound messages

    private func handle(_ message: GameMessage) {
        switch message {
        case .difficultyPreference(let preference):
            guard !isDemo else { return }
            remoteDifficultyPreference = preference
            resolveDifficultyIfReady()

        case .missionProposal(let seed, let difficulty):
            guard role == .atc, phase == .waitingMission else { return }
            self.difficulty = difficulty
            mission = Mission(seed: seed, difficulty: difficulty)
            phase = .briefing
            log.info("mission received seed=\(seed) difficulty=\(difficulty.rawValue)")
            if autoReady {
                after(1.0) { [weak self] in self?.setReady() }
            }

        case .ready:
            remoteReady = true
            tryBegin()

        case .begin:
            guard role == .atc, phase == .briefing else { return }
            startPlaying()

        case .state(let snapshot):
            guard role == .atc else { return }
            // `.begin` is a single message with no reply. If it went missing the
            // radar would stay dark through a flight that is already under way,
            // so the first snapshot doubles as the start signal.
            if phase == .briefing, mission != nil {
                log.info("snapshot before begin — starting from it instead")
                startPlaying()
            }
            guard phase == .playing else { return }
            latestSnapshot = snapshot
            radarContactLost = false
            scheduleContactTimeout()
            if let last = trail.last {
                if Geo.distance(last, snapshot.position) > 500 {
                    trail.append(snapshot.position)
                    if trail.count > 90 { trail.removeFirst() }
                }
            } else {
                trail.append(snapshot.position)
            }

        case .fuelReport(let percent):
            guard role == .atc, phase == .playing else { return }
            let reported = clamp(percent, 0, 100)
            sharedFuelPct = reported
            appendATCNotice("燃料情報を受信: \(reported)%", isAlert: false)

        case .instruction(let instruction):
            guard role == .pilot, phase == .playing else { return }
            guard !activeWarnings.contains(.storm) else { return }
            lastAtcActivitySimTime = pilotState?.simTime ?? lastAtcActivitySimTime
            if instruction.kind == .clearedToLand {
                receiveLandingClearance(instruction)
                return
            }
            instructionsTotal += 1
            inbox.append(instruction)
            appendLog(
                time: pilotState?.simTime ?? 0,
                title: "指示受信",
                detail: instruction.shortText,
                tone: .neutral,
                position: pilotState?.position
            )
            if autoPilot {
                after(1.0) { [weak self] in self?.respond(to: instruction, with: .wilco) }
            }

        case .response(let id, let response):
            guard role == .atc else { return }
            if let idx = atcLog.firstIndex(where: { $0.instruction?.id == id }) {
                atcLog[idx].response = response
                if response == .wilco, atcLog[idx].instruction?.kind == .clearedToLand {
                    landingClearanceAcknowledged = true
                }
            }

        case .event(let event):
            guard role == .atc else { return }
            switch event {
            case .nearMiss(let total, let callsign, let distanceM, _):
                nearMissTotal = total
                let distanceText: String
                if distanceM >= 1000 {
                    distanceText = String(format: "%.1f km", distanceM / 1000)
                } else {
                    distanceText = String(format: "%.0f m", distanceM)
                }
                appendATCNotice("他機接近 \(callsign)（\(distanceText)）", isAlert: true)
            case .stormShift:
                break
            case .turbulence:
                appendATCNotice("乱気流発生 — 針路・高度の再指示を", isAlert: true)
            case .birdStrike, .windShear:
                break
            }

        case .gameOver(let outcome, let stats):
            guard role == .atc, phase == .playing else { return }
            finishLocally(outcome: outcome, stats: stats)

        case .restart(let seed, let preference):
            guard phase == .result else {
                // We have already restarted, so our own restart never landed and
                // the peer is still on the result screen waiting for it. Say it
                // again, carrying the seed of the flight actually loaded — with
                // the preference rather than the resolved difficulty, so the peer
                // arrives at the same answer we did.
                if role == .pilot, phase == .briefing, let mission {
                    transport.send(.restart(
                        seed: mission.seed,
                        difficulty: localDifficultyPreference
                    ))
                }
                return
            }
            remoteRestartRequested = true
            if let seed { restartSeed = seed }
            if let preference { remoteDifficultyPreference = preference }
            tryRestart()
        }
    }

    private func sendDifficultyPreference() {
        transport.send(.difficultyPreference(localDifficultyPreference))
    }

    /// Every step of the peer handshake is one message with no reply —
    /// `difficultyPreference`, `missionProposal`, `ready`, `restart` — so one
    /// that goes missing leaves both devices waiting on each other with nothing
    /// to retry it. The transport now queues what it cannot send, but a message
    /// written while the link only *looks* up is still lost, so the side that is
    /// waiting keeps restating what it needs until the phase moves on.
    private func startHandshakeKeepAlive() {
        handshakeKeepAliveTask?.cancel()
        handshakeKeepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.handshakeResendInterval)
                guard !Task.isCancelled, let self else { return }
                self.resendPendingHandshake()
            }
        }
    }

    private func resendPendingHandshake() {
        guard !isDemo, !isSolo, !linkInterrupted else { return }
        switch phase {
        case .waitingMission:
            // The pilot cannot pick a mission before it hears the ATC's
            // preference, and the ATC cannot leave this phase before the
            // mission arrives. Both restate their own half.
            transport.send(.difficultyPreference(localDifficultyPreference))
        case .briefing:
            // A ready from the peer proves it has the mission, so until then the
            // proposal is worth repeating. The ATC ignores a duplicate.
            if role == .pilot, let mission, !remoteReady {
                transport.send(.missionProposal(seed: mission.seed, difficulty: mission.difficulty))
            }
            if localReady, !remoteReady {
                transport.send(.ready)
            }
        case .playing:
            break
        case .result:
            if localRestartRequested, !remoteRestartRequested {
                transport.send(.restart(
                    seed: role == .pilot ? restartSeed : nil,
                    difficulty: localDifficultyPreference
                ))
            }
        }
    }

    private func resolveDifficultyIfReady() {
        guard !isDemo, !isSolo, let remote = remoteDifficultyPreference else { return }
        guard role == .pilot, mission == nil, phase == .waitingMission else { return }

        difficulty = [localDifficultyPreference, remote].randomElement() ?? localDifficultyPreference
        log.info("difficulty resolved local=\(self.localDifficultyPreference.rawValue) remote=\(remote.rawValue) chosen=\(self.difficulty.rawValue)")

        let m = Mission(seed: Mission.newSeed(), difficulty: difficulty)
        mission = m
        phase = .briefing
        after(0.3) { [weak self] in
            guard let self, let mission = self.mission else { return }
            self.transport.send(.missionProposal(seed: mission.seed, difficulty: mission.difficulty))
        }
        if autoReady {
            after(1.0) { [weak self] in self?.setReady() }
        }
    }

    private func appendATCNotice(_ text: String, isAlert: Bool) {
        atcLog.append(
            ATCLogEntry(notice: text, isAlert: isAlert, time: latestSnapshot?.simTime ?? 0)
        )
    }

    private func appendLog(
        time: Double,
        title: String,
        detail: String,
        tone: FlightLogTone,
        position: SIMD2<Double>? = nil
    ) {
        flightLog.append(
            FlightLogEntry(time: time, title: title, detail: detail, tone: tone, position: position)
        )
    }

    private func recordTrack(_ position: SIMD2<Double>, at t: Double) {
        if let last = trackPath.last {
            let moved = Geo.distance(last.position, position) >= 450
            let aged = (t - last.t) >= 3.0
            if moved || aged {
                trackPath.append(TrackPoint(position, t: t))
            }
        } else {
            trackPath.append(TrackPoint(position, t: t))
        }
        if trackPath.count > 220 {
            trackPath.removeFirst(trackPath.count - 220)
        }
    }

    private func scheduleContactTimeout() {
        contactTimeoutTask?.cancel()
        // Snapshots already in flight when the game paused must not restart the
        // watchdog the pause just cancelled.
        guard !isPausedForUI, !linkInterrupted else { return }
        contactTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self, self.phase == .playing else { return }
            guard !self.radarContactLost, !self.linkInterrupted else { return }
            self.radarContactLost = true
            self.appendATCNotice("通信途絶 — 雷雲内のため指示・通信不可", isAlert: true)
        }
    }

    private func after(_ seconds: Double, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
    }
}
