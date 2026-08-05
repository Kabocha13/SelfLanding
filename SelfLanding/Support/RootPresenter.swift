import UIKit

/// Finds the view controller to hand a system sheet to (Game Center sign-in,
/// a rewarded ad, a consent form). The app is one window and one root, so the
/// topmost presented controller is always the right host.
enum RootPresenter {
    static func top() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else {
            return nil
        }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}
