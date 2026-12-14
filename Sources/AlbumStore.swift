import Foundation

/// Local record of screenshots that were saved into **Apple Photos**.
///
/// The pictures themselves live in 照片 — this store is only an index so the
/// 相册 page can show what was imported, when, and from which folder, without
/// asking Photos to enumerate the user's library (which would need read access
/// the app deliberately does not request).
///
/// Every entry also points at a normal history row, so 复制 / 钉图 keep working
/// from the grid. The local PNG copy exists only for the thumbnails on that page.
///
/// Images live in `…/Application Support/Unseen/Album/` as
/// `<uuid>.png`. Deleting an album entry deletes its file; the JSON index is
/// rewritten on every change and is small enough to rewrite wholesale.
@MainActor
struct AlbumStore {
    /// One album entry.
    struct AlbumRecord: Codable, Identifiable, Hashable, Sendable {
        var id: UUID = UUID()
        /// The history row this entry mirrors. `-1` for an import that could
        /// not be registered in history (should not happen, kept for safety).
        var itemID: Int64
        /// When it entered the album.
        var addedAt: Date
        /// Where it came from: file name and containing folder. Both `nil` for
        /// screenshots taken by the app itself.
        var sourceName: String?
        var sourceFolder: String?
        /// `PHAsset` local identifier returned by Photos, when it gave us one.
        /// Useful for diagnostics; the UI does not depend on it.
        var photoAssetID: String?

        /// Provenance line for the UI, e.g. "来自 桌面/截图".
        var originText: String? {
            if let sourceName {
                let folder = sourceFolder.map { ($0 as NSString).lastPathComponent } ?? ""
                return folder.isEmpty ? "来自 \(sourceName)" : "来自 \(folder)/\(sourceName)"
            }
            return nil
        }
    }

    let directory: URL

    init(directory: URL = AppModel.resolveStorageDirectory().appendingPathComponent("Album", isDirectory: true)) {
        self.directory = directory
    }

    // Convenience for callers using the process storage location.
    static func load() -> [AlbumRecord] { AlbumStore().load() }
    static func delete(_ record: AlbumRecord) { AlbumStore().delete(record) }

    var indexURL: URL { directory.appendingPathComponent("album.json") }

    /// A missing index is a fresh album. Other errors must stop mutations so
    /// that a temporarily unavailable or corrupt index is never overwritten.
    private func readIndex() throws -> [AlbumRecord] {
        let data: Data
        do {
            data = try Data(contentsOf: indexURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([AlbumRecord].self, from: data).sorted { $0.addedAt > $1.addedAt }
    }

    func load() -> [AlbumRecord] {
        do { return try readIndex() }
        catch {
            DebugLog.log("album: cannot read index: \(error.localizedDescription)")
            return []
        }
    }

    func load(for itemID: Int64) -> AlbumRecord? {
        load().first { $0.itemID == itemID }
    }

    private func persist(_ records: [AlbumRecord]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: indexURL, options: .atomic)
    }

    @discardableResult
    func save(
        pngData: Data,
        itemID: Int64 = -1,
        sourceName: String? = nil,
        sourceFolder: String? = nil,
        photoAssetID: String? = nil
    ) -> AlbumRecord? {
        let record = AlbumRecord(itemID: itemID, addedAt: Date(), sourceName: sourceName,
                                 sourceFolder: sourceFolder, photoAssetID: photoAssetID)
        let file = fileURL(for: record.id)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var records = try readIndex()
            records.insert(record, at: 0)
            try pngData.write(to: file, options: .withoutOverwriting)
            do {
                try persist(records)
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            return record
        } catch {
            DebugLog.log("album: cannot save record: \(error.localizedDescription)")
            return nil
        }
    }

    func delete(_ record: AlbumRecord) {
        do {
            var records = try readIndex()
            guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
            records.remove(at: index)
            try persist(records)
            try FileManager.default.removeItem(at: fileURL(for: record.id))
        } catch {
            DebugLog.log("album: cannot delete record: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func pruneMissingFiles() -> Int {
        do {
            let records = try readIndex()
            let kept = records.filter { FileManager.default.fileExists(atPath: fileURL(for: $0.id).path) }
            let dropped = records.count - kept.count
            if dropped > 0 { try persist(kept) }
            return dropped
        } catch {
            DebugLog.log("album: cannot prune records: \(error.localizedDescription)")
            return 0
        }
    }

    func fileURL(for recordID: UUID) -> URL {
        directory.appendingPathComponent("\(recordID.uuidString).png")
    }

    func imageData(for record: AlbumRecord) -> Data? {
        try? Data(contentsOf: fileURL(for: record.id))
    }
}
