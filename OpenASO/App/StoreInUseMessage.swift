import Foundation

/// Says which programs have to be closed before OpenASO can open its data.
struct StoreInUseMessage {
    let text: String

    /// - Parameter users: Nil or empty while nobody is known.
    init(users: [StoreUser]?) {
        let users = users ?? []
        let assistants = users.compactMap { if case .assistant(let name?) = $0 { name } else { nil } }
            // "Cursor and Claude Code in Terminal" can't be misread, the other way round it can.
            .sorted { ($0.contains(" in ") ? 1 : 0, $0) < ($1.contains(" in ") ? 1 : 0, $1) }
        let hasUnknownAssistant = users.contains(.assistant(nil))
        let programs = users.compactMap { if case .program(let name) = $0 { name } else { nil } }.sorted()

        var sentences: [String] = []
        if !assistants.isEmpty {
            let names = assistants + (hasUnknownAssistant ? ["another AI assistant"] : [])
            sentences.append("\(names.englishList) \(names.count == 1 ? "uses" : "use") OpenASO at the moment.")
        }
        if users.contains(.copyOfOpenASO) {
            sentences.append("Another copy of OpenASO is open.")
        }
        if !programs.isEmpty {
            sentences.append("\(programs.englishList) \(programs.count == 1 ? "has" : "have") the file with your data open.")
        }
        let count = assistants.count + programs.count + (users.contains(.copyOfOpenASO) ? 1 : 0)

        if sentences.isEmpty, hasUnknownAssistant {
            sentences.append("Quit the AI assistants that use it, then try again. If that doesn’t help, restart your Mac.")
        } else if sentences.isEmpty, users.contains(.dailyRefresh) {
            sentences.append("The daily refresh is running. OpenASO opens when it is done.")
        } else if sentences.isEmpty {
            text = PersistentStoreProblem.inUse.advice
            return
        } else {
            sentences.append("Quit \(count + (hasUnknownAssistant ? 1 : 0) == 1 ? "it" : "them"), then try again.")
        }
        text = sentences.joined(separator: " ") + "\nYour data is safe."
    }
}
