import AppKit

/// The user may copy or switch apps while we are still fetching pixels or
/// composing the last scroll frame. Track the revision even in manual mode
/// to avoid activating a result card after a newer copy. Never read the data.
struct OCRRequest: Equatable {
    let clipboardRevision: Int
    let autoCopy: Bool
    let frontmostPID: pid_t?

    func canActivate(currentPID: pid_t?) -> Bool {
        guard let currentPID else { return false }
        return currentPID == ProcessInfo.processInfo.processIdentifier || currentPID == frontmostPID
    }
}

/// What to do with the pixels once they exist.
enum CaptureDelivery: Equatable {
    case copy
    case save
    case saveAs
    case pin
    case ocr(OCRRequest)

    var defersFocusToOCR: Bool {
        if case .ocr = self { return true }
        return false
    }

    init?(action: CaptureToolbarAction, ocr: () -> OCRRequest) {
        switch action {
        case .copyClosing: self = .copy
        case .save: self = .save
        case .saveAs: self = .saveAs
        case .pin: self = .pin
        case .ocr: self = .ocr(ocr())
        // These actions belong to the live editor or recording overlay.
        case .record, .scroll, .copyKeeping, .cancel: return nil
        }
    }
}

struct SavePanelCancelled: LocalizedError {
    var errorDescription: String? { "已取消保存。" }
}

/// A rejected clipboard write does not invalidate an already published file.
struct ScreenshotCopyFailure: LocalizedError {
    let savedURL: URL?

    var errorDescription: String? {
        if let savedURL { return "截图已保存到 \(savedURL.lastPathComponent)，但未能拷贝到剪贴板。" }
        return "无法将截图拷贝到剪贴板，请重试。"
    }
}

@MainActor
protocol CapturePasteboard: ClipboardDestination {
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) -> Bool
}

extension NSPasteboard: CapturePasteboard {}

extension CapturePasteboard {
    func writeOCRText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        clearContents()
        return setString(text, forType: .string)
    }
}

/// A delivery owns its rendered output until the last destination has consumed it.
/// The coordinator manages presentation, sound and the lifetime of the editor.
@MainActor
struct CaptureDeliveryService {
    enum Outcome {
        case completed(String)
        case savedWithoutCopy(URL)
        case recognize(CapturedScreenshot, OCRRequest)
    }

    typealias Prepare = @MainActor (
        CapturedScreenshot, ScreenshotDecoration, ScreenshotExport.Destination
    ) async throws -> ScreenshotExport

    private let preferences: CapturePreferences
    private let directory: () -> URL
    private let prepare: Prepare
    private let copy: (ScreenshotExport) throws -> Void
    private let pin: ((NSImage, CGRect?) -> Bool)?

    init(settings: AppSettings, prepare: Prepare? = nil, copy: @escaping (ScreenshotExport) throws -> Void,
         pin: ((NSImage, CGRect?) -> Bool)? = nil) {
        preferences = settings.capture
        directory = { settings.captureDirectory }
        self.prepare = prepare ?? { [encoder = ScreenshotEncoder()] shot, decoration, destination in
            try await encoder.prepare(shot, decoration: decoration, for: destination)
        }
        self.copy = copy
        self.pin = pin
    }

    private func validate(_ isCurrent: () -> Bool) throws {
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
    }

    func copyKeeping(_ shot: CapturedScreenshot, isCurrent: () -> Bool) async throws {
        try validate(isCurrent)
        let output = try await prepare(shot, preferences.screenshotDecoration, .clipboard)
        try validate(isCurrent)
        try copy(output)
    }

