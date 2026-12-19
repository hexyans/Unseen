import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    @ViewBuilder
    var privacyScreenGroups: some View {
        group(
            "隐私屏保",
            footer: "再次按下快捷键或按备用键 \(PrivacyInputPolicy.backupShortcut.displayString) 退出。"
                + "开启身份验证后，两种方式都需要验证。隐私屏保不能替代系统锁屏。"
        ) {
            GroupRow(
                symbol: HotKeyBindingID.privacyScreen.symbol, color: .blue,
                title: "遮挡所有屏幕", subtitle: "始终拦截鼠标和键盘输入"
            ) {
                NeutralCapsuleButton(title: "立即开启", emphasis: .primary) {
                    model.onRequestPrivacyScreen?()
                }
            }
            GroupDivider()
            GroupRow(symbol: "command", color: .indigo, title: "开启和退出快捷键") {
                shortcutRecorder(.privacyScreen)
            }
            GroupDivider()
            GroupRow(
                symbol: "touchid", color: .red, title: "退出时验证身份",
                subtitle: "使用触控 ID 或 Mac 登录密码"
            ) {
                toggle(binding(\.privacyRequiresAuthentication))
            }
            GroupDivider()
            GroupRow(
                symbol: "hand.raised", color: .indigo, title: "辅助功能权限",
                subtitle: "拦截键鼠输入需要此权限"
            ) {
                permissionStatusLabel(keyDisplayTrusted)
                if !keyDisplayTrusted {
                    NeutralCapsuleButton(title: "去授权", symbol: "arrow.up.forward.app") {
                        KeyEventMonitor.requestAccessibilityPermission()
                        KeyEventMonitor.openAccessibilitySettings()
                    }
                }
            }
        }

        group("屏保壁纸", footer: "自动适配会按每块屏幕的比例选择内置壁纸。自定义图片只保存在本机。") {
            PrivacyWallpaperPicker(selection: binding(\.privacyWallpaper))
        }

        group("显示与电源", footer: "这些设置仅在隐私屏保期间生效。") {
            GroupRow(symbol: "cursorarrow", color: .gray, title: "隐藏鼠标指针") {
                toggle(binding(\.privacyHidesCursor))
            }
            GroupDivider()
            GroupRow(symbol: "moon", color: .indigo, title: "阻止电脑自动休眠") {
                toggle(binding(\.privacyPreventsSleep))
            }
            GroupDivider()
            GroupRow(symbol: "sun.max", color: .orange, title: "保持屏幕常亮") {
                toggle(binding(\.privacyKeepsDisplayAwake))
            }
        }
    }
}

private struct PrivacyWallpaperPicker: View {
    @Binding var selection: PrivacyWallpaper
    private let previews = PrivacyWallpaperPreviews.shared
    @State private var showingPreview = false
    @State private var importFailed = false
    @State private var importError = ""

    private var hasCustomImage: Bool { previews.images[.custom] != nil }

    var body: some View {
        choices
        GroupDivider()
        GroupRow(symbol: "photo", color: .blue, title: selection.title) {
            NeutralCapsuleButton(
                title: "放大预览", symbol: "plus.magnifyingglass",
                isEnabled: !previews.isImporting && (selection != .custom || hasCustomImage)
            ) { showingPreview = true }
            NeutralCapsuleButton(
                title: previews.isImporting ? "正在导入…" : hasCustomImage ? "替换图片…" : "导入图片…",
                symbol: "square.and.arrow.down", isEnabled: !previews.isImporting
            ) { chooseImage() }
        }
        .sheet(isPresented: $showingPreview) {
            PrivacyWallpaperPreview(
                selection: selection,
                screenSize: NSApp.keyWindow?.screen?.frame.size ?? CGSize(width: 16, height: 10)
            )
        }
        .alert("未能导入壁纸", isPresented: $importFailed) {
            Button("好") {}
        } message: {
            Text(importError)
        }
    }

