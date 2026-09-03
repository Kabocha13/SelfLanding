import SwiftUI

enum AppRoute: Equatable {
    case home
    case multiplayer(Role)
    case solo(ScenarioID, Difficulty)
    /// Single-device co-op practice covering both roles.
    case coopTutorial
}

struct RootView: View {
    @State private var route: AppRoute = .home
    // Free tier starts on the level everyone owns.
    @AppStorage("difficulty") private var difficultyRaw = Difficulty.easy.rawValue

    private var selectedDifficulty: Difficulty {
        let stored = Difficulty(rawValue: difficultyRaw) ?? .easy
        return Store.shared.allowed(stored, solo: false)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch route {
            case .home:
                HomeView(
                    onSelectRole: { role in route = .multiplayer(role) },
                    onSelectSolo: { scenario, level in route = .solo(scenario, level) },
                    onSelectCoopTutorial: { route = .coopTutorial },
                    difficulty: Binding(
                        get: { selectedDifficulty },
                        set: { difficultyRaw = $0.rawValue }
                    )
                )
            case .coopTutorial:
                CoopTutorialHostView { route = .home }
            case .multiplayer(let role):
                MultiplayerHostView(role: role, difficulty: selectedDifficulty) {
                    route = .home
                }
            case .solo(let scenario, let level):
                SoloHostView(scenarioID: scenario, difficulty: level) {
                    route = .home
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: route)
    }
}

/// Owns MultipeerSession. GameCoordinator is created only after peers connect.
struct MultiplayerHostView: View {
    let role: Role
    let difficulty: Difficulty
    let onExit: () -> Void

    @StateObject private var session: MultipeerSession
    @State private var game: GameCoordinator?
    @Environment(\.scenePhase) private var scenePhase

    init(role: Role, difficulty: Difficulty, onExit: @escaping () -> Void) {
        self.role = role
        self.difficulty = difficulty
        self.onExit = onExit
        _session = StateObject(wrappedValue: MultipeerSession(role: role))
    }

    var body: some View {
        Group {
            if let game {
                GameShellView(
                    game: game,
                    connectionLost: session.connectionState == .lost,
                    reconnectSeconds: session.connectionState == .reconnecting
                        ? session.reconnectSecondsRemaining
                        : nil,
                    onExit: {
                        game.stop()
                        onExit()
                    }
                )
            } else {
                PairingView(
                    session: session,
                    onCancel: {
                        session.shutdown()
                        onExit()
                    }
                )
            }
        }
        .onChange(of: session.connectionState) { _, state in
            if state == .connected, game == nil {
                game = GameCoordinator(role: role, transport: session, difficulty: difficulty)
            }
            game?.setLinkInterrupted(state == .reconnecting || state == .lost)
        }
        .onChange(of: scenePhase) { _, phase in
            // Multipeer drops its links in the background and nothing brings
            // them back on its own.
            guard phase == .active else { return }
            session.refreshAfterForeground()
        }
        .onAppear {
            // Pairing can sit for a while — the ATC shows a code and waits for
            // the pilot to type it — and a screen that locks stops the
            // advertiser dead, which reads as "it never connects".
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            game?.stop()
            if game == nil { session.shutdown() }
        }
    }
}

/// Single-device solo scenario host (no Multipeer).
struct SoloHostView: View {
    let scenarioID: ScenarioID
    let difficulty: Difficulty
    let onExit: () -> Void

    @StateObject private var game: GameCoordinator

    init(scenarioID: ScenarioID, difficulty: Difficulty = .normal, onExit: @escaping () -> Void) {
        self.scenarioID = scenarioID
        self.difficulty = difficulty
        self.onExit = onExit
        let mission = SoloScenario.makeMission(id: scenarioID, difficulty: difficulty)
        _game = StateObject(
            wrappedValue: GameCoordinator(
                role: .pilot,
                transport: SoloTransport(),
                mission: mission,
                isSolo: true,
                scenarioID: scenarioID
            )
        )
    }

    var body: some View {
        GameShellView(
            game: game,
            connectionLost: false,
            reconnectSeconds: nil,
            onExit: {
                game.stop()
                OrientationLock.lockPortrait()
                onExit()
            }
        )
        .onDisappear {
            game.stop()
            OrientationLock.lockPortrait()
        }
    }
}

struct GameShellView: View {
    @ObservedObject var game: GameCoordinator
    var connectionLost: Bool
    /// Non-nil while the link is down but still being retried, counting down
    /// the seconds left before the flight is called off.
    var reconnectSeconds: Int?
    let onExit: () -> Void
    @State private var showRetireConfirm = false

