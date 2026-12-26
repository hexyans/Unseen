import Testing
@testable import Unseen

@MainActor
struct SettingsToastTests {
    @Test(arguments: [true, false], [true, false])
    func anEarlierTimerCannotClearARecentColorRetry(_ first: Bool, _ retry: Bool) throws {
        let board = CaptureTestPasteboard()
        var toast = SettingsToast()
        func click(accepts: Bool) throws -> Int {
            board.acceptsText = accepts
            var timer: Int?
            SettingsView.copyRecentColor("FF8000", to: board) { timer = toast.show($0) }
            #expect(board.text == (accepts ? "#FF8000" : nil))
            return try #require(timer)
        }

        let earlier = try click(accepts: first)
        let latest = try click(accepts: retry)
        let message = try #require(toast.message)
        #expect(message.contains("#FF8000"))
        #expect(message.contains(retry ? "已复制" : "重试"))

        // The first deadline fires after the second click, including when
        // both clicks produced exactly the same text.
        toast.dismiss(ifCurrent: earlier)
        #expect(toast.message == message)
        toast.dismiss(ifCurrent: latest)
        #expect(toast.message == nil)
    }

    @Test func singleMessageExpiresAndOldTimersStayInvalid() {
        var toast = SettingsToast()
        let original = toast.show("A")
        toast.dismiss(ifCurrent: original)
        #expect(toast.message == nil)
        let middle = toast.show("B")
        let newest = toast.show("A")
        toast.dismiss(ifCurrent: middle)
        toast.dismiss(ifCurrent: original)
        #expect(toast.message == "A")
        toast.dismiss(ifCurrent: newest)
        #expect(toast.message == nil)
    }
}
