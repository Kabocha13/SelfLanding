import SwiftUI

/// Runs both halves of a co-op match on one device: two coordinators wired to
/// each other through the loopback transport, so the pilot cockpit and the ATC
/// console are the real screens, not mock-ups.
@MainActor
final class CoopTutorialSession: ObservableObject {
    let pilot: GameCoordinator
    let atc: GameCoordinator

    /// Which screen is on show. Follows the current step, but the player can flip freely.
    @Published var displayedRole: Role = .atc
    @Published private(set) var stepIndex = 0

    private let hub = LocalLoopbackHub()
    private var didStart = false

    init() {
        let mission = CoopTutorial.makeMission()
        pilot = GameCoordinator(
            role: .pilot,
            transport: LocalLoopbackTransport(hub: hub),
            mission: mission
        )
        atc = GameCoordinator(
            role: .atc,
            transport: LocalLoopbackTransport(hub: hub),
            mission: mission
        )
    }

    /// Skips the briefing handshake — the tutorial itself is the briefing.
    func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        pilot.setReady()
        atc.setReady()
    }

    func stop() {
        pilot.stop()
        atc.stop()
    }

    var step: CoopTutorialStep? {
        guard stepIndex < CoopTutorial.steps.count else { return nil }
        return CoopTutorial.steps[stepIndex]
    }

    var stepCount: Int { CoopTutorial.steps.count }

    var isFinished: Bool { stepIndex >= CoopTutorial.steps.count }

    /// `from` guards against a stale advance when steps chain in one update.
    func advance(from index: Int) {
        guard index == stepIndex, stepIndex < CoopTutorial.steps.count else { return }
        stepIndex += 1
        if let role = step?.role, role != displayedRole {
            displayedRole = role
        }
    }

    /// No snapshot before the sim is running — a zeroed state would satisfy the
    /// altitude / speed step on its own.
    func snapshot() -> CoopTutorialSnapshot? {
        guard let state = pilot.pilotState else { return nil }
        let sent = atc.atcLog.compactMap(\.instruction)
        return CoopTutorialSnapshot(
            state: state,
            systems: pilot.aircraftSystems,
            acknowledgedCount: pilot.wilcoCount,
            pendingHeadingDeg: pilot.inbox.first(where: { $0.kind == .heading })?.value,
            fuelShared: pilot.lastSharedFuelPct != nil,
            sentCount: sent.filter(\.kind.isFlightDirective).count,
            sentKinds: Set(sent.map(\.kind)),
            clearanceSent: atc.landingClearanceSent
        )
    }
}

/// Entry point from the lobby. Restarting drops the whole session and builds a fresh one.
struct CoopTutorialHostView: View {
    let onExit: () -> Void

    @State private var runID = UUID()

    var body: some View {
        CoopTutorialRunView(onExit: onExit, onRestart: { runID = UUID() })
            .id(runID)
    }
}

private struct CoopTutorialRunView: View {
    let onExit: () -> Void
    let onRestart: () -> Void

    @StateObject private var session = CoopTutorialSession()

    var body: some View {
        CoopTutorialStageView(
            session: session,
            pilot: session.pilot,
            atc: session.atc,
            onExit: onExit,
            onRestart: onRestart
        )
        .onAppear {
            OrientationLock.lockPortrait()
            session.startIfNeeded()
        }
        .onDisappear {
            session.stop()
            OrientationLock.lockPortrait()
        }
    }
}

/// Observing both coordinators here keeps the body re-evaluating while the
/// flight runs, which is what drives step completion.
private struct CoopTutorialStageView: View {
    @ObservedObject var session: CoopTutorialSession
    @ObservedObject var pilot: GameCoordinator
    @ObservedObject var atc: GameCoordinator
    let onExit: () -> Void
    let onRestart: () -> Void

    @State private var showExitConfirm = false
    /// The consoles need the height, so the coaching text folds away on demand.
    @State private var coachExpanded = true

    private var snapshot: CoopTutorialSnapshot? { session.snapshot() }

    private var stepDone: Bool {
        guard let step = session.step, let isDone = step.isDone, let snapshot else { return false }
        return isDone(snapshot)
    }

