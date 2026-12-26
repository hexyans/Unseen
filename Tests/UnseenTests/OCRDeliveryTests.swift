import AppKit
import Testing
@testable import Unseen

@MainActor
struct OCRDeliveryTests {
    enum Route: CaseIterable { case region, scroll }
    enum DuringCapture: CaseIterable {
        case unchanged, copy, repeatCopy, clear, switchApp, autoCopyInOtherApp
        case disableAutoCopy, enableAutoCopy, copyThenDisable
        case manual, manualCopy, manualRepeat, manualClear, copyThenEnable

        var initiallyAutomatic: Bool {
            switch self {
            case .switchApp, .enableAutoCopy, .manual, .manualCopy, .manualRepeat, .manualClear, .copyThenEnable: false
            default: true
            }
        }
    }

    private final class RecoveringRegion: RegionCaptureSurface {
        let duringRead: () -> Void
        init(duringRead: @escaping () -> Void) { self.duringRead = duringRead }

        func pixelsForRegionDelivery(_ rect: CGRect, snapshot: CapturedScreenshot?) async throws -> CapturedScreenshot {
            await Task.yield()
            duringRead()
            return try #require(snapshot)
        }

        func restoreRegionEditing() { Issue.record("Unexpected recovery failure") }
        func close() {}
    }

    @Test(arguments: Route.allCases, DuringCapture.allCases)
    func requestStartsAtConfirmation(_ route: Route, _ change: DuringCapture) async throws {
        let suite = "UnseenTests.OCR.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.capture.sound = false
        settings.tools.ocrAutoCopy = change.initiallyAutomatic
        let board = CaptureTestPasteboard()
        board.clearContents()
        try #require(board.setString("original", forType: .string))
        var pid: pid_t = -101
        let coordinator = CaptureCoordinator(settings: settings, pasteboard: board, frontmostPID: { pid })
        let service = CaptureDeliveryService(settings: settings, copy: { _ in Issue.record("Unexpected image copy") })
        let bitmap = try #require(CGContext(data: nil, width: 16, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let shot = CapturedScreenshot(image: try #require(bitmap.makeImage()), scale: 1)
        let confirmed = try #require(coordinator.makeDelivery(.ocr))
        let update = {
            switch change {
            case .unchanged, .manual: break
            case .clear, .manualClear: board.clearContents()
            case .copy, .manualCopy, .manualRepeat, .repeatCopy, .copyThenDisable, .copyThenEnable:
                board.clearContents()
                let repeated = change == .repeatCopy || change == .manualRepeat
                #expect(board.setString(repeated ? "original" : "newer", forType: .string))
                if change == .copyThenDisable { settings.tools.ocrAutoCopy = false }
                if change == .copyThenEnable { settings.tools.ocrAutoCopy = true }
            case .switchApp, .autoCopyInOtherApp: pid = -202
            case .disableAutoCopy: settings.tools.ocrAutoCopy = false
            case .enableAutoCopy: settings.tools.ocrAutoCopy = true
            }
        }

        let items = [RecognizedItem(kind: .text, text: "recognized", confidence: 1)]
        var cards: [CaptureCoordinator.OCRPresentation] = []
        func deliver(_ image: CapturedScreenshot, as delivery: CaptureDelivery) async throws {
            guard case .recognize(_, let request) = try await service.deliver(image, as: delivery) else {
                Issue.record("Expected an OCR request")
                return
            }
            let revision = board.changeCount
            await coordinator.startOCR(request, recognize: { items }) { result, presentation in
                #expect(result == items)
                cards.append(presentation)
            }.value
            if change != .unchanged && change != .autoCopyInOtherApp { #expect(board.changeCount == revision) }
        }

        switch route {
        case .region:
            let session = RegionCaptureSession(surface: RecoveringRegion(duringRead: update), isCurrent: { true })
            let outcome = await session.confirm(.zero, annotations: [], snapshot: shot) {
                try await deliver($0, as: confirmed)
            } onError: { Issue.record($0) }
            #expect(outcome == .delivered)
        case .scroll:
            var state = ScrollConfirmation.collecting(nil)
            try #require(state.request(confirmed) == .stop)
            update()
            guard case .deliver(let request) = state.completed(shot) else {
                Issue.record("Missing pending request")
                return
            }
            try await deliver(shot, as: request)
        }

        switch change {
        case .unchanged, .autoCopyInOtherApp:
            #expect(board.text == "recognized" && cards.isEmpty)
        case .copy, .manualCopy, .copyThenDisable, .copyThenEnable:
            #expect(board.text == "newer" && cards == [.passive])
        case .repeatCopy, .manualRepeat, .switchApp:
            #expect(board.text == "original" && cards == [.passive])
        case .clear, .manualClear:
            #expect(board.text == nil && cards == [.passive])
        case .manual, .disableAutoCopy, .enableAutoCopy:
            #expect(board.text == "original" && cards == [.active])
        }
        if !change.initiallyAutomatic { #expect(coordinator.lastMessage == "识别到 1 段文字") }
    }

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
            coordinator.startOCR(coordinator.makeOCRRequest(), recognize: { items }) { result, presentation in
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
            coordinator.startOCR(coordinator.makeOCRRequest(), recognize: { items }) { result, presentation in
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
        await coordinator.startOCR(coordinator.makeOCRRequest(), recognize: { [barcode] }) { result, _ in
            cards.append(result)
        }.value
        #expect(cards.last == [barcode])
        #expect(coordinator.lastMessage == "识别到 0 段文字 · 1 个条码")
        #expect(board.changeCount == revision)
    }
}
