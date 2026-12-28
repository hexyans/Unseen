import AppKit
import Testing
@testable import Unseen

@MainActor
struct AnnotationCounterTests {
    private func badge(_ text: String) -> Annotation {
        Annotation(tool: .counter, points: [.zero, .zero], color: .red, lineWidth: 1, text: text)
    }

    @Test func onlyAcceptedNumericCountersAdvanceTheNumber() throws {
        let store = AnnotationStore()
        #expect(store.nextCounterValue == 1)
        var incomplete = badge("99")
        incomplete.points = [.zero]
        #expect(!store.add(incomplete))
        try #require(store.add(badge("invalid")))
        try #require(store.add(Annotation(tool: .note, points: [.zero, .zero],
                                          color: .red, lineWidth: 1, text: "123")))
        #expect(store.nextCounterValue == 1)

        try #require(store.add(badge("7")))
        try #require(store.add(badge("2")))
        try #require(store.add(Annotation(tool: .line, points: [.zero, CGPoint(x: 1, y: 1)],
                                          color: .blue, lineWidth: 2)))
        #expect(store.nextCounterValue == 8)
    }

    @Test func undoAndRedoNeverReuseNumbersUntilTheSelectionIsCleared() throws {
        let store = AnnotationStore()
        try #require(store.add(badge("7")))
        try #require(store.undo())
        #expect(store.nextCounterValue == 8)
        try #require(store.redo())
        #expect(store.nextCounterValue == 8)
        try #require(store.undo())
        try #require(store.add(badge("3")))
        #expect(!store.canRedo)
        #expect(store.nextCounterValue == 8)

        store.removeAll()
        #expect(store.nextCounterValue == 1)
        try #require(store.add(badge("5")))
        try #require(store.undo())
        store.removeAll()
        #expect(!store.canRedo)
        #expect(store.nextCounterValue == 1)
    }
}
