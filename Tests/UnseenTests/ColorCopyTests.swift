import Foundation
import Testing
@testable import Unseen

@MainActor
struct ColorCopyTests {
    private let orange = PickedColor(red: 255, green: 128, blue: 0)

    @Test func pickerPreservesSelectedFormatHistoryAndRetryFeedback() throws {
        let suite = "UnseenTests.ColorCopy.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.capture.sound = false
        let board = CaptureTestPasteboard()
        let coordinator = CaptureCoordinator(settings: settings, pasteboard: board)
        var sounds = 0
        var errors: [String] = []
        var picker: ColorPickerController?
        coordinator.errorPresenterForTesting = { error in
            #expect(picker?.isPresenting == false)
            #expect(error is ColorCopyFailure)
            errors.append(error.localizedDescription)
        }
        func pick(_ color: PickedColor, format: ColorPickFormat) {
            picker = coordinator.prepareColorPicker { sounds += 1 }
            #expect(picker?.beginPresentation() == true)
            #expect(picker?.isPresenting == true)
            #expect(picker?.beginPresentation() == false)
            picker?.finishPicked(color, format: format)
            #expect(picker?.lastPicked == color)
            #expect(picker?.isPresenting == false)
        }

        let prior = PickedColor(red: 1, green: 2, blue: 3)
        let samples: [(ColorPickFormat, String)] = [
            (.hex, "#FF8000"), (.rgb, "rgb(255, 128, 0)"), (.hsl, "hsl(30, 100%, 50%)")
        ]
        for (format, expected) in samples {
            // The picked format can differ from the default after Tab.
            let configured: ColorPickFormat = format == .hex ? .rgb : .hex
            settings.tools.colorPickerFormat = configured.rawValue
            let before = sounds
            let previousErrors = errors.count
            pick(prior, format: .hex)
            #expect(coordinator.lastMessage?.hasPrefix("已复制 #010203") == true)
            #expect(board.text == "#010203")
            #expect(sounds == before + 1)

            board.acceptsText = false
            pick(orange, format: format)
            #expect(board.text == nil)
            #expect(coordinator.lastMessage == nil)
            #expect(errors.count == previousErrors + 1)
            let message = try #require(coordinator.lastErrorMessage)
            #expect(errors.last == message)
            #expect(message.contains(expected) && message.contains("最近颜色") && message.contains("HEX"))
            #expect(sounds == before + 1)
            #expect(settings.tools.recentPickedColors == ["FF8000", "010203"])
            #expect(ToolPreferences(defaults: defaults).recentPickedColors == ["FF8000", "010203"])
            #expect(settings.tools.colorPickFormat == configured)

            board.acceptsText = true
            pick(orange, format: format)
            #expect(board.text == expected)
            #expect(coordinator.lastMessage?.hasPrefix("已复制 \(expected)") == true)
            #expect(coordinator.lastErrorMessage == nil)
            #expect(sounds == before + 2)
            #expect(errors.count == previousErrors + 1)
            #expect(settings.tools.recentPickedColors == ["FF8000", "010203"])
        }

        board.acceptsText = false
        pick(orange, format: .rgb)
        #expect(coordinator.lastErrorMessage != nil)
        let revision = board.changeCount
        let soundCount = sounds
        let errorCount = errors.count
        picker = coordinator.prepareColorPicker { sounds += 1 }
        #expect(picker?.beginPresentation() == true)
        picker?.cancel()
        // A stale completion from a closed magnifier must not copy or record another sample.
        picker?.finishPicked(prior, format: .hex)
        #expect(picker?.lastPicked == nil)
        #expect(picker?.isPresenting == false)
        #expect(coordinator.lastMessage == "已取消取色")
        #expect(coordinator.lastErrorMessage == nil && errors.count == errorCount)
        #expect(board.changeCount == revision && sounds == soundCount)
        #expect(settings.tools.recentPickedColors == ["FF8000", "010203"])
    }

    @Test func rejectedColorDoesNotReturnCopiedText() {
        let board = CaptureTestPasteboard()
        for format in ColorPickFormat.allCases {
            board.acceptsText = false
            #expect(ColorPickerClipboard.copy(orange, format: format, to: board) == nil)
            board.acceptsText = true
            #expect(ColorPickerClipboard.copy(orange, format: format, to: board) == orange.string(for: format))
        }
    }

    @Test func recentColorAlwaysUsesHexAndReportsOnlySuccessfulWrites() {
        let board = CaptureTestPasteboard()
        var messages: [String] = []
        for accept in [true, false, true] {
            board.acceptsText = accept
            let before = messages.count
            SettingsView.copyRecentColor(orange.hex, to: board) { messages.append($0) }
            #expect(messages.count == before + 1)
            #expect(board.text == (accept ? "#FF8000" : nil))
            #expect((messages.last == "已复制 #FF8000") == accept)
            if !accept { #expect(messages.last?.contains("重试") == true) }
        }
    }

    @Test func sharedWriterRejectsEmptyTextWithoutClearingAndRetriesOCR() {
        let board = CaptureTestPasteboard()
        let result = OCRResultModel(items: [
            RecognizedItem(kind: .text, text: "one", confidence: 1),
            RecognizedItem(kind: .barcode, text: "two", confidence: 1)
        ])
        #expect(board.writeText("initial"))
        let revision = board.changeCount
        #expect(!board.writeText(""))
        #expect(board.text == "initial" && board.changeCount == revision)
        board.acceptsText = false
        #expect(!board.writeText(result.text))
        #expect(board.text == nil)
        board.acceptsText = true
        #expect(board.writeText(result.text))
        #expect(board.text == "one\ntwo")
    }
}
