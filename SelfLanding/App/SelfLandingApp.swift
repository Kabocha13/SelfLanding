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
                }
        }
    }
}
