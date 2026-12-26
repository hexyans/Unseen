import AppKit
import SwiftUI

/// A previous timer can fire during a retry, even for identical messages.
struct SettingsToast {
    private(set) var message: String?
    private var revision = 0

    mutating func show(_ message: String) -> Int {
        revision &+= 1
        self.message = message
        return revision
    }

    mutating func dismiss(ifCurrent revision: Int) {
        if revision == self.revision { message = nil }
    }
}

/// Vertical rhythm of a settings page header.
///
/// Every settings page draws the same big title / subtitle block, so the
/// numbers live here instead of being repeated in `SettingsView.page` and
/// `UsagePage` (which has its own copy of the same header). The previous
/// values (top 4, title→subtitle 3, header→first group 20) put the title
/// almost on the card's top edge — the 2026-10 polish pass lifted the whole
/// block and evened out the three gaps.
enum SettingsPageMetrics {
    /// Space between the window's content edge and the big title.
    static let headerTopPadding: CGFloat = 10
    /// Title → subtitle. One step larger than the old 3 pt so the subtitle
    /// does not read as part of the title.
    static let headerTitleSpacing: CGFloat = 5
    /// Subtitle → first group header. The group header already adds 6 pt of
    /// its own bottom padding, so this is the visual gap above the first slab.
    static let sectionSpacing: CGFloat = 22
}

/// Settings: one page per sidebar section. Each page is a scrolling stack of
/// grouped slabs (see `GroupedList.swift`) rather than a `Form(.grouped)`, so
/// the settings read exactly like the rest of the app's surfaces.
///
/// 2026-10 IA refactor:
///
///     截图 → 截图 → 区域 / 窗口 / 固定大小 / 全屏（each mode is a page here）
///     截图 → 长截图 / 录屏
///     工具 → OCR / 取色 / 按键显示 / 摄像头 / 标注
///     系统 → 通用 / 快捷键 / 外观 / 用量 / 隐私 / 存储
///     资料库 → 历史记录 / 钉图
///
/// Every page keeps its groups (listed in the middle column) and the detail
/// pane draws only the selected group. 截图 passes `groupID: none`, so the
/// selected mode's page is drawn in full. 通用 no longer carries every capture
/// setting; each capture feature now has exactly one home — the four mode pages
/// are reachable only through 截图.
struct SettingsView: View {
    @Bindable var model: AppModel
    let section: SettingsSection
    /// Which group of this page the middle column has selected. Only that group
    /// is drawn on the right; the middle column already lists the rest.
    var groupID: String = PageGroupID.none
    @State var newBundleID = ""
    @State private(set) var shortcutLayoutRevision = 0
    @State private var toast = SettingsToast()
    @State private(set) var screenRecordingGranted = ScreenCapture.hasScreenRecordingPermission
    @State private(set) var keyDisplayTrusted = KeyDisplayPermission.current.isGranted
    @State var cameraPermission = CameraPermission.current

    init(model: AppModel, section: SettingsSection, groupID: String = PageGroupID.none) {
        self.model = model
        self.section = section
        self.groupID = groupID
    }

    var settings: AppSettings { model.settings }

    /// Named locations offered by the 保存位置 picker. Any other stored value is
    /// shown as 自定义 and can be replaced with the folder panel.
    private static let standardDirectories: [(title: String, path: String)] = [
        ("桌面", "~/Desktop"),
        ("图片", "~/Pictures"),
        ("文稿", "~/Documents")
    ]
    private static let customDirectoryTag = "__custom__"

    /// The pull-down's rows: the three presets plus the folder-panel entry.
    static let directorySelections: [String] =
        standardDirectories.map(\.path) + [customDirectoryTag]

    /// Label shown both on the closed capsule and in the menu.
    func directoryTitle(for path: String) -> String {
        if path == Self.customDirectoryTag { return "自定义" }
        return Self.standardDirectories.first { $0.path == path }?.title ?? "自定义"
    }

    static let ocrLanguageOptions: [(value: String, title: String)] = [
        ("zh+en", "中文 + English"),
        ("zh", "中文"),
        ("en", "English")
    ]

