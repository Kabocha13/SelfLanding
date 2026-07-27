import Foundation
import SwiftUI
import simd
import os.log

private let log = Logger(subsystem: "com.shimoda.RadarContact", category: "game")

struct ATCLogEntry: Identifiable {
    let instruction: Instruction
    let time: Double
    var response: PilotResponse?

    var id: UUID { instruction.id }
}

struct ATCBanner: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isAlert: Bool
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

    // ATC side
    @Published private(set) var latestSnapshot: AircraftSnapshot?
    @Published private(set) var trail: [SIMD2<Double>] = []
    @Published private(set) var atcLog: [ATCLogEntry] = []
    @Published private(set) var banner: ATCBanner?
    @Published private(set) var nearMissTotal = 0
    @Published private(set) var landingClearanceAcknowledged = false
    @Published private(set) var sharedFuelPct: Int?
    @Published private(set) var radarContactLost = false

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
    private var bannerDismissTask: Task<Void, Never>?
    private var contactTimeoutTask: Task<Void, Never>?

    private var instructionsTotal = 0
    private var wilcoCount = 0
    private var unableCount = 0
    private var compliedCount = 0
    @Published private(set) var flightLog: [FlightLogEntry] = []
    private var trackPath: [TrackPoint] = []
    private var wasInStorm = false
    private var fuelLowLogged = false
    private var wasTurbulence = false

    // Idle weather events (pilot-authoritative)
    private var lastFlightControls = ManualFlightControls()
    private var lastAircraftSystems = AircraftSystems()
    private var lastPilotActivitySimTime = 0.0
    private var lastAtcActivitySimTime = 0.0
    private var idleThresholdSec = Double.random(in: 7...10)
    private var nextIdleEventAfterSimTime = 25.0
    private var stormOffsetSamples: [StormOffsetSample] = []
    private var lastStormSampleSimTime = -1.0

    // Debug switches (set via launch arguments, e.g. -timeScale 4 -autopilot 1)
    private let timeScale: Double
    private let autoPilot: Bool
    private let autoReady: Bool

    init(
        role: Role,
        transport: GameTransport,
        mission: Mission? = nil,
        difficulty: Difficulty = .normal,
        isDemo: Bool = false
    ) {
        self.role = role
        self.transport = transport
        self.isDemo = isDemo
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

        if !isDemo, mission == nil {
            after(0.3) { [weak self] in
                self?.sendDifficultyPreference()
            }
        }

        if autoReady, phase == .briefing {
            after(1.0) { [weak self] in self?.setReady() }
        }
        log.info("coordinator init role=\(role.rawValue) demo=\(isDemo) difficulty=\(self.difficulty.rawValue)")
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        bannerDismissTask?.cancel()
        contactTimeoutTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        transport.onMessage = nil
        transport.shutdown()
    }

    // MARK: - Briefing

    func setReady() {
        guard phase == .briefing, !localReady else { return }
        localReady = true
        transport.send(.ready)
        tryBegin()
    }

    private func tryBegin() {
        guard phase == .briefing, localReady, remoteReady else { return }
        if role == .pilot {
            transport.send(.begin)
            startPlaying()
        }
    }

    private func startPlaying() {
        guard let mission else { return }
        phase = .playing
        UIApplication.shared.isIdleTimerDisabled = true
        log.info("phase playing role=\(self.role.rawValue) seed=\(mission.seed)")
        guard role == .pilot else { return }

        let sim = FlightSimulator(mission: mission)
        simulator = sim
        flightControls = sim.controls
        aircraftSystems = AircraftSystems()
        pilotState = sim.state
        lastTickDate = Date()
        tickCounter = 0
        flightLog = [
            FlightLogEntry(
                time: 0,
                title: "離陸",
                detail: "フライト開始 \(mission.callsign)",
                tone: .neutral,
                position: mission.startPosition
            )
        ]
        trackPath = [TrackPoint(mission.startPosition, t: 0)]
        wasInStorm = false
        fuelLowLogged = false
        wasTurbulence = false
        lastFlightControls = flightControls
        lastAircraftSystems = aircraftSystems
        lastPilotActivitySimTime = 0
        lastAtcActivitySimTime = 0
        idleThresholdSec = Double.random(in: 7...10)
        nextIdleEventAfterSimTime = 25.0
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
        let now = Date()
        let dt = min(0.1, now.timeIntervalSince(lastTickDate ?? now)) * timeScale
        lastTickDate = now

        notePilotInputIfNeeded(simTime: sim.state.simTime)

        sim.controls = flightControls
        sim.systems = aircraftSystems
        sim.clearedToLand = clearedToLand
        let out = sim.tick(dt: dt)
        pilotState = sim.state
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

        if out.warnings.contains(.fuel), !fuelLowLogged {
            fuelLowLogged = true
            appendLog(time: t, title: "燃料警告", detail: "残燃料 25% 未満", tone: .warn, position: sim.state.position)
        }

        maybeFireIdleWeatherEvent(sim: sim, inStorm: inStorm)
        sampleStormOffsetsIfNeeded(sim: sim, animating: out.stormOffsetsAnimating)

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
                case .nearMiss(let total):
                    appendLog(
                        time: t,
                        title: "ニアミス",
                        detail: "\(total)回目の接近",
                        tone: .bad,
                        position: sim.state.position
                    )
                case .stormShift, .turbulence:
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
            let stats = makeStats(from: sim, flightTime: t)
            transport.send(.gameOver(outcome: outcome, stats: stats), reliable: true)
            finishLocally(outcome: outcome, stats: stats)
        }
    }

    private func notePilotInputIfNeeded(simTime: Double) {
        if flightControls != lastFlightControls || aircraftSystems != lastAircraftSystems {
            lastPilotActivitySimTime = simTime
            lastFlightControls = flightControls
            lastAircraftSystems = aircraftSystems
        }
    }

    private func maybeFireIdleWeatherEvent(sim: FlightSimulator, inStorm: Bool) {
        let t = sim.state.simTime
        guard t >= nextIdleEventAfterSimTime else { return }
        guard !inStorm else { return }

        let pilotIdle = (t - lastPilotActivitySimTime) >= idleThresholdSec
        let atcIdle = (t - lastAtcActivitySimTime) >= idleThresholdSec
        guard pilotIdle && atcIdle else { return }

        let preferStorm = Bool.random()
        let nearApproach = Geo.distance(sim.state.position, sim.mission.runway.threshold) <= sim.mission.approachSafeRadiusM

        if preferStorm, !sim.mission.storms.isEmpty, sim.nudgeRandomStorm() {
            appendLog(
                time: t,
                title: "天候変化",
                detail: "雷雲セルが移動している",
                tone: .warn,
                position: sim.state.position
            )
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
            appendLog(
                time: t,
                title: "天候変化",
                detail: "雷雲セルが移動している",
                tone: .warn,
                position: sim.state.position
            )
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
            instructionsTotal: instructionsTotal,
            wilcoCount: wilcoCount,
            unableCount: unableCount,
            compliedCount: compliedCount,
            difficulty: mission.difficulty,
            missionSeed: mission.seed,
            callsign: mission.callsign,
            runwayName: mission.runway.name,
            runwayHeadingDeg: mission.runway.headingDeg,
            runwayX: mission.runway.threshold.x,
            runwayY: mission.runway.threshold.y,
            finalHeadingDeg: sim.state.headingDeg,
            finalAltitudeFt: sim.state.altitudeFt,
            finalSpeedKt: sim.state.speedKt,
            distanceToAirportM: Geo.distance(sim.state.position, mission.runway.threshold),
            timeline: flightLog,
            trackPath: trackPath,
            mountains: mission.mountains.map {
                MapHazard(id: $0.id, position: $0.center, radiusM: $0.radiusM)
            },
            storms: mission.storms.enumerated().map { index, storm in
                MapHazard(id: index, position: storm.center(at: midTime), radiusM: storm.radiusM)
            },
            stormOffsetSamples: finalizedStormSamples(sim: sim)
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

    /// Manual reject for flight directives only.
    func rejectInstruction(_ instruction: Instruction) {
        guard instruction.kind.isFlightDirective else { return }
        respond(to: instruction, with: .unable)
    }

    func respond(to instruction: Instruction, with response: PilotResponse) {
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
        guard phase == .playing else { return }
        if kind == .clearedToLand, landingClearanceSent { return }
        let instruction = Instruction(kind: kind, value: value)
        if kind.isFlightDirective {
            instructionsTotal += 1
        }
        atcLog.append(ATCLogEntry(instruction: instruction, time: latestSnapshot?.simTime ?? 0))
        transport.send(.instruction(instruction))
    }

    var landingClearanceSent: Bool {
        atcLog.contains { $0.instruction.kind == .clearedToLand }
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
        guard phase == .result, localRestartRequested, remoteRestartRequested, let seed = restartSeed else { return }
        if let remote = remoteDifficultyPreference {
            difficulty = [localDifficultyPreference, remote].randomElement() ?? localDifficultyPreference
        }
        resetForNewGame(seed: seed)
    }

    private func resetForNewGame(seed: UInt64) {
        tickTimer?.invalidate()
        tickTimer = nil
        mission = Mission(seed: seed, difficulty: difficulty)
        phase = .briefing
        localReady = false
        remoteReady = false
        localRestartRequested = false
        remoteRestartRequested = false
        restartSeed = nil
        remoteDifficultyPreference = nil
        simulator = nil
        pilotState = nil
        activeWarnings = []
        inbox = []
        clearedToLand = false
        lastResponse = nil
        lastSharedFuelPct = nil
        latestSnapshot = nil
        trail = []
        atcLog = []
        banner = nil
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
        lastFlightControls = ManualFlightControls()
        lastAircraftSystems = AircraftSystems()
        lastPilotActivitySimTime = 0
        lastAtcActivitySimTime = 0
        idleThresholdSec = Double.random(in: 7...10)
        nextIdleEventAfterSimTime = 25.0
        stormOffsetSamples = []
        lastStormSampleSimTime = -1
        flightControls = ManualFlightControls()
        aircraftSystems = AircraftSystems()
        if autoReady {
            after(1.0) { [weak self] in self?.setReady() }
        }
    }

    private func finishLocally(outcome: GameOutcome, stats: GameStats) {
        tickTimer?.invalidate()
        tickTimer = nil
        contactTimeoutTask?.cancel()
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
            guard role == .atc, phase == .playing else { return }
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
            showBanner(ATCBanner(text: "パイロットから燃料情報を受信: \(reported)%", isAlert: false))

        case .instruction(let instruction):
            guard role == .pilot, phase == .playing else { return }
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
            if let idx = atcLog.firstIndex(where: { $0.instruction.id == id }) {
                atcLog[idx].response = response
                if response == .wilco, atcLog[idx].instruction.kind == .clearedToLand {
                    landingClearanceAcknowledged = true
                }
            }

        case .event(let event):
            guard role == .atc else { return }
            switch event {
            case .nearMiss(let total):
                nearMissTotal = total
                showBanner(ATCBanner(text: "ニアミス発生!(\(total)回目)", isAlert: true))
            case .stormShift:
                showBanner(ATCBanner(text: "天候変化: 雷雲が移動しています", isAlert: true))
            case .turbulence:
                showBanner(ATCBanner(text: "乱気流発生 — 針路・高度の再指示を", isAlert: true))
            }

        case .gameOver(let outcome, let stats):
            guard role == .atc, phase == .playing else { return }
            finishLocally(outcome: outcome, stats: stats)

        case .restart(let seed, let preference):
            guard phase == .result else { return }
            remoteRestartRequested = true
            if let seed { restartSeed = seed }
            if let preference { remoteDifficultyPreference = preference }
            tryRestart()
        }
    }

    private func sendDifficultyPreference() {
        transport.send(.difficultyPreference(localDifficultyPreference))
    }

    private func resolveDifficultyIfReady() {
        guard !isDemo, let remote = remoteDifficultyPreference else { return }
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

    private func showBanner(_ newBanner: ATCBanner) {
        banner = newBanner
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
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
        contactTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self, self.phase == .playing else { return }
            self.radarContactLost = true
        }
    }

    private func after(_ seconds: Double, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
    }
}
