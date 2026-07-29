import SwiftUI

@main
struct RadarContactApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .cockpitStyle()
                .preferredColorScheme(.dark)
                .onAppear { OrientationLock.lockPortrait() }
        }
    }
}
