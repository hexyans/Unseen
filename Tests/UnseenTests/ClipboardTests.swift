import AppKit
import Testing
@testable import Unseen

@MainActor
struct ClipboardTests {
    private final class Destination: ClipboardDestination {
        var changeCount = 7
        var contents: [NSPasteboardWriting] = ["previous" as NSString]
        var acceptsWrites = true

        func clearContents() -> Int {
            changeCount += 1
            contents = []
            return changeCount
        }

        func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
            guard acceptsWrites else { return false }
            contents = objects
            changeCount += 1
            return true
        }
    }

    @Test func emptyOrUnreadablePayloadDoesNotClearClipboard() {
        let board = Destination()
        let missing = ClipPayload(kind: .image, fileURLs: [])
        let invalid = ClipPayload(kind: .image, imagePNG: Data([0, 1, 2]), fileURLs: [])
        let empty = ClipPayload(kind: .mixed, text: "", fileURLs: [""])
        for payload in [missing, invalid, empty] {
            #expect(PasteboardWriter.write(payload, to: board) == nil)
            #expect(board.changeCount == 7)
            #expect(board.contents.first as? String == "previous")
        }
    }

    @Test func rejectedWriteHasNoRevisionForAutomaticPaste() {
        let board = Destination()
        board.acceptsWrites = false
        let text = ClipPayload(kind: .text, text: "new", fileURLs: [])
        #expect(PasteboardWriter.write(text, to: board) == nil)
    }

    @Test func historyPreservesObjectPriorityAndReturnsTheWrittenRevision() throws {
        let board = Destination()
        var payload = ClipPayload(kind: .mixed, text: "text", fileURLs: ["/tmp/first", "/tmp/second"])
        #expect(PasteboardWriter.write(payload, to: board) == 9)
        #expect(board.contents.first as? String == "text")
        #expect(board.contents.compactMap { ($0 as? URL)?.path } == payload.fileURLs)

        payload.kind = .files
        let revision = try #require(PasteboardWriter.write(payload, to: board))
        #expect(revision == board.changeCount)
        #expect(board.contents.last as? String == "text")
        #expect(board.contents.compactMap { ($0 as? URL)?.path } == payload.fileURLs)
    }
}
