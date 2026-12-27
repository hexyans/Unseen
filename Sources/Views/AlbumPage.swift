import AppKit
import SwiftUI

/// 相册 — where screenshots are saved into **macOS Photos**.
///
/// The page has two groups: 文件夹监听 and 导入行为. There is deliberately no
/// list of what has already been imported: the pictures live in 照片, which
/// already is the library — a second in-app gallery would only be a stale copy
/// of the same thing.
struct AlbumPage: View {
    @Bindable var model: AppModel
    @Binding var groupID: String

    var body: some View {
        Group {
            switch groupID {
            case AlbumPageGroup.behavior: behaviorPane
            default: folderPane
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 文件夹监听

    static func importNotice(onlyImages: Bool) -> String {
        onlyImages ? "开启监听后，新图片会自动导入「照片」。"
                   : "开启监听后，新图片和视频会自动导入「照片」。"
    }

    private var folderPane: some View {
        page(
            action: HomeGlassButton(title: "打开照片", symbol: "arrow.up.forward.app") {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                }
            }
        ) {
            GroupSlab(footer: Self.importNotice(onlyImages: model.settings.album.autoImportOnlyImages)) {
                GroupRow(
                    symbol: "folder.badge.plus",
                    color: SectionPalette.album,
                    title: "监听文件夹",
                    subtitle: model.settings.album.watchedFolderPath.isEmpty
                        ? "未选择"
                        : (model.settings.album.watchedFolderPath as NSString).abbreviatingWithTildeInPath
                ) {
                    HStack(spacing: 6) {
                        if model.folderWatcher.isWatching {
                            NeutralCapsuleButton(title: "扫描", help: "立刻扫描一次，不用等下一次轮询") {
                                model.folderWatcher.scanNow()
                            }
                        }
                        NeutralCapsuleButton(title: "选择…", help: "支持 PNG、JPG、HEIC、MP4、MOV 和 M4V") {
                            if let folder = chooseWatchedFolder() { model.watchAlbumFolder(folder) }
                        }
                    }
                }

                GroupDivider()

                GroupRow(
                    symbol: "eye.fill",
                    color: model.folderWatcher.isWatching ? .green : .gray,
                    title: "开启监听",
                    subtitle: model.settings.album.autoImportEnabled
                        ? watcherStatusText
                        : nil
                ) {
                    toggle(Binding(
                        get: { model.folderWatcher.isWatching },
                        set: { model.setAlbumWatching($0, chooseFolder: chooseWatchedFolder) }
                    ))
                }

                GroupDivider()

                GroupRow(
                    symbol: "arrow.triangle.branch",
                    color: .blue,
                    title: "包含子文件夹"
                ) {
                    toggle(Binding(
                        get: { model.settings.album.autoImportRespectSubfolders },
                        set: { model.settings.album.autoImportRespectSubfolders = $0; model.albumSettingsDidChange() }
                    ))
                }
            }
        }
    }

    private var watcherStatusText: String {
        let watcher = model.folderWatcher
        if let error = watcher.lastError { return "出错：\(error)" }
        guard watcher.isWatching else {
            return model.settings.album.watchedFolderPath.isEmpty ? "先选择一个文件夹" : "未在监听"
        }
        var parts = ["监听中"]
        if let name = watcher.lastImportedName { parts.append("最近 \(name)") }
        parts.append("本次已导入 \(watcher.importedCount) 项")
        return parts.joined(separator: " · ")
    }

    // MARK: - 导入行为

    private var behaviorPane: some View {
        page {
            GroupSlab(footer: "关闭「保留原文件」后，只有成功导入的文件才会从原位置删除。") {
                GroupRow(
                    symbol: "doc.badge.plus",
                    color: .teal,
                    title: "保留原文件"
                ) {
                    toggle(Binding(
                        get: { model.settings.album.autoImportKeepOriginal },
                        set: { model.settings.album.autoImportKeepOriginal = $0 }
                    ))
                }

                GroupDivider()

                GroupRow(
                    symbol: "photo",
                    color: .indigo,
                    title: "只导入图片"
                ) {
                    toggle(Binding(
                        get: { model.settings.album.autoImportOnlyImages },
                        set: { model.settings.album.autoImportOnlyImages = $0 }
                    ))
                }

                GroupDivider()

                GroupRow(
                    symbol: "macwindow",
                    color: .orange,
                    title: "导入图片后打开面板"
                ) {
                    toggle(Binding(
                        get: { model.settings.album.autoImportOpenPanel },
                        set: { model.settings.album.autoImportOpenPanel = $0 }
                    ))
                }
            }
        }
    }

    // MARK: - Shared bits

    private func page<Content: View>(
        action: HomeGlassButton? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HomeDetailPage(
            header: HomeDetailHeader(title: NavItem.album.title, symbol: NavItem.album.symbol, action: action),
            content: content
        )
    }

    private func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(NeutralSwitchStyle())
    }

    private func chooseWatchedFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "监听此文件夹"
        panel.message = "选择截图保存到的文件夹"
        let path = (model.settings.album.watchedFolderPath as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        if !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
