import Foundation

/// A front-to-back WindowServer snapshot, restricted to the shield's display.
/// Never move the shield across an unrelated application's window.
enum PrivacyPromptStep: Equatable {
    case wait, visible, moveShield, lowerOwned([Int])

    static func next(in stack: [WindowCandidate], shield: Int, prompt: Int) -> Self {
        guard let cover = stack.firstIndex(where: { $0.windowNumber == shield }),
              let dialog = stack.firstIndex(where: { $0.windowNumber == prompt }) else { return .wait }
        if dialog < cover { return .visible }
        guard dialog > cover else { return .wait }
        let intervening = stack[(cover + 1)..<dialog]
        if intervening.isEmpty { return .moveShield }
        guard intervening.allSatisfy(\.isOwnedBySelf) else { return .wait }
        return .lowerOwned(intervening.map(\.windowNumber))
    }
}

/// Authentication is latched when the screen is covered. A delayed reply
/// cannot release a new attempt, including after sleep or a user switch.
struct PrivacySession {
    enum ExitAction { case ignore, authenticate, dismiss }
    let requiresAuthentication: Bool
    private(set) var attempt: UUID?

    mutating func requestExit() -> ExitAction {
        guard attempt == nil else { return .ignore }
        guard requiresAuthentication else { return .dismiss }
        attempt = UUID()
        return .authenticate
    }

    mutating func complete(_ id: UUID, success: Bool) -> Bool {
        guard id == attempt else { return false }
        attempt = nil
        return success
    }
}
