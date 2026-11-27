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

    static let corner: CGFloat = 18
    static let minTap: CGFloat = 44

    // Typography: Apple's New York serif for display moments, the system font for everything read.
    static func display(_ style: Font.TextStyle = .largeTitle) -> Font { .system(style, design: .serif).weight(.semibold) }
    static let eyebrow = Font.caption.weight(.semibold)

    /// Motion presets from the plan (Reduce Motion callers pass `nil`).
    static func ease(_ ms: Double) -> Animation { .easeOut(duration: ms / 1000) }
}

/// Main action: near-black pill with cream text (15:1 contrast), a quiet press response.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.horizontal, 22)
            .foregroundStyle(Theme.cream)
            .background(Theme.ink.opacity(enabled ? 1 : 0.35), in: Capsule())
            .shadow(color: Theme.ink.opacity(enabled ? 0.18 : 0), radius: 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// Secondary action: hairline pill.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 18)
            .foregroundStyle(Theme.ink)
            .background(Capsule().fill(Theme.card.opacity(configuration.isPressed ? 1 : 0.6)))
            .overlay(Capsule().strokeBorder(Theme.ink.opacity(0.18), lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// Camera controls: frosted dark glass, white foreground, 44 pt minimum.
struct CameraControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minWidth: Theme.minTap, minHeight: Theme.minTap)
            .glassCapsule()
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

extension View {
    /// Frosted dark glass for anything floating over the camera.
    func glassCard(radius: CGFloat = 18) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }
    func glassCapsule() -> some View {
        background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }
    func glassCircle() -> some View {
        background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .environment(\.colorScheme, .dark)
    }
}

/// Small uppercase label above a title ("STEP 1 OF 2", "BROW CHECK").
struct Eyebrow: View {
    let text: String
    var light = false
    var body: some View {
        Text(text.uppercased())
            .font(Theme.eyebrow)
            .tracking(1.6)
            .foregroundStyle(light ? .white.opacity(0.8) : Theme.roseText)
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
                .glassCircle()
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
            .padding(.horizontal, 20).padding(.vertical, 17)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(selected ? Theme.ink : Theme.ink.opacity(0.06), lineWidth: selected ? 1.5 : 1))
            .shadow(color: Theme.ink.opacity(0.04), radius: 8, y: 2)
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
            .glassCircle()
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