    var body: some View {
        ZStack {
            switch game.phase {
            case .waitingMission:
                WaitingMissionView(role: game.role, onCancel: onExit)
            case .briefing:
                if let mission = game.mission {
                    BriefingView(game: game, mission: mission, onExit: onExit)
                }
            case .playing:
                if game.role == .pilot {
                    PilotView(game: game)
                } else {
                    ATCView(game: game)
                }
            case .result:
                if let outcome = game.outcome, let stats = game.finalStats {
                    // No peer left to agree on a restart.
                    ResultView(
                        game: game,
                        outcome: outcome,
                        stats: stats,
                        onExit: onExit,
                        canRestart: !connectionLost
                    )
                }
            }

            if game.phase == .playing {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            showRetireConfirm = true
                        } label: {
                            Text("リタイア")
                                .font(Theme.label(9))
                                .foregroundStyle(.white.opacity(0.7))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.45))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(Theme.alertRed.opacity(0.55), lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .safeAreaPadding(.top, 4)
                .padding(.trailing, 10)
                .allowsHitTesting(!showRetireConfirm)
            }

            // Deliberately not a blocking overlay: the flight carries on
            // while the link is being rebuilt, and stopping it would only
            // freeze one of the two devices.
            if let reconnectSeconds, game.phase != .result {
                VStack {
                    reconnectBanner(secondsLeft: reconnectSeconds)
                    Spacer(minLength: 0)
                }
                .safeAreaPadding(.top, 4)
                .padding(.leading, 10)
                .allowsHitTesting(false)
            }

            if showRetireConfirm, game.phase == .playing {
                retireConfirmOverlay
            }

            // Once the flight has been closed out the result screen owns the
            // screen — the banner would only be covering it.
            if connectionLost, game.phase != .result {
                Color.black.opacity(0.72).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(Theme.largeTitle)
                        .foregroundStyle(Theme.alertRed)
                    Text("接続が切れました")
                        .font(Theme.title3)
                    Button(game.phase == .playing ? "結果を見る" : "ロビーへ戻る") {
                        if game.phase == .playing {
                            game.finishDisconnected()
                        } else {
                            onExit()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                .foregroundStyle(.white)
            }
        }
        .onChange(of: showRetireConfirm) { _, presented in
            game.setPausedForUI(presented)
        }
        .onAppear { applyOrientation(for: game.phase) }
        .onChange(of: game.phase) { _, phase in
            if phase != .playing {
                showRetireConfirm = false
                game.setPausedForUI(false)
            }
            applyOrientation(for: phase)
        }
    }

    private func reconnectBanner(secondsLeft: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(Theme.caption.weight(.bold))
                .foregroundStyle(Theme.amber)
                .symbolEffect(.pulse)
            Text("再接続中… 残り \(secondsLeft) 秒")
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.6))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Theme.amber.opacity(0.55), lineWidth: 1))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var retireConfirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture {
                    showRetireConfirm = false
                }

            VStack(spacing: 16) {
                Text("リタイアしますか？")
                    .font(Theme.title3.weight(.semibold))
                Text("現在のフライトを中断して結果画面へ移ります。")
                    .font(Theme.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    Button {
                        showRetireConfirm = false
                    } label: {
                        Text("キャンセル")
                            .font(Theme.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.white.opacity(0.85))
                            .background(Color.white.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showRetireConfirm = false
                        game.retire()
                    } label: {
                        Text("リタイア")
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
            .foregroundStyle(.white)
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

    private func applyOrientation(for phase: GameCoordinator.Phase) {
        switch phase {
        case .result:
            OrientationLock.lockPortrait()
        case .playing:
            if game.isSolo {
                OrientationLock.lockLandscape()
            } else if game.role == .pilot {
                OrientationLock.lockPilotFlight()
            } else {
                OrientationLock.lockPortrait()
            }
        case .briefing, .waitingMission:
            if game.isSolo {
                OrientationLock.lockLandscape()
            } else {
                OrientationLock.lockPortrait()
            }
        }
    }
}

struct WaitingMissionView: View {
    let role: Role
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            ProgressView()
                .tint(Theme.accent)
            Text(role == .pilot ? "難易度を決定中" : "ミッション待ち")
                .font(Theme.title2)
            Text(role == .pilot
                 ? "相手の選択と合わせて難易度を決めています…"
                 : "パイロット側がフライト計画を送ってくるまでお待ちください")
                .font(Theme.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("キャンセル", action: onCancel)
                .foregroundStyle(Theme.alertRed)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
    }
}