    /// Snapshot the optional second destination before yielding. Copy first,
    /// preserving transparency even when the extra file is an opaque JPEG.
    func deliverInstant(_ shot: CapturedScreenshot) async throws -> URL? {
        let style = preferences.screenshotDecoration
        let format = ScreenshotFormat(setting: preferences.format)
        let folder = preferences.instantCaptureAlsoSave ? directory() : nil
        let clipboard = try await prepare(shot, style, .clipboard)
        try Task.checkCancellation()
        // An optional file is still useful when the clipboard refuses the image.
        let copyResult = Result { try copy(clipboard) }
        guard let folder else {
            try copyResult.get()
            return nil
        }
        let saved: URL?
        do {
            let export: ScreenshotExport
            if format == .png {
                export = clipboard
            } else {
                // A dark shadow already has the opaque background JPEG needs.
                export = try await prepare(
                    style.usesDarkBackground ? clipboard.shot : shot,
                    style.usesDarkBackground ? .none : style, .file(.jpg, copy: false)
                )
            }
            try Task.checkCancellation()
            saved = try export.saveNew(in: folder, format: format)
        } catch {
            DebugLog.log("instant: save failed: \(error.localizedDescription)")
            saved = nil
        }
        if case .failure = copyResult { throw ScreenshotCopyFailure(savedURL: saved) }
        return saved
    }

    func deliver(
        _ shot: CapturedScreenshot,
        as delivery: CaptureDelivery,
        pinFrame: CGRect? = nil,
        isCurrent: () -> Bool = { true },
        chooseDestination: (ScreenshotFormat) -> URL? = { _ in nil }
    ) async throws -> Outcome {
        switch delivery {
        case .copy:
            try await copyKeeping(shot, isCurrent: isCurrent)
            let size = "\(Int(shot.pointSize.width.rounded())) × \(Int(shot.pointSize.height.rounded()))"
            return .completed("已拷贝 \(size)")

        case .save, .saveAs:
            try validate(isCurrent)
            let format = ScreenshotFormat(setting: preferences.format)
            let alsoCopy = preferences.saveAlsoCopy
            let style = preferences.screenshotDecoration
            let target: URL
            if delivery == .save {
                target = directory()
            } else {
                guard let selected = chooseDestination(format) else { throw SavePanelCancelled() }
                try validate(isCurrent)
                target = selected
            }
            let export = try await prepare(shot, style, .file(format, copy: alsoCopy))
            // No suspension between the identity check, atomic publication and
            // the optional copy. A failed write leaves the clipboard alone.
            try validate(isCurrent)
            let url: URL
            if delivery == .save {
                url = try export.saveNew(in: target, format: format)
            } else {
                try export.write(to: target, format: format)
                url = target
            }
            if alsoCopy {
                do { try copy(export) }
                catch { return .savedWithoutCopy(url) }
                return .completed("已保存到 \(url.lastPathComponent)，并拷贝到剪贴板")
            }
            return .completed("已保存到 \(url.lastPathComponent)")

        case .pin:
            try validate(isCurrent)
            guard let pin else { throw CaptureError.pinFailed }
            let output = try await prepare(shot, preferences.screenshotDecoration, .pin)
            try validate(isCurrent)
            let frame = pinFrameForPin(pinFrame, shot: shot, export: output.shot)
            guard pin(output.shot.nsImage, frame) else { throw CaptureError.pinFailed }
            return .completed("已钉在屏幕上")

        case .ocr(let request):
            try validate(isCurrent)
            return .recognize(shot, request)
        }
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

/// Copy-and-keep can be superseded while waiting for either pixels or bytes.
/// Both editors register the request before starting their asynchronous read.
@MainActor
final class EditorCopySession {
    struct Request {
        let isCurrent: @MainActor () -> Bool
        let render: @MainActor () async throws -> CapturedScreenshot
    }

    private var pending: Task<Void, Never>?

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    @discardableResult
    func start(
        _ request: Request, using service: CaptureDeliveryService,
        onCopy: @escaping () -> Void, onError: @escaping (Error) -> Void
    ) -> Task<Void, Never> {
        cancel()
        let task = Task { @MainActor in
            guard !Task.isCancelled, request.isCurrent() else { return }
            do {
                let shot = try await request.render()
                try await service.copyKeeping(shot, isCurrent: request.isCurrent)
                guard !Task.isCancelled, request.isCurrent() else { return }
                onCopy()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, request.isCurrent() else { return }
                onError(error)
            }
        }
        pending = task
        return task
    }
}
