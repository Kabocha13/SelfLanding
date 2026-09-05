import AppTrackingTransparency
import Foundation
import GoogleMobileAds
import UIKit
import UserMessagingPlatform
import os.log

private let log = Logger(subsystem: "com.shimoda.SelfLanding", category: "ads")

/// Loads and shows the rewarded ad that buys a solo flight.
///
/// One ad is kept warm at all times so the player never waits on a spinner after
/// tapping. Everything here tolerates having no connection — this game is played
/// in airplane mode on purpose, and an ad that cannot load is a normal state, not
/// an error to report.
@MainActor
final class RewardedAdManager: NSObject, ObservableObject {
    static let shared = RewardedAdManager()

    /// Debug builds serve Google's public test unit on purpose. Watching or
    /// tapping your own live ads while developing is what gets an AdMob account
    /// suspended for invalid traffic, and it is not recoverable by asking.
    /// Release builds use the real unit.
    static let adUnitID: String = {
        #if DEBUG
        return "ca-app-pub-3940256099942544/1712485313"
        #else
        return "ca-app-pub-1895674082198665/5981998100"
        #endif
    }()

    /// An ad is loaded and can be shown right now.
    @Published private(set) var isReady = false
    @Published private(set) var isLoading = false
    /// The ad is on screen. Used to keep the UI from stacking a second request.
    @Published private(set) var isPresenting = false
    /// Where the law behind the consent form applies, the player has to be able
    /// to reopen it and change their mind. False everywhere else, and the entry
    /// point is hidden rather than shown as a dead end.
    @Published private(set) var isPrivacyOptionsRequired = false
    /// The player turned tracking down, in the prompt or in Settings before it
    /// could appear. iOS never asks a second time, so this exists only to keep
    /// the way back reachable — nothing about the ads themselves branches on it.
    @Published private(set) var isTrackingDenied = ATTrackingManager.trackingAuthorizationStatus == .denied

    private var ad: RewardedAd?
    private var didStart = false
    /// A consent info update has come back. Repeat runs of `prepare` skip the
    /// fetch once it has, unless it came back still refusing ads — that is the
    /// no-signal launch the retry in `load` is there for.
    private var didResolveConsent = false
    /// `MobileAds.start` has run. It has to precede every request, and a
    /// relaunch with consent already stored skips the path that used to call it.
    private var didStartSDK = false
    /// The in-flight consent/tracking/SDK sequence, so two callers arriving at
    /// once wait on one run instead of stacking two consent forms.
    private var preparation: Task<Void, Never>?
    private var dismissal: CheckedContinuation<Void, Never>?
    private var earnedThisPresentation = false

    func start() {
        guard !didStart else { return }
        didStart = true
        Task {
            await prepare()
            await load()
        }
    }

    /// Consent, then tracking, then the SDK. The order is the whole point:
    /// starting MobileAds before consent is resolved is what makes it fall back
    /// to serving nothing at all in the EEA, and asking for tracking before the
    /// consent form would put two permission sheets back to back.
    ///
    /// Safe to run again, and it has to be: a launch with no signal leaves
    /// consent unresolved, which is a normal first launch for a game meant to be
    /// played in airplane mode.
    private func prepare() async {
        if let preparation { return await preparation.value }
        let task = Task { @MainActor in
            await requestConsent()
            await requestTracking()
            if !didStartSDK {
                MobileAds.shared.start(completionHandler: nil)
                didStartSDK = true
            }
        }
        preparation = task
        await task.value
        preparation = nil
    }

    /// Shows the ad and reports whether the player watched far enough to earn it.
    /// Dismissing early returns false and costs them nothing.
    func present() async -> Bool {
        guard !isPresenting, let ad, let host = RootPresenter.top() else { return false }
        // Handed over to the presentation: an ad object is single-use, so holding
        // on to it after showing would only invite a second, failing present.
        self.ad = nil
        isReady = false
        isPresenting = true
        earnedThisPresentation = false
        ad.fullScreenContentDelegate = self

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            dismissal = continuation
            ad.present(from: host) { [weak self] in
                self?.earnedThisPresentation = true
            }
        }

