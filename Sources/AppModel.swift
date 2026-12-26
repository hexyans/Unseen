import AppKit
import Foundation
import Observation

/// Central coordinator: owns the database, the monitor and the observable list
/// the UI renders.
@MainActor
@Observable
final class AppModel {
    let settings: AppSettings
    /// Images pinned onto the screen (钉图).
    let pinboard: Pinboard
    /// Watches the user's chosen folder and saves new screenshots into 照片.
    let folderWatcher: FolderWatcher

    /// The system photo library, injectable for the self-test (which must not
    /// trigger a real 照片 permission prompt).
    let photos: PhotosImporting
    let albumStore: AlbumStore

    /// Album entries, newest first. Mirrors `AlbumStore` on disk; reloaded by
    /// `reloadAlbum()` after any add/delete.
    private(set) var album: [AlbumStore.AlbumRecord] = []
    private var savedPhotoIDs: Set<Int64> = []
    @ObservationIgnored private var unindexedPhotoIDs: Set<Int64> = []
    @ObservationIgnored private var savingPhotoIDs: Set<Int64> = []

    private(set) var items: [ClipItem] = []
    private(set) var totalCount: Int = 0
    private(set) var lastError: String?
    private(set) var storageURL: URL

    private var search = HistorySearch()
    var searchText: String = "" {
        didSet { if searchText != oldValue { rebuildFiltered() } }
    }
    var filter: ClipFilter = .all {
        didSet { if filter != oldValue { applyFilter() } }
    }
    private(set) var filteredItems: [ClipItem] = []
    private(set) var selectedIndex: Int = 0
    var hotKeyRegistrationErrors: [HotKeyConfiguration: String] = [:]

    /// Mirrors `AXIsProcessTrusted()`. Re-read on demand — the system does not
    /// push a notification when the user grants Accessibility access.
    private(set) var accessibilityTrusted: Bool = PasteboardWriter.isAccessibilityTrusted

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
    /// Show a one-off message (used when saving to 照片 fails, so the click is
    /// not silent). Wired to an alert by `AppContainer`.
    @ObservationIgnored var onRequestShowMessage: ((String) -> Void)?

    var selectedItem: ClipItem? {
        filteredItems.indices.contains(selectedIndex) ? filteredItems[selectedIndex] : nil
    }

    /// 钉住 the floating panel: while true, losing key focus (switching apps)
    /// must not close it. Deliberately **not** persisted — `show()` resets it,
    /// so every presentation starts unpinned.
    var panelPinned = false

    @ObservationIgnored private var database: Database?
    @ObservationIgnored private var monitor: PasteboardMonitor?
    @ObservationIgnored private(set) var lastExternalApp: NSRunningApplication?

