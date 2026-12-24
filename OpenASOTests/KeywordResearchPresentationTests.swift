import Foundation
import Testing
@testable import OpenASO

struct KeywordResearchPresentationTests {
    @Test
    func theDraftOfAProjectHasItsValues() {
        let project = makeProject(name: "Next release", notes: "Ideas")
        let draft = KeywordResearchProjectDraft(project: project)

        #expect(draft.id == project.id)
        #expect(draft.name == "Next release")
        #expect(draft.bundleID == "")
        #expect(draft.notes == "Ideas")
    }

    @Test(arguments: [
        (KeywordResearchProjectStoreError.invalidName, "The name is empty or too long."),
        (.projectNotFound(UUID()), "This project no longer exists."),
        (.keywordExists(UUID()), "This keyword is already in the project for the same country and device."),
        (.staleProjectRevision(UUID()), "This project changed in the meantime. Try again."),
        (.keywordLimitReached(projectID: UUID(), maximum: 500),
         "A project can have up to 500 keywords. Remove some, or start another project.")
    ])
    func errorsOfTheStoreArePlainSentences(error: KeywordResearchProjectStoreError, message: String) {
        #expect(ErrorText.research(error) == ErrorText(message))
    }

    @Test
    func textsOfServersAreOnlyDetails() {
        let refused = OpenASOError.providerUnavailable("Status 503")
        #expect(ErrorText.research(refused).message == "The App Store didn't send results. Try again later.")
        #expect(ErrorText.research(refused).details == refused.localizedDescription)

        let unknown = SecretTestError(message: "Domain 12, code 7")
        #expect(ErrorText.research(unknown) == ErrorText("This didn't work. Try again.", details: "Domain 12, code 7"))
        #expect(!KeywordResearchErrorPresentation.presenting(unknown).accessibilityLabel.contains("code 7"))
    }

    @Test
    func onlyAMissingConnectionIsCalledOffline() {
        let offline = ErrorText("Your Mac is offline. Connect to the internet and try again.")
        #expect(ErrorText.research(URLError(.notConnectedToInternet)) == offline)
        #expect(ErrorText.research(OpenASOError.networkUnavailable) == offline)
        #expect(
            ErrorText.research(URLError(.timedOut)).message == "The App Store didn't send results. Try again later."
        )
    }
}
