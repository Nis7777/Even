import SwiftUI

enum Theme {
    static let cream = Color("Cream")
    static let ink = Color("Ink")
    static let rose = Color("Rose")
    /// Darker rose for small text and filled buttons where contrast testing requires it.
    static let roseText = Color("RoseText")
    static let card = Color("Card")
    static let creamUI = UIColor(named: "Cream") ?? .white
    static let roseUI = UIColor(named: "Rose") ?? .systemPink

    static let corner: CGFloat = 16
    static let minTap: CGFloat = 44

    /// Motion presets from the plan (Reduce Motion callers pass `nil`).
    static func ease(_ ms: Double) -> Animation { .easeOut(duration: ms / 1000) }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 20)
            .foregroundStyle(.white)
            .background(Theme.roseText.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .contentShape(Rectangle())
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 16)
            .foregroundStyle(Theme.ink)
            .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.ink.opacity(configuration.isPressed ? 0.5 : 0.25), lineWidth: 1.5))
            .contentShape(Rectangle())
    }
}

/// Camera controls: dark translucent backing, white foreground, 44 pt minimum.
struct CameraControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minWidth: Theme.minTap, minHeight: Theme.minTap)
            .background(.black.opacity(configuration.isPressed ? 0.7 : 0.5), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Icon-only camera control that still carries an accessible label.
struct CameraIconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: Theme.minTap, height: Theme.minTap)
                .background(.black.opacity(0.5), in: Circle())
        }
        .accessibilityLabel(title)
    }
}

struct CreamScreen<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ZStack { Theme.cream.ignoresSafeArea(); content }
            .foregroundStyle(Theme.ink)
    }
}

struct ChoiceRow: View {
    let title: String
    let selected: Bool
    var multiple = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).font(.body).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: selected ? (multiple ? "checkmark.square.fill" : "checkmark.circle.fill")
                                           : (multiple ? "square" : "circle"))
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.roseText : Theme.ink.opacity(0.35))
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(selected ? Theme.roseText : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LockedBadge: View {
    var body: some View {
        Label("Premium", systemImage: "lock.fill")
            .labelStyle(.iconOnly)
            .font(.caption.weight(.semibold))
            .padding(6)
            .background(.black.opacity(0.55), in: Circle())
            .foregroundStyle(.white)
            .accessibilityLabel("Premium")
    }
}

extension View {
    /// Reduce Motion aware animation helper.
    func motion<V: Equatable>(_ animation: Animation, value: V, reduce: Bool) -> some View {
        self.animation(reduce ? nil : animation, value: value)
    }
}
