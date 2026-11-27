import Foundation
import Observation
import StoreKit

enum PurchaseOutcome: Equatable {
    case purchased, pending, cancelled, failed(String)
}

enum RestoreOutcome: Equatable {
    case restored, nothingActive, failed(String)
}

/// StoreKit 2. Verified transactions and current entitlements decide access.
@MainActor @Observable
final class StoreService {
    private(set) var products: [Product] = []
    private(set) var loadFailed = false
    private(set) var isLoading = false
    private(set) var owned: [OwnedTransaction] = []
    private(set) var introEligible = false
    private(set) var pendingApproval = false
    var debugForcePremium = false

    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var delivered = Set<UInt64>()

    var access: Access {
        #if DEBUG
        if debugForcePremium { return .premium(.annual) }
        #endif
        return EntitlementRules.access(owned)
    }

    func product(_ kind: ProductKind) -> Product? {
        products.first { ProductCatalog.kind(of: $0.id) == kind }
    }

    /// Start the transaction listener at launch, then load products and current entitlements.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
        Task {
            await loadProducts()
            await reconcile()
        }
    }

    func loadProducts() async {
        isLoading = true; loadFailed = false
        defer { isLoading = false }
        do {
            let loaded = try await Product.products(for: ProductCatalog.all)
            let order: [ProductKind] = [.annual, .monthly, .lifetime]
            products = loaded.sorted { a, b in
                (order.firstIndex(of: ProductCatalog.kind(of: a.id) ?? .lifetime) ?? 0) <
                (order.firstIndex(of: ProductCatalog.kind(of: b.id) ?? .lifetime) ?? 0)
            }
            loadFailed = products.isEmpty
            if let annual = product(.annual) {
                introEligible = await annual.subscription?.isEligibleForIntroOffer ?? false
            }
        } catch {
            loadFailed = true
        }
    }

    /// Rebuild ownership from current verified entitlements (launch, foreground, after restore).
    func reconcile() async {
        var latest = [OwnedTransaction]()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result else { continue }
            latest.append(OwnedTransaction(productID: t.productID, expirationDate: t.expirationDate,
                                           revocationDate: t.revocationDate, isUpgraded: t.isUpgraded))
        }
        owned = latest
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let t) = result else { return }
        // Idempotent delivery: duplicate updates for the same transaction change nothing.
        if !delivered.contains(t.id) {
            delivered.insert(t.id)
            await reconcile()
            pendingApproval = false
        }
        await t.finish()
    }

    func purchase(_ product: Product) async -> PurchaseOutcome {
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                guard case .verified(let t) = verification else {
                    return .failed(String(localized: "The purchase couldn't be verified."))
                }
                delivered.insert(t.id)
                await reconcile()
                await t.finish()
                return .purchased
            case .pending:
                pendingApproval = true
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func restore() async -> RestoreOutcome {
        do {
            try await AppStore.sync()
            await reconcile()
            return access.isPremium ? .restored : .nothingActive
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
