import Darwin
import Foundation

/// Geometry + state of one image pinned onto the screen. Persisted as JSON.
struct PinnedImage: Identifiable, Codable, Sendable, Equatable {
    var id: UUID = UUID()
    /// History row ID, or -1 for a screenshot saved directly to the pins folder.
    var itemID: Int64
    /// Older pins and fresh captures store a standalone image.
    var fileName: String?
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var opacity: Double = 1
    var isVisible: Bool = true

    var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set {
            x = newValue.origin.x
            y = newValue.origin.y
            width = newValue.size.width
            height = newValue.size.height
        }
    }
}

/// Preserve the existing JSON preference and standalone PNG layout.
@MainActor
struct PinStore {
    private static let storageKey = "pinnedImages"
    let defaults: UserDefaults
    let directory: URL

    func load() -> [PinnedImage] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [] }
        return (try? JSONDecoder().decode([PinnedImage].self, from: data)) ?? []
    }

    func persist(_ pins: [PinnedImage]) {
        do {
            defaults.set(try JSONEncoder().encode(pins), forKey: Self.storageKey)
        } catch {
            DebugLog.log("pin: cannot persist entries: \(error.localizedDescription)")
        }
    }

    func saveImage(_ png: Data) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "capture-\(UUID().uuidString).png"
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
        return name
    }

    func image(named name: String) throws -> Data? {
        guard let file = try regularFile(named: name) else { return nil }
        return try Data(contentsOf: file)
    }

    func removeImage(named name: String) {
        guard let file = try? regularFile(named: name) else { return }
        // unlink cannot recursively delete a directory even if the path is
        // replaced between validation and removal.
        let result = file.withUnsafeFileSystemRepresentation { unlink($0) }
        if result != 0 { DebugLog.log("pin: cannot remove \(name)") }
    }

    private func regularFile(named name: String) throws -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            return nil
        }
        let file = directory.appendingPathComponent(name)
        do {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values.isRegularFile == true && values.isSymbolicLink != true ? file : nil
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
}
