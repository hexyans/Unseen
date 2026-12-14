import AppKit
@preconcurrency import ApplicationServices

/// The history writer only needs a revision and two operations. Keeping this
/// small also lets failure tests use an in-memory destination.
@MainActor
protocol ClipboardDestination: AnyObject {
    var changeCount: Int { get }
    @discardableResult func clearContents() -> Int
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool
}

extension NSPasteboard: ClipboardDestination {}

/// Writes history entries back to the system pasteboard, and optionally
/// synthesises a ⌘V keystroke into the previously active app.
enum PasteboardWriter {
    /// Only a successful write returns a revision that can trigger auto-paste.
    @MainActor @discardableResult
    static func write(_ payload: ClipPayload, to pasteboard: any ClipboardDestination = NSPasteboard.general) -> Int? {
        var objects = fileObjects(payload)
        if let image = imageObject(payload) { objects.append(image) }
        guard !objects.isEmpty || payload.text?.isEmpty == false else { return nil }
        // Preserve the primary type even for multi-representation clips.
        switch payload.kind {
        case .files, .image:
            if let text = payload.text { objects.append(text as NSString) }
        case .text, .richText, .mixed:
            if let text = payload.text { objects.insert(text as NSString, at: 0) }
        }

        pasteboard.clearContents()
        guard pasteboard.writeObjects(objects) else { return nil }
        return pasteboard.changeCount
    }

    private static func fileObjects(_ payload: ClipPayload) -> [NSPasteboardWriting] {
        payload.fileURLs.compactMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) as NSURL }
    }

    private static func imageObject(_ payload: ClipPayload) -> NSPasteboardWriting? {
        guard let data = payload.imagePNG else { return nil }
        return NSImage(data: data)
    }

    // MARK: - Auto paste

    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    /// Ask the system to show the "grant Accessibility access" prompt.
    static func requestAccessibilityAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func canFinishPaste(target: pid_t, frontmost: pid_t?, written: Int, current: Int) -> Bool {
        target == frontmost && written == current
    }

    /// Address both events to the same process even if focus changes between them.
    @discardableResult
    static func sendCommandV(to target: pid_t) -> Bool {
        guard isAccessibilityTrusted else { return false }
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }

        let keyV: CGKeyCode = 0x09
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        else { return false }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(target)
        keyUp.postToPid(target)
        return true
    }
}
