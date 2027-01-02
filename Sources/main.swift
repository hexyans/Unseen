import AppKit

#if UNSEEN_SELFTEST
// An unknown focus normally falls back to the full interactive harness.
// Offscreen runners must fail before AppKit starts in that case.
if ProcessInfo.processInfo.environment["UNSEEN_REQUIRE_OFFSCREEN"] == "1",
   !OverlaySelfTest.isOffscreenOnly {
    print("Unrecognized offscreen test group")
    exit(2)
}
#endif

// AppKit lifecycle: the app is a menu bar agent, so it owns its status item,
// panel and settings window directly instead of going through SwiftUI scenes.
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
#if UNSEEN_SELFTEST
application.setActivationPolicy(OverlaySelfTest.isOffscreenOnly ? .prohibited : .accessory)
#else
application.setActivationPolicy(.accessory)
#endif
application.run()
