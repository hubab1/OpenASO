import AppKit
import SwiftUI
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingChartPaletteTests {
    @Test
    func theFirstFiveKeywordsHaveTheirOwnColours() {
        let colors = (0..<5).map { hex(KeywordRankingChartView.color(ofPlace: $0), in: .aqua) }
        #expect(colors == ["0072B2", "D55E00", "009E73", "A3217A", "5B5B5B"])
        #expect((0..<5).allSatisfy { KeywordRankingChartPalette.dashes(ofPlace: $0).isEmpty })
    }

    @Test
    func theSameColoursComeAgainAsDashedLines() {
        for place in 5..<40 {
            #expect(KeywordRankingChartPalette.color(ofPlace: place) == KeywordRankingChartPalette.color(ofPlace: place % 5))
            #expect(!KeywordRankingChartPalette.dashes(ofPlace: place).isEmpty)
        }
        let dashes = [0, 5, 10, 15].map(KeywordRankingChartPalette.dashes)
        #expect(Set(dashes).count == 4)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func linesAndLabelsStandOutFromTheBackground(appearance: NSAppearance.Name) {
        let background = luminance(Color(nsColor: .windowBackgroundColor), in: appearance)
        for place in 0..<5 {
            let line = luminance(KeywordRankingChartPalette.color(ofPlace: place), in: appearance)
            let text = luminance(KeywordRankingChartPalette.textColor(ofPlace: place), in: appearance)
            #expect(contrast(line, background) >= 3, "line \(place)")
            #expect(contrast(text, background) >= 4.5, "label \(place)")
        }
    }

    // MARK: - Colours

    private func components(_ color: Color, in appearance: NSAppearance.Name) -> [CGFloat] {
        var components: [CGFloat] = []
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
            components = [color.redComponent, color.greenComponent, color.blueComponent]
        }
        return components
    }

    private func hex(_ color: Color, in appearance: NSAppearance.Name) -> String {
        components(color, in: appearance).map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    private func luminance(_ color: Color, in appearance: NSAppearance.Name) -> Double {
        let light = components(color, in: appearance).map { value in
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return zip(light, [0.2126, 0.7152, 0.0722]).map { $0 * $1 }.reduce(0, +)
    }

    private func contrast(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