    /// Picker value: a preset path, or `customDirectoryTag` for any other path.
    var captureDirectorySelection: Binding<String> {
        Binding(
            get: {
                let path = settings.captureDirectoryPath
                return Self.standardDirectories.contains { $0.path == path }
                    ? path
                    : Self.customDirectoryTag
            },
            set: { newValue in
                if newValue == Self.customDirectoryTag {
                    chooseDirectory()
                } else {
                    settings.captureDirectoryPath = newValue
                }
            }
        )
    }

    /// True when the middle column has this group selected. An empty
    /// `groupID` means there is no middle column, so every group is drawn.
    func isSelected(_ id: String) -> Bool {
        groupID.isEmpty || groupID == id
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .environment(\.usesAdaptiveSettingsRows, true)
        .overlay(alignment: .bottom) { toastView }
        .onAppear(perform: refreshPermissions)
        .onReceive(NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)) { _ in
            shortcutLayoutRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    /// Permission grants only change while the app is in the background (the
    /// user is in System Settings), so every activation re-reads both.
    func refreshPermissions() {
        screenRecordingGranted = ScreenCapture.hasScreenRecordingPermission
        keyDisplayTrusted = KeyDisplayPermission.current.isGranted
        cameraPermission = CameraPermission.current
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .regionCapture: regionCaptureTab
        case .windowCapture: windowCaptureTab
        case .fixedSizeCapture: fixedSizeCaptureTab
        case .fullScreenCapture: fullScreenCaptureTab
        case .scrollCapture: scrollTab
        case .recording: recordingTab
        case .ocr: ocrTab
        case .colorPicker: colorPickerTab
        case .keyDisplay: keyDisplayTab
        case .windowResize: windowResizeTab
        case .camera: cameraTab
        case .annotation: annotationTab
        case .general: generalTab
        case .hotkeys: hotkeysTab
        case .appearance: appearanceTab
        case .privacy: privacyTab
        case .storage: storageTab
        case .usage: UsagePage(model: model, groupID: groupID)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let message = toast.message {
            Text(message)
                .font(.system(size: 12))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassSurface(cornerRadius: 10)
                .padding(.bottom, 18)
                .transition(.opacity)
        }
    }

    func flash(_ message: String) {
        let revision = withAnimation { toast.show(message) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { toast.dismiss(ifCurrent: revision) }
        }
    }

    func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: keyPath] }, set: { settings[keyPath: keyPath] = $0 })
    }

    /// The 不透明度 read-out: a percentage, because the slider is 0–1 and
    /// "10%" says more at a glance than "0.10". Rounded to whole percent —
    /// the slider's 0.01 step *is* one percent, so no precision is lost.
    static func percentLabel(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    // MARK: - Page scaffolding

    /// Big title + one-line description, the same header every other page uses.
    func pageHeader(_ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: SettingsPageMetrics.headerTitleSpacing) {
            Text(section.title)
                .font(.system(size: 26, weight: .bold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A titled slab: grey section header plus the rounded row container.
    func group<Content: View>(
        _ title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title)
            GroupSlab(footer: footer) { content() }
        }
    }

    /// The 已允许 / 未允许 read-out that sits beside a permission row's
    /// buttons. It shares the capsule height so its centre line matches the
    /// button labels, instead of hanging off the row's text baseline.
    func permissionStatusLabel(_ granted: Bool) -> some View {
        Text(granted ? "已允许" : "未允许")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(granted ? Color.secondary : Color.orange)
            .lineLimit(1)
            .frame(height: NeutralControlMetrics.height)
            .help(granted ? "系统已授权" : "系统尚未授权")
    }

    /// Trailing switch, the way every toggle row in the app does it.
    func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(NeutralSwitchStyle())
    }

    /// The header and all selected groups share a continuous vertical scroll.
    func page<Content: View>(
        _ subtitle: String,
        maxWidth: CGFloat? = 720,
        @ViewBuilder content: () -> Content
    ) -> some View {
        SettingsScrollView {
            VStack(alignment: .leading, spacing: SettingsPageMetrics.sectionSpacing) {
                pageHeader(subtitle)
                content()
            }
            .padding(.horizontal, 22)
            .padding(.top, SettingsPageMetrics.headerTopPadding)
            .padding(.bottom, 24)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .id(groupID)
    }

    // MARK: - Actions

    /// Folder panel for 保存位置. Cancelling leaves the stored path untouched.
    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.directoryURL = settings.captureDirectory
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            settings.captureDirectoryPath = url.path
        }
    }
}
