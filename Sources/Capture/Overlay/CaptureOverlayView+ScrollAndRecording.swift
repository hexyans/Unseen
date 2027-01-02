import AppKit

extension CaptureOverlayView {
    // MARK: - Live recording UI

    /// Turn this overlay into the recording control surface.
    ///
    /// Nothing about the selector's *look* changes: the veil keeps its hole,
    /// the border keeps its eight handles, the size chip stays where it was and
    /// the crosshair stays exactly where the drag released it. Only the capture
    /// toolbar is swapped out — the coordinator's recording HUD takes its exact
    /// place through `recordingControlFrame`.
    ///
    /// 十字线在录制期间是**冻结**的，和区域截图完全一致: the panels are
    /// click-through for the session, so no `mouseMoved` arrives, and nothing
    /// polls the pointer to fake one. Freezing is a coordinate readout — "this
    /// box starts here" — and it names the same corner for as long as the box
    /// exists.
    ///
    /// A window that was armed becomes the same plain rectangle a drag would
    /// have produced, because a recording is a rectangle no matter how it was
    /// chosen.
    func beginRecordingUI() {
        guard recordingMode, !isRecordingLive else { return }
        windowSelection.picks.cancel()
        cancelRegionHover()
        isRecordingLive = true

        commitTextInput()
        cancelSizeEdit()
        dismissStickerPicker()
        cancelToolbarReveal()
        toolbarIsRevealed = false
        toolbarSuppressed = false

        if !selectionBorder.hasSelection, let armedWindowPick {
            selectionBorder.setSelection(armedWindowPick.rect)
        }
        armedWindowPick = nil
        hoveredPick = nil
        hoverPoint = nil
        windowSelection.clear()
        lockedAspect = nil

        annotationCanvas.isHidden = true
        loupe.isHidden = true
        // Pin the cross *before* `layoutSelection` so every later layout pass
        // re-derives it from `frozenCorner` instead of leaving it tracking.
        pinCrosshairForRecording()
        layoutSelection()
        DebugLog.log(
            "overlay: recording UI selection="
            + "\(NSStringFromRect(selectionBorder.selectionRect)) "
            + "crosshair=\(frozenCrosshairPoint.map(NSStringFromPoint) ?? "nil") "
            + "hud=\(NSStringFromRect(recordingControlFrame))"
        )
    }

    /// Leave the recording state. The controller closes the panels right after,
    /// so this only drops the flag and the HUD anchor.
    func endRecordingUI() {
        guard isRecordingLive else { return }
        isRecordingLive = false
        recordingControlFrame = .zero
    }

    /// 录制开始后把十字线钉在松手时的位置 — exactly what a screenshot's
    /// committed box does (`mouseUp` → `freezeCrosshair`).
    ///
    /// A box the user dragged already froze its cross on release; keeping that
    /// state is the whole fix, because reaching for 开始录制 must not move it
    /// to the toolbar. A box that never went through `mouseUp` (prefilled from
    /// the last capture, or a picked window) has no release point, so it gets
    /// the same rule applied to the last known pointer: pin to the corner of
    /// the committed rectangle nearest that point.
    func pinCrosshairForRecording() {
        let rect = selectionBorder.selectionRect
        guard showCrosshair,
              !windowConfirmationOnly,
              !rect.isEmpty
        else {
            unfreezeCrosshair()
            return
        }
        if crosshair.isFrozen, frozenCorner != nil {
            // Re-derive from the stored corner so the arms sit on *this* rect.
            applyFrozenCrosshair(for: rect)
        } else {
            freezeCrosshair(
                for: rect,
                releasedAt: lastPointerPoint
                    ?? CGPoint(x: rect.maxX, y: rect.maxY)
            )
        }
    }

