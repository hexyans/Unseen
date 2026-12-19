import AppKit
import Carbon.HIToolbox
import Testing
@testable import Unseen

struct PrivacyScreenTests {
    @Test func coversAllButtonsDragsScrollingAndKeyboard() {
        let events: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved,
            .scrollWheel, .tabletPointer, .tabletProximity, .flagsChanged, .keyDown, .keyUp
        ]
        for event in events {
            #expect(PrivacyInputPolicy.mask & (1 << event.rawValue) != 0)
        }
        var policy = PrivacyInputPolicy(shortcut: .privacyScreen)
        for code in [kVK_ANSI_P, kVK_Escape, kVK_Return, kVK_Delete, kVK_Space, kVK_Tab] {
            #expect(policy.requestsExit(key: UInt32(code), modifiers: 0, down: true, repeated: false) == false)
            #expect(policy.requestsExit(key: UInt32(code), modifiers: 0, down: false, repeated: false) == false)
        }
    }

    @Test @MainActor func syntheticInputNeverReachesOtherApps() throws {
        let input = PrivacyInput(shortcut: .privacyScreen) { Issue.record("Unexpected dismissal") }
        let event = try #require(CGEvent(source: nil))
        event.flags = []
        for type in [CGEventType.keyDown, .keyUp, .leftMouseDown, .mouseMoved, .rightMouseDragged, .scrollWheel] {
            #expect(!input.allowSession(type, event))
            #expect(!input.allowDestination(event))
        }
        input.authenticating = true
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(getpid()))
        #expect(!input.allowDestination(event))
        event.setIntegerValueField(.eventTargetUnixProcessID, value: 0)
        #expect(!input.allowDestination(event))
        // Without an active destination filter authentication is fail-closed.
        #expect(!input.allowSession(.keyDown, event))
        let agent = "/System/Library/Frameworks/LocalAuthentication.framework/Support/coreautha.bundle/Contents/MacOS/coreautha"
        #expect(PrivacyInputPolicy.isAuthenticationAgent(agent))
        #expect(!PrivacyInputPolicy.isAuthenticationAgent("/tmp" + agent))
        #expect(!PrivacyInputPolicy.isAuthenticationAgent("/Applications/SecurityAgent.app/Contents/MacOS/SecurityAgent"))
    }

    @Test func oneExitPerNewChordOnRelease() {
        let shortcut = HotKeyConfiguration(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey))
        var input = PrivacyInputPolicy(shortcut: shortcut)
        // The opening shortcut may still be held when the tap is installed.
        #expect(input.requestsExit(key: shortcut.keyCode, modifiers: shortcut.modifiers, down: true, repeated: true) == false)
        #expect(input.requestsExit(key: shortcut.keyCode, modifiers: 0, down: false, repeated: false) == false)
        for (combination, exits) in [(HotKeyConfiguration.privacyScreen, false), (shortcut, true),
                                     (PrivacyInputPolicy.backupShortcut, true)] {
            #expect(input.requestsExit(key: combination.keyCode, modifiers: combination.modifiers, down: true, repeated: false) == false)
            #expect(input.requestsExit(key: combination.keyCode, modifiers: combination.modifiers, down: true, repeated: true) == false)
            #expect(input.requestsExit(key: combination.keyCode, modifiers: 0, down: false, repeated: false) == exits)
            #expect(input.requestsExit(key: combination.keyCode, modifiers: 0, down: false, repeated: false) == false)
        }
    }

    @Test func unboundNeverMatchesOrdinaryTyping() {
        var input = PrivacyInputPolicy(shortcut: .unbound)
        #expect(input.requestsExit(key: 0, modifiers: 0, down: true, repeated: false) == false)
        #expect(input.requestsExit(key: 0, modifiers: 0, down: false, repeated: false) == false)
        let backup = PrivacyInputPolicy.backupShortcut
        #expect(input.requestsExit(key: backup.keyCode, modifiers: backup.modifiers, down: true, repeated: false) == false)
        #expect(input.requestsExit(key: backup.keyCode, modifiers: 0, down: false, repeated: false) == true)
    }

    @Test func onlyCurrentSuccessfulAuthenticationDismisses() throws {
        var session = PrivacySession(requiresAuthentication: true)
        #expect(session.requestExit() == .authenticate)
        let first = try #require(session.attempt)
        #expect(session.requestExit() == .ignore)
        #expect(session.complete(first, success: false) == false)
        #expect(session.attempt == nil)
        #expect(session.requestExit() == .authenticate)
        let second = try #require(session.attempt)
        #expect(session.complete(first, success: true) == false)
        #expect(session.attempt == second)
        #expect(session.complete(second, success: true) == true)
        #expect(session.complete(second, success: true) == false)
        var normal = PrivacySession(requiresAuthentication: false)
        #expect(normal.requestExit() == .dismiss)
        #expect(normal.attempt == nil)
    }
}
