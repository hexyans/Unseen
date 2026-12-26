import AppKit

enum ScreenshotFormat: String, Sendable {
    case png, jpg

    init(setting: String) {
        self = setting.lowercased() == "jpg" ? .jpg : .png
    }

    func name(timestamp: String = fileNameTimestamp()) -> CaptureFileName {
        CaptureFileName(stem: "截图-\(timestamp)", fileExtension: rawValue)
    }
}

/// Serialize large bitmaps off the main actor. Only immutable pixels and
/// encoded data cross this boundary. Each bitmap representation stays local.
actor ScreenshotEncoder {
    func prepare(
        _ source: CapturedScreenshot,
        decoration: ScreenshotDecoration,
        for destination: ScreenshotExport.Destination
    ) throws -> ScreenshotExport {
        try Task.checkCancellation()
        return try autoreleasepool {
            let format: ScreenshotFormat?
            let copy: Bool
            switch destination {
            case .clipboard: (format, copy) = (nil, true)
            case .file(let type, let alsoCopy): (format, copy) = (type, alsoCopy)
            case .pin: (format, copy) = (nil, false)
            }
            let shot = decorated(source, style: decoration, opaque: format == .jpg)
            try Task.checkCancellation()
            if destination == .pin {
                return ScreenshotExport(shot: shot, png: nil, jpeg: nil, tiff: nil)
            }
            let bitmap = NSBitmapImageRep(cgImage: shot.image)
            // Preserve the selected point size when another app reads the DPI.
            bitmap.size = shot.pointSize
            let png = copy || format == .png ? bitmap.representation(using: .png, properties: [:]) : nil
            try Task.checkCancellation()
            let jpeg = format == .jpg ? bitmap.representation(
                using: .jpeg,
                properties: [.compressionFactor: 0.9, .fallbackBackgroundColor: NSColor.white]
            ) : nil
            try Task.checkCancellation()
            return ScreenshotExport(shot: shot, png: png, jpeg: jpeg, tiff: copy ? bitmap.tiffRepresentation : nil)
        }
    }

    private func decorated(
        _ shot: CapturedScreenshot, style: ScreenshotDecoration, opaque: Bool
    ) -> CapturedScreenshot {
        let decoration = ScreenshotDecorator.exportStyle(style, for: shot.contour)
        guard decoration.isActive else { return shot }
        let image = ScreenshotDecorator.render(
            shot.image, scale: shot.scale, decoration: decoration, background: opaque ? .white : nil
        )
        DebugLog.log(
            "export: decorated \(shot.image.width)×\(shot.image.height) → "
            + "\(image.width)×\(image.height) radius=\(decoration.cornerRadius) "
            + "shadow=\(decoration.shadowSize)"
        )
        return CapturedScreenshot(image: image, scale: shot.scale)
    }
}

/// A single delivery can publish the same PNG to both a file and the clipboard.
struct ScreenshotExport: Sendable {
    enum Destination: Sendable, Equatable {
        case clipboard
        case file(ScreenshotFormat, copy: Bool)
        case pin
    }

    let shot: CapturedScreenshot
    fileprivate let png: Data?
    fileprivate let jpeg: Data?
    let tiff: Data?

    func encodedData(format: ScreenshotFormat) throws -> Data {
        guard let data = format == .png ? png : jpeg else { throw CaptureError.encodingFailed }
        return data
    }

    @MainActor
    func copy(to pasteboard: any ClipboardDestination) throws {
        // Leave the monitor's change count untouched so the copy enters history.
        let item = NSPasteboardItem()
        if let png {
            item.setData(png, forType: .png)
        }
        if let tiff {
            item.setData(tiff, forType: .tiff)
        }
        let revision = pasteboard.clearContents()
        if !item.types.isEmpty, pasteboard.writeObjects([item]) { return }
        // Retry with AppKit representations only while we still own the board.
        guard pasteboard.changeCount == revision else { throw ScreenshotCopyFailure(savedURL: nil) }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([shot.nsImage]) else { throw ScreenshotCopyFailure(savedURL: nil) }
    }

    /// Save As has an explicit destination, including any replacement the user
    /// confirmed. A failed write must leave the previous contents intact.
    func write(to url: URL, format: ScreenshotFormat) throws {
        let data = try encodedData(format: format)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    func saveNew(in directory: URL, format: ScreenshotFormat, timestamp: String = fileNameTimestamp()) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        try encodedData(format: format).write(to: temporary, options: .withoutOverwriting)
        defer { try? manager.removeItem(at: temporary) }
        return try format.name(timestamp: timestamp).publish(temporary)
    }
}

// Existing integration tests exercise the same exporter without opening a panel.
extension CaptureCoordinator {
    static func saveNewScreenshot(
        _ shot: CapturedScreenshot, in directory: URL, format: String, timestamp: String = fileNameTimestamp()
    ) async throws -> URL {
        let type = ScreenshotFormat(setting: format)
        let export = try await ScreenshotEncoder().prepare(shot, decoration: .none, for: .file(type, copy: false))
        return try export.saveNew(in: directory, format: type, timestamp: timestamp)
    }

    static func writeScreenshot(_ shot: CapturedScreenshot, to url: URL, format: String) async throws {
        let type = ScreenshotFormat(setting: format)
        let export = try await ScreenshotEncoder().prepare(shot, decoration: .none, for: .file(type, copy: false))
        try export.write(to: url, format: type)
    }
}
