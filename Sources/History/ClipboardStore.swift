import AppKit
import Observation

@MainActor
@Observable
final class ClipboardStore {
    let selection: HistorySelection
    let storageURL: URL
    private let settings: ClipboardPreferences
    private let reportError: (String) -> Void
    var isAvailable: Bool { database != nil }
    var items: [ClipItem] { selection.items }
    private(set) var totalCount: Int = 0
    /// History available to browse before search, excluding expired rows still on disk.
    private(set) var retainedCount: Int = 0
    @ObservationIgnored private var database: Database?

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

    init(directory: URL, settings: ClipboardPreferences, reportError: @escaping (String) -> Void) {
        self.settings = settings
        self.reportError = reportError
        self.selection = HistorySelection(reportError: reportError)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.storageURL = directory.appendingPathComponent("history.sqlite")

        do {
            let database = try Database(path: storageURL.path)
            self.database = database
            applyRetention(to: database)
        } catch {
            reportError(error.localizedDescription)
        }

        reload()
    }

    func refreshRetention() {
        if let database { applyRetention(to: database) }
        reload()
    }

    func recordCopy(of item: ClipItem) {
        guard let database else { return }
        do { try database.bumpCopyCount(id: item.id) }
        catch { reportError(error.localizedDescription) }
    }

    // MARK: - Ingest

    private func applyRetention(to database: Database) {
        do {
            try database.prune(olderThanDays: settings.retentionDays)
            try database.trim(maxItems: settings.maxItems)
        } catch {
            reportError(error.localizedDescription)
        }
    }

    @discardableResult
    func store(_ payload: ClipPayload) -> Int64? {
        guard let database else { return nil }
        do {
            let id = try database.upsert(payload: payload)
            let key = NSNumber(value: id)
            thumbnailCache.removeObject(forKey: key)
            previewCache.removeObject(forKey: key)
            // A failed retention pass must not hide an already committed item.
            do { try database.trim(maxItems: settings.maxItems) }
            catch { reportError(error.localizedDescription) }
            reload()
            return id
        } catch {
            reportError(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Reads

    func reload() {
        guard let database else { return }
        do {
            let now = Date()
            let days = settings.retentionDays
            let fetched = try database.fetch(limit: HistorySelection.pageSize, retentionDays: days, now: now)
            let count = try database.count()
            let older = fetched.count == HistorySelection.pageSize && count > fetched.count
                ? try database.historyIndex(after: fetched.count, retentionDays: days, now: now)
                : HistoryIndex()
            selection.replaceItems(fetched, older: older, database: database)
            totalCount = count
            retainedCount = fetched.count + older[.all].count
            DebugLog.log("reload: fetched=\(items.count) total=\(totalCount) filtered=\(selection.filteredItems.count)")
        } catch {
            reportError(error.localizedDescription)
            DebugLog.log("reload failed: \(error.localizedDescription)")
        }
    }

    func newestImage() throws -> ClipItem? {
        try database?.newestImage(retentionDays: settings.retentionDays)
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

    func togglePin(_ item: ClipItem) {
        guard let database else { return }
        do {
            try database.setPinned(id: item.id, pinned: !item.pinned)
            reload()
        } catch {
            reportError(error.localizedDescription)
        }
    }

    /// A pinned image must not be aged out from under the pin.
    func protectFromTrimming(_ item: ClipItem) {
        guard !item.pinned, let database else { return }
        do { try database.setPinned(id: item.id, pinned: true) }
        catch { reportError(error.localizedDescription) }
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
            reportError(error.localizedDescription)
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
            reportError(error.localizedDescription)
        }
    }

    /// Daily capture counts for the usage page.
    func dailyCounts(days: Int) -> [Date: Int] {
        guard let database else { return [:] }
        return (try? database.dailyCounts(days: days)) ?? [:]
    }
}
