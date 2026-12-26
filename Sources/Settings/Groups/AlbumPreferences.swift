import Foundation
import Observation

@MainActor
@Observable
final class AlbumPreferences {
    private typealias Key = AppSettings.Key
    private let defaults: UserDefaults

    // MARK: - 相册 · 监听文件夹

    /// Master switch for the folder watcher. Nothing is watched while this is
    /// off, even if `watchedFolderPath` still names a folder — turning it off
    /// must actually stop the timer.
    var autoImportEnabled: Bool {
        didSet { defaults.set(autoImportEnabled, forKey: Key.autoImportEnabled) }
    }
    /// Absolute (or `~`-relative) path of the folder to watch. Empty means the
    /// watcher has nothing to do.
    var watchedFolderPath: String {
        didSet { defaults.set(watchedFolderPath, forKey: Key.watchedFolderPath) }
    }
    /// Keep the original file after it has been copied into 相册. Off means
    /// "move into the album": the file is deleted **after** a successful
    /// import, so a failed import never loses anything. Default **on**, because
    /// silently deleting a user's files is the more surprising behaviour.
    var autoImportKeepOriginal: Bool {
        didSet { defaults.set(autoImportKeepOriginal, forKey: Key.autoImportKeepOriginal) }
    }
    /// Recurse into subfolders.
    var autoImportRespectSubfolders: Bool {
        didSet { defaults.set(autoImportRespectSubfolders, forKey: Key.autoImportRespectSubfolders) }
    }
    /// Limit the watched folder to images. Turning this off also imports videos.
    var autoImportOnlyImages: Bool {
        didSet { defaults.set(autoImportOnlyImages, forKey: Key.autoImportOnlyImages) }
    }
    /// Open the clipboard panel right after an import, so the user can paste it
    /// immediately. Off by default: a panel appearing unprompted while a
    /// screenshot is saved is startling.
    var autoImportOpenPanel: Bool {
        didSet { defaults.set(autoImportOpenPanel, forKey: Key.autoImportOpenPanel) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        autoImportEnabled = AppSettings.preferenceBoolean(defaults.object(forKey: Key.autoImportEnabled)) ?? false
        watchedFolderPath = defaults.string(forKey: Key.watchedFolderPath) ?? ""
        autoImportKeepOriginal = AppSettings.preferenceBoolean(defaults.object(forKey: Key.autoImportKeepOriginal)) ?? true
        autoImportRespectSubfolders = defaults.bool(forKey: Key.autoImportRespectSubfolders)
        autoImportOnlyImages = defaults.bool(forKey: Key.autoImportOnlyImages)
        autoImportOpenPanel = defaults.bool(forKey: Key.autoImportOpenPanel)
    }

    func reload() {
        let stored = AlbumPreferences(defaults: defaults)
        autoImportEnabled = stored.autoImportEnabled
        watchedFolderPath = stored.watchedFolderPath
        autoImportKeepOriginal = stored.autoImportKeepOriginal
        autoImportRespectSubfolders = stored.autoImportRespectSubfolders
        autoImportOnlyImages = stored.autoImportOnlyImages
        autoImportOpenPanel = stored.autoImportOpenPanel
    }
}
