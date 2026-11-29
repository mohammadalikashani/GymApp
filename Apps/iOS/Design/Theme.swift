import SwiftUI
import UIKit

/// Design tokens. Dark-first, high contrast, with a single energetic accent.
enum Theme {
    static let accent = Color("AccentColor")                  // lime
    static let accentInk = Color(red: 0.05, green: 0.06, blue: 0.04)   // text on accent
    static let rest = Color(red: 0.35, green: 0.70, blue: 1.0)         // calm blue for rest
    static let warning = Color(red: 1.0, green: 0.62, blue: 0.25)
    static let suggestion = Color(red: 0.78, green: 0.55, blue: 1.0)   // purple: app suggestion, never trainer value
    static let danger = Color(red: 1.0, green: 0.36, blue: 0.36)

    static let background = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.043, green: 0.047, blue: 0.055, alpha: 1) : UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1) })
    static let surface = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.09, green: 0.10, blue: 0.11, alpha: 1) : .white })
    static let surfaceRaised = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1) : UIColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1) })
    static let secondaryText = Color.secondary

    static let corner: CGFloat = 20
    static let gutter: CGFloat = 16
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// Big, thumb-friendly primary button.
struct BigButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    var ink: Color = Theme.accentInk
    var height: CGFloat = 64
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(ink)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Secondary tonal button.
struct TonalButtonStyle: ButtonStyle {
    var tint: Color = .primary
    var height: CGFloat = 52
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(tint)
            .background(Theme.surfaceRaised.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct Pill: View {
    var text: String
    var systemImage: String?
    var tint: Color = .secondary
    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(verbatim: text)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Large − value + control for weight/reps. Tapping the value opens a numeric keypad.
struct ValueStepper: View {
    var title: String
    var valueText: String
    var unit: String
    var onMinus: () -> Void
    var onPlus: () -> Void
    var onTapValue: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            HStack(spacing: 0) {
                stepButton("minus", action: onMinus)
                Button(action: onTapValue) {
                    VStack(spacing: 0) {
                        Text(verbatim: valueText)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                        Text(verbatim: unit).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                stepButton("plus", action: onPlus)
            }
        }
        .padding(12)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2.weight(.bold))
                .frame(width: 52, height: 52)
                .background(Theme.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: valueText)
    }
}

struct SectionHeader: View {
    var title: String
    var body: some View {
        Text(verbatim: title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
