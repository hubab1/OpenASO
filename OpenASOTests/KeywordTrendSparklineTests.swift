import SwiftUI
import Testing
@testable import OpenASO

@MainActor
struct KeywordTrendSparklineTests {
    @Test(arguments: [
        ([24, 20, 11], Color.positive),
        ([nil, 40, 38], .positive),
        ([8, 9, 23], .negative),
        // The app was lost, although its ranks only got better before.
        ([18, 17, 12, nil, nil], .negative),
        ([2, 3, 2], .secondary),
        ([14, 14], .secondary),
        ([4], .secondary),
        ([], .secondary)
    ] as [([Int?], Color)])
    func theColourSaysWhatHappened(ranks: [Int?], expected: Color) {
        let row = makeKeywordRow("ai notes", ranks: ranks)
        #expect(KeywordTrendSparklineView.color(for: row.movement) == expected)
    }
}
