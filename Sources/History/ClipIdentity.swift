import CryptoKit
import Foundation

/// Identity excludes mutable metadata such as the source app and thumbnail.
/// Version 1.6.4 concatenated the fields without recording their boundaries.
struct ClipIdentity {
    let hash: String
    let legacyHash: String?

    init(hash: String, legacyHash: String? = nil) {
        self.hash = hash
        self.legacyHash = legacyHash
    }

    init(payload: ClipPayload) {
        var content = SHA256()
        content.update(data: Data(payload.kind.rawValue.utf8))
        if let text = payload.text { content.update(data: Data(text.utf8)) }
        if let image = payload.imagePNG { content.update(data: image) }
        for path in payload.fileURLs { content.update(data: Data(path.utf8)) }
        let digest = content.finalize()
        let original = Self.hex(digest)
        guard payload.kind == .mixed || !payload.fileURLs.isEmpty else {
            self.init(hash: original)
            return
        }

        // Include ordered UTF-8 byte counts so ["/a", "/b"] and ["/a/b"]
        // remain distinct. Hash the digest to avoid walking large images twice.
        var framed = SHA256()
        framed.update(data: Data(digest))
        let lengths = [payload.text?.utf8.count ?? 0, payload.imagePNG?.count ?? 0]
            + payload.fileURLs.map { $0.utf8.count }
        lengths.map { UInt64($0).bigEndian }.withUnsafeBytes { framed.update(bufferPointer: $0) }
        self.init(hash: Self.hex(framed.finalize()), legacyHash: original)
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
