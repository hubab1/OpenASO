import Foundation
import Testing
@testable import OpenASO

struct PriceProblemTests {
    @Test
    func tellsProblemsOfTheConnectionFromProblemsOfOnePage() {
        #expect(PriceProblem(URLError(.notConnectedToInternet)) == .offline)
        #expect(PriceProblem(URLError(.timedOut)) == .noAnswer)
        #expect(PriceProblem(OpenASOError.networkUnavailable) == .noAnswer)
        #expect(PriceProblem(OpenASOError.rateLimited) == .tooManyChecks)
        #expect(PriceProblem(VisibleProductPricingError.unreadablePurchases) == .unreadablePurchases)

        #expect(PriceProblem.offline.concernsAllChecks)
        #expect(PriceProblem.noAnswer.concernsAllChecks)
        #expect(PriceProblem.tooManyChecks.concernsAllChecks)
        #expect(!PriceProblem.unreadablePurchases.concernsAllChecks)
    }

    @Test
    func keepsTechnicalTextsInTheDetails() {
        let problem = PriceProblem(OpenASOError.providerUnavailable("HTTP 503"))
        let text = problem.text(missing: "prices", in: ["de"])

        #expect(!problem.concernsAllChecks)
        #expect(text.message == "Couldn't read prices in Germany. The App Store sent something unexpected. Try again in a few minutes.")
        #expect(text.details == "HTTP 503")
    }

    @Test
    func tellsWhenApplesServersHaveAProblem() {
        let problem = PriceProblem(OpenASOError.status(503, from: "apps.apple.com"))
        let text = problem.text(missing: "purchases", in: ["de"])

        #expect(!problem.concernsAllChecks)
        #expect(text.message == "Couldn't read purchases in Germany. Apple has a problem with its servers. Try again in a few minutes.")
        #expect(text.details == "HTTP 503 from apps.apple.com")
    }
}