        isPresenting = false
        let earned = earnedThisPresentation
        log.info("rewarded ad finished earned=\(earned)")
        Task { await load() }
        return earned
    }

    /// Safe to call at any time; does nothing if one is already warm or in flight.
    func load() async {
        guard ad == nil, !isLoading, !isPresenting else { return }
        isLoading = true
        defer { isLoading = false }

        // A launch with no connection leaves consent unresolved, and the SDK
        // will not serve until it is. Retrying here is what keeps the player
        // from staring at a dead ad button for the rest of the session — the
        // sheet calls this every time it opens, so reconnecting is enough.
        if !ConsentInformation.shared.canRequestAds || !didStartSDK {
            await prepare()
        }
        guard ConsentInformation.shared.canRequestAds else {
            log.info("ads not permitted by consent state")
            return
        }
        do {
            ad = try await RewardedAd.load(with: Self.adUnitID, request: Request())
            isReady = true
            log.info("rewarded ad loaded")
        } catch {
            // Almost always just "no connection". Retried the next time the
            // player opens the sheet.
            isReady = false
            log.info("rewarded ad load failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Consent

    /// Required before serving ads to players in the EEA and UK. Outside those
    /// regions `loadAndPresentIfRequired` resolves without showing anything.
    private func requestConsent() async {
        // Already settled, and settled in favour of ads: nothing to refetch.
        // The unresolved case deliberately falls through, because that is the
        // launch with no signal that `load` sends back here after reconnecting.
        if didResolveConsent, ConsentInformation.shared.canRequestAds { return }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: nil)
            didResolveConsent = true
        } catch {
            log.info("consent info update failed: \(error.localizedDescription)")
            return
        }
        refreshPrivacyOptionsRequirement()
        guard let host = RootPresenter.top() else { return }
        do {
            try await ConsentForm.loadAndPresentIfRequired(from: host)
        } catch {
            log.info("consent form failed: \(error.localizedDescription)")
        }
        refreshPrivacyOptionsRequirement()
    }

    /// Reopens the consent form so the player can withdraw or change what they
    /// agreed to. Google's consent policy requires this to be reachable from the
    /// app wherever the form itself was required, not just at first launch.
    func presentPrivacyOptions() async {
        guard let host = RootPresenter.top() else { return }
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: host)
        } catch {
            log.info("privacy options form failed: \(error.localizedDescription)")
        }
        refreshPrivacyOptionsRequirement()
        // Withdrawn consent has to take the warm ad with it — it was fetched
        // under permission that no longer holds.
        if !ConsentInformation.shared.canRequestAds {
            ad = nil
            isReady = false
        }
    }

    private func refreshPrivacyOptionsRequirement() {
        isPrivacyOptionsRequired =
            ConsentInformation.shared.privacyOptionsRequirementStatus == .required
    }

    /// The IDFA prompt, which is what makes the ads personalised. Declining is a
    /// perfectly normal outcome — Google falls back to contextual ads, so the
    /// player still earns their flight either way and nothing here branches on
    /// the answer.
    private func requestTracking() async {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else {
            refreshTrackingDenied()
            return
        }
        // iOS silently denies the request if the app is not frontmost, and a
        // cold launch can still be `.inactive` by the time the root view appears.
        // Giving up rather than asking anyway leaves the status untouched, so
        // the next caller — the solo credits sheet — gets a real attempt instead
        // of inheriting a denial the player was never shown.
        guard await waitUntilActive() else {
            log.info("tracking prompt deferred: app never became active")
            return
        }
        let status = await ATTrackingManager.requestTrackingAuthorization()
        log.info("tracking authorization status=\(status.rawValue)")
        refreshTrackingDenied()
    }

    /// A second, deterministic run at the prompt, for the sheet the ads are
    /// actually spent in.
    ///
    /// The launch attempt is one shot sitting behind a consent form and a
    /// network round trip, and everything that can swallow it — the app not yet
    /// frontmost, a launch with no signal — leaves no way back: iOS asks once
    /// per install and there is no second launch that retries. Anyone who
    /// reaches the ad button without having been asked gets asked here.
    func requestTrackingIfNeeded() async {
        refreshTrackingDenied()
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { return }
        // Through `prepare` rather than straight to the prompt, so consent still
        // comes first and a launch already mid-sequence is joined, not raced.
        await prepare()
    }

    /// Waits for the app to be frontmost, and reports whether it got there.
    ///
    /// Polls instead of observing `didBecomeActive`: the notification can land
    /// between reading the state and subscribing to it, and an observer that
    /// starts one instant late waits forever for something that has already
    /// happened. That was a launch which silently never asked for tracking at
    /// all — the failure this is written to avoid.
    private func waitUntilActive() async -> Bool {
        for _ in 0..<50 {
            if UIApplication.shared.applicationState == .active { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return UIApplication.shared.applicationState == .active
    }

    private func refreshTrackingDenied() {
        isTrackingDenied = ATTrackingManager.trackingAuthorizationStatus == .denied
    }
}

extension RewardedAdManager: FullScreenContentDelegate {
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        dismissal?.resume()
        dismissal = nil
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        log.error("rewarded ad present failed: \(error.localizedDescription)")
        dismissal?.resume()
        dismissal = nil
    }
}
