/// The way to an app's first ranks.
enum FirstStep: Int, CaseIterable {
    case findApp = 1
    case addKeywords
    /// Not a page of its own: once an app has keywords, the table shows each rank as it arrives.
    case seeRanks

    enum State {
        case done
        case active
        case later
    }

    func state(whileDoing active: FirstStep) -> State {
        if self == active { return .active }
        return rawValue < active.rawValue ? .done : .later
    }
}