    private var probe: StepProbe {
        StepProbe(index: session.stepIndex, done: stepDone)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            if pilot.phase == .result, let outcome = pilot.outcome, let stats = pilot.finalStats {
                ResultView(
                    game: pilot,
                    outcome: outcome,
                    stats: stats,
                    onExit: onExit,
                    onRestart: onRestart
                )
            } else {
                // The coaching panel floats so each console keeps the exact
                // layout it has in a real match.
                ZStack(alignment: .top) {
                    roleStage
                    coachBar
                }
            }

            if session.isFinished {
                completionOverlay
            } else if showExitConfirm {
                exitConfirmOverlay
            }
        }
        .foregroundStyle(.white)
        .onChange(of: probe) { _, current in
            if current.done {
                session.advance(from: current.index)
            }
        }
        .onChange(of: session.stepIndex) { _, _ in
            withAnimation(.easeInOut(duration: 0.2)) { coachExpanded = true }
        }
        .onChange(of: showExitConfirm) { _, presented in
            guard !session.isFinished else { return }
            pilot.setPausedForUI(presented)
        }
        .onChange(of: session.isFinished) { _, finished in
            // The tutorial stops at the clearance; the flight is not meant to
            // keep running behind the completion card.
            if finished {
                showExitConfirm = false
                pilot.setPausedForUI(true)
                atc.setPausedForUI(true)
            }
        }
    }

    // MARK: - Stage

    @ViewBuilder
    private var roleStage: some View {
        Group {
            switch session.displayedRole {
            case .pilot:
                if pilot.phase == .playing {
                    PilotView(game: pilot, managesOrientation: false)
                } else {
                    stageWaiting("コックピットを準備中…")
                }
            case .atc:
                if atc.phase == .playing {
                    ATCView(game: atc)
                } else {
                    stageWaiting("管制卓を準備中…")
                }
            }
        }
        .environment(\.coopTutorialTarget, activeTarget)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Only highlight while the player is looking at the screen the step is about.
    private var activeTarget: CoopTutorialTarget {
        guard let step = session.step, step.role == session.displayedRole else { return .none }
        return step.target
    }

    private func stageWaiting(_ text: String) -> some View {
        VStack(spacing: 12) {
            ProgressView().tint(Theme.accent)
            Text(text)
                .font(Theme.caption)
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Coach bar

    private var coachBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    showExitConfirm = true
                } label: {
                    Image(systemName: "xmark")
                        .font(Theme.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                roleSwitcher

                Text(session.isFinished ? "完了" : "\(session.stepIndex + 1)/\(session.stepCount)")
                    .font(Theme.instrument(11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
                    .monospacedDigit()
            }

            coachCard
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
        .padding(.horizontal, 8)
    }

    private var roleSwitcher: some View {
        HStack(spacing: 0) {
            ForEach([Role.pilot, Role.atc], id: \.self) { role in
                let selected = session.displayedRole == role
                let isStepRole = session.step?.role == role
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        session.displayedRole = role
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(role.displayName)
                            .font(Theme.caption2.weight(.bold))
                        if isStepRole, !selected {
                            Circle()
                                .fill(Theme.lcdAmber)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(selected ? .black : .white.opacity(0.55))
                    .background {
                        if selected {
                            Capsule(style: .continuous)
                                .fill(role == .pilot ? Theme.cyan : Theme.magenta)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule(style: .continuous))
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var coachCard: some View {
        if let step = session.step {
            let onStepScreen = step.role == session.displayedRole
            let progressText = onStepScreen
                ? step.progress.flatMap { text in snapshot.map(text) }
                : nil

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { coachExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(step.role.displayName)
                            .font(Theme.label(8))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(step.role == .pilot ? Theme.cyan : Theme.magenta)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))

                        Text(step.title)
                            .font(Theme.instrument(13, weight: .bold))
                            .foregroundStyle(Theme.lcdAmber)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.down")
                            .font(Theme.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.35))
                            .rotationEffect(.degrees(coachExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if coachExpanded {
                    Text(step.detail)
                        .font(Theme.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if progressText != nil || !onStepScreen || step.waitsForTap {
                    HStack(spacing: 8) {
                        if let progressText {
                            Text(progressText)
                                .font(Theme.instrument(10, weight: .bold))
                                .foregroundStyle(Theme.lcdGreen)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.black.opacity(0.4))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }

                        if !onStepScreen {
                            actionButton("\(step.role.displayName)の画面へ", wide: true) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    session.displayedRole = step.role
                                }
                            }
                        } else if step.waitsForTap {
                            actionButton("次へ", wide: progressText == nil) {
                                session.advance(from: session.stepIndex)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.lcdGreen)
                Text("ひととおり体験しました。")
                    .font(Theme.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func actionButton(
        _ title: String,
        wide: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.label(10))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.black)
                .frame(maxWidth: wide ? .infinity : nil)
                .padding(.horizontal, wide ? 8 : 14)
                .padding(.vertical, 7)
                .background(Theme.lcdAmber)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Completion

    private var completionOverlay: some View {
        ZStack {
            Color.black.opacity(0.82).ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "checkmark.seal.fill")
                    .font(Theme.display(46))
                    .foregroundStyle(Theme.lcdGreen)

                Text("チュートリアル完了")
                    .font(Theme.title3.weight(.bold))

                VStack(spacing: 10) {
                    Button(action: onExit) {
                        Text("ホームへ")
                            .font(Theme.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(.black)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: onRestart) {
                        Text("もう一度")
                            .font(Theme.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(.white.opacity(0.85))
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
            .frame(maxWidth: 360)
            .background(Theme.instrumentFace)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.lcdGreen.opacity(0.35), lineWidth: 1)
            )
            .padding(.horizontal, 28)
        }
    }

    // MARK: - Exit

    private var exitConfirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture { showExitConfirm = false }

            VStack(spacing: 16) {
                Text("チュートリアルをやめますか？")
                    .font(Theme.title3.weight(.semibold))
                Text("進み具合は保存されません。")
                    .font(Theme.subheadline)
                    .foregroundStyle(.white.opacity(0.7))

                HStack(spacing: 12) {
                    Button {
                        showExitConfirm = false
                    } label: {
                        Text("続ける")
                            .font(Theme.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white.opacity(0.85))
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showExitConfirm = false
                        onExit()
                    } label: {
                        Text("やめる")
                            .font(Theme.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white)
                            .background(Theme.alertRed)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: 360)
            .background(Theme.instrumentFace)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 28)
        }
    }
}

/// Step index travels with the flag so a step that opens already-satisfied still fires.
private struct StepProbe: Equatable {
    let index: Int
    let done: Bool
}
