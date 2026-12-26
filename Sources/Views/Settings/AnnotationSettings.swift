import AppKit
import SwiftUI

extension SettingsView {
    // MARK: - 标注

    var annotationTab: some View {
        page("下一次标注使用的颜色、线宽、字号，以及工具栏里显示哪些工具。") {
            if isSelected(PageGroupID.annotationStyle) { annotationStyleGroup }
            if isSelected(PageGroupID.annotationTools) { annotationToolsGroup }
        }
    }

    private var annotationStyleGroup: some View {
        group(
            "默认样式",
            footer: "只影响之后画出的标注，已经画好的内容不会变。"
        ) {
            GroupRow(
                symbol: "paintpalette.fill",
                color: .pink,
                title: "默认颜色",
                subtitle: settings.annotation.colorHex.isEmpty
                    ? "跟随各工具的内置颜色"
                    : "#\(settings.annotation.colorHex.uppercased())"
            ) {
                AnnotationColorSwatches(
                    selected: AnnotationDefaults.parseHex(settings.annotation.colorHex)
                ) { color in
                    settings.annotation.colorHex = AnnotationDefaults.hexString(of: color)
                }
                NeutralCapsuleButton(
                    title: "跟随工具",
                    help: "让每个标注工具用它自己的内置颜色"
                ) {
                    settings.annotation.colorHex = ""
                    flash("颜色已跟随工具默认值")
                }
            }

            GroupDivider()

            GroupRow(
                symbol: "line.diagonal",
                color: .orange,
                title: "默认线宽",
                subtitle: settings.annotation.lineWidth > 0
                    ? "\(String(format: "%.1f", settings.annotation.lineWidth)) pt"
                    : "跟随各工具的内置线宽"
            ) {
                NeutralCapsuleMenu(
                    items: [0.0, 1.5, 2.0, 2.5, 3.0, 4.0, 6.0, 8.0, 12.0],
                    selection: binding(\.annotation.lineWidth),
                    title: { $0 == 0 ? "跟随工具" : String(format: "%.1f pt", $0) },
                    width: 104,
                    help: "选择下一次标注的默认线宽"
                )
            }

            GroupDivider()

            GroupRow(
                symbol: "textformat.size",
                color: .indigo,
                title: "默认字号",
                subtitle: "文字与备注工具"
            ) {
                NeutralCapsuleMenu(
                    items: [12.0, 14.0, 16.0, 20.0, 24.0, 32.0, 40.0],
                    selection: binding(\.annotation.fontSize),
                    title: { "\(Int($0)) pt" },
                    width: 88,
                    help: "选择文字与备注工具的默认字号"
                )
            }
        }
    }

    private var annotationToolsGroup: some View {
        group(
            "工具栏",
            footer: "移动工具不能隐藏；隐藏的工具只是不出现在截图工具栏里，已有标注与撤销不受影响。"
        ) {
            ForEach(Array(orderedAnnotationTools.enumerated()), id: \.element) { index, tool in
                annotationToolRow(tool)

                if index < orderedAnnotationTools.count - 1 {
                    GroupDivider()
                }
            }
        }
    }

    private func annotationToolRow(_ tool: AnnotationTool) -> some View {
        let hidden = settings.annotation.hiddenTools.contains(tool.rawValue)
        return GroupRow(
            symbol: tool.symbol,
            color: .gray,
            title: tool.title,
            subtitle: tool == .move ? "选择与移动选区" : nil,
            isEnabled: tool != .move || !hidden
        ) {
            HStack(spacing: 4) {
                Button {
                    moveAnnotationTool(tool, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.plain)
                .disabled(orderedAnnotationTools.first == tool)

                Button {
                    moveAnnotationTool(tool, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.plain)
                .disabled(orderedAnnotationTools.last == tool)

                Toggle("", isOn: Binding(
                    get: { !hidden },
                    set: { setToolHidden(tool, hidden: !$0) }
                ))
                .labelsHidden()
                // Same monochrome switch as every other toggle row: the
                // system `.switch` paints the on state in the accent colour,
                // the one blue slab the app's whole control language avoids.
                .toggleStyle(NeutralSwitchStyle())
                .disabled(tool == .move)
            }
        }
    }

    private var orderedAnnotationTools: [AnnotationTool] {
        var order: [AnnotationTool] = []
        for raw in settings.annotation.toolOrder {
            guard let tool = AnnotationTool(rawValue: raw), !order.contains(tool) else { continue }
            order.append(tool)
        }
        for tool in AnnotationTool.allCases where !order.contains(tool) {
            order.append(tool)
        }
        return order
    }

    private func moveAnnotationTool(_ tool: AnnotationTool, offset: Int) {
        var order = orderedAnnotationTools
        guard let index = order.firstIndex(of: tool) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        settings.annotation.toolOrder = order.map(\.rawValue)
    }

    private func setToolHidden(_ tool: AnnotationTool, hidden: Bool) {
        guard tool != .move else { return }
        var hiddenTools = settings.annotation.hiddenTools
        if hidden {
            if !hiddenTools.contains(tool.rawValue) { hiddenTools.append(tool.rawValue) }
        } else {
            hiddenTools.removeAll { $0 == tool.rawValue }
        }
        settings.annotation.hiddenTools = hiddenTools
    }
}
