import AppKit

/// What to do with the pixels once they exist.
enum CaptureDelivery {
    case copy
    case save
    case saveAs
    case pin
    case ocr

    init?(action: CaptureToolbarAction) {
        switch action {
        case .copyClosing: self = .copy
        case .save: self = .save
        case .saveAs: self = .saveAs
        case .pin: self = .pin
        case .ocr: self = .ocr
        // These actions belong to the live editor or recording overlay.
        case .record, .scroll, .copyKeeping, .cancel: return nil
        }
    }
}

struct SavePanelCancelled: LocalizedError {
    var errorDescription: String? { "已取消保存。" }
}

/// A delivery owns its rendered output until the last destination has consumed it.
/// The coordinator manages presentation, sound and the lifetime of the editor.
@MainActor
struct CaptureDeliveryService {
    enum Outcome {
        case completed(String)
        case recognize(CapturedScreenshot)
    }

    private let preferences: CapturePreferences
    private let directory: () -> URL
    private let copy: (ScreenshotExport) -> Void
    private let pin: ((NSImage, CGRect?) -> Bool)?

    init(settings: AppSettings, copy: @escaping (ScreenshotExport) -> Void,
         pin: ((NSImage, CGRect?) -> Bool)? = nil) {
        preferences = settings.capture
        directory = { settings.captureDirectory }
        self.copy = copy
        self.pin = pin
    }

    func copyKeeping(_ shot: CapturedScreenshot) {
        copy(ScreenshotExport(decorated(shot)))
    }

    /// Copy first. Failure of the optional second destination is nonfatal.
    func deliverInstant(_ shot: CapturedScreenshot) -> URL? {
        let clipboard = ScreenshotExport(decorated(shot))
        copy(clipboard)

        var saved: URL?
        if preferences.instantCaptureAlsoSave {
            do {
                // A dark shadow already has an opaque backdrop, even on the clipboard.
                let format = screenshotFormat
                let needsWhite = format == .jpg && !preferences.screenshotDecoration.usesDarkBackground
                let export = needsWhite ? ScreenshotExport(decorated(shot, opaqueBackground: .white)) : clipboard
                saved = try export.saveNew(in: directory(), format: format)
            } catch {
                // Saving is a side effect; never lose the clipboard copy over it.
                DebugLog.log("instant: save failed: \(error.localizedDescription)")
            }
        }
        return saved
    }

    func deliver(
        _ shot: CapturedScreenshot,
        as delivery: CaptureDelivery,
        pinFrame: CGRect? = nil,
        chooseDestination: (ScreenshotFormat) -> URL? = { _ in nil }
    ) throws -> Outcome {
        // 截图 → 保存 & 动作 → 截图圆角 / 截图阴影. Only the export deliveries
        // get the decoration: the overlay already showed the raw pixels, and
        // OCR must keep reading the undecorated text.
        switch delivery {
        case .copy:
            copyKeeping(shot)
            let size = "\(Int(shot.pointSize.width.rounded())) × \(Int(shot.pointSize.height.rounded()))"
            return .completed("已拷贝 \(size)")

        case .save, .saveAs:
            let format = screenshotFormat
            let url: URL
            let export = ScreenshotExport(decorated(shot, opaqueBackground: format == .jpg ? .white : nil))
            if delivery == .save {
                url = try export.saveNew(in: directory(), format: format)
            } else {
                guard let selected = chooseDestination(format) else { throw SavePanelCancelled() }
                try export.write(to: selected, format: format)
                url = selected
            }
            if preferences.saveAlsoCopy {
                copy(export)
                return .completed("已保存到 \(url.lastPathComponent)，并拷贝到剪贴板")
            } else {
                return .completed("已保存到 \(url.lastPathComponent)")
            }

        case .pin:
            guard let pin else { throw CaptureError.pinFailed }
            let export = decorated(shot)
            let pinned = pin(
                export.nsImage,
                pinFrameForPin(pinFrame, shot: shot, export: export)
            )
            guard pinned else { throw CaptureError.pinFailed }
            return .completed("已钉在屏幕上")

        case .ocr:
            return .recognize(shot)
        }
    }

    private var screenshotFormat: ScreenshotFormat {
        ScreenshotFormat(setting: preferences.format)
    }

    /// Applies the user's corner/shadow settings to one export copy of `shot`.
    /// When both effects are off, preserve the original pixels and dimensions.
    private func decorated(
        _ shot: CapturedScreenshot,
        opaqueBackground: NSColor? = nil
    ) -> CapturedScreenshot {
        let decoration = ScreenshotDecorator.exportStyle(preferences.screenshotDecoration, for: shot.contour)
        guard decoration.isActive else { return shot }
        let image = ScreenshotDecorator.render(
            shot.image,
            scale: shot.scale,
            decoration: decoration,
            background: opaqueBackground
        )
        DebugLog.log(
            "export: decorated \(shot.image.width)×\(shot.image.height) → "
            + "\(image.width)×\(image.height) radius=\(decoration.cornerRadius) "
            + "shadow=\(decoration.shadowSize)"
        )
        return CapturedScreenshot(image: image, scale: shot.scale)
    }

    /// The pinned panel is sized from the frame, so a padded export needs the
    /// frame grown by the same amount — otherwise the decoration would shrink
    /// the content the user just selected.
    private func pinFrameForPin(
        _ frame: CGRect?,
        shot: CapturedScreenshot,
        export: CapturedScreenshot
    ) -> CGRect? {
        guard let frame,
              shot.pointSize.width > 0,
              export.pointSize != shot.pointSize else { return frame }
        let dx = (export.pointSize.width - shot.pointSize.width) / 2
        let dy = (export.pointSize.height - shot.pointSize.height) / 2
        return CGRect(
            x: frame.minX - dx,
            y: frame.minY - dy,
            width: export.pointSize.width,
            height: export.pointSize.height
        )
    }
}
