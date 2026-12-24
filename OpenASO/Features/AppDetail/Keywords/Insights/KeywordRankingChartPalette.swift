import AppKit
import SwiftUI

/// The colours of the lines in the ranking chart. The five of them stay apart
/// for people who see colours differently. From the sixth place on they come
/// again as dashed lines.
enum KeywordRankingChartPalette {
    static func color(ofPlace place: Int) -> Color {
        colors[place % colors.count]
    }

    /// For small text, which needs more contrast than a line.
    static func textColor(ofPlace place: Int) -> Color {
        textColors[place % textColors.count]
    }

    /// The lengths of the dashes and gaps. Empty for a solid line.
    static func dashes(ofPlace place: Int) -> [CGFloat] {
        dashes[min(place / colors.count, dashes.count - 1)]
    }

    private static let colors = [
        Color(light: 0x0072B2, dark: 0x3FA3FD),
        Color(light: 0xD55E00, dark: 0xF27700),
        Color(light: 0x009E73, dark: 0x4AB074),
        Color(light: 0xA3217A, dark: 0xE668C7),
        Color(light: 0x5B5B5B, dark: 0xD7D7D7)
    ]

    private static let textColors = [
        colors[0],
        Color(light: 0xB54F00, dark: 0xF27700),
        Color(light: 0x007A58, dark: 0x4AB074),
        colors[3],
        colors[4]
    ]

    private static let dashes: [[CGFloat]] = [[], [7, 4], [3, 3], [9, 3, 2, 3]]
}

private extension Color {
    /// Both colours as 0xRRGGBB.
    init(light: UInt32, dark: UInt32) {
        self.init(light: light, dark: NSColor(
            srgbRed: CGFloat(dark >> 16 & 0xFF) / 255,
            green: CGFloat(dark >> 8 & 0xFF) / 255,
            blue: CGFloat(dark & 0xFF) / 255,
            alpha: 1
        ))
    }
}
