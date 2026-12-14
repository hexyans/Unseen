import AppKit

enum ScreenshotFormat: String {
    case png, jpg

    init(setting: String) {
        self = setting.lowercased() == "jpg" ? .jpg : .png
    }

    func name(timestamp: String = fileNameTimestamp()) -> CaptureFileName {
        CaptureFileName(stem: "截图-\(timestamp)", fileExtension: rawValue)
    }
}

/// One rendered frame, shared by all destinations of a single action. PNG
/// encoding is expensive for long captures, so retain it only for this delivery.
@MainActor
final class ScreenshotExport {
    private let shot: CapturedScreenshot
    private var cachedPNG: Data?

    init(_ shot: CapturedScreenshot) {
        self.shot = shot
    }

    func encodedData(format: ScreenshotFormat) throws -> Data {
        if format == .png, let cachedPNG { return cachedPNG }
        let representation = NSBitmapImageRep(cgImage: shot.image)
        // Embed logical size in DPI so a 1600×1200 px Retina capture inserts
        // into other apps at the selected 800×600 pt rather than twice the size.
        representation.size = shot.pointSize
        let data: Data?
        switch format {
        case .jpg:
            data = representation.representation(
                using: .jpeg,
                properties: [.compressionFactor: 0.9, .fallbackBackgroundColor: NSColor.white]
            )
        case .png:
            data = representation.representation(using: .png, properties: [:])
            cachedPNG = data
        }
        guard let data else { throw CaptureError.encodingFailed }
        return data
    }

    func copy(to pasteboard: NSPasteboard) {
        // Leave the monitor's change count untouched so the copy enters history.
        let item = NSPasteboardItem()
        if let png = try? encodedData(format: .png) {
            item.setData(png, forType: .png)
        }
        if let tiff = shot.nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.clearContents()
        if !item.types.isEmpty, pasteboard.writeObjects([item]) { return }
        // AppKit can provide its own representations if either step failed.
        pasteboard.clearContents()
        pasteboard.writeObjects([shot.nsImage])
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
    ) throws -> URL {
        try ScreenshotExport(shot).saveNew(in: directory, format: .init(setting: format), timestamp: timestamp)
    }

    static func writeScreenshot(_ shot: CapturedScreenshot, to url: URL, format: String) throws {
        try ScreenshotExport(shot).write(to: url, format: .init(setting: format))
    }
}
