import StoreKit
import SwiftUI

struct PaywallView: View {
    let context: PaywallContext
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ProductKind = .annual
    @State private var busy = false
    @State private var message: String?
    @State private var showPrivacy = false

    private var commerce: StoreService { model.commerce }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !context.textLed, let map = model.map {
                        Image(uiImage: map.after).resizable().scaledToFill()
                            .frame(height: 220).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityLabel("Your proposed brow shape")
                    }
                    Eyebrow(text: String(localized: "Even Premium"))
                    Text("Design, follow and keep your shape").font(Theme.display(.title))
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 8) {
                        feature("wand.and.stars", String(localized: "All six styles, with separate controls for each brow"))
                        feature("camera.viewfinder", String(localized: "Hands-free mirror guide with zoom and voice"))
                        feature("bookmark", String(localized: "Save your shape and come back for touch-ups"))
                        feature("photo.on.rectangle", String(localized: "Grow-out diary and timelapse"))
                    }
                    plans
                    if let message { Text(message).font(.footnote).foregroundStyle(Theme.roseText) }
                    if commerce.pendingApproval {
                        Label("Waiting for approval. You can keep using Even meanwhile.", systemImage: "hourglass")
                            .font(.footnote)
                    }
                    Button(action: buy) {
                        if busy { ProgressView().tint(.white) } else { Text(ctaTitle) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || product(selected) == nil)
                    legal
                }
                .padding(20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { close(purchased: false) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("closePaywall")
                }
            }
            .sheet(isPresented: $showPrivacy) { PrivacyView() }
        }
        .task { if commerce.products.isEmpty { await commerce.loadProducts() } }
        .onChange(of: commerce.access) { _, access in if access.isPremium { close(purchased: true) } }
    }

    private func product(_ kind: ProductKind) -> Product? { commerce.product(kind) }

    @ViewBuilder private var plans: some View {
        if commerce.isLoading && commerce.products.isEmpty {
            ProgressView("Loading prices…")
        } else if commerce.products.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Prices couldn't be loaded. Check your connection.")
                Button { Task { await commerce.loadProducts() } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            VStack(spacing: 10) {
                ForEach(ProductKind.allCases, id: \.self) { kind in
                    if let p = product(kind) {
                        PlanRow(name: planName(kind), price: planPrice(kind, p), detail: planDetail(kind, p),
                                badge: kind == .annual ? String(localized: "Best value") : nil,
                                selected: selected == kind) { selected = kind }
                    }
                }
                if let savings = savingsLine { Text(savings).font(.footnote).foregroundStyle(Theme.ink.opacity(0.7)) }
            }
        }
    }

    private func planName(_ kind: ProductKind) -> String {
        switch kind {
        case .annual: String(localized: "Annual")
        case .monthly: String(localized: "Monthly")
        case .lifetime: String(localized: "Lifetime")
        }
    }

    private func planPrice(_ kind: ProductKind, _ p: Product) -> String {
        switch kind {
        case .annual: String(localized: "\(p.displayPrice) / year")
        case .monthly: String(localized: "\(p.displayPrice) / month")
        case .lifetime: String(localized: "\(p.displayPrice) once")
        }
    }

    private func planDetail(_ kind: ProductKind, _ p: Product) -> String? {
        switch kind {
        case .annual: commerce.introEligible ? introText(p) : String(localized: "Renews yearly")
        case .monthly: String(localized: "Renews monthly · cancel anytime")
        case .lifetime: String(localized: "Pay once, keep it forever")
        }
    }

    private func planTitle(_ kind: ProductKind, _ p: Product) -> String {
        switch kind {
        case .annual:
            let trial = commerce.introEligible ? introText(p) : nil
            return [String(localized: "Annual · \(p.displayPrice) per year"), trial].compactMap { $0 }.joined(separator: "\n")
        case .monthly: return String(localized: "Monthly · \(p.displayPrice) per month")
        case .lifetime: return String(localized: "Lifetime · \(p.displayPrice) once")
        }
    }

    private func introText(_ p: Product) -> String? {
        guard let offer = p.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let unit: String
        switch offer.period.unit {
        case .day: unit = String(localized: "\(offer.period.value)-day")
        case .week: unit = String(localized: "\(offer.period.value)-week")
        case .month: unit = String(localized: "\(offer.period.value)-month")
        case .year: unit = String(localized: "\(offer.period.value)-year")
        @unknown default: return nil
        }
        return String(localized: "\(unit) free trial, then renews yearly")
    }

    private var savingsLine: String? {
        guard let annual = product(.annual),
              let months = SavingsCopy.monthsToCoverAnnual(band: model.prefs.quiz.spend, annualPrice: annual.price,
                                                           currencyCode: annual.priceFormatStyle.currencyCode) else { return nil }
        return String(localized: "Based on what you told us you spend, a year costs about the same as \(months) months of brow upkeep.")
    }

    private var ctaTitle: String {
        if selected == .annual, commerce.introEligible, product(.annual)?.subscription?.introductoryOffer != nil {
            return String(localized: "Start free trial")
        }
        return String(localized: "Continue")
    }

    private var legal: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(renewalText).font(.footnote).foregroundStyle(Theme.ink.opacity(0.7))
            HStack(spacing: 16) {
                Button("Restore") { restore() }.frame(minHeight: 44)
                Link("Terms", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    .frame(minHeight: 44)
                Button("Privacy") { showPrivacy = true }.frame(minHeight: 44)
            }
            .font(.footnote.weight(.semibold))
        }
    }

    private var renewalText: String {
        switch selected {
        case .annual, .monthly:
            String(localized: "Subscriptions renew automatically until cancelled at least 24 hours before the end of the period. Manage or cancel in your App Store account settings.")
        case .lifetime:
            String(localized: "One-time purchase. No renewal.")
        }
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).labelStyle(InsightLabelStyle())
    }

    private func buy() {
        guard let p = product(selected) else { return }
        busy = true; message = nil
        Task {
            let outcome = await commerce.purchase(p)
            busy = false
            switch outcome {
            case .purchased: close(purchased: true)
            case .pending: message = String(localized: "Your purchase is waiting for approval.")
            case .cancelled: break
            case .failed(let m): message = m
            }
        }
    }

    private func restore() {
        busy = true
        Task {
            let outcome = await commerce.restore()
            busy = false
            switch outcome {
            case .restored: close(purchased: true)
            case .nothingActive: message = String(localized: "No active purchase was found for this Apple Account.")
            case .failed(let m): message = String(localized: "Restore didn't finish: \(m)")
            }
        }
    }

    private func close(purchased: Bool) {
        model.paywallFinished(purchased: purchased)
        dismiss()
    }
}

struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Your face data stays on this iPhone").font(.title3.weight(.bold))
                    Text("Even measures your brows with the front camera on your device. There is no account and nothing is uploaded for processing.")
                    Text("Saved shapes, baselines and progress photos are kept in protected app storage and excluded from iCloud backup. They're not used for analytics.")
                    Text("You only share what you choose, through the share sheet, after a preview. Temporary export files are deleted afterwards.")
                    Text("Delete any saved item in Settings, or erase everything with Erase all data.")
                    Text("Purchases are handled by Apple. Even sees only whether you have access.")
                }
                .padding(20)
            }
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("Privacy")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// One plan: name and price on one line, renewal or trial below, optional badge.
struct PlanRow: View {
    let name: String
    let price: String
    let detail: String?
    let badge: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.ink : Theme.ink.opacity(0.3))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(name).font(.headline)
                        if let badge {
                            Text(badge.uppercased()).font(.caption2.weight(.bold)).tracking(0.8)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .foregroundStyle(.white)
                                .background(Theme.roseText, in: Capsule())
                        }
                    }
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.ink.opacity(0.65)) }
                }
                Spacer(minLength: 8)
                Text(price).font(.subheadline.weight(.semibold)).multilineTextAlignment(.trailing)
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(selected ? Theme.ink : Theme.ink.opacity(0.08), lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
