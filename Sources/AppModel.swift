import AppKit
import Foundation
import Observation

/// Connects application-level commands, pasteboard monitoring and feature state.
@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    /// Images pinned onto the screen (钉图).
    let pinboard: Pinboard
    /// Watches the user's chosen folder and saves new screenshots into 照片.
    let folderWatcher: FolderWatcher

    let history: ClipboardStore
    var selection: HistorySelection { history.selection }
    let album: AlbumModel
    let permissions = PermissionState()
    private let feedback = AppFeedback()
    var lastError: String? { feedback.message }
    var hotKeyRegistrationErrors: [HotKeyConfiguration: String] = [:]

    /// UI requests routed through `AppCommandRouter` and application callbacks.
    @ObservationIgnored var onRequestPrivacyScreen: (() -> Void)?
    @ObservationIgnored var onRequestClose: (() -> Void)?
    @ObservationIgnored var onRequestMainWindow: (() -> Void)?
    @ObservationIgnored var onRequestQuit: (() -> Void)?
    @ObservationIgnored var onHotKeyChanged: (() -> Void)?
    /// Re-apply the Dock/accessory activation policy after the user toggles it.
    @ObservationIgnored var onRequestApplyActivationPolicy: (() -> Void)?
    /// Start a capture mode. Routed to the
    /// `CaptureCoordinator`, so SwiftUI pages never own a screenshot session.
    @ObservationIgnored var onRequestCapture: ((CaptureMode) -> Void)?
    /// Re-apply the camera picture-in-picture switch / position / size.
    @ObservationIgnored var onCameraSettingsChanged: (() -> Void)?
    /// Show the floating clipboard panel (相册's optional "import 后打开面板").
    @ObservationIgnored var onRequestOpenPanel: (() -> Void)?
    /// Jump to 设置 → 相册 (used by the album page's "去设置" button).
    @ObservationIgnored var onRequestOpenAlbumSettings: (() -> Void)?

    /// 钉住 the floating panel: while true, losing key focus (switching apps)
    /// must not close it. Deliberately **not** persisted — `show()` resets it,
    /// so every presentation starts unpinned.
    var panelPinned = false

    @ObservationIgnored private var monitor: PasteboardMonitor?
    @ObservationIgnored private(set) var lastExternalApp: NSRunningApplication?

    // MARK: - Lifecycle

    /// `~/Library/Application Support/Unseen`, overridable with the
    /// `UNSEEN_HOME` environment variable (portable / testing use).
    nonisolated static func resolveStorageDirectory() -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["UNSEEN_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
        return support.appendingPathComponent("Unseen", isDirectory: true)
    }

    init(
        settings: AppSettings = AppSettings(),
        photos: PhotosImporting = SystemPhotosLibrary(),
        storageDirectory directory: URL = AppModel.resolveStorageDirectory()
    ) {
        self.settings = settings
        self.pinboard = Pinboard(defaults: settings.defaults,
                                 directory: directory.appendingPathComponent("pins", isDirectory: true))
        self.folderWatcher = FolderWatcher(photos: photos)

        let reportError: (String) -> Void = { [feedback] in feedback.message = $0 }
        history = ClipboardStore(directory: directory, settings: settings.clipboard, reportError: reportError)
        album = AlbumModel(
            store: AlbumStore(directory: directory.appendingPathComponent("Album", isDirectory: true)),
            history: history, photos: photos, reportError: reportError
        )
        pinboard.attach(model: self)
        folderWatcher.attach(model: self)
    }

    /// Only the application launch path connects to the system clipboard.
    func startMonitoring() {
        if let monitor {
            monitor.start()
            return
        }
        let monitor = PasteboardMonitor(settings: settings.clipboard)
        monitor.onCapture = { [weak self] payload in
            self?.history.ingest(payload)
        }
        monitor.fallbackSource = { [weak self] in
            guard let app = self?.lastExternalApp else { return (nil, nil) }
            return (app.localizedName, app.bundleIdentifier)
        }
        self.monitor = monitor

        observeApplications()
        monitor.start()
    }

    func stopMonitoring() {
        monitor?.stop()
    }

    /// Track the app the user was in before opening our panel, so "paste" has a
    /// target. Selector-based observers are used because they are delivered on
    /// the posting thread (main for NSWorkspace) and need no `Sendable` dance.
    private func observeApplications() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationDeactivated(_:)),
            name: NSWorkspace.didDeactivateApplicationNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func applicationDeactivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        monitor?.didDeactivate((app.localizedName, app.bundleIdentifier))
    }

    @objc private func applicationActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        monitor?.didActivate((app.localizedName, app.bundleIdentifier))
        rememberExternalApp(app)
    }

    private func rememberExternalApp(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastExternalApp = app
    }

    /// Reset transient state each time the panel is opened.
    func prepareForPresentation(from frontmost: NSRunningApplication? = nil) {
        // The invoking app may already have been active before monitoring began.
        // Opening history from Unseen itself preserves the last external paste target.
        rememberExternalApp(frontmost)
        selection.reset()
        // 钉住 is per-presentation, not a preference: a panel that stayed
        // pinned forever would quietly change what "click outside" means.
        panelPinned = false
        history.reload()
    }

    func activateSelected() {
        guard let selectedItem = selection.selectedItem else { return }
        activate(selectedItem)
    }

    /// Called after the pinboard writes to the pasteboard on our behalf.
    func syncMonitorChangeCount() {
        monitor?.syncChangeCount()
    }

    // MARK: - Actions

    /// Put an entry back on the clipboard, and (optionally) paste it into the
    /// app the user was in before opening the panel.
    func activate(_ item: ClipItem) {
        copy(item, paste: settings.clipboard.autoPaste)
    }

    func copy(_ item: ClipItem, paste: Bool) {
        guard history.isAvailable else { return }
        let payload = ClipPayload(
            kind: item.kind,
            text: item.text,
            imagePNG: item.hasImage ? history.fullImage(for: item) : nil,
            thumbnailPNG: nil,
            fileURLs: item.fileURLs,
            sourceApp: item.sourceApp,
            bundleID: item.bundleID
        )

        guard let writtenChangeCount = PasteboardWriter.write(payload) else {
            feedback.message = "无法拷贝这条记录，请检查原内容是否仍可读取。"
            return
        }
        monitor?.syncChangeCount(writtenChangeCount)
        history.recordCopy(of: item)

        // Close the panel first so the target app gets a clean foreground.
        onRequestClose?()

        guard paste else { return }

        if !PasteboardWriter.isAccessibilityTrusted {
            PasteboardWriter.requestAccessibilityAccess()
            return
        }
        guard let target = lastExternalApp, !target.isTerminated else { return }
        if !target.isActive, !target.activate(options: []) { return }
        // Give the target app a moment to become frontmost before the keystroke.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            guard !target.isTerminated,
                  PasteboardWriter.canFinishPaste(target: target.processIdentifier,
                                                  frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                                  written: writtenChangeCount, current: NSPasteboard.general.changeCount)
            else { return }
            PasteboardWriter.sendCommandV(to: target.processIdentifier)
        }
    }

    // MARK: - Screen pins (钉图)

    /// Pin an image entry onto the screen as a floating window.
    @discardableResult
    func pinToScreen(_ item: ClipItem) -> Bool {
        pinboard.pin(item)
    }

    func ignoreApp(bundleID: String) {
        guard !bundleID.isEmpty else { return }
        settings.clipboard.ignoredBundleIDs.insert(bundleID)
    }

    func unignoreApp(bundleID: String) {
        settings.clipboard.ignoredBundleIDs.remove(bundleID)
    }

    func revealStorageInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([history.storageURL])
    }

    /// Re-apply everything after a preference import / reset.
    func preferencesDidChange() {
        settingsDidChange()
        folderWatcher.restart(watching: settings.album.autoImportEnabled ? settings.album.watchedFolderPath : nil)
        onHotKeyChanged?()
        onRequestApplyActivationPolicy?()
    }

    func dismissError() {
        feedback.message = nil
    }

    func presentError(_ message: String) {
        feedback.message = message
    }

    /// Called after settings that affect the poll loop change.
    func settingsDidChange() {
        monitor?.restart()
        history.refreshRetention()
    }

    func setAlbumWatching(_ enabled: Bool, chooseFolder: () -> URL?) {
        if enabled {
            let path = (settings.album.watchedFolderPath as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if path.isEmpty || !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                || !isDirectory.boolValue {
                if let folder = chooseFolder() { watchAlbumFolder(folder) }
                return
            }
        }
        settings.album.autoImportEnabled = enabled
        albumSettingsDidChange()
    }

    func watchAlbumFolder(_ folder: URL) {
        settings.album.watchedFolderPath = (folder.path as NSString).abbreviatingWithTildeInPath
        settings.album.autoImportEnabled = true
        albumSettingsDidChange()
    }

    /// Called after any 相册 · 监听文件夹 setting changes, so the watcher picks up
    /// a new folder, a new recursion flag or the master switch immediately
    /// instead of on the next launch.
    func albumSettingsDidChange() {
        guard settings.album.autoImportEnabled, !settings.album.watchedFolderPath.isEmpty else {
            folderWatcher.stop()
            return
        }
        folderWatcher.restart(watching: settings.album.watchedFolderPath)
        // Turning the feature on is the moment to ask 照片 for add-only access:
        // doing it here means the prompt appears while the user is looking at
        // the switch, not silently on the first screenshot hours later.
        folderWatcher.requestAccess()
    }

    /// Called after the hotkey preference changes.
    func hotKeySettingsDidChange() {
        onHotKeyChanged?()
    }
}

@MainActor
@Observable
private final class AppFeedback {
    var message: String?
}
