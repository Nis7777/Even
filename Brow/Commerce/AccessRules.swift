import Foundation

enum ProductKind: String, Codable, CaseIterable { case annual, monthly, lifetime }

/// Product identifiers live in configuration (local StoreKit file, sandbox and production share them).
enum ProductCatalog {
    static let annual = "dev.local.brow.premium.annual"
    static let monthly = "dev.local.brow.premium.monthly"
    static let lifetime = "dev.local.brow.premium.lifetime"
    static let subscriptionGroup = "Even Premium"
    static var all: [String] { [annual, monthly, lifetime] }
    static func kind(of id: String) -> ProductKind? {
        switch id {
        case annual: .annual
        case monthly: .monthly
        case lifetime: .lifetime
        default: nil
        }
    }
}

/// Verified transaction facts the access decision depends on.
struct OwnedTransaction: Equatable {
    var productID: String
    var expirationDate: Date?
    var revocationDate: Date?
    var isUpgraded = false
}

enum Access: Equatable {
    case free
    case premium(ProductKind)
    var isPremium: Bool { if case .premium = self { true } else { false } }
}

enum AppAction: Equatable {
    // Free, including after a subscription expires
    case scan, shareResult, previewMap, artistExport, firstStyle, manageData, restore
    // Verified premium required
    case premiumStyle, editShape, fill, mirror, zoom, voice, strayFinder
    case saveShape, touchUp, growOutSession, progressCapture, timelapse
}

enum EntitlementRules {
    static func access(_ transactions: [OwnedTransaction], now: Date = Date()) -> Access {
        var best: Access = .free
        for t in transactions where t.revocationDate == nil && !t.isUpgraded {
            guard let kind = ProductCatalog.kind(of: t.productID) else { continue }
            switch kind {
            case .lifetime:
                return .premium(.lifetime)
            case .annual, .monthly:
                if let expiry = t.expirationDate, expiry > now { best = .premium(kind) }
            }
        }
        return best
    }

    static func requiresPremium(_ action: AppAction) -> Bool {
        switch action {
        case .scan, .shareResult, .previewMap, .artistExport, .firstStyle, .manageData, .restore: false
        default: true
        }
    }

    static func allowed(_ action: AppAction, access: Access) -> Bool {
        !requiresPremium(action) || access.isPremium
    }
}

enum SavingsCopy {
    /// Savings copy only when the stated band's lower bound supports it in the same currency.
    /// Returns nil for €0, unknown bands or currency mismatches. Never invents a precise amount.
    static func monthsToCoverAnnual(band: SpendBand?, annualPrice: Decimal, currencyCode: String) -> Int? {
        guard let band, currencyCode.uppercased() == "EUR", band.lowerBoundEUR > 0, annualPrice > 0 else { return nil }
        var months = annualPrice / band.lowerBoundEUR
        var rounded = Decimal()
        NSDecimalRound(&rounded, &months, 0, .up)
        let value = NSDecimalNumber(decimal: rounded).intValue
        return value < 12 ? max(1, value) : nil
    }
}
