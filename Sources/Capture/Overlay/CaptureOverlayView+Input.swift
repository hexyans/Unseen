import AppKit

extension CaptureOverlayView {
    // MARK: - Mouse

    /// Synthetic events in the self test run on a view with no window, where
    /// window-space conversion is meaningless. In production this is always
    /// the window-space conversion.
    func localPoint(for event: NSEvent) -> CGPoint {
        if window == nil { return event.locationInWindow }
        return convert(event.locationInWindow, from: nil)
    }

    struct ShiftPress {
        var request: WindowPickQueue.Request?
        var eligible: [WindowCandidate] = []
        var underPointer: [WindowCandidate] = []
        var removedMarker: WindowCandidate?
    }

    func shiftPress(at point: CGPoint) -> ShiftPress {
        // Hover may reuse its stack, but even a very recent list can have the
        // wrong frontmost window at the instant of this Shift press.
        let marked = windowSelection.windows
        let previous = windowPickCandidates
        guard refreshClickStack() else { return ShiftPress() }
        let current = windowPickCandidates.filter { $0.bounds.contains(point) }
        var stop: Int?
        var marker: WindowCandidate?
        if marked.count != windowSelection.windows.count {
            let remaining = Set(windowSelection.windows.map { Int($0.id) })
            let global = CGPoint(x: point.x + screenFrame.minX, y: point.y + screenFrame.minY)
            let removed = Set(marked.filter { $0.frame.contains(global) }.map { Int($0.id) })
                .subtracting(remaining)
            let missing = removed.subtracting(current.map(\.windowNumber))
            if !missing.isEmpty {
                // A closed or displaced mark has no position in the new
                // stack. Only windows known to have been in front of that
                // mark may still receive this press.
                guard let index = previous.firstIndex(where: {
                    $0.bounds.contains(point) && missing.contains($0.windowNumber)
                }) else { return ShiftPress() }
                marker = previous[index]
                var above = [Int: WindowCandidate]()
                for window in previous[..<index] where window.bounds.contains(point) {
                    above[window.windowNumber] = window
                }
                stop = current.first { candidate in
                    above[candidate.windowNumber]?.matchesPlacement(of: candidate) != true
                }?.windowNumber
            }
            // Keep the earlier boundary if several marks changed together.
            if let changed = current.prefix(while: { $0.windowNumber != stop }).first(where: {
                removed.contains($0.windowNumber)
            }) {
                marker = changed
                stop = changed.windowNumber
            }
        }
        return ShiftPress(request: windowRequest(at: point, stoppingBefore: stop), eligible: candidateWindows,
                          underPointer: current, removedMarker: marker)
    }

    // Key equivalents and clicks on child controls can bypass the event queue.
    var regionInputEnabled: Bool {
        windowSelection.windows.isEmpty && windowSelection.picks.intent != .shift
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // During a delayed pick the previous panel can still show its controls.
        if hit != nil, selectionBorder.hasSelection, !regionInputEnabled { return self }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        guard privacyReview == nil || !regionInputEnabled, !isRecordingLive else { return }
        interruptToolbarControlTap()
        let picks = windowSelection.picks
        let point = localPoint(for: event)
        // Even a queued press owns the live pointer immediately. Replaying
        // it later must not pull the guides back from a newer drag or exit.
        trackPointer(at: point)
        if picks.intent != nil { picks.forgetPointer(in: self) }
        // Restore a covered crop before a later gesture may edit it.
        if selectionBorder.hasSelection, !event.modifierFlags.contains(.shift), dismissSharedPick() {
            suppressMouseUp = true
            return
        }
        if picks.intent == .shift, event.modifierFlags.contains(.shift) {
            // Freeze the stack now. Only the order of the toggles depends on
            // the first result, not which window was under this press.
            let shift = shiftPress(at: point)
            picks.enqueue(from: self) { [weak self] in self?.beginPress(event, at: point, shift: shift) }
            return
        }
        if case let .selection(panel, origin) = picks.intent, panel == ObjectIdentifier(self),
           event.clickCount >= 2, Self.isWindowPickTap(from: origin, to: point) {
            // The first click owns the search. If it misses, the second
            // press can still draw a box, but cannot pick a new arrival.
            picks.enqueue(from: self) { [weak self] in self?.beginPress(event, at: point, allowWindowTap: false) }
            return
        }
        // A new plain gesture supersedes any unresolved click, even on another panel.
        if picks.intent != nil { picks.cancel() }
        beginPress(event, at: point)
    }

