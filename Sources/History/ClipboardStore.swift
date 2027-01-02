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
    @ObservationIgnored private var reloadGeneration: UInt64 = 0
    @ObservationIgnored private var ingestTail: Task<Void, Never>?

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

    private struct Snapshot: Sendable {
        let fetched: [ClipItem]
        let count: Int
        let older: HistoryIndex
    }

    /// Persist a live clipboard capture off the main actor in arrival order.
    /// A newer synchronous reload/delete/clear advances `reloadGeneration`, so
    /// a stale snapshot never reverts the user's latest view state.
    func ingest(_ payload: ClipPayload) {
        guard let database else { return }
        let pageSize = HistorySelection.pageSize
        let previous = ingestTail
        let task = Task { @MainActor [weak self] in
            if let previous { await previous.value }
            guard let self else { return }
            let maxItems = self.settings.maxItems
            let retentionDays = self.settings.retentionDays
            let expectedGeneration = self.reloadGeneration
            let outcome = await Task.detached(priority: .userInitiated) { () -> (id: Int64?, snapshot: Snapshot?, errors: [String]) in
                var errors: [String] = []
                do {
                    let id = try database.upsert(payload: payload)
                    do { try database.trim(maxItems: maxItems) }
                    catch { errors.append(error.localizedDescription) }
                    do {
                        let now = Date()
                        let fetched = try database.fetch(limit: pageSize, retentionDays: retentionDays, now: now)
                        let count = try database.count()
                        let older = fetched.count == pageSize && count > fetched.count
                            ? try database.historyIndex(after: fetched.count, retentionDays: retentionDays, now: now)
                            : HistoryIndex()
                        return (id, Snapshot(fetched: fetched, count: count, older: older), errors)
                    } catch {
                        errors.append(error.localizedDescription)
                        return (id, nil, errors)
                    }
                } catch {
                    errors.append(error.localizedDescription)
                    return (nil, nil, errors)
                }
            }.value
            for message in outcome.errors { self.reportError(message) }
            guard let id = outcome.id else { return }
            let key = NSNumber(value: id)
            self.thumbnailCache.removeObject(forKey: key)
            self.previewCache.removeObject(forKey: key)
            if self.reloadGeneration == expectedGeneration, let snapshot = outcome.snapshot {
                self.apply(snapshot, database: database)
            } else {
                self.reload()
            }
        }
        ingestTail = task
    }

    func waitForPendingIngests() async {
        while let pending = ingestTail {
            await pending.value
            if ingestTail == pending { break }
        }
    }

    // MARK: - Reads

    private func apply(_ snapshot: Snapshot, database: Database) {
        selection.replaceItems(snapshot.fetched, older: snapshot.older, database: database)
        totalCount = snapshot.count
        retainedCount = snapshot.fetched.count + snapshot.older[.all].count
        DebugLog.log("reload: fetched=\(items.count) total=\(totalCount) filtered=\(selection.filteredItems.count)")
    }

    func reload() {
        reloadGeneration &+= 1
        guard let database else { return }
        do {
            let now = Date()
            let days = settings.retentionDays
            let fetched = try database.fetch(limit: HistorySelection.pageSize, retentionDays: days, now: now)
            let count = try database.count()
            let older = fetched.count == HistorySelection.pageSize && count > fetched.count
                ? try database.historyIndex(after: fetched.count, retentionDays: days, now: now)
                : HistoryIndex()
            apply(Snapshot(fetched: fetched, count: count, older: older), database: database)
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
