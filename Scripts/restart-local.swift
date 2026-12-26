import AppKit

// The bundle can move during RENAME_SWAP. Bind the quit request to the
// process seen at the installed path before the exchange, never just its name.
let bundleID = "com.hexyans.unseen"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func instance(_ app: NSRunningApplication) -> String {
    guard let date = app.launchDate, app.processIdentifier > 0 else {
        fail("Cannot identify the running application")
    }
    return "\(app.processIdentifier):\(date.timeIntervalSinceReferenceDate.bitPattern)"
}

func installedApps(at url: URL) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
        !$0.isTerminated && $0.bundleURL?.standardizedFileURL.path == url.path
    }
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("Missing action or application path") }
let url = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
guard url.path == "/Applications/Unseen.app" else { fail("Unexpected application path") }

switch args[1] {
case "identify" where args.count == 3:
    let apps = installedApps(at: url)
    guard apps.count <= 1 else { fail("Multiple installed instances are running") }
    if let app = apps.first { print(instance(app)) }

case "restart" where args.count == 4:
    let original = args[3]
    guard let old = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .first(where: { !$0.isTerminated && instance($0) == original }) else {
        print("Original instance already exited. Leaving current state unchanged.")
        exit(0)
    }
    guard old.terminate() else { fail("Unseen declined to quit") }
    let deadline = ContinuousClock.now + .seconds(15)
    while !old.isTerminated {
        guard ContinuousClock.now < deadline else { fail("Timed out waiting for Unseen to quit") }
        try await Task.sleep(for: .milliseconds(100))
    }

    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    // Do not redirect the launch to a development copy with the same bundle ID.
    configuration.createsNewApplicationInstance = NSRunningApplication.runningApplications(
        withBundleIdentifier: bundleID
    ).contains { !$0.isTerminated && $0.bundleURL?.standardizedFileURL.path != url.path }
    if installedApps(at: url).isEmpty {
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { fail("Unable to open Unseen: \(error.localizedDescription)") }
        }
    }
    let launched = ContinuousClock.now + .seconds(15)
    while true {
        if let app = installedApps(at: url).first, app.isFinishedLaunching, instance(app) != original {
            print("Restarted Unseen at \(url.path), pid \(app.processIdentifier)")
            break
        }
        guard ContinuousClock.now < launched else { fail("Could not verify the new Unseen process") }
        try await Task.sleep(for: .milliseconds(100))
    }

default:
    fail("Unexpected action or argument count")
}
