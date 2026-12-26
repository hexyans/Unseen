import AppKit
import AVFoundation
import Foundation
import Observation

/// Watches one folder and saves new images and videos into Apple Photos.
///
/// Why a poller instead of `FSEventStream` / `DispatchSource`: the user picks
/// the folder at runtime, so a single long-lived stream would have to be torn
/// down and rebuilt on every pick, and FSEvents coalesces with a latency floor
/// that makes "I saved a screenshot just now" feel unpredictable. The folder is
/// expected to hold a handful of files, so a `mtime`-ordered directory scan on a
/// timer is simpler, has no resource leaks, and is easy to reason about.
///
/// Behaviour is entirely driven by `AppSettings` so the user can choose:
///
/// * **watchedFolderPath** — the folder to watch (empty = feature off)
/// * **autoImportKeepOriginal** — keep the file after importing (off = delete it
///   once 照片 has accepted the image; see below)
/// * **autoImportRespectSubfolders** — recurse into subfolders
/// * **autoImportOnlyImages** — skip videos when enabled
/// * **autoImportOpenPanel** — reveal the history panel after an import
///
/// Nothing is ever deleted unless `autoImportKeepOriginal` is off **and** Photos
/// confirmed the image first — a denied permission or a failed write never loses
/// the user's file.
@MainActor
@Observable
final class FolderWatcher {
    private typealias Signature = WatchedFolder.Signature

    /// Imported so far in this run — shown in settings as a live counter.
    private(set) var importedCount: Int = 0
    /// Last file imported, for the settings row's subtitle.
    private(set) var lastImportedName: String?
    /// Last error, if any (permission denied on the folder, unreadable file…).
    private(set) var lastError: String?
    /// True while the timer is armed.
    private(set) var isWatching: Bool = false

    /// Absolute paths already imported in this session.
    @ObservationIgnored private var seen: [String: Signature] = [:]
    @ObservationIgnored private var observedVideos: [String: Signature] = [:]
    /// Paths sitting in the folder when watching started. The first scan treats
    /// them as "already there" — turning the feature on must not dump the
    /// user's existing screenshot archive into the album.
    @ObservationIgnored private var baselinePaths: Set<String> = []
    @ObservationIgnored private var folder: WatchedFolder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isScanning = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private weak var model: AppModel?
    /// Where images are written. Injectable so the self-test can drive the whole
    /// import path without prompting for 照片 permission.
    @ObservationIgnored private let photos: PhotosImporting

