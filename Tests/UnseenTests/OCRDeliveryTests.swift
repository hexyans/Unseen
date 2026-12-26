import AppKit
import Testing
@testable import Unseen

@MainActor
struct OCRDeliveryTests {
    @Test func rejectedAutoCopyKeepsTheResultAndANewSuccessClearsTheError() async throws {
        let suite = "UnseenTests.OCR.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = CaptureTestPasteboard()
        board.acceptsText = false
        let settings = AppSettings(defaults: defaults)
        settings.capture.sound = false
        settings.tools.ocrAutoCopy = true
        let coordinator = CaptureCoordinator(settings: settings, pasteboard: board)
        let items = [RecognizedItem(kind: .text, text: "recognized", confidence: 1)]
        var results: [[RecognizedItem]] = []
        func start() -> Task<Void, Never> {
            coordinator.startOCR(recognize: { items }) { result, presentation in
                #expect(presentation == .copyFailed)
                results.append(result)
            }
        }

        await start().value
        #expect(results == [items])
        #expect(board.text == nil)
        #expect(coordinator.lastMessage == nil)
        #expect(coordinator.lastErrorMessage != nil)

        board.acceptsText = true
        await start().value
        #expect(results == [items])
        #expect(board.text == "recognized")
        #expect(coordinator.lastErrorMessage == nil)
    }

    @Test func autoCopyOnlyReplacesTheOriginalRevision() async throws {
        let suite = "UnseenTests.OCR.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = CaptureTestPasteboard()
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.capture.sound = false
        settings.tools.ocrAutoCopy = true
        let coordinator = CaptureCoordinator(settings: settings, pasteboard: board)
        let items = [RecognizedItem(kind: .text, text: "recognized", confidence: 1)]
        var cards: [[RecognizedItem]] = []
        var presentations: [CaptureCoordinator.OCRPresentation] = []
        func start() -> Task<Void, Never> {
            coordinator.startOCR(recognize: { items }) { result, presentation in
                cards.append(result)
                presentations.append(presentation)
            }
        }

        await start().value
        #expect(board.text == "recognized")
        #expect(coordinator.lastMessage == "已复制 1 段文字")
        #expect(cards.isEmpty)

        // Change the isolated board before yielding the main actor to completion.
        for text in ["new", "new", nil] {
            let task = start()
            board.clearContents()
            if let text { try #require(board.setString(text, forType: .string)) }
            let revision = board.changeCount
            await task.value
            #expect(board.changeCount == revision)
            #expect(board.text == text)
            #expect(coordinator.lastMessage?.contains("已复制") == false)
            #expect(!coordinator.isBusy)
        }
        #expect(cards == [items, items, items])
        #expect(presentations == [.passive, .passive, .passive])
        #expect(coordinator.lastErrorMessage == nil)

        settings.tools.ocrAutoCopy = false
        let revision = board.changeCount
        await start().value
        #expect(board.changeCount == revision)
        #expect(cards.count == 4)
        #expect(presentations.last != .copyFailed)

        settings.tools.ocrAutoCopy = true
        let replaced = start()
        let cancelled = start()
        coordinator.cancel()
        await replaced.value
        await cancelled.value
        #expect(board.changeCount == revision)
        #expect(cards.count == 4)
        #expect(coordinator.lastMessage == "已取消文字识别")

        let barcode = RecognizedItem(kind: .barcode, text: "fixture", confidence: 1)
        settings.tools.ocrAutoCopy = false
        await coordinator.startOCR(recognize: { [barcode] }) { result, _ in
            cards.append(result)
        }.value
        #expect(cards.last == [barcode])
        #expect(coordinator.lastMessage == "识别到 0 段文字 · 1 个条码")
        #expect(board.changeCount == revision)
    }
}
