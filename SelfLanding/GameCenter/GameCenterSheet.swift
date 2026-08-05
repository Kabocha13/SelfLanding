import GameKit
import SwiftUI

/// The system leaderboard UI for one season's board.
struct GameCenterSheet: UIViewControllerRepresentable {
    let leaderboardID: String
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> GKGameCenterViewController {
        let controller = GKGameCenterViewController(
            leaderboardID: leaderboardID,
            playerScope: .global,
            // Each season is its own board, so Game Center's own time filtering
            // has nothing left to narrow down.
            timeScope: .allTime
        )
        controller.gameCenterDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: GKGameCenterViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, GKGameCenterControllerDelegate {
        private let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        func gameCenterViewControllerDidFinish(_ controller: GKGameCenterViewController) {
            onFinish()
        }
    }
}

/// Opens the season ranking, falling back to the Game Center sign-in when the
/// player has not signed in yet.
struct RankingButtonModifier: ViewModifier {
    @ObservedObject var service: GameCenterService
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                GameCenterSheet(leaderboardID: service.season.leaderboardID) {
                    isPresented = false
                }
                .ignoresSafeArea()
            }
    }
}

extension View {
    func rankingSheet(service: GameCenterService, isPresented: Binding<Bool>) -> some View {
        modifier(RankingButtonModifier(service: service, isPresented: isPresented))
    }
}