    func beginPress(_ event: NSEvent, at point: CGPoint, shift: ShiftPress? = nil, allowWindowTap: Bool = true) {
        let sharedShift = shift != nil || (!windowSelection.windows.isEmpty && event.modifierFlags.contains(.shift))
        guard privacyReview == nil || sharedShift, !isRecordingLive else { return }
        suppressMouseUp = false
        cancelRegionHover()

        // An empty canvas can still pick the window under a plain click.
        if mode == .region, windowPickEnabled, !windowSelection.windows.isEmpty, !sharedShift {
            clearWindowSelection()
        }

        // A visible size chip handles a plain click before region gestures
        // can start a new selection or arm the window behind it.
        if !sharedShift, !indicator.isHidden, indicator.frame.contains(point) {
            if sizeEditActive {
                // Click inside the editor's padding: keep editing, no new box.
                indicator.focusField(indicator.activeField)
            } else {
                beginSizeEditing()
            }
            sizeEditConsumedClick = true
            return
        }
        if sizeEditActive, !sharedShift {
            // Lost focus (clicked anywhere else): commit, and consume the click
            // so the new size is not immediately destroyed by a new box.
            commitSizeEdit()
            sizeEditConsumedClick = true
            return
        }

        window?.makeFirstResponder(self)
        // A missing mouse-up (app switch, panel teardown) must not swallow the
        // next gesture's mouse-up forever.
        sizeEditConsumedClick = false
        pressStartedAt = Self.clickTimingEnabled ? CFAbsoluteTimeGetCurrent() : nil

        // The pre-click window preview stays on screen through the press.
        //
        // This is the whole "click once and the window pops in late" fix: the
        // overlay used to drop the hovered window's punched-out highlight on
        // mouse-down and only rebuild it on mouse-up, so a normal 100–150 ms
        // press read as a black flash followed by the selection appearing.
        // Nothing is lost by keeping it: `mouseDragged` drops the preview the
        // moment the gesture becomes a rectangle, and mouse-up still decides
        // click-versus-drag from the press origin and `armedPickAtPress`.
        armedPickAtPress = armedWindowPick

        if windowConfirmationOnly {
            pressOrigin = point
            confirmationTarget = nil
            // One search drives both the pressed preview and its release.
            pickWindowFresh(at: point, for: confirmationIntent, previewing: true) { [weak self] target in
                guard let self else { return }
                confirmationTarget = target
                if pressOrigin != nil { updateRegionHover(target, at: point) }
            }
            return
        }

        // iShot: hold Shift and click windows to build a multi-window set.
        // This branch must land before every region drag branch.
        if allowWindowTap, allowsWindowPick, !recordingMode,
           event.modifierFlags.contains(.shift),
           !selectionBorder.hasSelection || sharedShift {
            let press = shift ?? shiftPress(at: point)
            guard let request = press.request else {
                windowSelection.invalidatePendingConfirmation()
                suppressMouseUp = true
                clearWindowHover()
                return
            }
            let delayed = switch request {
            case .ready: shift != nil
            case .search: true
            }
            // Keep the press-time order, but protect the marks left by
            // earlier queued toggles before this search can suspend.
            let selected = Set(windowSelection.windows.map { Int($0.id) })
            let marked = press.underPointer.filter { selected.contains($0.windowNumber) }
            windowSelection.picks.resolve(request, for: .shift) { [weak self] outcome in
                guard let self, !discardChangedWindow(outcome, for: .shift) else { return }
                let target = outcome.pick?.candidate
                // The press may have waited behind another display's pick.
                guard !delayed || validateShift(marked: marked, outcome: outcome) else { return }
                if let target, press.eligible.contains(where: { $0.windowNumber == target.windowNumber }) {
                    toggleWindow(target)
                } else if target == nil, let marker = press.removedMarker {
                    // The refresh already removed this mark. Never measure
                    // its replacement or let an empty bitmap hit a lower ID.
                    windowSelection.invalidatePendingConfirmation()
                    toggleWindow(marker, removedByRefresh: true)
                    suppressMouseUp = true
                    return
                }
                // An empty Shift-drag may start a crop only on a free canvas.
                // A previous crop on another display still belongs to the user.
                suppressMouseUp = target != nil || !windowSelection.windows.isEmpty || selectionBorder.hasSelection
                if !suppressMouseUp {
                    clearWindowHover()
                    continueMouseDown(at: point, event: event, allowWindowTap: false)
                }
            }
            // Let the focused panel release its slider before a queued Return.
            // A synchronous hit already notified every panel through toggle.
            if windowSelection.picks.intent == .shift, windowSelection.windows.isEmpty {
                windowSelection.onChange?()
            }
            return
        }
        continueMouseDown(at: point, event: event, allowWindowTap: allowWindowTap)
    }

    func continueMouseDown(at point: CGPoint, event: NSEvent, allowWindowTap: Bool = true) {
        // A click outside the field ends the current text entry first; the
        // click then continues as whatever the new tool wants to do.
        if let field = textInputField, !field.frame.contains(point) {
            commitTextInput()
        }

        if mode == .multiWindow {
            if let hit = candidateWindow(at: point) {
                toggleWindow(hit)
            } else {
                // A click on empty desktop clears the set rather than
                // cancelling outright; Esc/right-click still exits.
                windowSelection.clear()
                updateWindowHighlights()
            }
            return
        }

        // Double-click inside a valid selection is the "copy now" shortcut.
        // Only with the move tool: with a drawing tool a double-click should
        // paint, not confirm a capture the user did not ask for.
        if event.clickCount >= 2, currentTool == .move {
            let rect = selectionBorder.selectionRect
            // A quick second press on the border can start another adjustment.
            if rect.contains(point), selectionBorder.handle(at: point) == nil {
                if isScrollActive {
                    onScrollConfirm?()
                } else {
                    onConfirm?(rect, annotationsForExport, recordingMode ? .record : .copyClosing)
                }
                return
            }
        }

        // Text and note wait for a click inside the selection and open an
        // inline field instead of starting a stroke.
        if currentTool.isTextTool, canBeginText(at: point) {
            beginTextInput(at: point)
            return
        }

        // Counter stamps the next number immediately; sticker asks for an emoji
        // first. Both are single-click placements, never drags.
        if canPlaceClickTool(at: point) {
            if currentTool == .counter {
                placeCounter(at: point)
            } else {
                presentStickerPicker(at: point)
            }
            return
        }

        // Drawing tools paint only *inside* the selection and away from the
        // handles. A handle hit still resizes, and a drag outside still starts
        // a new box — the P0 state machine keeps those branches untouched.
        if canPaint(at: point) {
            beginStroke(at: point)
            return
        }

        guard !isEditingLongImage else { return }

        // Remembered only for the box-creating path; handle/move/paint
        // branches above return before this and must not arm window picking.
        pressOrigin = point
        draggedSelection = false
        pickOnRelease = allowWindowTap && !selectionBorder.hasSelection
        pressSelectionRect = selectionBorder.selectionRect
        // A drag is a new gesture: the cross goes back to following the pointer
        // (it freezes again on release).
        unfreezeCrosshair()
        selectionBorder.beginInteraction(at: point, screenBounds: bounds)
        selectionSnapping = nil
        layoutSelection()
    }

    // A stalled search overflowed the input queue. Discard the entire
    // gesture, including any earlier picks that a new Return could submit.
    func cancelBufferedGesture() {
        pressOrigin = nil
        pickOnRelease = false
        suppressMouseUp = true
        confirmationTarget = nil
        armedPickAtPress = nil
        clearWindowHover()
        clearWindowSelection()
    }

