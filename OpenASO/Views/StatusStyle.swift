import AppKit
import SwiftUI

/// A colour with a meaning. Selected rows draw it in white, because green, red
/// and orange cannot be read on the accent colour.
struct StatusStyle: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.backgroundProminence == .increased ? .white : color
    }
}

extension ShapeStyle where Self == StatusStyle {
    /// Went up, connected or finished.
    static var positive: StatusStyle { StatusStyle(color: .positive) }
    /// Needs a person.
    static var attention: StatusStyle { StatusStyle(color: .attention) }
    /// Went down or failed.
    static var negative: StatusStyle { StatusStyle(color: .negative) }
    /// Small explanations. `.secondary` is too pale for them.
    static var caption: StatusStyle { StatusStyle(color: .caption) }
    /// Rating stars.
    static var star: StatusStyle { StatusStyle(color: .medalGold) }
}

extension Color {
    static let positive = Color(light: 0x1F7A33, dark: .systemGreen)
    static let attention = Color(light: 0xA34A00, dark: .systemOrange)
    static let negative = Color(light: 0xC62828, dark: .systemRed)
    static let caption = Color(light: 0x5F5F5F, dark: .secondaryLabelColor)

    /// - Parameter light: The colour in light mode as 0xRRGGBB.
    init(light: UInt32, dark: NSColor) {
        let light = NSColor(
            srgbRed: CGFloat(light >> 16 & 0xFF) / 255,
            green: CGFloat(light >> 8 & 0xFF) / 255,
            blue: CGFloat(light & 0xFF) / 255,
            alpha: 1
        )
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

extension View {
    /// Text that explains something next to it: 11 points, dark enough to read.
    func captionText() -> some View {
        font(.subheadline).foregroundStyle(.caption)
    }

    /// Makes a small icon button easy to hit. The icon keeps its size.
    func iconHitArea() -> some View {
        frame(minWidth: 24, minHeight: 24).contentShape(.rect)
    }
}
