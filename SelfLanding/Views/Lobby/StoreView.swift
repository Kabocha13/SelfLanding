import SwiftUI

/// Unlock sheet. Reachable from any locked difficulty, so it opens at the
/// moment the player has just been stopped by the thing it sells.
struct StoreView: View {
    @ObservedObject var store: Store
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        headline

                        ForEach(StoreProduct.displayOrder) { item in
                            productRow(item)
                        }

                        if store.storeUnreachable {
                            note("ストアに接続できていません。購入には通信が必要です。解放済みの内容はオフラインでも遊べます。")
                        }

                        restoreButton

                        note("いちど購入すれば買い切りです。同じApple IDの他の端末でも「購入を復元」で使えます。")
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .foregroundStyle(.white)
        .task { await store.refresh() }
        .alert(
            "お知らせ",
            isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )
        ) {
            Button("OK") { store.message = nil }
        } message: {
            Text(store.message ?? "")
        }
    }

    private var topBar: some View {
        HStack {
            Text("アンロック")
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

    private var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("かんたんは無料で遊べます")
                .font(Theme.display(18, weight: .bold))
            Text("その上の難易度を解放すると、他機と雷雲が増え、空港も遠くなります。")
                .font(Theme.caption)
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    private func productRow(_ item: StoreProduct) -> some View {
        let owned = isCovered(item)
        let accent = accent(for: item)

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(item.title)
                        .font(Theme.display(15, weight: .bold))
                    if item == .fullPack, !owned {
                        Text("おトク")
                            .font(Theme.label(8))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.lcdAmber)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                }
                Text(item.detail)
                    .font(Theme.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if owned {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                    Text("解放済み")
                        .font(Theme.label(9))
                }
                .foregroundStyle(Theme.lcdGreen)
            } else if store.pending == item {
                ProgressView().tint(accent)
                    .frame(width: 74)
            } else {
                Button {
                    Task { await store.purchase(item) }
                } label: {
                    Text(store.price(for: item))
                        .font(Theme.instrument(13, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(minWidth: 74)
                        .padding(.vertical, 10)
                        .background(accent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.pending != nil)
                .opacity(store.pending == nil ? 1 : 0.5)
            }
        }
        .padding(15)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(owned ? 0.03 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    owned ? Theme.lcdGreen.opacity(0.3) : Color.white.opacity(0.09),
                    lineWidth: 1
                )
        )
    }

    private var restoreButton: some View {
        Button {
            Task { await store.restore() }
        } label: {
            Text("購入を復元")
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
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

    /// The bundle also counts as owned once both halves are unlocked separately.
    private func isCovered(_ item: StoreProduct) -> Bool {
        if store.owned.contains(item) { return true }
        switch item {
        case .pairPack: return store.unlocksCoop
        case .soloPack: return store.unlocksSolo
        case .fullPack: return store.everythingUnlocked
        }
    }

    private func accent(for item: StoreProduct) -> Color {
        switch item {
        case .pairPack: return Theme.cyan
        case .soloPack: return Theme.lcdAmber
        case .fullPack: return Theme.accent
        }
    }
}