    /// Keep the selector's chrome — veil, border, handles, size chip — and drop
    /// only the capture toolbar (the HUD is a separate panel over its frame).
    func layoutRecordingChrome(for rect: CGRect) {
        windowHighlight.entries = []
        windowHighlight.hint = ""
        windowHighlight.hintAnchor = nil
        windowHighlight.isHidden = true
        scrollPod.isHidden = true
        scrollWheelButton.isHidden = true
        annotationCanvas.isHidden = true
        annotationCanvas.selectionRect = rect
        crosshair.isHidden = !crosshairWanted

        // Exactly what `layoutCommittedChrome` draws for a screenshot box.
        dimming.selectionRect = rect
        indicator.isHidden = false
        indicator.text = SizeIndicatorView.text(for: rect.size)
        toolbar.frame = toolbar.placement(for: rect, screenBounds: bounds)
        recordingControlFrame = toolbar.frame
        indicator.frame = indicator.placement(
            for: rect,
            screenBounds: bounds,
            avoiding: toolbar.frame
        )

        // The toolbar's contents are the screenshot actions; they make no sense
        // for a video and the panel is click-through anyway. The HUD replaces
        // it at this exact frame.
        toolbar.isHidden = true
        refreshCrosshairExclusions()
        updateLoupe(at: lastPointerPoint)
    }

    // MARK: - Scrolling capture

    /// Enter the scrolling state for the current committed selection. Called by
    /// the view itself when a fresh box finishes, and by the coordinator when
    /// the prefilled selection is scrolled without a redraw (probe).
    ///
    /// Idempotent: drawing a second box while a session is running keeps the
    /// pod up and lets the coordinator restart the stitch for the new region.
    /// The session shrank its region to the rows that scroll (the window's
    /// title/tab/status bars are pinned and would otherwise be stitched in
    /// repeatedly). The border, handles, chip and viewfinder all follow, so what
    /// the user sees is exactly what is being captured.
    func applyTrimmedScrollRegion(_ rect: CGRect) {
        guard isScrollActive, !rect.isEmpty else { return }
        selectionBorder.setSelection(rect)
        lastNotifiedScrollRect = rect
        // Keep the frozen cross on the same corner of the *new* box.
        applyFrozenCrosshair(for: rect)
        layoutSelection()
        DebugLog.log("scroll-ui: selection trimmed to \(NSStringFromRect(rect))")
    }

    func beginScrollSession() {
        guard scrollMode, committedRect != nil else { return }
        windowSelection.picks.cancel()
        cancelRegionHover()
        // The cross only helps while framing. Once the box is settled it is in
        // the way of the thing the user is actually looking at — the page they
        // are about to scroll — so it goes away and stays away.
        unfreezeCrosshair()
        crosshair.isHidden = true
        if !isScrollActive {
            isScrollActive = true
            annotationStore.discardUndonePrivacyMasks()
            needsDisplay = true
            scrollPhase = .empty
            scrollPod.reset()
            scrollPod.isHidden = !scrollPreviewEnabled
            scrollProgressRatio = 0
        }
        // The user just chose the region and needs the full capture toolbar
        // immediately — iShot's 0.5 s wait is for a box that is still settling.
        cancelToolbarReveal()
        toolbarIsRevealed = true
        toolbarSuppressed = false
        lastNotifiedScrollRect = selectionBorder.selectionRect
        layoutSelection()
    }

    // MARK: - Scroll keyboard grammar

    /// Return / Escape for a live scrolling session.
    ///
    /// Shared by `keyDown` (the overlay is key: before the session starts, and
    /// again once the result is finished) and by the controller's temporary
    /// global Escape hotkey (the session is click-through: the page owns the
    /// keyboard). One implementation means both transports end in exactly the
    /// same coordinator cleanup as region / window / full-screen captures.
    ///
    /// * Space copies, Return saves and O recognises text, including during sampling.
    /// * Esc cancels while running; on a finished result it discards — nothing
    ///   has been copied or written yet at that point.
    @discardableResult
    func handleScrollKey(_ keyCode: UInt16) -> Bool {
        guard isScrollActive else { return false }
        if let field = textInputField {
            guard [53, 36, 76].contains(keyCode),
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
            if keyCode == 53 { cancelTextInput() } else { commitTextInput() }
            return true
        }
        switch keyCode {
        case 53: handleScrollEscape()
        case 49: onScrollConfirm?()
        case 36, 76: onScrollAction?(.save)
        case 31: onScrollAction?(.ocr)
        default: return false
        }
        return true
    }

    /// Esc for a scrolling capture, independent of how the key arrived.
    func handleScrollEscape() {
        guard isScrollActive else { return }
        DebugLog.log("scroll: escape in phase \(scrollPhase)")
        if scrollPhase == .finished {
            // The finished result is still only pending: throw it away exactly
            // like Esc on a region shot discards the selection.
            onScrollClose?()
        } else {
            // Running / empty: stop sampling and close through the overlay's
            // ordinary cancel funnel (`onCancel` → coordinator cleanup).
            requestCancel("escape while scrolling")
        }
    }

