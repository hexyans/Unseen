import AppKit

extension CaptureOverlayView {
    // MARK: - Window hit testing

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resetToolbarControlTap()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        // Tear down the inline field (and its local key monitor) if the
        // overlay is closed while the user is still editing, plus any open
        // emoji grid.
        if window == nil {
            lastPointerPoint = nil
            pressOrigin = nil
            windowSelection.picks.cancel()
            cancelRegionHover()
            cancelToolbarReveal()
            finishSizeEditing()
            removeTextInput()
            dismissStickerPicker()
            return
        }
        center.addObserver(self, selector: #selector(windowResignedKey(_:)),
                           name: NSWindow.didResignKeyNotification, object: window)
        if mode == .multiWindow { refreshCandidateWindows() }
        resyncPointerAfterActivation()
    }

    @objc func applicationActivityChanged(_ notification: Notification) {
        resetToolbarControlTap()
        if notification.name == NSApplication.didBecomeActiveNotification {
            resyncPointerAfterActivation()
            return
        }
        windowSelection.picks.cancel()
        cancelRegionHover()
        pressOrigin = nil
        lastPointerPoint = nil
        updateLoupe(at: nil)
    }

    func resyncPointerAfterActivation() {
        // A shortcut or a focus change can present this panel without a mouse move.
        guard mode == .region, !rendersOffscreen, let window, !window.ignoresMouseEvents,
              NSApp.isActive else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return }
        lastPointerPoint = point
        updateLoupe(at: point)
        if windowConfirmationOnly { requestRegionHover(at: point) }
    }

    func refreshCandidateWindowsIfStale() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWindowRefresh > 0.25 else { return }
        refreshCandidateWindows()
    }

    /// CGWindowList needs no screen-recording permission for bounds and window
    /// ids, so multi-window hover and the single-click window hit test work
    /// even before the screen-recording grant.
    ///
    /// The list is handed to the picker **unfiltered by layer**, exactly like
    /// iShot's `getImageWindowUnderMouse`: layered tool windows are capturable,
    /// and hiding them here is what made single-click pick nothing over real
    /// apps. The picker owns the per-window decision and reports why each window
    /// lost, which `pickWindowImmediately` logs.
    @discardableResult
    func refreshCandidateWindows() -> Bool {
        let stack: OverlayWindowStack?
        if let clickStackForTesting {
            stack = clickStackForTesting()
        } else {
            guard !rendersOffscreen else { return false }
            stack = OverlayWindowStack.read(screenFrame: screenFrame, primaryHeight: NSScreen.screens.first?.frame.maxY ?? 0,
                                            selectedIDs: Set(windowSelection.windows.map(\.id)))
        }
        guard let stack else { return false }
        applyWindowStack(stack, readAt: ProcessInfo.processInfo.systemUptime)
        return true
    }

    func applyWindowStack(_ stack: OverlayWindowStack, readAt: TimeInterval) {
        lastWindowRefresh = readAt
        candidateWindows = multiWindowCandidates(in: stack.candidates)
        windowPickCandidates = stack.candidates
        windowPickScreenHeight = screenFrame.height
        if mode == .multiWindow || !windowSelection.windows.isEmpty {
            windowSelection.keepMatching(stack.selectedWindows)
            updateWindowHighlights()
        }
    }

    var usesSyntheticStack: Bool { usesInjectedWindowCandidates || rendersOffscreen || window == nil }
    func refreshClickStack() -> Bool {
        if usesSyntheticStack, clickStackForTesting == nil { return true }
        return refreshCandidateWindows()
    }

    func syntheticPick(at point: CGPoint, stoppingBefore: Int? = nil) -> WindowPickOutcome {
        WindowPicker.pick(at: point, candidates: windowPickCandidates, ownPID: ProcessInfo.processInfo.processIdentifier,
                          ownCapturableWindowNumbers: OwnWindowCapture.capturableWindowNumbers,
                          screenHeight: windowPickScreenHeight, stoppingBefore: stoppingBefore)
    }

    func windowRequest(at point: CGPoint, stoppingBefore: Int? = nil) -> WindowPickQueue.Request {
        if usesSyntheticStack, clickProbeForTesting == nil {
            return .ready(syntheticPick(at: point, stoppingBefore: stoppingBefore))
        }
        // The bitmap is mapped into the supplied bounds, already in this view's coordinates.
        var search = WindowPicker.Search(at: point, candidates: windowPickCandidates,
                                         ownPID: ProcessInfo.processInfo.processIdentifier,
                                         ownCapturableWindowNumbers: OwnWindowCapture.capturableWindowNumbers,
                                         screenHeight: windowPickScreenHeight, stoppingBefore: stoppingBefore)
        switch search.advance() {
        case .finished(let result): return .ready(result)
        case .measure(let candidate):
            return .search(search, candidate.bounds, clickProbeForTesting ?? ScreenCapture.makeWindowProbe())
        }
    }

    /// Full window selections can use the window's actual alpha contour.
    /// Partial selections still sample the display at their selected bounds.
    func wholeWindow(for rect: CGRect) -> WindowIdentity? {
        // A live isolated window may have changed since the user reviewed the display crop.
        guard !hasPrivacyMask, allowsWindowPick, !windowConfirmationOnly else { return nil }
        if let selectedWindowCrop, selectedWindowCrop.rect == rect { return selectedWindowCrop.window }
        let pixel = selectionBorder.pixelSide
        func matches(_ frame: CGRect) -> Bool {
            bounds.contains(frame) && abs(rect.minX - frame.minX) <= pixel
                && abs(rect.minY - frame.minY) <= pixel && abs(rect.maxX - frame.maxX) <= pixel
                && abs(rect.maxY - frame.maxY) <= pixel
        }
        let matching = windowPickCandidates.filter { matches($0.bounds) }
        return multiWindowCandidates(in: matching).first.map {
            WindowIdentity(id: CGWindowID($0.windowNumber), ownerPID: $0.ownerPID)
        }
    }

    func multiWindowCandidates(in windows: [WindowCandidate]) -> [WindowCandidate] {
        let capturable = OwnWindowCapture.capturableWindowNumbers
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return windows.filter { window in
            let owned = window.isOwnedBySelf || window.ownerPID == ownPID
            return window.layer >= 0 && window.layer != 24 && window.layer != 25
                && !window.ownerName.isEmpty && !WindowPicker.isSystemOverlay(ownerName: window.ownerName)
                && (!owned || capturable.contains(window.windowNumber))
                && window.bounds.width >= selectionBorder.pixelSide
                && window.bounds.height >= selectionBorder.pixelSide
        }
    }

    func candidateWindow(at point: CGPoint) -> WindowCandidate? {
        candidateWindows.first { $0.bounds.contains(point) }
    }

    // MARK: - Multi-window selection

    /// Shift-click in the region overlay: add/remove one window without
    /// leaving the overlay, exactly like iShot's multi-window modifier.
    func toggleWindow(_ candidate: WindowCandidate, removedByRefresh: Bool = false) {
        let id = CGWindowID(candidate.windowNumber)
        let localFrame = candidate.bounds
        let global = localFrame.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
        let selected = !removedByRefresh
            && windowSelection.toggle(id, frame: global, ownerPID: candidate.ownerPID, layer: candidate.layer)
        hoveredWindowID = nil
        windowSelectionDidChange()
        onWindowToggled?(id, localFrame, selected)
    }

    func updateMultiWindowHover(at point: CGPoint) {
        let id = candidateWindow(at: point).map { CGWindowID($0.windowNumber) }
        guard id != hoveredWindowID else { return }
        hoveredWindowID = id
        updateWindowHighlights()
    }

    func updateWindowHighlights() {
        if mode != .multiWindow, windowSelection.windows.isEmpty {
            windowHighlight.entries = []
            windowHighlight.hint = ""
            windowHighlight.hintAnchor = nil
            windowHighlight.isHidden = true
            return
        }
        let orders = Dictionary(uniqueKeysWithValues: windowSelection.windows.enumerated().map {
            ($0.element.id, $0.offset + 1)
        })
        let windows = mode == .multiWindow ? candidateWindows : windowPickCandidates.filter {
            orders[CGWindowID($0.windowNumber)] != nil
        }
        windowHighlight.entries = windows.map { window in
            let id = CGWindowID(window.windowNumber)
            return WindowHighlightView.Entry(
                frame: window.bounds, selected: orders[id] != nil,
                hovered: hoveredWindowID == id, selectionOrder: orders[id]
            )
        }
        let count = windowSelection.windows.count
        windowHighlight.hint = count == 0
            ? "点击窗口加入选择 · 回车合成 · Esc 取消"
            : "已选 \(count) 个窗口 · 回车合成 · Esc 取消"
        windowHighlight.hintAnchor = nil
        windowHighlight.isHidden = false
    }

    func confirmMultiWindow() {
        let invalidations = windowSelection.invalidations
        guard !windowSelection.windows.isEmpty, refreshClickStack(),
              windowSelection.invalidations == invalidations else {
            NSSound.beep()
            return
        }
        onWindowsConfirmed?(windowSelection.windows)
    }

    func dismissSharedPick() -> Bool {
        guard !regionInputEnabled else { return false }
        windowSelection.picks.cancel()
        clearWindowSelection()
        return true
    }

    func clearWindowSelection() {
        // A cancelled Shift search won't replay the move past its preview.
        if hoverPoint != lastPointerPoint { clearWindowHover() }
        windowSelection.clear()
        hoveredWindowID = nil
        windowSelectionDidChange()
    }

    func windowSelectionDidChange() {
        if !regionInputEnabled {
            if styleSliderHasFocus { window?.makeFirstResponder(self) }
            if stickerPicker != nil { dismissStickerPicker() }
        }
        updateWindowHighlights()
        layoutSelection()
    }

    // MARK: - Window picking

    /// Normal region capture resolves a single click to a window; OCR / scroll /
    /// recording / beautify / preset opt out so a stray click stays a no-op
    /// instead of silently changing what is being captured.
    var allowsWindowPick: Bool {
        mode == .region && windowPickEnabled && !scrollMode
    }

    /// Pure click-vs-drag rule, so the 4 pt threshold is verifiable without a
    /// window server. A click with no selection behind it and less than `slop`
    /// of travel is a single tap.
    static func isSingleTap(
        from origin: CGPoint,
        to point: CGPoint,
        hadSelection: Bool,
        slop: CGFloat = singleTapSlop
    ) -> Bool {
        guard !hadSelection else { return false }
        return isWindowPickTap(from: origin, to: point, slop: slop)
    }

    /// The click-vs-drag threshold on its own, with no "is there a selection?"
    /// veto.
    ///
    /// iShot's window pick is not conditioned on the overlay being empty: a
    /// click that does not travel still lands on the window under the pointer.
    /// Gating it on `hadSelection` was what made "single click captures the
    /// window" silently do nothing whenever a box was still on screen.
    static func isWindowPickTap(
        from origin: CGPoint,
        to point: CGPoint,
        slop: CGFloat = singleTapSlop
    ) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) < slop
    }

    /// Drop the armed highlight without touching the selection. Used by Esc,
    /// by a click somewhere else, and by the confirmation itself.
    func clearArmedWindowPick() {
        guard armedWindowPick != nil else { return }
        armedWindowPick = nil
        layoutSelection()
    }

    /// Region overlay: one click arms a window, the second click on that same
    /// window captures it.
    ///
    /// `armedAtPress` is the armed window as it was when this click started:
    /// * same window → confirm and report it to the controller;
    /// * anything else (another window, the desktop) → cancel the armed state
    ///   and stay in normal region drawing. It deliberately does **not** arm
    ///   the new window, so "click anywhere twice" can never capture something
    ///   the user did not confirm twice.
    func resolveWindowTap(at point: CGPoint, armedAtPress: WindowPick?) {
        // The recording entry keeps the selected window until the user starts recording.
        if recordingMode, armedAtPress != nil { return }
        let intent = WindowPickQueue.Intent.selection(ObjectIdentifier(self), point)
        // First click: the window under the pointer is already highlighted and
        // already on screen. Promoting that preview is both faster and more
        // honest than measuring another bitmap. Only recheck its identity.
        if let preview = hoveredPick, hoverPoint == point,
           preview.rect.insetBy(dx: -1, dy: -1).contains(point) {
            guard validateWindow(preview.candidate, for: intent) else { return }
            armWindow(preview, at: point)
            return
        }

        pickWindowFresh(at: point, for: intent) { [weak self] target in
            self?.armWindow(target, at: point)
        }
    }

    // A recycled ID invalidates an earlier selection as well as the current
    // press. Its release, second click or queued Return must not select the
    // replacement or confirm a partial set without another explicit action.
    func discardChangedWindow(_ outcome: WindowPickOutcome, for intent: WindowPickQueue.Intent) -> Bool {
        guard let number = outcome.changedWindowNumber else { return false }
        invalidateWindow(number, for: intent)
        return true
    }

    // A bitmap or preview can outlive its window. Keep the original click's
    // target and z-order, but never hand off a moved, closed or recycled ID.
    func validateWindow(_ candidate: WindowCandidate, for intent: WindowPickQueue.Intent) -> Bool {
        guard refreshClickStack(), windowPickCandidates.contains(where: candidate.matchesPlacement) else {
            invalidateWindow(candidate.windowNumber, for: intent)
            return false
        }
        return true
    }

    // Empty content can expose the next window, but losing a marked
    // window during that measurement must never toggle a lower one.
    func validateShift(marked: [WindowCandidate], outcome: WindowPickOutcome) -> Bool {
        let target = outcome.pick?.candidate
        let skipped = Set(outcome.rows.compactMap { row in
            row.reject == .emptyContent || row.reject == .contentElsewhere ? row.windowNumber : nil
        })
        let passed = marked.filter { skipped.contains($0.windowNumber) }
        guard !passed.isEmpty else {
            return target.map { validateWindow($0, for: .shift) } ?? true
        }
        guard refreshClickStack() else {
            windowSelection.invalidatePendingConfirmation()
            suppressMouseUp = true
            clearWindowHover()
            return false
        }
        if let lost = passed.first(where: { !windowPickCandidates.contains(where: $0.matchesPlacement) }) {
            windowSelection.invalidatePendingConfirmation()
            toggleWindow(lost, removedByRefresh: true)
            suppressMouseUp = true
            return false
        }
        if let target, !windowPickCandidates.contains(where: target.matchesPlacement) {
            invalidateWindow(target.windowNumber, for: .shift)
            return false
        }
        return true
    }

    func invalidateWindow(_ number: Int, for intent: WindowPickQueue.Intent) {
        // A stale Shift press consumes its own release and invalidates any
        // queued confirmation, but later Shift presses have their own stacks.
        if intent == .shift { windowSelection.invalidatePendingConfirmation() }
        else { windowSelection.picks.discardBufferedGesture() }
        needsFreshHover = true
        lastWindowRefresh = 0
        pressOrigin = nil
        confirmationTarget = nil
        suppressMouseUp = true
        armedPickAtPress = nil
        clearWindowHover()
        clearArmedWindowPick()
        if let id = CGWindowID(exactly: number) { windowSelection.remove(id) }
    }

    /// Freeze the candidate order and point at click time. A layered window
    /// may need a bitmap before the search can select it or proceed below it.
    func pickWindowFresh(at point: CGPoint, for intent: WindowPickQueue.Intent,
                                 previewing: Bool = false,
                                 completion: @escaping (WindowPick) -> Void) {
        cancelRegionHover()
        let startedAt = CFAbsoluteTimeGetCurrent()
        guard refreshClickStack() else {
            clearWindowHover()
            return
        }
        let afterRefresh = CFAbsoluteTimeGetCurrent()
        let request = windowRequest(at: point)
        windowSelection.picks.resolve(request, for: intent) { [weak self] outcome in
            guard let self, !discardChangedWindow(outcome, for: intent) else { return }
            let afterPick = CFAbsoluteTimeGetCurrent()
            if Self.clickTimingEnabled {
                DebugLog.log(String(
                    format: "timing: refresh %.1f ms, pick %.1f ms, candidates=%d",
                    (afterRefresh - startedAt) * 1000,
                    (afterPick - afterRefresh) * 1000,
                    windowPickCandidates.count
                ))
            }
            for row in outcome.rows {
                DebugLog.log(
                    "window-pick:   #\(row.windowNumber) "
                    + "\(row.ownerName.isEmpty ? "?" : row.ownerName) "
                    + "layer=\(row.layer) "
                    + "bounds=\(NSStringFromRect(row.bounds)) "
                    + "→ \(row.reject?.rawValue ?? "SELECTED")"
                )
            }
            guard let target = outcome.pick else {
                clearWindowHover()
                if !previewing { NSSound.beep() }
                DebugLog.log(
                    "window-pick: no window under \(NSStringFromPoint(point)) "
                    + "(\(windowPickCandidates.count) candidates); overlay stays open"
                )
                return
            }
            // Only an asynchronous search can outlive the stack above.
            // A press preview is checked separately when it is released.
            if !previewing, case .search = request, !validateWindow(target.candidate, for: intent) { return }
            completion(target)
        }
    }

    /// Make `target` the armed window and put its highlighted pixels on screen
    /// in this same event turn.
    func armWindow(_ target: WindowPick, at point: CGPoint) {
        let rect = target.rect.intersection(bounds)
        guard !rect.isEmpty else { return }
        if !recordingMode {
            hoveredPick = nil
            hoverPoint = nil
            armedWindowPick = nil
            toolbarIsRevealed = true
            selectionBorder.setSelection(rect)
            let whole = rect == target.candidate.bounds
            selectedWindowCrop = (selectionBorder.selectionRect, whole ? target.isolatedWindow : nil)
            layoutSelection()
            freezeCrosshair(for: rect, releasedAt: point)
            scanPrivacyIfEnabled()
            return
        }
        let armedAt = CFAbsoluteTimeGetCurrent()
        // Recording is confined to this display, even if the window's centre is on another one.
        // Escape can reveal the preview again. Keep it only for the window we selected.
        if hoveredPick != target { hoveredPick = nil }
        armedWindowPick = WindowPick(candidate: target.candidate, rect: rect, trimmed: target.trimmed)
        hoverPoint = point
        if Self.clickTimingEnabled, let press = pressStartedAt {
            windowHighlight.armedPaintProbe = { paintedAt in
                DebugLog.log(String(
                    format: "timing: armed highlight visible %.1f ms after mouseDown "
                        + "(%.1f ms after mouseUp)",
                    (paintedAt - press) * 1000,
                    (paintedAt - armedAt) * 1000
                ))
            }
        }
        // Selecting a window settles the selection, so the cross stops where the
        // click landed and stays there — exactly what a dragged box does on
        // release. Without this the cross kept following the pointer after the
        // window was chosen, which read as "the selection is not really made".
        //
        // Deliberately does *not* push the rect into `selectionBorder`: a real
        // selection there is what tells the rest of the overlay "the user drew a
        // box", and an armed window is not that — it clears the armed state and
        // the click stops working. The armed rect already drives `committedRect`.
        layoutSelection()
        // After `layoutSelection`, not before: that pass unfreezes a cross with no
        // border selection, and an armed window has none.
        freezeCrosshair(for: rect, releasedAt: point)
        // The hover pixels were already on screen, so this only promotes them
        // to "selected". Painting now (instead of waiting for the next display
        // pass) keeps that promotion inside the click's own frame.
        windowHighlight.displayIfNeeded()
        DebugLog.log(
            "window-pick: armed window \(target.candidate.windowNumber) "
            + "owner=\(target.candidate.ownerName) title=\(target.candidate.windowName) "
            + "layer=\(target.candidate.layer) rect=\(NSStringFromRect(target.rect)); "
            + "second click confirms"
        )
    }

    // Consume the gesture now, even while measuring. Replaying the mouse-up
    // after a newer move would put the pointer back on the old window.
    func endWindowPress(at point: CGPoint) {
        guard let origin = pressOrigin else { return }
        pressOrigin = nil
        guard Self.isSingleTap(from: origin, to: point, hadSelection: false) else {
            windowSelection.picks.cancel()
            confirmationTarget = nil
            requestRegionHover(at: point)
            return
        }
        if windowSelection.picks.intent == confirmationIntent {
            windowSelection.picks.enqueue(from: self) { [weak self] in self?.confirmPressedWindow(at: point) }
        } else {
            confirmPressedWindow(at: point)
        }
    }

    func confirmPressedWindow(at point: CGPoint) {
        defer { confirmationTarget = nil }
        guard let target = confirmationTarget, target.rect.contains(point) else {
            NSSound.beep()
            if let lastPointerPoint { requestRegionHover(at: lastPointerPoint) }
            return
        }
        guard validateWindow(target.candidate, for: confirmationIntent) else { return }
        deliverWindow(target)
    }

    /// Resolve the window under `point` and report it **before** the controller
    /// hides the panels. The overlay's own panels are already filtered out by
    /// owner PID, and resolving first keeps the z-order the user clicked on.
    func pickWindowImmediately(at point: CGPoint) {
        pressOrigin = nil
        pickWindowFresh(at: point, for: confirmationIntent) { [weak self] target in
            self?.deliverWindow(target)
        }
    }

    func deliverWindow(_ target: WindowPick) {
        // On successful delivery no panel should start another hover.
        windowSelection.picks.cancel()
        DebugLog.log(
            "window-pick: single tap → window \(target.candidate.windowNumber) "
            + "owner=\(target.candidate.ownerName) "
            + "title=\(target.candidate.windowName) "
            + "layer=\(target.candidate.layer) "
            + "rect=\(NSStringFromRect(target.rect)) trimmed=\(target.trimmed)"
        )
        if let window = target.isolatedWindow {
            onWindowPicked?(window, target.rect)
        } else {
            // Reuse region delivery for the pre-activation desktop snapshot
            // and its panel-excluding fallback if the snapshot was unavailable.
            onConfirm?(target.rect.intersection(bounds), [], .copyClosing)
        }
    }

}
