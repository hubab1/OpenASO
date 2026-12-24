/// The way to an app's first ranks. It says which step comes next.
struct FirstSteps: Equatable {
    enum Step: Int, CaseIterable {
        case findApp = 1
        case addKeywords
        case seeRanks
    }

    enum State {
        case done
        case active
        case later
    }

    /// Without an app, everything is still to do.
    static let start = FirstSteps(active: .findApp, keywordCount: 0)

    /// The step to do now. Nil once there are ranks.
    let active: Step?
    let keywordCount: Int

    private init(active: Step?, keywordCount: Int) {
        self.active = active
        self.keywordCount = keywordCount
    }

    /// - Parameters:
    ///   - keywordCount: All keywords of the app, in every country.
    ///   - checkedKeywordCount: Those that were checked at least once. A keyword that isn't ranked counts, too.
    init(keywordCount: Int, checkedKeywordCount: Int) {
        if keywordCount == 0 {
            active = .addKeywords
        } else {
            active = checkedKeywordCount == 0 ? .seeRanks : nil
        }
        self.keywordCount = keywordCount
    }

    func state(of step: Step) -> State {
        guard let active, step.rawValue >= active.rawValue else { return .done }
        return step == active ? .active : .later
    }
}

/// How the first check of an app's keywords is going.
enum FirstCheck: Equatable {
    case notStarted
    case running(completed: Int, total: Int)
    case failed(ErrorText)
}