    /// Feed one stitched frame to the fixed viewfinder.
    func updateScrollPreview(
        preview: ScrollPreviewFrame?,
        phase: ScrollPreviewPod.Phase,
        autoScrolling: Bool
    ) {
        guard isScrollActive else { return }
        let wasFinished = scrollPhase == .finished
        if wasFinished, phase != .finished {
            // The pending text still belongs to the viewport we are leaving.
            endAnnotationInput()
            reviewImage = nil
            annotationCanvas.scrollDocument = nil
            reviewTopRow = 0
            reviewViewportRows = 0
            annotationCanvas.selectionImage = nil
            annotationsChanged()
            selectionBorder.style = .selection
            toolbar.setSizeControlsEnabled(true)
            needsDisplay = true
        }
        scrollPhase = phase
        if wasFinished != (phase == .finished) { layoutSelection() }
        if scrollWheelButton.isDriving != autoScrolling { scrollWheelButton.isDriving = autoScrolling }
        if scrollPreviewEnabled {
            scrollPod.update(preview: preview, phase: phase, autoScrolling: autoScrolling)
        }
        updateScrollProgress(preview)
        if scrollPod.isHidden, scrollPreviewEnabled {
            scrollPod.isHidden = false
            layoutSelection()
        }
    }

    /// Feed the captured-length ratio. It is bookkeeping only: nothing is
    /// drawn on the selection for it. Kept separate from the viewfinder so the
    /// coordinator can drive it even when the pod lives in its own window.
    func updateScrollProgress(_ preview: ScrollPreviewFrame?) {
        guard isScrollActive, scrollMode else { return }
        let region = selectionBorder.selectionRect
        guard let preview, preview.documentSize.width > 0, region.height > 0 else {
            scrollProgressRatio = 0
            return
        }
        let stitchedPoints = preview.documentSize.height * region.width / preview.documentSize.width
        scrollProgressRatio = stitchedPoints / region.height
    }

    /// Open the finished document at original resolution and let the wheel
    /// control resume sampling if the session still has capacity.
    func presentScrollResult(_ image: CGImage?, resumable: Bool = false) {
        guard isScrollActive else { return }
        scrollPhase = .finished
        layoutSelection()
        selectionBorder.style = .locked
        toolbar.setSizeControlsEnabled(false)
        scrollPod.isResumable = resumable
        scrollWheelButton.isDriving = false
        scrollWheelButton.isHidden = externalScrollControls || !resumable
        guard let image else {
            scrollPod.update(preview: nil, phase: .finished, autoScrolling: false)
            return
        }
        if let rect = committedRect, rect.width > 0 {
            if reviewImage !== image { annotationCanvas.selectionImage = nil }
            reviewImage = image
            reviewViewportRows = min(image.height, max(1, Int((CGFloat(image.width) * rect.height / rect.width).rounded())))
            showScrollDocument(from: reviewTopRow)
        }
        guard scrollPreviewEnabled else { return }
        let size = scrollBandSize
        let band = ScrollPreviewFrame.make(from: image, size: size)
        scrollPod.update(preview: band, phase: .finished, autoScrolling: false)
    }

    /// Centre the original-resolution editing viewport on the clicked thumbnail row.
    func navigateScrollDocument(to fraction: CGFloat) {
        guard let image = reviewImage, fraction.isFinite else { return }
        let row = CGFloat(image.height) * min(max(fraction, 0), 1)
        showScrollDocument(from: Int(row.rounded()) - reviewViewportRows / 2)
    }

    func showScrollDocument(from top: Int) {
        guard let image = reviewImage, reviewViewportRows > 0, !isPainting else { return }
        endAnnotationInput()
        let row = min(max(0, top), image.height - reviewViewportRows)
        guard row != reviewTopRow || annotationCanvas.selectionImage == nil else { return }
        guard let viewport = image.cropping(to: CGRect(x: 0, y: row, width: image.width, height: reviewViewportRows)) else { return }
        reviewTopRow = row
        annotationCanvas.scrollDocument = (image, row..<(row + reviewViewportRows))
        annotationCanvas.selectionImage = viewport
        annotationsChanged()
        needsDisplay = true
    }

