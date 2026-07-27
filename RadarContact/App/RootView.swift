import SwiftUI

enum AppRoute: Equatable {
    case home
    case multiplayer(Role)
    case demo
}

struct RootView: View {
    @State private var route: AppRoute = .home
    @AppStorage("difficulty") private var difficultyRaw = Difficulty.normal.rawValue

    private var selectedDifficulty: Difficulty {
        Difficulty(rawValue: difficultyRaw) ?? .normal
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch route {
            case .home:
                HomeView(
                    onSelectRole: { role in route = .multiplayer(role) },
                    onDemo: { route = .demo },
                    difficulty: Binding(
                        get: { selectedDifficulty },
                        set: { difficultyRaw = $0.rawValue }
                    )
                )
            case .multiplayer(let role):
                MultiplayerHostView(role: role, difficulty: selectedDifficulty) {
                    route = .home
                }
            case .demo:
                DemoHostView(difficulty: selectedDifficulty) {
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
                    onExit: {
                        game.stop()
                        onExit()
                    }
                )
            } else {
                PairingView(
                    role: role,
                    connectionState: session.connectionState,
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
        }
        .onDisappear {
            game?.stop()
            if game == nil { session.shutdown() }
        }
    }
}

struct DemoHostView: View {
    let difficulty: Difficulty
    let onExit: () -> Void
    @State private var pilot: GameCoordinator?
    @State private var atc: GameCoordinator?
    @State private var showPilot = true

    var body: some View {
        Group {
            if let pilot, let atc {
                ZStack {
                    GameShellView(
                        game: showPilot ? pilot : atc,
                        connectionLost: false,
                        onExit: {
                            pilot.stop()
                            atc.stop()
                            onExit()
                        }
                    )
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                showPilot.toggle()
                            } label: {
                                Label(
                                    showPilot ? "管制官画面へ" : "パイロット画面へ",
                                    systemImage: "arrow.left.arrow.right"
                                )
                                .font(Theme.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial)
                                .clipShape(Capsule())
                            }
                            .padding()
                        }
                        Spacer()
                    }
                }
            } else {
                ProgressView("デモ起動中…")
                    .tint(Theme.accent)
                    .foregroundStyle(.white)
            }
        }
        .onAppear { boot() }
        .onDisappear {
            pilot?.stop()
            atc?.stop()
        }
    }

    private func boot() {
        let hub = LocalLoopbackHub()
        let pilotTransport = LocalLoopbackTransport(hub: hub)
        let atcTransport = LocalLoopbackTransport(hub: hub)
        let mission = Mission(seed: Mission.newSeed(), difficulty: difficulty)
        pilot = GameCoordinator(role: .pilot, transport: pilotTransport, mission: mission, isDemo: true)
        atc = GameCoordinator(role: .atc, transport: atcTransport, mission: mission, isDemo: true)
    }
}

struct GameShellView: View {
    @ObservedObject var game: GameCoordinator
    var connectionLost: Bool
    let onExit: () -> Void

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
                    ResultView(game: game, outcome: outcome, stats: stats, onExit: onExit)
                }
            }

            if connectionLost {
                Color.black.opacity(0.72).ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(Theme.largeTitle)
                        .foregroundStyle(Theme.alertRed)
                    Text("接続が切れました")
                        .font(Theme.title3)
                    Button("ロビーへ戻る", action: onExit)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                }
                .foregroundStyle(.white)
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
