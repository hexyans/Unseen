import Observation

@MainActor
@Observable
final class PermissionState {
    private let readTrust: () -> Bool
    private(set) var accessibilityTrusted: Bool

    init(readTrust: @escaping () -> Bool = { PasteboardWriter.isAccessibilityTrusted }) {
        self.readTrust = readTrust
        accessibilityTrusted = readTrust()
    }

    /// Re-query the Accessibility grant and publish the result to the UI.
    @discardableResult
    func refreshAccessibilityStatus() -> Bool {
        let trusted = readTrust()
        if trusted != accessibilityTrusted {
            DebugLog.log("accessibility trust changed: \(accessibilityTrusted) -> \(trusted)")
        }
        accessibilityTrusted = trusted
        return trusted
    }
}
