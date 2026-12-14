import Foundation

/// A scan is an immutable snapshot. Resource identity also distinguishes
/// replacements with a copied timestamp and an identical byte count.
struct WatchedFolder: Sendable {
    struct Signature: Equatable, Sendable {
        let size: Int64
        let modified: Date?
        let fileNumber: UInt64?

        init?(_ url: URL) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0 else { return nil }
            self.size = size
            modified = attrs[.modificationDate] as? Date
            fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        }
    }

    let directory: URL
    let recursive: Bool
    let album: URL

    struct Snapshot: Sendable {
        let paths: [String]
        let signatures: [String: Signature]
    }

    func snapshot(extensions: Set<String>) -> Snapshot? {
        guard FileManager.default.isReadableFile(atPath: directory.path) else { return nil }
        let paths = paths()
        var signatures: [String: Signature] = [:]
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            signatures[path] = Signature(url)
        }
        return Snapshot(paths: paths, signatures: signatures)
    }

    func paths() -> [String] {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let mirror = album.resolvingSymlinksInPath().standardizedFileURL
        guard root.path != mirror.path, !root.path.hasPrefix(mirror.path + "/") else { return [] }
        let options: FileManager.DirectoryEnumerationOptions = recursive ? [] : [.skipsSubdirectoryDescendants]
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: options) else { return [] }
        var result: [String] = []
        for case let url as URL in entries {
            let name = url.lastPathComponent
            let temporary = name.hasPrefix(RecordingFile.temporaryPrefix) || name.hasPrefix(".unseen-audio-")
            if url.hasDirectoryPath {
                // macOS may enumerate /var under /private/var. Compare canonical
                // paths and skip descendants only while positioned on a directory.
                if temporary || url.resolvingSymlinksInPath().standardizedFileURL.path == mirror.path {
                    entries.skipDescendants()
                }
            } else if !temporary {
                result.append(url.path)
            }
        }
        return result
    }
}