    /// The viewfinder band size, in points, for the size the band is composed at.
    var scrollBandSize: CGSize {
        ScrollPreviewPod.bandSize(forCardSize: scrollPod.bandCardSize, backingScale: window?.backingScaleFactor ?? 1)
    }

    // MARK: - Scrolling: keeping the toolbar clickable

    /// Where the capture toolbar sits, in screen coordinates, while a scrolling
    /// session runs.
    ///
    /// The session has to hand the wheel to the page, and that is done by making
    /// the whole overlay panel click-through. The capture toolbar (✕, 拷贝, 保存,
    /// OCR…) lives in that same panel, so a fully click-through panel drops its
    /// clicks on the page — exactly the "工具栏的错叉点不动" report. The
    /// controller polls the pointer and turns the panel back into an interactive
    /// window while the pointer is on this rect (plus `scrollToolbarHotMargin`),
    /// so the plate is clickable without ever swallowing a wheel aimed at the
    /// page. `nil` means there is nothing to click: no live session, or the
    /// toolbar is hidden (Ctrl) / not yet revealed.
    var scrollToolbarScreenFrame: CGRect? {
        guard isScrollActive, let window,
              !toolbarSuppressed,
              !toolbar.isHidden,
              toolbar.alphaValue > 0,
              toolbar.frame.width > 0,
              toolbar.frame.height > 0
        else { return nil }
        return window.convertToScreen(convert(toolbar.frame, to: nil))
    }

    /// Slack around the plate so the pointer does not have to land on it
    /// pixel-perfectly for the click to register. Deliberately small: everything
    /// in this ring is still overlay, not page, so a click there is consumed by
    /// the capture UI rather than reaching the app behind it.
    static let scrollToolbarHotMargin: CGFloat = 6

    /// The controller's verdict for "the pointer is on the chrome right now".
    /// Flipping back to click-through also has to drop the toolbar's hover
    /// state: the window stops receiving pointer events, so no `mouseExited`
    /// ever arrives to clear it.
    func setScrollPointerOverToolbar(_ over: Bool) {
        guard scrollPointerIsOverToolbar != over else { return }
        // A hold can reach window placement while the page owns the pointer.
        interruptToolbarControlTap()
        scrollPointerIsOverToolbar = over
        if !over { toolbar.clearPointerHover() }
    }

    /// The card's drawn size changed (it grew, or it scaled down past the
    /// selection's height). The session has to compose its band at the new size.
    /// Called by the pod in this view and, for the external viewfinder, by the
    /// controller once it has the panel's own pod.
    func adoptScrollBandSize(_ size: CGSize) {
        guard size != lastScrollBandSize else { return }
        lastScrollBandSize = size
        onScrollPreviewSizeChanged?(size)
    }

    /// The viewfinder is a pure function of the selection: same box, same
    /// frame, no matter how long the stitched image becomes.
    func layoutScrollPod(for rect: CGRect) {
        let placement = ScrollPreviewPlacement.make(region: rect, screen: bounds)
        scrollWheelButton.frame = placement.control
        scrollWheelButton.isHidden = externalScrollControls || !isScrollActive || rect.isEmpty
            || (scrollPhase == .finished && !scrollPod.isResumable)
        guard isScrollActive, scrollPreviewEnabled,
              !rect.isEmpty else {
            scrollPod.isHidden = true
            return
        }
        // The preview grows up from the selection's bottom edge until the
        // document needs to shrink to fit its lane.
        scrollPod.configure(
            cardSize: placement.cardSize,
            innerEdgeOnRight: placement.alignsToRightEdge
        )
        scrollPod.isHidden = false
        if scrollPod.frame != placement.frame {
            scrollPod.frame = placement.frame
        }
        adoptScrollBandSize(scrollBandSize)
    }

