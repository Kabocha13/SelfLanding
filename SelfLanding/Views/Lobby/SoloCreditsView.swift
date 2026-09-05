import SwiftUI

/// Where a solo flight is paid for with a rewarded ad.
///
/// Opens both ways round: from a start button that has run out, and from the
/// remaining-flights chip when the player wants to bank a few before going
/// somewhere without signal. The ad button never disappears, which is what makes
/// stockpiling possible.
struct SoloCreditsView: View {
    @ObservedObject var credits: SoloPlayCredits
    @ObservedObject var ads: RewardedAdManager
    /// Non-nil when the sheet was opened on the way into a flight.
    var onStart: (() -> Void)?
    let onOpenStore: () -> Void
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var message: String?

    private var isBusy: Bool { ads.isLoading || ads.isPresenting }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        remainingPanel
                        watchAdButton
                        if let onStart {
                            startButton(onStart)
                        }
                        note("回数は溜めておけます。まとめて貯めておけば、電波のない場所でもそのぶん飛べます。")
                        if ads.isTrackingDenied {
                            trackingSettingsRow
                        }
                        storeRow
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .foregroundStyle(.white)
        .task {
            // The tracking prompt belongs here as much as at launch: this is the
            // one screen where the ads are actually spent, and a player whose
            // launch swallowed the prompt would otherwise never be asked at all.
            // Does nothing once the question has an answer.
            await ads.requestTrackingIfNeeded()
            await ads.load()
        }
        .alert(
            "お知らせ",
            isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
        ) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var topBar: some View {
        HStack {
            Text("ソロモード")
                .font(Theme.label(12))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.45))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(10)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var remainingPanel: some View {
        VStack(spacing: 8) {
            Text("のこり")
                .font(Theme.label(10))
                .foregroundStyle(.white.opacity(0.4))
            Text("\(credits.remaining)")
                .font(Theme.instrument(46, weight: .bold))
                .foregroundStyle(credits.remaining > 0 ? Theme.lcdGreen : Theme.lcdAmber)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text("フライト")
                .font(Theme.instrument(13))
                .foregroundStyle(.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.25), value: credits.remaining)
    }

    private var watchAdButton: some View {
        Button {
            Task { await watchAd() }
        } label: {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "play.rectangle.fill")
                        .font(Theme.callout.weight(.semibold))
                }
                Text(isBusy ? "読み込み中…" : "広告を見て +\(SoloPlayCredits.creditsPerAd)回")
                    .font(Theme.instrument(15, weight: .bold))
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.lcdAmber)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .opacity(isBusy ? 0.6 : 1)
    }

    private func startButton(_ action: @escaping () -> Void) -> some View {
        let ready = credits.remaining > 0
        return Button(action: action) {
            HStack(spacing: 8) {
                Text("このまま はじめる")
                    .font(Theme.instrument(15, weight: .bold))
                Image(systemName: "arrow.right")
                    .font(Theme.callout.weight(.bold))
            }
            .foregroundStyle(ready ? Theme.lcdAmber : .white.opacity(0.3))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(ready ? Theme.lcdAmber.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!ready)
    }

    private var storeRow: some View {
        Button(action: onOpenStore) {
            HStack(spacing: 10) {
                Image(systemName: "cart")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("広告なしで遊ぶ")
                        .font(Theme.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("ソロモード拡張を買うと、回数の制限も広告もなくなります")
                        .font(Theme.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .padding(15)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.09), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Only for the player who turned tracking down. iOS will not ask twice, so
    /// Settings is the only way back, and it stays quiet — declining costs the
    /// player nothing here, and the row is a door, not a nag.
    private var trackingSettingsRow: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: 6) {
                Text("広告のパーソナライズは「設定」から変更できます")
                    .font(Theme.caption2)
                    .foregroundStyle(.white.opacity(0.35))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Image(systemName: "arrow.up.forward")
                    .font(Theme.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.3))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption2)
            .foregroundStyle(.white.opacity(0.35))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func watchAd() async {
        if !ads.isReady { await ads.load() }
        guard ads.isReady else {
            message = "広告を読み込めませんでした。通信できる場所でもう一度お試しください。"
            return
        }
        // Closing the ad early earns nothing, and says so rather than leaving
        // the player wondering why the counter did not move.
        guard await ads.present() else {
            message = "最後まで再生すると1回ぶん増えます。"
            return
        }
        credits.grantForAd()
    }
}
