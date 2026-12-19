import Foundation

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