    /// A handle drag, a keyboard nudge or the size chip changed the box. Wait
    /// for the gesture to settle (180 ms) before telling the session, so a live
    /// drag does not restart the stitcher on every tick.
    func scheduleScrollRegionCommit(_ rect: CGRect) {
        guard isScrollActive else { return }
        scrollRegionCommitTask?.cancel()
        scrollRegionCommitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled, self.isScrollActive else { return }
            let current = self.selectionBorder.selectionRect
            guard current != self.lastNotifiedScrollRect else { return }
            self.lastNotifiedScrollRect = current
            self.onScrollRegionCommitted?(current)
        }
    }

    func isPointOnToolbar(_ point: CGPoint, padding: CGFloat = 0) -> Bool {
        !toolbar.isHidden && toolbar.containsControl(at: toolbar.convert(point, from: self), padding: padding)
    }

    func pointerMode(at point: CGPoint?) -> PointerCursorMode {
        if isRecordingLive || mode == .multiWindow { return .arrow }
        if !rendersOffscreen, window != nil, !NSApp.isActive { return .arrow }
        let canTrack = !crosshair.isHidden && !crosshair.isFrozen && crosshair.hasTrackingCursorImage
        // While a drag owns the pointer, floating controls must not switch the cursor out from under it.
        if canTrack, point != nil, selectionBorder.isCreatingSelection || selectionBorder.activeHandle != nil {
            return .overlay
        }
        if let point {
            if let field = textInputField, !field.isHidden, field.frame.contains(point) { return .iBeam }
            if !indicator.isHidden, indicator.frame.contains(point) { return sizeEditActive ? .iBeam : .arrow }
            if isPointOnToolbar(point)
                || !scrollPod.isHidden && scrollPod.frame.contains(point)
                || !scrollWheelButton.isHidden && scrollWheelButton.frame.contains(point) { return .arrow }
        }
        if isScrollActive || armedWindowPick != nil || !windowSelection.windows.isEmpty { return .arrow }
        if canTrack, let point, bounds.contains(point) { return .overlay }
        if currentTool.isTextTool { return .iBeam }
        if currentTool == .move && selectionBorder.hasSelection { return .arrow }
        return .crosshair
    }

    func updatePointerPresentation() {
        let mode = pointerMode(at: lastPointerPoint)
        let axes: CrosshairView.Axes = switch selectionBorder.activeHandle {
        case .left, .right: .vertical
        case .top, .bottom: .horizontal
        default: .both
        }
        crosshair.trackingAxes = axes
        crosshair.showsTrackingCursor = mode == .overlay
        if !crosshair.isFrozen {
            crosshair.point = mode == .overlay ? lastPointerPoint.map(selectionBorder.guidePoint(at:)) : nil
        }
        if pointerCursorMode != mode {
            pointerCursorMode = mode
            window?.invalidateCursorRects(for: self)
            // AppKit defers cursor-rect invalidation on a non-key panel.
            if let window, !window.isKeyWindow, lastPointerPoint != nil, ownsLivePointer(in: window) {
                canvasCursor.set()
            }
        }
    }

    func ownsLivePointer(in window: NSWindow) -> Bool {
        guard !rendersOffscreen, window.isVisible, NSApp.isActive, !window.ignoresMouseEvents else { return false }
        let point = NSEvent.mouseLocation
        return window.frame.contains(point)
            && NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    func relinquishTrackingCursor() {
        guard let window, !rendersOffscreen, NSCursor.current === Self.transparentCursor,
              ownsLivePointer(in: window) else { return }
        NSCursor.arrow.set()
    }

    /// Keep the arm while the pointer is on the window or on the chrome that
    /// belongs to it; anywhere else drops back to plain crosshair hunting.
    func isInsideArmedRegion(_ point: CGPoint, through maximum: CGPoint? = nil, armed: WindowPick) -> Bool {
        let frame = armed.rect.insetBy(dx: -Self.armedLeaveSlop, dy: -Self.armedLeaveSlop)
        let chip = indicator.frame.insetBy(dx: -8, dy: -8)
        func covered(_ p: CGPoint) -> Bool {
            frame.contains(p) || isPointOnToolbar(p, padding: 8) || (!indicator.isHidden && chip.contains(p))
        }
        guard let maximum, maximum != point else { return covered(point) }
        if frame.contains(point), frame.contains(maximum) { return true }

        // A box can cross from the window to its overlapping toolbar.
        // With half-open rectangles, coverage can be lost only at a max
        // edge or be absent at the start, even for a zero-width path.
        let regions = [frame, toolbar.frame.insetBy(dx: -8, dy: -8), chip]
        let xs = [point.x] + regions.map(\.maxX).filter { $0 > point.x && $0 <= maximum.x }
        let ys = [point.y] + regions.map(\.maxY).filter { $0 > point.y && $0 <= maximum.y }
        return xs.allSatisfy { x in ys.allSatisfy { y in covered(CGPoint(x: x, y: y)) } }
    }

}
