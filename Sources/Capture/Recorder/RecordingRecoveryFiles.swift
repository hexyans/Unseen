import Darwin
import Foundation

/// A fixed list of files owned by one recovery entry. Keep the directories
/// open across AVFoundation's asynchronous probe so a remount or path change
/// cannot redirect deletion to another directory.
struct RecordingRecoveryFiles {
    private final class Directory {
        let fd: Int32
        let path: String

        init(_ url: URL) throws {
            path = url.path
            fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }

        deinit { close(fd) }

        var isCurrent: Bool {
            var opened = stat(), current = stat()
            return fstat(fd, &opened) == 0 && lstat(path, &current) == 0
                && opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
        }

        func identity(_ name: String) throws -> File? {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                throw POSIXError(.EINVAL)
            }
            return File(name: name, inode: info.st_ino, size: info.st_size,
                        seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
        }

        func remove(_ files: [File]) throws {
            for file in files {
                guard try identity(file.name) == file else { throw POSIXError(.ESTALE) }
                guard unlinkat(fd, file.name, 0) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    private struct File: Equatable {
        let name: String
        let inode: ino_t
        let size: off_t
        let seconds: time_t
        let nanoseconds: Int
    }

    private let destination: Directory
    private let registration: Directory
    private let media: [File]
    private let metadata: [File]

    static func isRegistration(_ entry: URL) -> Bool {
        let files = FileManager.default
        for directory in [entry.deletingLastPathComponent(), entry] {
            guard (try? files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType) == .typeDirectory
            else { return false }
        }
        return ["record.json", "lease"].allSatisfy { name in
            let path = entry.appendingPathComponent(name).path
            return (try? files.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular
        }
    }

    init?(_ file: RecordingFile, entry: URL) throws {
        guard file.directory.isFileURL, ["", "localhost"].contains(file.directory.host ?? ""),
              !file.directory.path.contains("\0"), file.id.uuidString == entry.lastPathComponent else { return nil }
        let destination = try Directory(file.directory)
        let registration = try Directory(entry)
        guard let movie = try destination.identity(file.workingURL.lastPathComponent),
              let record = try registration.identity("record.json"),
              let lock = try registration.identity("lease") else { return nil }
        let audio = try RecordingAudioSource.allCases.compactMap {
            try destination.identity(file.audioURL(for: $0).lastPathComponent)
        }
        self.destination = destination
        self.registration = registration
        // If audio removal fails, keep the movie and its original deadline for retry.
        media = audio + [movie]
        metadata = [record] + [try registration.identity("failed")].compactMap { $0 } + [lock]
    }

    func removeIfUnchanged() throws {
        guard destination.isCurrent, registration.isCurrent,
              try registration.identity("discarded") == nil,
              try metadata.allSatisfy({ try registration.identity($0.name) == $0 }),
              try media.allSatisfy({ try destination.identity($0.name) == $0 }) else { return }
        try destination.remove(media)
        try registration.remove(metadata)
        // Never recursively remove a directory containing unexpected files.
        if registration.isCurrent { _ = rmdir(registration.path) }
    }
}
