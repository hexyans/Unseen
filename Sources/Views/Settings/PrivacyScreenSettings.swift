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
                toggle(binding(\.privacy.requiresAuthentication))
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

        group("屏保壁纸", footer: "自动适配会按每块屏幕的比例选择内置壁纸。支持一次导入多张图片，点选缩略图即可切换。") {
            PrivacyWallpaperPicker(settings: settings)
        }

        group("显示与电源", footer: "这些设置仅在隐私屏保期间生效。") {
            GroupRow(symbol: "cursorarrow", color: .gray, title: "隐藏鼠标指针") {
                toggle(binding(\.privacy.hidesCursor))
            }
            GroupDivider()
            GroupRow(symbol: "moon", color: .indigo, title: "阻止电脑自动休眠") {
                toggle(binding(\.privacy.preventsSleep))
            }
            GroupDivider()
            GroupRow(symbol: "sun.max", color: .orange, title: "保持屏幕常亮") {
                toggle(binding(\.privacy.keepsDisplayAwake))
            }
        }
    }
}

struct PrivacyWallpaperPicker: View {
    let settings: AppSettings
    var previews = PrivacyWallpaperPreviews.shared
    @State private var showingPreview = false
    @State private var pendingDeletion: PrivacyWallpaperID?
    @State private var errorMessage: String?

    private var selection: PrivacyWallpaper { settings.privacy.wallpaper }

    private func title(for choice: PrivacyWallpaper) -> String {
        guard let id = choice.customID, let index = previews.customIDs.firstIndex(of: id) else { return choice.title }
        return "自定义 \(index + 1)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(PrivacyWallpaper.presets, id: \.self) { choice in
                    tile(choice, title: choice.title)
                }
            }
            .padding(14)
            GroupDivider()
            GroupRow(symbol: "photo", color: .blue, title: title(for: selection)) {
                NeutralCapsuleButton(
                    title: "放大预览", symbol: "plus.magnifyingglass", isEnabled: !previews.isBusy
                ) { showingPreview = true }
                NeutralCapsuleButton(
                    title: previews.progress ?? "导入图片…", symbol: "square.and.arrow.down",
                    isEnabled: !previews.isBusy
                ) { chooseImages() }
            }
            if !previews.customIDs.isEmpty {
                GroupDivider()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                    ForEach(Array(previews.customIDs.enumerated()), id: \.element) { index, id in
                        tile(.custom(id), title: "自定义 \(index + 1)")
                    }
                }
                .padding(14)
            }
        }
        .task {
            do {
                try await previews.load()
                if let id = selection.customID, !previews.isBusy, !previews.customIDs.contains(id) {
                    settings.privacy.wallpaper = .automatic
                }
            } catch {
                errorMessage = "未能读取自定义壁纸。\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showingPreview) {
            PrivacyWallpaperPreview(
                selection: selection, title: title(for: selection), previews: previews,
                screenSize: NSApp.keyWindow?.screen?.frame.size ?? CGSize(width: 16, height: 10)
            )
        }
        .alert("删除这张壁纸？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { id in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    do { try await previews.remove(id, settings: settings) }
                    catch { errorMessage = "未能删除壁纸。\(error.localizedDescription)" }
                }
            }
        } message: { id in
            Text("只删除 Unseen 保存的「\(title(for: .custom(id)))」副本，原图会保留。"
                 + (selection == .custom(id) ? "屏保将恢复为自动适配。" : ""))
        }
        .alert("壁纸操作未完成", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好") {}
        } message: { Text(errorMessage ?? "") }
    }

    private func chooseImages() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "导入"
        panel.message = "可选择多张图片，导入后将使用第一张成功导入的壁纸。"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task {
                let failures = await previews.importImages(from: urls, settings: settings)
                if !failures.isEmpty {
                    errorMessage = "已导入 \(urls.count - failures.count) 张，\(failures.count) 张未导入。\n"
                        + failures.prefix(3).joined(separator: "\n")
                }
            }
        }
    }

    private func tile(_ choice: PrivacyWallpaper, title: String) -> some View {
        let selected = selection == choice
        return VStack(spacing: 5) {
            Button { settings.privacy.wallpaper = choice } label: {
                WallpaperThumbnail(choice: choice, selected: selected, previews: previews)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("选用\(title)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("选用\(title)")
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let id = choice.customID {
                    Spacer(minLength: 0)
                    Button { pendingDeletion = id } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("删除\(title)")
                    .accessibilityLabel("删除\(title)")
                }
            }
        }
        .disabled(previews.isBusy)
    }
}

private struct WallpaperThumbnail: View {
    let choice: PrivacyWallpaper
    let selected: Bool
    let previews: PrivacyWallpaperPreviews
    @State private var image: CGImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        shape
            .fill(Color.primary.opacity(0.08))
            .frame(height: 76)
            .overlay {
                if let image = image ?? previews.cachedThumbnail(for: choice) {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: choice == .automatic ? "display.2" : "photo")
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
            .task(id: choice) {
                if choice.customID != nil { image = await previews.thumbnail(for: choice) }
            }
    }
}

private struct PrivacyWallpaperPreview: View {
    let selection: PrivacyWallpaper
    let title: String
    let previews: PrivacyWallpaperPreviews
    let screenSize: CGSize
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        let choice = selection.resolved(for: screenSize)
        VStack(spacing: 0) {
            HStack {
                Text(selection == .automatic ? "自动适配 · \(choice.title)" : title)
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
            image = await previews.image(for: choice, maxPixelSize: 2048)
            failed = image == nil
        }
    }
}
