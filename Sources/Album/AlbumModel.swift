import AppKit
import Observation

@MainActor
@Observable
final class AlbumModel {
    let store: AlbumStore
    private let history: ClipboardStore
    private let photos: PhotosImporting
    private let reportError: (String) -> Void
    @ObservationIgnored var onRequestShowMessage: ((String) -> Void)?

    /// Album entries, newest first. Mirrors `AlbumStore` on disk; reloaded by
    /// `reload()` after any add/delete.
    private(set) var records: [AlbumStore.AlbumRecord] = []
    private var savedPhotoIDs: Set<Int64> = []
    @ObservationIgnored private var unindexedPhotoIDs: Set<Int64> = []
    @ObservationIgnored private var savingPhotoIDs: Set<Int64> = []

    init(store: AlbumStore, history: ClipboardStore, photos: PhotosImporting,
         reportError: @escaping (String) -> Void) {
        self.store = store
        self.history = history
        self.photos = photos
        self.reportError = reportError
        _ = store.pruneMissingFiles()
        reload()
    }

    /// Re-read the record of what has already been saved to 照片.
    ///
    /// There is no in-app gallery any more — 照片 *is* the gallery — but the
    /// records are still what keeps 存入「照片」 idempotent and what lets the
    /// history menu say 已存入「照片」 instead of offering a second copy.
    func reload() {
        records = store.load()
        savedPhotoIDs = Set(records.map(\.itemID)).union(unindexedPhotoIDs)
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
        guard let data = history.fullImage(for: item), !data.isEmpty else {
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
                if self.store.save(pngData: data, itemID: item.id, photoAssetID: assetID) != nil {
                    self.reload()
                } else {
                    // Photos already accepted this asset. Avoid duplicate retries this session.
                    self.unindexedPhotoIDs.insert(item.id)
                    self.savedPhotoIDs.insert(item.id)
                    self.reportError("图片已存入「照片」，但无法保存本地导入记录。")
                }
                self.history.protectFromTrimming(item)
            case .denied:
                self.reportError("没有「照片」访问权限。")
                self.onRequestShowMessage?(
                    "没有「照片」访问权限。\n请到 系统设置 → 隐私与安全性 → 照片 中允许 Unseen。"
                )
            case .failed(let message):
                self.reportError("保存到「照片」失败：\(message)")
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
        guard let id = history.store(payload),
              store.save(pngData: pngData, itemID: id, sourceName: sourceName,
                              sourceFolder: sourceFolder, photoAssetID: photoAssetID) != nil else { return false }
        reload()
        return true
    }
}
