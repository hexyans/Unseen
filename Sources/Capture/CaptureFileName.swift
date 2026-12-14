import Darwin
import Foundation

/// Screenshots and recordings are staged in their destination folder. Only a
/// complete file becomes visible under the timestamped name, even during a burst.
struct CaptureFileName {
    let stem: String
    let fileExtension: String

    var fileName: String { name(number: 1) }

    private func name(number: Int) -> String {
        let suffix = number == 1 ? "" : "-\(number)"
        return "\(stem)\(suffix).\(fileExtension)"
    }

    /// A suggestion for display only. Publishing must handle later collisions.
    func availableURL(in directory: URL, fileExists: (URL) -> Bool) -> URL {
        var number = 1
        while true {
            let url = directory.appendingPathComponent(name(number: number))
            if !fileExists(url) { return url }
            number += 1
        }
    }

    func publish(_ prepared: URL) throws -> URL {
        let directory = prepared.deletingLastPathComponent()
        var number = 1
        while true {
            let destination = directory.appendingPathComponent(name(number: number))
            let failure = prepared.withUnsafeFileSystemRepresentation { source in
                destination.withUnsafeFileSystemRepresentation { target in
                    renamex_np(source, target, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                }
            }
            switch failure {
            case 0:
                return destination
            case EEXIST:
                break
            case ENOTSUP, EINVAL:
                // Some external volumes do not support exclusive rename. Keep
                // Foundation's no-overwrite move available on those volumes.
                do {
                    try FileManager.default.moveItem(at: prepared, to: destination)
                    return destination
                } catch let error as CocoaError where error.code == .fileWriteFileExists {}
            default:
                throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
            }
            number += 1
        }
    }
}