    func trackPointer(at point: CGPoint) {
        lastPointerPoint = point
        updateLoupe(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard mode == .region, !isRecordingLive, !windowConfirmationOnly else { return }
        let point = localPoint(for: event)
        let modifiers = event.modifierFlags
        if windowSelection.picks.intent != nil {
            trackPointer(at: point)
            windowSelection.picks.enqueue(from: self, drag: true) { [weak self] in
                self?.continueDrag(at: point, modifiers: modifiers, buffered: true)
            }
            return
        }
        continueDrag(at: point, modifiers: modifiers)
    }

    func continueDrag(at point: CGPoint, modifiers: NSEvent.ModifierFlags, buffered: Bool = false) {
        guard !suppressMouseUp else {
            // A rejected press can consume its gesture while the button
            // is still down. The transparent cursor still needs live input.
            if !buffered { trackPointer(at: point) }
            return
        }
        // The chip's editor swallows the gesture that opened it.
        if sizeEditActive || sizeEditConsumedClick { return }

        // A paint stroke must not disturb the box that defines it. In the
        // armed-window state that box *is* `armedWindowPick`, so the drop below
        // (which a box-creating drag needs) used to run first: it cleared the
        // only source of `committedRect`, every later tick bailed out of
        // `continueStroke`, and the whole stroke was discarded on mouse-up.
        // Painting therefore wins over the drop.
        if isPainting {
            if !buffered { trackPointer(at: point) }
            continueStroke(to: point)
            return
        }

        // The press turned into a rectangle: from here on it is not a window
        // pick, so the preview mouse-down deliberately kept must go before the
        // box starts previewing. Dropping it here (rather than on mouse-down)
        // is what lets a click keep the window highlighted for its whole press.
        if hoveredPick != nil || armedWindowPick != nil {
            hoveredPick = nil
            hoverPoint = nil
            armedWindowPick = nil
        }

        var selectionPoint = point
        if selectionBorder.isCreatingSelection, let origin = pressOrigin {
            if max(abs(point.x - origin.x), abs(point.y - origin.y)) >= selectionBorder.pixelSide {
                draggedSelection = true
            }
            if !draggedSelection {
                if !buffered { trackPointer(at: point) }
                return
            }
            selectionPoint = creationEndpoint(from: origin, to: point, modifiers: modifiers)
        }

        selectionBorder.continueInteraction(to: selectionPoint)
        // Option hysteresis depends on every sample. Only the last one
        // before a different input needs to lay out the crop and controls.
        if buffered {
            if windowSelection.picks.nextIsDrag(from: self) { return }
        } else {
            lastPointerPoint = point
        }
        layoutSelection()
    }

    func creationEndpoint(from origin: CGPoint, to point: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGPoint {
        var corner = point
        if modifiers.contains(.option) {
            if selectionSnapping == nil {
                if windowPickEnabled, !usesInjectedWindowCandidates, lastWindowRefresh == 0 {
                    refreshCandidateWindows()
                }
                let targets = candidateWindows.map { $0.bounds.intersection(bounds) }
                selectionSnapping = SelectionSnapping(targets: targets + [bounds])
            }
            corner = selectionSnapping?.snap(point, from: origin) ?? point
        } else {
            // Re-pressing Option must acquire an edge anew.
            selectionSnapping = nil
        }
        guard let lockedAspect else { return corner }
        return AspectLock.adjust(anchor: origin, point: corner, ratio: lockedAspect)
    }

    override func mouseUp(with event: NSEvent) {
        guard mode == .region, !isRecordingLive else { return }
        if windowConfirmationOnly, pressOrigin == nil { return }
        let point = localPoint(for: event)
        let modifiers = event.modifierFlags
        if !windowConfirmationOnly, windowSelection.picks.intent != nil {
            trackPointer(at: point)
            windowSelection.picks.enqueue(from: self) { [weak self] in
                self?.finishPress(at: point, modifiers: modifiers, buffered: true)
            }
            return
        }
        finishPress(at: point, modifiers: modifiers)
    }

    func finishPress(at point: CGPoint, modifiers: NSEvent.ModifierFlags, buffered: Bool = false) {
        // Every exit leaves the loupe agreeing with the crosshair state: a
        // committed box hides it, a cancelled one brings it back.
        defer { updateLoupe(at: lastPointerPoint) }
        // The click that opened / committed / dismissed the size editor never
        // reaches the capture gestures.
        if sizeEditConsumedClick {
            sizeEditConsumedClick = false
            return
        }
        if sizeEditActive { return }
        if !buffered { lastPointerPoint = point }
        if suppressMouseUp {
            suppressMouseUp = false
            return
        }

        if windowConfirmationOnly {
            endWindowPress(at: point)
            return
        }

        if isPainting {
            finishStroke(at: point)
            return
        }

        guard !isEditingLongImage else { return }

        // A handle press releases the guides even if the edge never moves.
        let wasCreating = selectionBorder.isCreatingSelection
        let wasResizing = selectionBorder.activeHandle != nil
        // Whether a committed box existed when the mouse went down. A click
        // outside it is a *cancel*, not a window pick: the pointer happens to
        // be over some window, but the user's last act was dismissing their
        // selection.
        let canPick = pickOnRelease
        let origin = pressOrigin
        pressOrigin = nil
        pickOnRelease = false
        var interactionPoint = point
        let tapped = !draggedSelection && origin.map { Self.isWindowPickTap(from: $0, to: point) } == true
        if wasCreating, let origin {
            interactionPoint = tapped ? origin : creationEndpoint(from: origin, to: point, modifiers: modifiers)
        }
        selectionSnapping = nil
        selectionBorder.endInteraction(at: interactionPoint)
        layoutSelection()

        // The selection is settled: the cross stops at the corner it was released
        // on and stays there until the user starts another gesture, draws a new
        // box, or the session ends. Reaching for the toolbar does *not* release
        // it: pinning means pinned, and a click on the toolbar never needs the
        // cross to follow the pointer.
        if selectionBorder.hasSelection,
           wasCreating || wasResizing || selectionBorder.selectionRect != pressSelectionRect {
            freezeCrosshair(
                for: selectionBorder.selectionRect,
                releasedAt: interactionPoint
            )
        }

        // Preserve window picking on a click while allowing a deliberate
        // one-pixel region drag over that same window.
        if allowsWindowPick, wasCreating, canPick, tapped {
            if Self.clickTimingEnabled, let press = pressStartedAt {
                DebugLog.log(String(
                    format: "timing: mouseUp %.1f ms after mouseDown (press duration)",
                    (CFAbsoluteTimeGetCurrent() - press) * 1000
                ))
            }
            selectionBorder.clearSelection()
            layoutSelection()
            resolveWindowTap(at: point, armedAtPress: armedPickAtPress)
            armedPickAtPress = nil
            return
        }
        // Any other mouse-up ends the "second click?" question.
        armedPickAtPress = nil

        // OCR mode: the user just drew a box, so recognise it now instead of
        // making them hunt for the toolbar button. A click that collapsed the
        // box leaves `selectionIsValid` false and is ignored.
        if autoConfirmOnSelectionEnd, wasCreating, selectionIsValid {
            if scrollMode {
                // The whole point of the scrolling interface: the region
                // overlay (veil, border, handles, size chip, full toolbar)
                // stays on screen; only the pod is added.
                beginScrollSession()
            }
            if let onSelectionDrawn {
                onSelectionDrawn(selectionBorder.selectionRect, annotationsForExport)
            } else {
                onConfirm?(selectionBorder.selectionRect, annotationsForExport, .ocr)
            }
        } else if isScrollActive {
            // A moved/resized selection is only settled at mouse-up.
            scheduleScrollRegionCommit(selectionBorder.selectionRect)
        } else if wasCreating, selectionIsValid {
            scanPrivacyIfEnabled()
        }
    }

    // MARK: - Painting

    var selectionIsValid: Bool {
        guard let rect = committedRect else { return false }
        return !rect.isEmpty
    }

    func canPaint(at point: CGPoint) -> Bool {
        guard !isScrollActive || isEditingLongImage else { return false }
        guard currentTool.isDrawingTool, let rect = committedRect else { return false }
        // Handles win over painting even when a drawing tool is active.
        guard selectionBorder.handle(at: point) == nil else { return false }
        return rect.contains(point)
    }

    func beginStroke(at point: CGPoint) {
        guard let rect = committedRect else { return }
        let normalized = AnnotationCanvasView.normalized(point, in: rect)
        var annotation = Annotation(
            tool: currentTool,
            points: [normalized, normalized],
            style: style(for: currentTool)
        )
        if currentTool.isFreehand {
            annotation.points = [normalized]
        }
        activeStroke = annotation
        isPainting = true
        annotationCanvas.draft = annotation
    }

    func continueStroke(to point: CGPoint) {
        guard isPainting, var stroke = activeStroke, let rect = committedRect else { return }
        let normalized = AnnotationCanvasView.normalized(point, in: rect)

        if stroke.isFreehand {
            // One point per pixel of travel keeps the polyline light without
            // visibly flattening the curve.
            let previous = AnnotationCanvasView.viewPoint(
                stroke.points[stroke.points.count - 1],
                in: rect
            )
            let current = AnnotationCanvasView.viewPoint(normalized, in: rect)
            guard hypot(current.x - previous.x, current.y - previous.y) >= 1 else { return }
            stroke.points.append(normalized)
        } else {
            stroke.points = [stroke.points[0], normalized]
        }

        activeStroke = stroke
        annotationCanvas.draft = stroke
    }

    func finishStroke(at point: CGPoint) {
        defer {
            isPainting = false
            activeStroke = nil
            annotationCanvas.draft = nil
        }
        guard var stroke = activeStroke, let rect = committedRect else { return }

        let normalized = AnnotationCanvasView.normalized(point, in: rect)
        if stroke.isFreehand {
            let previous = AnnotationCanvasView.viewPoint(
                stroke.points[stroke.points.count - 1],
                in: rect
            )
            let current = AnnotationCanvasView.viewPoint(normalized, in: rect)
            if hypot(current.x - previous.x, current.y - previous.y) >= 1 {
                stroke.points.append(normalized)
            }
        } else {
            stroke.points = [stroke.points[0], normalized]
        }

        // A click with no drag must not leave a dot behind.
        guard stroke.hasMinimumGeometry(in: rect.size) else { return }
        annotationStore.add(stroke.mappingY(offset: reviewPageOffset))
    }


    override func mouseMoved(with event: NSEvent) {
        guard privacyReview == nil else { return }
        guard !isRecordingLive else { return }
        // A coalesced move may already be behind the native cursor when
        // AppKit delivers it. Only hover samples the latest position; clicks
        // and drags retain the event coordinates that define the gesture.
        let point: CGPoint
        if !rendersOffscreen, let window, event.window === window {
            point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        } else {
            point = localPoint(for: event)
        }
        // A live scrolling session is click-through, so the only `mouseMoved`
        // that can arrive is a trip across the toolbar's interactive hot zone.
        // The pointer is then on the chrome, not on the page: neither the
        // crosshair readout nor the loupe has anything to say about it. This is
        // the key that opens the toolbar, not a selection gesture.
        if scrollPointerIsOverToolbar {
            lastPointerPoint = point
            return
        }
        // A frozen cross never moves again on `mouseMoved` — not through the
        // canvas, and not when the pointer reaches the toolbar or the size
        // chip. Those are clickable either way; unfreezing for them was the bug.
        // Only a new gesture (drag / handle / new box) or a cleared selection
        // unfreezes it.
        trackPointer(at: point)
        if windowSelection.picks.intent != nil {
            windowSelection.picks.track(self, at: point, recording: recordingMode)
            return
        }
        updateWindowHover(at: point)
    }

    // Only the final pointer position can start a hover. Earlier motion
    // matters solely for dismissing a recording target before a queued key.
    func checkRecordingArm(along motion: WindowPickQueue.RecordingMotion) {
        guard let armed = armedWindowPick, !sizeEditActive else { return }
        let stayedInside = motion.allSatisfy { point, maximum in
            isInsideArmedRegion(point, through: maximum, armed: armed)
        }
        if !stayedInside {
            clearArmedWindowPick()
        } else if let point = motion.latest, point == lastPointerPoint {
            updateWindowHintAnchor(at: point)
        }
    }

    func restorePointerAfterPick(at point: CGPoint?) {
        guard !selectionBorder.hasSelection, windowSelection.windows.isEmpty, armedWindowPick == nil,
              !windowConfirmationOnly || pressOrigin == nil,
              privacyReview == nil, !isRecordingLive, !isScrollActive else { return }
        lastPointerPoint = point
        updateLoupe(at: point)
        if let point { updateWindowHover(at: point) }
        else { clearWindowHover() }
    }

    func updateWindowHover(at point: CGPoint) {
        // While the size editor is open the pointer cannot re-arm / dismiss a
        // window or repaint the hover highlight underneath it.
        if sizeEditActive { return }
        if mode == .multiWindow {
            if !usesInjectedWindowCandidates { refreshCandidateWindowsIfStale() }
            updateMultiWindowHover(at: point)
            return
        }

        // While a window is armed the highlight belongs to it; the pointer only
        // moves the hint capsule, it does not re-pick a window under the cursor.
        // Leaving the committed window (and its toolbar) drops the arm, which
        // brings the crosshair back — the arm only lives where the user can see
        // and click it.
        if let armed = armedWindowPick {
            if isInsideArmedRegion(point, armed: armed) {
                updateWindowHintAnchor(at: point)
                return
            }
            clearArmedWindowPick()
        }

        guard mode == .region,
              windowPickEnabled,
              !selectionBorder.hasSelection,
              textInputField == nil,
              stickerPicker == nil else {
            clearWindowHover()
            return
        }

        requestRegionHover(at: point)
    }

    func requestRegionHover(at point: CGPoint) {
        guard windowSelection.picks.intent == nil, windowSelection.windows.isEmpty else { return }
        if !usesInjectedHoverPicker && usesSyntheticStack {
            updateRegionHover(syntheticPick(at: point).pick, at: point)
            return
        }
        pendingHoverPoint = point
        guard hoverTask == nil else { return }
        hoverTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            var refresh = needsFreshHover
            while let point = pendingHoverPoint {
                pendingHoverPoint = nil
                let primaryHeight = rendersOffscreen ? screenFrame.maxY : (NSScreen.screens.first?.frame.maxY ?? 0)
                let ownWindows = rendersOffscreen ? Set<Int>() : OwnWindowCapture.capturableWindowNumbers
                let result = await hoverPicker.pick(at: point, screenFrame: screenFrame,
                                                    primaryHeight: primaryHeight, ownWindows: ownWindows,
                                                    refreshing: refresh, minimumReadAt: lastWindowRefresh)
                guard !Task.isCancelled else { return }
                guard windowSelection.picks.intent == nil,
                      !selectionBorder.hasSelection, windowSelection.windows.isEmpty, armedWindowPick == nil,
                      !isScrollActive, !isRecordingLive else { break }
                if let result {
                    if result.readAt < lastWindowRefresh {
                        if !refresh {
                            refresh = true
                            pendingHoverPoint = pendingHoverPoint ?? point
                        }
                        continue
                    }
                    needsFreshHover = false
                    refresh = false
                    if result.readAt > lastWindowRefresh { applyWindowStack(result.stack, readAt: result.readAt) }
                }
                // Input may have moved during WindowServer I/O. Discard its
                // stale highlight and consume only the newest pending point.
                if pendingHoverPoint == nil { updateRegionHover(result?.target, at: point) }
            }
            hoverTask = nil
        }
    }

    func cancelRegionHover() {
        hoverTask?.cancel()
        hoverTask = nil
        pendingHoverPoint = nil
    }

    func updateWindowHintAnchor(at point: CGPoint) {
        guard hoverPoint != point else { return }
        hoverPoint = point
        windowHighlight.hintAnchor = point
    }

    func updateRegionHover(_ target: WindowPick?, at point: CGPoint) {
        guard target != hoveredPick else {
            updateWindowHintAnchor(at: point)
            return
        }
        hoveredPick = target
        hoverPoint = point
        layoutSelection()
    }

    override func mouseExited(with event: NSEvent) {
        cancelRegionHover()
        guard mode == .region else { return }
        // Only a held press is lost on exit. A release or Return already
        // consumed its origin and must finish even after crossing displays.
        if windowConfirmationOnly, pressOrigin != nil {
            pressOrigin = nil
            confirmationTarget = nil
            hoverPoint = nil
            if windowSelection.picks.intent == confirmationIntent { windowSelection.picks.cancel() }
        }
        if windowSelection.picks.intent != nil {
            windowSelection.picks.track(self, at: nil)
        }
        lastPointerPoint = nil
        updateLoupe(at: nil)
        clearWindowHover()
    }

    /// iShot: the scroll wheel adjusts the highlighter's opacity.
    override func scrollWheel(with event: NSEvent) {
        if event.momentumPhase.isEmpty { interruptToolbarControlTap() }
        // Whether the wheel reaches the overlay at all is the whole question
        // behind "长截图滑不动", so arrival is traced before any policy runs.
        DebugLog.log(
            "scroll: wheel@overlay appActive=\(NSApp.isActive) "
                + "key=\(window?.isKeyWindow == true) session=\(isScrollActive) "
                + "phase=\(scrollPhase) delta=\(event.scrollingDeltaY)"
        )
        // The wheel reached the *chrome*: the pointer is on the toolbar's hot
        // zone, which is the one part of the overlay that is interactive while
        // the session runs click-through. The page underneath is not what the
        // user is aiming at, and re-asserting transparency from here would only
        // take the toolbar away from under the pointer. Swallow it.
        if isScrollActive, scrollPhase != .finished, scrollPointerIsOverToolbar {
            DebugLog.log(
                "scroll: wheel over the toolbar consumed "
                    + "delta=\(event.scrollingDeltaY)"
            )
            return
        }
        // While the session is live the overlay is click-through, so the page
        // receives the user's own wheel directly and this branch is dead code
        // in practice. It stays as a repair: the session re-asserts
        // transparency rather than re-posting (a re-post lands on this same
        // window and turns one scroll into an endless one).
        if isScrollActive, scrollPhase != .finished, let onScrollWheel {
            DebugLog.log(
                "scroll: overlay wheel delta=\(event.scrollingDeltaY) "
                    + "precise=\(event.hasPreciseScrollingDeltas) "
                    + "cg=\(event.cgEvent == nil ? "nil" : "yes")"
            )
            onScrollWheel(event)
            return
        }
        // Finished, and the wheel is back on an interactive overlay: this is
        // exactly the "still won't scroll" state. The user is asking for more
        // page, so resume the session instead of swallowing the wheel and
        // leaving the card frozen with a dead overlay. The gesture's remaining
        // events land on the page (click-through + activation are restored by
        // the resume); this one is consumed here, and deliberately not
        // re-posted — that loop is what the previous fix removed.
        if isEditingLongImage, event.modifierFlags.contains(.option) {
            guard let rect = committedRect, rect.height > 0 else { return }
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)
            showScrollDocument(from: reviewTopRow - Int((delta * CGFloat(reviewViewportRows) / rect.height).rounded()))
            return
        }
        if isEditingLongImage, currentTool != .highlighter, scrollPod.isResumable,
           event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) > 0 {
            DebugLog.log("scroll: wheel after finish → resume instead of swallowing")
            onScrollResume?()
            return
        }
        guard mode == .region, regionInputEnabled,
              currentTool == .highlighter,
              selectionBorder.hasSelection else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY
            : event.scrollingDeltaY * 3
        var style = style(for: .highlighter)
        style.opacity = min(max(AnnotationStyle.opacityRange.lowerBound, style.opacity + delta * 0.02),
                            AnnotationStyle.opacityRange.upperBound)
        setStyle(style, for: .highlighter)
        DebugLog.log(
            "highlighter: opacity=\(Int((style.opacity * 100).rounded()))%"
        )
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !isRecordingLive else { return }
        if dismissSharedPick() { return }
        windowSelection.picks.cancel()
        // iShot exits on right-click; drop the editor (and its key monitor)
        // first so teardown cannot leave one behind.
        cancelSizeEdit()
        requestCancel("right click")
    }

    var canvasCursor: NSCursor {
        switch pointerCursorMode {
        case .overlay: Self.transparentCursor
        case .crosshair: .crosshair
        case .arrow: .arrow
        case .iBeam: .iBeam
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: canvasCursor)
    }

    override func cursorUpdate(with event: NSEvent) {
        guard !rendersOffscreen, let window, window.isVisible, !window.ignoresMouseEvents,
              event.window === window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(point) else { return }
        lastPointerPoint = point
        canvasCursor.set()
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        // The panel on another display may not be key. AppKit delivers cursor
        // updates in an active app, but suppresses them for an activeAlways area.
        let cursorArea = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInActiveApp, .inVisibleRect],
                                        owner: self, userInfo: nil)
        addTrackingArea(cursorArea)
        cursorTrackingArea = cursorArea
    }

    func clearWindowHover() {
        guard hoveredPick != nil else { return }
        hoveredPick = nil
        hoverPoint = nil
        layoutSelection()
    }

    // MARK: - Keyboard

    var awaitingRegionPick: Bool {
        guard !recordingMode, case let .selection(owner, _) = windowSelection.picks.intent else { return false }
        return owner == ObjectIdentifier(self)
    }

    // AppKit needs an immediate answer before it tries the main menu. Match
    // the shortcut now, then apply it in input order only if the click lands.
    func performAfterRegionPick(_ action: @escaping (CaptureOverlayView) -> Void) {
        guard awaitingRegionPick else { action(self); return }
        windowSelection.picks.enqueue(from: self) { [weak self] in
            guard let self, selectionBorder.hasSelection, !selectionBorder.isCreatingSelection,
                  privacyReview == nil, !sizeEditActive, textInputField == nil else { return }
            action(self)
        }
    }

    // The main menu owns ⌘1–4 unless the user assigned one to a tool.
    // Give the focused canvas the first chance to handle custom shortcuts and history.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event !== replayedKey { interruptToolbarControlTap() }
        if event.type == .keyDown, event.modifierFlags.contains(.command),
           window?.firstResponder === self || styleSliderHasFocus,
           selectionBorder.hasSelection || awaitingRegionPick,
           !selectionBorder.isCreatingSelection, handleAnnotationShortcut(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // An editor on another panel can intercept Return or Esc before the
    // key reaches the canvas. Keep the draft until the shared pick ends.
    func handleSharedEditorKey(_ event: NSEvent) -> Bool {
        guard !regionInputEnabled else { return false }
        if event.keyCode == 48 { return !event.modifierFlags.contains(.command) }
        guard [36, 76, 53].contains(event.keyCode) else { return false }
        keyDown(with: event)
        return true
    }

    func handleAnnotationShortcut(_ event: NSEvent) -> Bool {
        guard regionInputEnabled, !windowConfirmationOnly, !recordingMode, !isScrollActive || isEditingLongImage,
              privacyReview == nil, !sizeEditActive, textInputField == nil else { return false }
        if let history = AnnotationHistoryShortcut(event: event) {
            performAfterRegionPick { view in
                switch history {
                case .undo: view.undoAnnotation()
                case .redo: view.redoAnnotation()
                }
            }
            return true
        }
        return handleAnnotationToolShortcut(event)
    }

    override func keyDown(with event: NSEvent) {
        if event !== replayedKey { interruptToolbarControlTap() }
        if event.keyCode == 53, dismissSharedPick() { return }
        if let privacyReview, regionInputEnabled {
            if event.keyCode == 53 { privacyReview.cancel() }
            if event.keyCode == 36 || event.keyCode == 76 { privacyReview.apply() }
            return
        }
        // If Carbon couldn't claim Return, the focused overlay can still
        // request a save. Only the recorder may tear down the live selection.
        if isRecordingLive {
            if GlobalHotKeyCenter.matchesRecordingStop(event) { onRecordingStop?() }
            return
        }
        // Holding Return through a stale result is not a fresh confirmation.
        if event.isARepeat, [36, 76, 49].contains(event.keyCode),
           !regionInputEnabled || textInputField == nil && !sizeEditActive { return }
        if windowConfirmationOnly, let origin = pressOrigin, event.keyCode == 36 || event.keyCode == 76 {
            endWindowPress(at: origin)
            return
        }
        if let intent = windowSelection.picks.intent, event.keyCode != 53, event.keyCode != 3 {
            if case .confirmation = intent { return }
            let invalidations = windowSelection.invalidations
            // A queued key meant for a Shift selection must not fall through
            // to a prior crop if the search misses or removes the last pick.
            let requiresWindow = intent == .shift && selectionBorder.hasSelection
            windowSelection.picks.enqueue(from: self) { [weak self] in
                guard let self, windowSelection.invalidations == invalidations,
                      !requiresWindow || !windowSelection.windows.isEmpty else { return }
                replayedKey = event
                defer { replayedKey = nil }
                keyDown(with: event)
            }
            return
        }
        // While editing, every key belongs to the chip. This is the safety net
        // for hosts where the field editor does not hold first responder: the
        // local monitor handles the same keys in production, and no key may
        // leak into the ratio / nudge / Return-capture branches below.
        if sizeEditActive, regionInputEnabled {
            switch event.keyCode {
            case 53:  // esc
                cancelSizeEdit()
            case 36, 76:  // return / keypad enter
                commitSizeEdit()
            case 48:  // tab
                // Leave ⌘⇄ alone: that is the system app switcher, not field
                // traversal.
                if !event.modifierFlags.contains(.command) {
                    toggleSizeEditField()
                }
            default:
                break
            }
            return
        }

        if isEditingLongImage, textInputField == nil, let image = reviewImage {
            switch event.keyCode {
            case 116:
                showScrollDocument(from: reviewTopRow - reviewViewportRows)
                return
            case 121:
                showScrollDocument(from: reviewTopRow + reviewViewportRows)
                return
            case 115:
                showScrollDocument(from: 0)
                return
            case 119:
                showScrollDocument(from: image.height)
                return
            default: break
            }
        }

        // Escape first closes an open emoji grid; only a second press cancels
        // the capture. The popover is not key while the overlay panel is, so
        // its own Escape handling never runs.
        if event.keyCode == 53, stickerPicker != nil {
            dismissStickerPicker()
            return
        }

        // Bare digits and combinations that did not go through menu dispatch.
        if handleAnnotationShortcut(event) { return }

        if !isScrollActive, !recordingMode, !windowConfirmationOnly, mode == .region,
           regionInputEnabled, textInputField == nil, committedRect != nil,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            switch event.keyCode {
            case 1 where onStartScroll != nil: toolbarAction(.scroll); return
            case 31: toolbarAction(.ocr); return
            case 17: toolbarAction(.pin); return
            case 49: confirmCopy(); return
            case 36, 76: toolbarAction(.save); return
            default: break
            }
        }

        // Digits constrain a new selection. Once it is committed, an unbound
        // tool digit must leave the crop alone; 0 can still release the lock.
        if regionInputEnabled, !windowConfirmationOnly, !isEditingLongImage,
           textInputField == nil,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           let chars = event.charactersIgnoringModifiers,
           chars.count == 1,
           let digit = Int(chars),
           (0...9).contains(digit),
           !selectionBorder.hasSelection || selectionBorder.isCreatingSelection || digit == 0 {
            if digit == 0 {
                lockedAspect = nil
            } else if let ratio = AspectLock.ratio(for: digit) {
                lockedAspect = ratio
                if selectionBorder.hasSelection {
                    selectionBorder.setSelection(
                        AspectLock.fit(selectionBorder.selectionRect, ratio: ratio, within: bounds, pixelSide: selectionBorder.pixelSide)
                    )
                }
            }
            layoutSelection()
            return
        }

        // iShot: F selects the whole screen as the rectangle.
        if event.keyCode == 3, !windowConfirmationOnly, !isEditingLongImage, textInputField == nil,
           !event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.control) {
            guard !selectionBorder.hasSelection else { return }
            windowSelection.picks.cancel()
            windowSelection.clear()
            updateWindowHighlights()
            selectionBorder.setSelection(bounds)
            lockedAspect = nil
            layoutSelection()
            scanPrivacyIfEnabled()
            return
        }

        // iShot: arrow keys nudge the selection one pixel (Shift = ten).
        if [123, 124, 125, 126].contains(event.keyCode),
           regionInputEnabled, selectionBorder.hasSelection,
           textInputField == nil {
            let pixels: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let step = pixels * selectionBorder.pixelSide
            let dx: CGFloat = event.keyCode == 123 ? -step : (event.keyCode == 124 ? step : 0)
            let dy: CGFloat = event.keyCode == 125 ? -step : (event.keyCode == 126 ? step : 0)
            nudgeSelection(dx: dx, dy: dy)
            return
        }

        // The scrolling session's Return/Esc grammar. While the session is
        // click-through these keys reach the page, not us; the controller's
        // temporary global Escape hotkey funnels into the same method.
        if event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, handleScrollKey(event.keyCode) {
            return
        }

        switch event.keyCode {
        case 53:  // esc
            let pendingRecording = recordingMode && windowSelection.picks.canDisarmRecordingPick(in: self)
            windowSelection.picks.cancel()
            if pendingRecording {
                // The first Escape drops this click just like an armed recording window.
                clearWindowHover()
                return
            }
            if armedWindowPick != nil || armedPickAtPress != nil {
                clearArmedWindowPick()
                armedPickAtPress = nil
                return
            }
            requestCancel("escape")
        case 36, 76:  // return / keypad enter
            if windowConfirmationOnly {
                if let point = lastPointerPoint ?? hoverPoint {
                    pickWindowImmediately(at: point)
                } else {
                    NSSound.beep()
                }
            } else if mode == .multiWindow || !windowSelection.windows.isEmpty {
                confirmMultiWindow()
            } else if scrollMode, let rect = committedRect, let onSelectionDrawn {
                beginScrollSession()
                onSelectionDrawn(rect, annotationsForExport)
            } else if recordingMode {
                confirmRecording()
            } else {
                confirmCopy()
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if dismissSharedPick() { return }
        if let privacyReview { privacyReview.cancel(); return }
        guard !isRecordingLive else { return }
        if sizeEditActive {
            cancelSizeEdit()
            return
        }
        requestCancel("cancelOperation")
    }

    @objc func windowResignedKey(_ notification: Notification) {
        resetToolbarControlTap()
    }

    func trackToolbarKey(_ event: NSEvent) {
        toolbarControlTap.keyChanged(event)
    }

    func interruptToolbarControlTap() {
        toolbarControlTap.interrupt()
    }

    func resetToolbarControlTap() {
        toolbarControlTap.reset()
    }

    override func resignFirstResponder() -> Bool {
        resetToolbarControlTap()
        return super.resignFirstResponder()
    }

    /// Commit only on release. A modifier change while Control stays down
    /// (including a second Control key) interrupts the whole gesture.
    override func flagsChanged(with event: NSEvent) {
        guard regionInputEnabled, selectionBorder.hasSelection || awaitingRegionPick,
              !isRecordingLive, privacyReview == nil,
              window?.ignoresMouseEvents != true, !sizeEditActive, textInputField == nil,
              rendersOffscreen || NSEvent.pressedMouseButtons == 0 else {
            interruptToolbarControlTap()
            return
        }
        guard toolbarControlTap.releasedAlone(keyCode: event.keyCode, flags: event.modifierFlags) else { return }
        performAfterRegionPick { $0.toggleToolbar() }
    }

    func toggleToolbar() {
        toolbarSuppressed.toggle()
        if !toolbarSuppressed {
            cancelToolbarReveal()
            toolbarIsRevealed = true
        }
        layoutSelection()
    }

    /// One funnel for the five ways the overlay can be dismissed, so a trace
    /// can tell which one fired.
    func requestCancel(_ reason: String) {
        windowSelection.picks.cancel()
        cancelRegionHover()
        DebugLog.log("overlay: cancel from \(reason)")
        onCancel?()
    }

    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        guard !isEditingLongImage else { return }
        var rect = selectionBorder.selectionRect
        guard !rect.isEmpty else { return }
        let maxX = max(bounds.minX, bounds.maxX - rect.width)
        let maxY = max(bounds.minY, bounds.maxY - rect.height)
        rect.origin.x = min(max(rect.origin.x + dx, bounds.minX), maxX)
        rect.origin.y = min(max(rect.origin.y + dy, bounds.minY), maxY)
        selectionBorder.setSelection(rect)
        layoutSelection()
    }

    /// The editor stays above ordinary alerts. Reuse its click-through hint
    /// without changing the window picker, captured pixels or keyboard focus.
    func setCopyFailureHint(_ message: String?) {
        copyFailureHint?.removeFromSuperview()
        guard let message else { return }
        let hint = WindowHighlightView(frame: bounds)
        hint.autoresizingMask = [.width, .height]
        hint.hint = message
        addSubview(hint, positioned: .above, relativeTo: nil)
        copyFailureHint = hint
        Task { @MainActor [weak hint] in
            try? await Task.sleep(for: .seconds(3))
            hint?.removeFromSuperview()
        }
    }

    func confirmCopy() {
        commitTextInput()
        guard let rect = committedRect, !rect.isEmpty else { return }
        onConfirm?(rect, annotationsForExport, .copyClosing)
    }

    /// Return (or the toolbar's 开始录制) in a recording overlay. The rectangle
    /// is the same one a screenshot would capture; the coordinator turns it
    /// into the stream's source rect.
    func confirmRecording() {
        commitTextInput()
        guard let rect = committedRect, !rect.isEmpty else { return }
        onConfirm?(rect, annotationsForExport, .record)
    }

    func toolbarAction(_ action: CaptureToolbarAction) {
        guard privacyReview == nil else { return }
        dismissStickerPicker()
        if action == .cancel {
            cancelSizeEdit()
            cancelTextInput()
            requestCancel("toolbar cancel")
            return
        }
        // Clicking a toolbar button is "done" for the size editor; commit
        // before the action reads the rectangle.
        if sizeEditActive { commitSizeEdit() }
        guard let rect = committedRect, !rect.isEmpty else { return }

        if action == .scroll {
            guard toolbar.canStartScroll, let onStartScroll else { return }
            commitTextInput()
            scrollMode = true
            selectTool(.move)
            beginScrollSession()
            onStartScroll(rect)
            return
        }

        // "Copy and keep" is the only non-terminal action: it reports the
        // payload and returns, leaving the panel, selection and annotations
        // untouched so the user can keep editing.
        if isScrollActive {
            // A long capture cannot be "copied as pixels" before it has been
            // stitched. Copy-and-keep writes the current stitch and lets the
            // session run; every terminal action finishes first and then
            // delivers the long image through the same pipeline.
            if action.keepsOverlayOpen {
                commitTextInput()
                onScrollCopyCurrent?(annotationsForExport)
            } else {
                commitTextInput()
                onScrollAction?(action)
            }
            return
        }

        if action.keepsOverlayOpen {
            commitTextInput()
            onCopyKeeping?(rect, annotationsForExport)
            return
        }

        commitTextInput()
        onConfirm?(rect, annotationsForExport, action)
    }

}
