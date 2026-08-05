import Foundation
import StoreKit

/// Non-consumable unlocks. かんたん stays free in both modes; every level above
/// it belongs to one of these.
enum StoreProduct: String, CaseIterable, Identifiable {
    case pairPack = "com.shimoda.SelfLanding.pairpack"
    case soloPack = "com.shimoda.SelfLanding.solopack"
    case fullPack = "com.shimoda.SelfLanding.fullpack"

    var id: String { rawValue }

    /// Buy order on the sheet — the bundle sits last as the summary option.
    static var displayOrder: [StoreProduct] { [.pairPack, .soloPack, .fullPack] }

    var title: String {
        switch self {
        case .pairPack: return "ペアモード拡張"
        case .soloPack: return "ソロモード拡張"
        case .fullPack: return "フルアンロック"
        }
    }

    var detail: String {
        switch self {
        case .pairPack: return "ペアモードの ふつう・むずかしい"
        case .soloPack: return "ソロモードの ふつう・むずかしい・鬼"
        case .fullPack: return "上の2つをまとめて"
        }
    }

    /// Shown when the App Store cannot be reached. This game is built to be
    /// played offline, so a sheet opened with no prices is a likely first
    /// impression — better to state the price and explain why it can't be paid.
    var fallbackPrice: String {
        switch self {
        case .pairPack: return "¥300"
        case .soloPack: return "¥350"
        case .fullPack: return "¥500"
        }
    }

    var unlocksCoop: Bool { self != .soloPack }
    var unlocksSolo: Bool { self != .pairPack }
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published private(set) var products: [String: Product] = [:]
    @Published private(set) var owned: Set<StoreProduct>
    /// Product currently going through the App Store sheet.
    @Published private(set) var pending: StoreProduct?
    /// True once a fetch came back with nothing — usually no connection.
    @Published private(set) var storeUnreachable = false
    @Published var message: String?

    private static let ownedKey = "ownedStoreProducts"
    private var updatesTask: Task<Void, Never>?

    var unlocksCoop: Bool { owned.contains(where: \.unlocksCoop) }
    var unlocksSolo: Bool { owned.contains(where: \.unlocksSolo) }
    var everythingUnlocked: Bool { unlocksCoop && unlocksSolo }

    private init() {
        // Seed from the cache so the first frame is already correct — waiting on
        // the async lookup would flash a locked home screen at a paying player.
        owned = Self.loadCache()
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                guard case .verified(let transaction) = update else { continue }
                await transaction.finish()
                await self?.refreshEntitlements()
            }
        }
        Task { await refresh() }
    }

    deinit { updatesTask?.cancel() }

    func refresh() async {
        await loadProducts()
        await refreshEntitlements()
    }

    /// Localised price, falling back to the yen list price when offline.
    func price(for item: StoreProduct) -> String {
        products[item.rawValue]?.displayPrice ?? item.fallbackPrice
    }

    func isUnlocked(_ level: Difficulty, solo: Bool) -> Bool {
        guard level != .easy else { return true }
        return solo ? unlocksSolo : unlocksCoop
    }

    /// Falls back to the free level so a locked value left in storage (a refund,
    /// or a restore that has not landed yet) can never start a paid flight.
    func allowed(_ level: Difficulty, solo: Bool) -> Difficulty {
        isUnlocked(level, solo: solo) ? level : .easy
    }

    func purchase(_ item: StoreProduct) async {
        guard let product = products[item.rawValue] else {
            message = "ストアに接続できません。通信できる場所で開いてください。"
            return
        }
        pending = item
        defer { pending = nil }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    message = "購入を確認できませんでした。"
                    return
                }
                await transaction.finish()
                await refreshEntitlements()
            case .userCancelled:
                break
            case .pending:
                message = "承認待ちです。完了すると自動で解放されます。"
            @unknown default:
                break
            }
        } catch {
            message = "購入を完了できませんでした。"
        }
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            message = owned.isEmpty
                ? "復元できる購入はありませんでした。"
                : "購入を復元しました。"
        } catch {
            message = "復元できませんでした。通信環境を確認してください。"
        }
    }

    // MARK: - Internals

    private func loadProducts() async {
        do {
            let fetched = try await Product.products(for: StoreProduct.allCases.map(\.rawValue))
            products = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            storeUnreachable = fetched.isEmpty
        } catch {
            storeUnreachable = true
        }
    }

    private func refreshEntitlements() async {
        var found: Set<StoreProduct> = []
        for await entitlement in Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement,
                  transaction.revocationDate == nil,
                  let item = StoreProduct(rawValue: transaction.productID)
            else { continue }
            found.insert(item)
        }
        owned = found
        saveCache()
    }

    private static func loadCache() -> Set<StoreProduct> {
        let raw = UserDefaults.standard.stringArray(forKey: ownedKey) ?? []
        return Set(raw.compactMap(StoreProduct.init(rawValue:)))
    }

    private func saveCache() {
        UserDefaults.standard.set(owned.map(\.rawValue).sorted(), forKey: Self.ownedKey)
    }
}