    init(photos: PhotosImporting = SystemPhotosLibrary()) {
        self.photos = photos
    }

    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif",
        "bmp", "webp", "ico", "jpx", "jp2", "avif"
    ]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// The interval is deliberately coarse: screenshots land one at a time and a
    /// whole-directory scan of a screenshot folder is a few milliseconds.
    static let scanInterval: TimeInterval = 2.0

    func attach(model: AppModel) {
        self.model = model
        if model.settings.album.autoImportEnabled {
            start()
        }
    }

    // MARK: - Lifecycle

    /// (Re)start watching whatever `settings.album.watchedFolderPath` names. Safe to
    /// call repeatedly — the timer and baseline are rebuilt each time.
    func restart(watching path: String?) {
        stop()
        guard let path, !path.isEmpty else { return }
        start(folder: (path as NSString).expandingTildeInPath)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isWatching = false
        folder = nil
        seen = [:]
        observedVideos = [:]
        baselinePaths = []
        generation = UUID()
    }

    private func start(folder: String? = nil) {
        guard let model else { return }
        let raw = folder ?? model.settings.album.watchedFolderPath
        let path = (raw as NSString).expandingTildeInPath
        guard !path.isEmpty else { return }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            lastError = "文件夹不存在：\(path)"
            return
        }
        guard FileManager.default.isReadableFile(atPath: path) else {
            lastError = "没有读取权限：\(path)"
            return
        }

        lastError = nil
        // Snapshot what is already there: the first scan only notices files that
        // appear *after* watching starts.
        let source = WatchedFolder(directory: URL(fileURLWithPath: path, isDirectory: true),
                                   recursive: model.settings.album.autoImportRespectSubfolders,
                                   album: model.album.store.directory)
        self.folder = source
        baselinePaths = Set(source.paths())

        let t = Timer(timeInterval: Self.scanInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.scanOnceNow() }
        }
        // A common mode keeps scanning while the user drags a menu or resizes a
        // window; the default mode silently pauses during those.
        RunLoop.main.add(t, forMode: .common)
        timer = t
        isWatching = true
        DebugLog.log("folder watcher: watching \(path) every \(Self.scanInterval)s")
    }

    func requestAccess() {
        guard isWatching else { return }
        let generation = self.generation
        Task { [weak self, photos] in
            let granted = await photos.requestAccess()
            guard let self, self.generation == generation, !granted else { return }
            self.reportPermissionDenied()
        }
    }

    private func reportPermissionDenied() {
        lastError = "没有「照片」访问权限。请在 系统设置 → 隐私与安全性 → 照片 中允许 Unseen。"
    }

    /// Read the folder now — used by the 扫描 button so the user does not have to
    /// wait for the next tick.
    func scanNow() {
        Task { @MainActor [weak self] in await self?.scanOnceNow() }
    }

    /// Testing hook: run one pass and wait for Photos + the local record to
    /// finish, so assertions are not racing the async write.
    func scanNowAndWait() async {
        await scanOnceNow()
    }

    // MARK: - Scan

    private func scanOnceNow() async {
        guard let model, let folder, isWatching, !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let generation = self.generation
        // Recursive enumeration can otherwise stall the menu bar every two seconds.
        let extensions = Self.imageExtensions.union(Self.videoExtensions)
        let snapshot = await Task.detached(priority: .utility) { folder.snapshot(extensions: extensions) }.value
        guard generation == self.generation, let snapshot else { return }
        let paths = snapshot.paths
        let onlyImages = model.settings.album.autoImportOnlyImages
        let keepOriginal = model.settings.album.autoImportKeepOriginal

        let currentPaths = Set(paths)
        baselinePaths.formIntersection(currentPaths)
        seen = seen.filter { currentPaths.contains($0.key) }
        observedVideos = observedVideos.filter { currentPaths.contains($0.key) }
        for filePath in paths {
            guard self.generation == generation else { return }
            guard let signature = snapshot.signatures[filePath] else { continue }
            let url = URL(fileURLWithPath: filePath)
            let ext = url.pathExtension.lowercased()
            let video = !onlyImages && Self.videoExtensions.contains(ext)
            guard video || Self.imageExtensions.contains(ext) else { continue }

            // Files present before watching started are ignored once; after that
            // they are treated like any other file so a re-save is picked up.
            if baselinePaths.remove(filePath) != nil {
                seen[filePath] = signature
                continue
            }
            if seen[filePath] == signature { continue }

            // A video can take several passes to finish copying or writing.
            // Require a stable signature before opening the container.
            if video {
                let previous = observedVideos.updateValue(signature, forKey: filePath)
                guard previous == signature else { continue }
            } else {
                guard Signature(url) == signature else { continue }
            }

            guard await importFile(at: url, signature: signature, video: video,
                                   keepOriginal: keepOriginal, generation: generation) else { continue }
            guard self.generation == generation else { return }
            seen[filePath] = signature
            importedCount += 1
            lastImportedName = url.lastPathComponent
            DebugLog.log("folder watcher: saved \(url.lastPathComponent) to 照片")
        }
    }

    // MARK: - Import

    /// Save one file into 照片, then (only on success) record it and optionally
    /// remove the source. Only failed Photos writes may be retried.
    private func importFile(at url: URL, signature: Signature, video: Bool,
                            keepOriginal: Bool, generation: UUID) async -> Bool {
        guard let model else { return false }
        let png = video ? nil : imageData(at: url)
        let outcome: PhotosLibrary.Outcome
        if video {
            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard self.generation == generation else { return false }
                guard duration.isNumeric, duration > .zero, !tracks.isEmpty,
                      Signature(url) == signature else {
                    lastError = "视频无法读取或仍在写入：\(url.lastPathComponent)"
                    return false
                }
            } catch {
                if self.generation == generation { lastError = "视频无法读取或仍在写入：\(url.lastPathComponent)" }
                return false
            }
            outcome = await photos.addVideo(at: url)
        } else if let png {
            outcome = await photos.addImage(png, filename: url.lastPathComponent)
        } else { return false }

        // The Photos call may outlive the watch session or a change of folder.
        // A retired session must never delete a source or reopen the panel.
        guard self.generation == generation else { return false }
        switch outcome {
        case .added(let assetID):
            if let png, !model.album.recordPhotoImport(png, sourceName: url.lastPathComponent,
                                                 sourceFolder: url.deletingLastPathComponent().path,
                                                 photoAssetID: assetID) {
                // The external write succeeded. A retry would duplicate the asset.
                lastError = "已存入「照片」，但无法保存本地导入记录，已保留原文件。"
                return true
            }
            lastError = nil
            if !keepOriginal, !model.settings.album.autoImportKeepOriginal, Signature(url) == signature {
                do { try FileManager.default.removeItem(at: url) }
                catch { lastError = "已存入「照片」但无法删除原文件：\(url.lastPathComponent)" }
            }
            if png != nil, model.settings.album.autoImportOpenPanel { model.onRequestOpenPanel?() }
            return true
        case .denied:
            reportPermissionDenied()
            return false
        case .failed(let message):
            lastError = "保存到「照片」失败：\(message)"
            return false
        }
    }

    private func imageData(at url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            lastError = "无法读取：\(url.lastPathComponent)"
            return nil
        }
        guard let image = NSImage(data: data) else {
            lastError = "不是有效图片：\(url.lastPathComponent)"
            return nil
        }

        // Photos stores one canonical image per asset; normalising to PNG keeps
        // the pixels identical to what the app shows in its own grid.
        let png: Data
        if url.pathExtension.lowercased() == "png" {
            png = data
        } else if let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let converted = rep.representation(using: .png, properties: [:]) {
            png = converted
        } else {
            lastError = "无法转换图片：\(url.lastPathComponent)"
            return nil
        }

        return png
    }
}
