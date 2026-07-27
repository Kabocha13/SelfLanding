import UIKit

/// Locks interface orientation. Pilot flight allows portrait and landscape; everything else stays portrait.
enum OrientationLock {
    static var mask: UIInterfaceOrientationMask = .portrait

    static func set(_ mask: UIInterfaceOrientationMask) {
        guard self.mask != mask else {
            requestUpdate(mask)
            return
        }
        self.mask = mask
        requestUpdate(mask)
    }

    static func lockPortrait() { set(.portrait) }
    static func lockLandscape() { set(.landscape) }
    static func lockPilotFlight() { set(.allButUpsideDown) }

    private static func requestUpdate(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        else { return }

        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        scene.windows.forEach { window in
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }
}