    /// Decoded thumbnails, keyed by row id. A `LazyVStack` rebuilds rows while
    /// scrolling and on every selection change; without this cache each rebuild
    /// re-read the PNG from SQLite and decoded it again.
    @ObservationIgnored private let thumbnailCache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.countLimit = 400
        return cache
    }()
    /// The last few full previews, so clicking back and forth between entries
    /// does not re-parse the same 5 MB PNG each time.
    @ObservationIgnored private let previewCache: NSCache<NSNumber, NSImage> = {
        let cache = NSCache<NSNumber, NSImage>()
        cache.countLimit = 3
        return cache
    }()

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
        self.photos = photos
        self.pinboard = Pinboard(defaults: settings.defaults,
                                 directory: directory.appendingPathComponent("pins", isDirectory: true))
        self.albumStore = AlbumStore(directory: directory.appendingPathComponent("Album", isDirectory: true))
        self.folderWatcher = FolderWatcher(photos: photos)

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.storageURL = directory.appendingPathComponent("history.sqlite")

        do {
            let database = try Database(path: storageURL.path)
            self.database = database
            applyRetention(to: database)
        } catch {
            self.lastError = error.localizedDescription
        }

        reload()
        // Drop album records whose file vanished (a half-copied folder) before
        // anything renders them.
        _ = albumStore.pruneMissingFiles()
        reloadAlbum()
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
            self?.store(payload)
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
            selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func applicationActivated(_ notification: Notification) {
        rememberExternalApp(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    private func rememberExternalApp(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastExternalApp = app
    }

    // MARK: - Ingest

    private func applyRetention(to database: Database) {
        do {
            try database.prune(olderThanDays: settings.clipboard.retentionDays)
            try database.trim(maxItems: settings.clipboard.maxItems)
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    private func store(_ payload: ClipPayload) -> Int64? {
        guard let database else { return nil }
        do {
            let id = try database.upsert(payload: payload)
            let key = NSNumber(value: id)
            thumbnailCache.removeObject(forKey: key)
            previewCache.removeObject(forKey: key)
            // A failed retention pass must not hide an already committed item.
            do { try database.trim(maxItems: settings.clipboard.maxItems) }
            catch { lastError = error.localizedDescription }
            reload()
            return id
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    // MARK: - Reads

    func reload() {
        guard let database else { return }
        do {
            let fetched = try database.fetch(limit: 500, retentionDays: settings.clipboard.retentionDays)
            let count = try database.count()
            items = fetched
            totalCount = count
            rebuildFiltered()
            DebugLog.log("reload: fetched=\(items.count) total=\(totalCount) filtered=\(filteredItems.count)")
        } catch {
            lastError = error.localizedDescription
            DebugLog.log("reload failed: \(error.localizedDescription)")
        }
    }

    /// How many rows each sidebar segment would show (respecting the search).
    func count(for filter: ClipFilter) -> Int {
        search.count(for: filter)
    }

    private func rebuildFiltered() {
        search = HistorySearch(items: items, query: searchText)
        applyFilter()
    }

    private func applyFilter() {
        filteredItems = search.items(for: filter)
        // Keep the selection on a valid row.
        selectedIndex = filteredItems.isEmpty ? 0 : min(selectedIndex, filteredItems.count - 1)
    }

    /// Reset transient state each time the panel is opened.
    func prepareForPresentation(from frontmost: NSRunningApplication? = nil) {
        // The invoking app may already have been active before monitoring began.
        // Opening history from Unseen itself preserves the last external paste target.
        rememberExternalApp(frontmost)
        searchText = ""
        filter = .all
        selectedIndex = 0
        // 钉住 is per-presentation, not a preference: a panel that stayed
        // pinned forever would quietly change what "click outside" means.
        panelPinned = false
        reload()
    }

    func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }
        let next = selectedIndex + delta
        selectedIndex = min(max(next, 0), filteredItems.count - 1)
    }

    func activateSelected() {
        guard let selectedItem else { return }
        activate(selectedItem)
    }

    /// Cached, already-decoded thumbnail for a list row.
    func thumbnailImage(for item: ClipItem) -> NSImage? {
        guard item.hasImage, let database else { return nil }
        let key = NSNumber(value: item.id)
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        guard let data = try? database.loadImage(id: item.id, thumbnail: true),
              let image = NSImage(data: data)
        else { return nil }
        thumbnailCache.setObject(image, forKey: key)
        return image
    }

    /// Cached full-size image for the preview pane.
    func previewImage(for item: ClipItem) -> NSImage? {
        guard item.hasImage else { return nil }
        let key = NSNumber(value: item.id)
        if let cached = previewCache.object(forKey: key) { return cached }
        guard let data = fullImage(for: item), let image = NSImage(data: data) else { return nil }
        previewCache.setObject(image, forKey: key)
        return image
    }

    func fullImage(for item: ClipItem) -> Data? {
        guard item.hasImage, let database else { return nil }
        return try? database.loadImage(id: item.id, thumbnail: false)
    }

    /// Image bytes for an arbitrary row id — used by the pinboard to restore
    /// pins whose entry may not be in the currently loaded window.
    func imageData(forItemID id: Int64) throws -> Data? {
        guard let database else { throw DatabaseError.open("历史记录暂时不可用") }
        return try database.loadImage(id: id)
    }

    /// Called after the pinboard writes to the pasteboard on our behalf.
    func syncMonitorChangeCount() {
        monitor?.syncChangeCount()
    }

    /// Move the selection to a specific row (main window list clicks).
    func select(_ item: ClipItem) {
        guard let index = filteredItems.firstIndex(where: { $0.id == item.id }) else { return }
        selectedIndex = index
    }

    // MARK: - Actions

    /// Put an entry back on the clipboard, and (optionally) paste it into the
    /// app the user was in before opening the panel.
    func activate(_ item: ClipItem) {
        copy(item, paste: settings.clipboard.autoPaste)
    }

    func copy(_ item: ClipItem, paste: Bool) {
        guard let database else { return }
        let payload = ClipPayload(
            kind: item.kind,
            text: item.text,
            imagePNG: item.hasImage ? fullImage(for: item) : nil,
            thumbnailPNG: nil,
            fileURLs: item.fileURLs,
            sourceApp: item.sourceApp,
            bundleID: item.bundleID
        )

        guard let writtenChangeCount = PasteboardWriter.write(payload) else {
            lastError = "无法拷贝这条记录，请检查原内容是否仍可读取。"
            return
        }
        monitor?.syncChangeCount(writtenChangeCount)
        do { try database.bumpCopyCount(id: item.id) }
        catch { lastError = error.localizedDescription }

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

    // MARK: - 相册 (Apple Photos)

    /// Re-read the record of what has already been saved to 照片.
    ///
    /// There is no in-app gallery any more — 照片 *is* the gallery — but the
    /// records are still what keeps 存入「照片」 idempotent and what lets the
    /// history menu say 已存入「照片」 instead of offering a second copy.
    func reloadAlbum() {
        album = albumStore.load()
        savedPhotoIDs = Set(album.map(\.itemID)).union(unindexedPhotoIDs)
    }

    /// Save one history image into **Apple Photos**.
    ///
    /// Async work happens in a task because `PHPhotoLibrary.performChanges` is
    /// async; the menu action cannot await, so a failure surfaces through
    /// `onRequestShowMessage` (an alert) instead of silently doing nothing.
    func saveToPhotos(_ item: ClipItem) {
        guard item.hasImage else {
            onRequestShowMessage?("这张记录不是图片，无法存入「照片」。")
            return
        }
        guard !isSavedToPhotos(item) else {
            onRequestShowMessage?("这张图片已经存入「照片」了。")
            return
        }
        guard !savingPhotoIDs.contains(item.id) else { return }
        guard let data = fullImage(for: item), !data.isEmpty else {
            onRequestShowMessage?("读取图片失败，无法存入「照片」。")
            DebugLog.log("photos: cannot read image bytes for item \(item.id)")
            return
        }

        savingPhotoIDs.insert(item.id)
        let name = "Unseen-\(item.id).png"
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.savingPhotoIDs.remove(item.id) }
            switch await self.photos.addImage(data, filename: name) {
            case .added(let assetID):
                // A manual save already has a history row, including its original
                // source application and any accompanying text or file URLs.
                if self.albumStore.save(pngData: data, itemID: item.id, photoAssetID: assetID) != nil {
                    self.reloadAlbum()
                } else {
                    // Photos already accepted this asset. Avoid duplicate retries this session.
                    self.unindexedPhotoIDs.insert(item.id)
                    self.savedPhotoIDs.insert(item.id)
                    self.lastError = "图片已存入「照片」，但无法保存本地导入记录。"
                }
                self.protectFromTrimming(item)
            case .denied:
                self.lastError = "没有「照片」访问权限。"
                self.onRequestShowMessage?(
                    "没有「照片」访问权限。\n请到 系统设置 → 隐私与安全性 → 照片 中允许 Unseen。"
                )
            case .failed(let message):
                self.lastError = "保存到「照片」失败：\(message)"
                self.onRequestShowMessage?("保存到「照片」失败：\(message)")
            }
        }
    }

    /// True when this history row already has a record of being saved to 照片.
    func isSavedToPhotos(_ item: ClipItem) -> Bool {
        savedPhotoIDs.contains(item.id)
    }

    /// Persist a PNG that did not come from the clipboard (folder import): it
    /// becomes a normal history row first, then an album entry pointing at it.
    @discardableResult
    func recordPhotoImport(
        _ pngData: Data,
        sourceName: String?,
        sourceFolder: String?,
        photoAssetID: String?
    ) -> Bool {
        let payload = ClipPayload(
            kind: .image,
            text: nil,
            imagePNG: pngData,
            thumbnailPNG: PasteboardMonitor.thumbnail(from: pngData, maxPixel: 160),
            fileURLs: [],
            sourceApp: "文件夹导入",
            bundleID: Bundle.main.bundleIdentifier
        )
        guard let id = store(payload),
              albumStore.save(pngData: pngData, itemID: id, sourceName: sourceName,
                              sourceFolder: sourceFolder, photoAssetID: photoAssetID) != nil else { return false }
        reloadAlbum()
        return true
    }

    func togglePin(_ item: ClipItem) {
        guard let database else { return }
        do {
            try database.setPinned(id: item.id, pinned: !item.pinned)
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Screen pins (钉图)

    /// Pin an image entry onto the screen as a floating window.
    @discardableResult
    func pinToScreen(_ item: ClipItem) -> Bool {
        pinboard.pin(item)
    }

    /// A pinned image must not be aged out from under the pin.
    func protectFromTrimming(_ item: ClipItem) {
        guard !item.pinned, let database else { return }
        do { try database.setPinned(id: item.id, pinned: true) }
        catch { lastError = error.localizedDescription }
        reload()
    }

    func delete(_ item: ClipItem) {
        guard let database else { return }
        do {
            try database.delete(ids: [item.id])
            let key = NSNumber(value: item.id)
            thumbnailCache.removeObject(forKey: key)
            previewCache.removeObject(forKey: key)
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearHistory(keepingPinned: Bool) {
        guard let database else { return }
        do {
            try database.clearAll(keepingPinned: keepingPinned)
            thumbnailCache.removeAllObjects()
            previewCache.removeAllObjects()
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func ignoreApp(bundleID: String) {
        guard !bundleID.isEmpty else { return }
        settings.clipboard.ignoredBundleIDs.insert(bundleID)
    }

    func unignoreApp(bundleID: String) {
        settings.clipboard.ignoredBundleIDs.remove(bundleID)
    }

    func revealStorageInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([storageURL])
    }

    /// Daily capture counts for the usage page.
    func dailyCounts(days: Int) -> [Date: Int] {
        guard let database else { return [:] }
        return (try? database.dailyCounts(days: days)) ?? [:]
    }

    /// Re-apply everything after a preference import / reset.
    func preferencesDidChange() {
        settingsDidChange()
        folderWatcher.restart(watching: settings.album.autoImportEnabled ? settings.album.watchedFolderPath : nil)
        onHotKeyChanged?()
        onRequestApplyActivationPolicy?()
    }

    func dismissError() {
        lastError = nil
    }

    func presentError(_ message: String) {
        lastError = message
    }

    /// Called after settings that affect the poll loop change.
    func settingsDidChange() {
        monitor?.restart()
        if let database {
            applyRetention(to: database)
        }
        reload()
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

    /// Re-query the Accessibility grant and publish the result to the UI.
    @discardableResult
    func refreshAccessibilityStatus() -> Bool {
        let trusted = PasteboardWriter.isAccessibilityTrusted
        if trusted != accessibilityTrusted {
            DebugLog.log("accessibility trust changed: \(accessibilityTrusted) -> \(trusted)")
        }
        accessibilityTrusted = trusted
        return trusted
    }
}