    private func chooseImage() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = hasCustomImage ? "替换" : "导入"
        panel.message = hasCustomImage ? "选择图片替换已导入的自定义壁纸。原文件不会被修改。" : "选择一张图片作为自定义壁纸。"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await previews.importImage(from: url)
                    selection = .custom
                } catch {
                    importError = error.localizedDescription
                    importFailed = true
                }
            }
        }
    }

    private var choices: some View {
        HStack(spacing: 10) {
            ForEach(PrivacyWallpaper.allCases, id: \.self) { wallpaper in
                let needsImport = wallpaper == .custom && !hasCustomImage
                let selected = selection == wallpaper && !needsImport
                Button {
                    if needsImport { chooseImage() }
                    else { selection = wallpaper }
                } label: {
                    VStack(spacing: 6) {
                        thumbnail(wallpaper, selected: selected)
                        Text(wallpaper.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(previews.isImporting)
                .help(needsImport ? "导入自定义壁纸" : wallpaper.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(14)
        .task { await previews.load() }
    }

    private func thumbnail(_ wallpaper: PrivacyWallpaper, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return shape
            .fill(Color.primary.opacity(0.08))
            .frame(height: 76)
            .overlay {
                if let image = previews.images[wallpaper] {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: wallpaper == .automatic ? "display.2" : wallpaper == .custom ? "plus" : "photo")
                        .font(.system(size: 21))
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                        lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Color.accentColor)
                        .padding(5)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct PrivacyWallpaperPreview: View {
    let selection: PrivacyWallpaper
    let screenSize: CGSize
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        let choice = selection.resolved(for: screenSize)
        VStack(spacing: 0) {
            HStack {
                Text(selection == .automatic ? "自动适配 · \(choice.title)" : choice.title)
                    .font(.headline)
                Spacer()
                NeutralCapsuleButton(title: "完成", emphasis: .primary) { dismiss() }
            }
            .padding(14)
            Color.black.overlay {
                if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .scaledToFit()
                } else if failed {
                    Text("无法载入壁纸").foregroundStyle(.white)
                } else {
                    ProgressView().colorScheme(.dark)
                }
            }
        }
        .frame(width: 740, height: 500)
        .onExitCommand { dismiss() }
        .task {
            image = await PrivacyWallpaperPreviews.shared.image(for: choice, maxPixelSize: 2048)
            failed = image == nil
        }
    }
}

/// Reopening Settings should not decode all three 11K images again.
@MainActor @Observable
final class PrivacyWallpaperPreviews {
    static let shared = PrivacyWallpaperPreviews(store: OverlaySelfTest.isRequested ? nil : .local)
    private let store: PrivacyWallpaperStore?
    private(set) var images: [PrivacyWallpaper: CGImage] = [:]
    private(set) var isImporting = false

    init(store: PrivacyWallpaperStore?) {
        self.store = store
    }

    func load() async {
        // Resolve the local slot before offering to import into it.
        for choice in [PrivacyWallpaper.custom, .portrait, .wide, .standard] where images[choice] == nil {
            guard !Task.isCancelled else { return }
            let thumbnail = await image(for: choice, maxPixelSize: 320)
            // An import may already have installed a newer thumbnail.
            if images[choice] == nil { images[choice] = thumbnail }
        }
    }

    func image(for choice: PrivacyWallpaper, maxPixelSize: Int) async -> CGImage? {
        await Task.detached(priority: .utility) { [store] in
            if choice == .custom { return store?.image(maxPixelSize: maxPixelSize) }
            return choice.image(for: CGSize(width: 320, height: 180), maxPixelSize: maxPixelSize)
        }.value
    }

    func importImage(from url: URL) async throws {
        guard let store, !isImporting else { throw CocoaError(.fileWriteUnknown) }
        isImporting = true
        defer { isImporting = false }
        images[.custom] = try await Task.detached(priority: .userInitiated) {
            try store.importImage(from: url)
        }.value
    }
}
