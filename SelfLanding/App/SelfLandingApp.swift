import SwiftUI

@main
struct SelfLandingApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .cockpitStyle()
                .preferredColorScheme(.dark)
                .onAppear {
                    OrientationLock.lockPortrait()
                    // Signs in silently when the player already has Game Center;
                    // otherwise it just parks the sign-in sheet until they open
                    // the ranking.
                    GameCenterService.shared.start()
                    // Gathers consent, starts the SDK, then warms one ad so the
                    // solo credits sheet never opens onto a spinner.
                    RewardedAdManager.shared.start()
                }
        }
    }
}
