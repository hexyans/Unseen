import AppKit

extension CaptureOverlayView {
    // MARK: - Self-test hooks

    var selectionRectForTesting: CGRect { selectionBorder.selectionRect }
    var isScrollActiveForTesting: Bool { isScrollActive }
    var scrollPhaseForTesting: ScrollPreviewPod.Phase { scrollPhase }
    var scrollPodFrameForTesting: CGRect { scrollPod.frame }
    var scrollPodForTesting: ScrollPreviewPod { scrollPod }
    var scrollWheelButtonForTesting: ScrollWheelButton { scrollWheelButton }
    var scrollPreviewVisibleForTesting: Bool { !scrollPod.isHidden }
    var scrollPodCardFrameForTesting: CGRect {
        scrollPod.frame.offsetBy(dx: 0, dy: 0).intersection(scrollPod.frame)
    }
    func beginScrollSessionForTesting() { beginScrollSession() }
    var scrollPointerIsOverToolbarForTesting: Bool { scrollPointerIsOverToolbar }
    var scrollToolbarScreenFrameForTesting: CGRect? { scrollToolbarScreenFrame }

    /// The ✕'s frame in screen coordinates, for the real-click and hit-test
    /// checks. `nil` when the toolbar is not on screen.
    var scrollCancelButtonScreenFrameForTesting: CGRect? {
        guard let window, !toolbar.isHidden else { return nil }
        guard let item = toolbar.buttonFramesForTesting()
            .first(where: { $0.action == .cancel })
        else { return nil }
        return window.convertToScreen(toolbar.convert(item.frame, to: nil))
    }

    // Live recording UI seams. `beginRecordingUI` is the production method the
    // controller calls when the user confirms 开始录制.
    func beginRecordingUIForTesting() { beginRecordingUI() }
    var isRecordingLiveForTesting: Bool { isRecordingLive }
    var recordingControlFrameForTesting: CGRect { recordingControlFrame }
    /// The veil's hole. Equal to the selection means the mask is still drawn.
    /// (`dimmingSelectionRectForTesting` is declared with the other window
    /// seams below.)
    var isSelectionBorderVisibleForTesting: Bool { !selectionBorder.isHidden }
    var isAnnotationCanvasHiddenForTesting: Bool { annotationCanvas.isHidden }
    var isLoupeHiddenForTesting: Bool { loupe.isHidden }
    var cursorModeForTesting: PointerCursorMode { pointerCursorMode }
    var isCrosshairHiddenForTesting: Bool { crosshair.isHidden }
    var sizeIndicatorTextForTesting: String { indicator.text }

    var toolbarFrameForTesting: CGRect { toolbar.frame }
    var indicatorFrameForTesting: CGRect { indicator.frame }
    var isToolbarVisibleForTesting: Bool { !toolbar.isHidden }
    var isIndicatorVisibleForTesting: Bool { !indicator.isHidden }

    /// Button frames translated into overlay coordinates.
    func toolbarButtonFramesForTesting() -> [(action: CaptureToolbarAction, frame: CGRect)] {
        toolbar.buttonFramesForTesting().map { item in
            (
                item.action,
                item.frame.offsetBy(dx: toolbar.frame.minX, dy: toolbar.frame.minY)
            )
        }
    }

    /// Same code path as the arrow keys, without a synthetic key event.
    func nudgeSelectionForTesting(dx: CGFloat, dy: CGFloat) {
        nudgeSelection(dx: dx, dy: dy)
    }

    /// Drive the overlay from the offscreen render harness.
    func applySelectionForTesting(_ rect: CGRect) {
        selectionBorder.setSelection(rect)
        layoutSelection()
    }

    /// Skip iShot's 0.5 s toolbar delay. The live size-chip test needs the
    /// chrome on screen because the chip now travels with the plate.
    func revealToolbarForTesting() {
        cancelToolbarReveal()
        toolbarIsRevealed = true
        layoutSelection()
    }

    // MARK: - Capture-toolbar self-test hooks

    var toolbarShadowLevelForTesting: CaptureToolbarShadowLevel { toolbar.shadowLevelForTesting }
    var toolbarCrosshairSwitchOnForTesting: Bool { toolbar.isCrosshairOnForTesting }
    var toolbarUserOffsetForTesting: CGSize { toolbar.userOffsetForTesting }
    var toolbarMoreMenuTitlesForTesting: [String] { toolbar.moreMenuItemTitlesForTesting }

    func sizeStepForTesting(shrink: Bool, shift: Bool) {
        toolbar.performSizeStepForTesting(shrink: shrink, shift: shift)
    }

    /// The real click path for the size chip: a click lands on the toolbar
    /// (the chip is an overlay sibling with no hit of its own while idle) and
    /// the toolbar calls back into the overlay's one editing grammar.
    func tapSizeChipForTesting() { handleSizeChipTap() }

    func toggleCrosshairSwitchForTesting() {
        toolbar.performCrosshairToggleForTesting()
    }

    /// Self-test seam for the hover render: pin the pointer state on one icon.
    func setToolHoverForTesting(_ tool: AnnotationTool, hovering: Bool) {
        toolbar.setToolHoverForTesting(tool, hovering: hovering)
    }

    func selectShadowLevelForTesting(_ level: CaptureToolbarShadowLevel) {
        toolbar.performShadowSelectionForTesting(level)
    }

    func dragToolbarForTesting(by offset: CGSize) {
        toolbar.applyUserOffsetForTesting(offset)
    }

    @discardableResult
    func performMoreMenuForTesting(title: String) -> Bool {
        let handled = toolbar.performMoreMenuItemForTesting(title: title)
        if handled { layoutSelection() }
        return handled
    }


    // MARK: - Editable size chip self-test hooks

    var isSizeEditingForTesting: Bool { sizeEditActive }
    var sizeEditFieldCountForTesting: Int { indicator.isEditing ? 2 : 0 }
    var sizeEditActiveFieldForTesting: Int { indicator.activeField }
    var sizeEditValuesForTesting: (width: String, height: String) {
        indicator.editingTextValues
    }
    var indicatorTextForTesting: String { indicator.text }

    /// The eight handle centres computed from the *current* selection; the
    /// drawing reads the same function, so this is what is on screen.
    var selectionHandleCentresForTesting: [CGPoint] {
        selectionBorder.handleCentres(for: selectionBorder.selectionRect).map(\.point)
    }

    func beginSizeEditingForTesting() { beginSizeEditing() }
    func setSizeEditValuesForTesting(width: String, height: String) {
        indicator.setEditingValuesForTesting(width: width, height: height)
    }
    func toggleSizeEditFieldForTesting() { toggleSizeEditField() }

    // MARK: - Annotation self-test hooks

    var currentToolForTesting: AnnotationTool { currentTool }
    var annotationCountForTesting: Int { annotationStore.annotations.count }
    var annotationsForTesting: [Annotation] { annotationStore.annotations }
    var canUndoForTesting: Bool { annotationStore.canUndo }
    var canRedoForTesting: Bool { annotationStore.canRedo }
    var isUndoEnabledForTesting: Bool { toolbar.canUndoForTesting }
    var isRedoEnabledForTesting: Bool { toolbar.canRedoForTesting }
    var annotationCanvasFrameForTesting: CGRect { annotationCanvas.frame }
    var isAnnotationCanvasVisibleForTesting: Bool { !annotationCanvas.isHidden }

    func selectToolForTesting(_ tool: AnnotationTool) {
        selectTool(tool)
    }

    func addAnnotationForTesting(_ annotation: Annotation) {
        annotationStore.add(annotation.mappingY(offset: reviewPageOffset))
    }

    @discardableResult
    func undoForTesting() -> Bool { annotationStore.undo() }

    @discardableResult
    func redoForTesting() -> Bool { annotationStore.redo() }

    /// Tool button frames translated into overlay coordinates.
    var visibleToolCountForTesting: Int { toolbar.visibleToolCountForTesting }
    var visibleHistoryCountForTesting: Int { toolbar.visibleHistoryCountForTesting }

    func toolbarToolFramesForTesting() -> [(tool: AnnotationTool, frame: CGRect)] {
        toolbar.toolButtonFramesForTesting().map { item in
            (item.tool, item.frame.offsetBy(dx: toolbar.frame.minX, dy: toolbar.frame.minY))
        }
    }

    func toolbarHistoryFramesForTesting() -> [(isRedo: Bool, frame: CGRect)] {
        toolbar.historyButtonFramesForTesting().map { item in
            (item.isRedo, item.frame.offsetBy(dx: toolbar.frame.minX, dy: toolbar.frame.minY))
        }
    }

    // MARK: - Text / action self-test hooks

    var textInputFieldForTesting: NSTextField? { textInputField }
    var textInputAnchorForTesting: CGPoint? { textInputAnchor }
    var mosaicBaseImageForTesting: CGImage? { annotationCanvas.mosaicBaseImage }
    var mosaicImageScaleForTesting: CGSize { annotationCanvas.mosaicImageScale }

    func setTextInputValueForTesting(_ value: String) {
        textInputField?.stringValue = value
        layoutTextInputField()
    }

    /// Route a selector through the real `NSTextFieldDelegate` method so the
    /// self test exercises Enter/Escape, not a parallel test-only branch.
    @discardableResult
    func handleTextCommandForTesting(_ selector: Selector) -> Bool {
        guard let field = textInputField else { return false }
        return control(field, textView: NSTextView(frame: .zero), doCommandBy: selector)
    }

    func commitTextInputForTesting() { commitTextInput() }

    /// Drive the same action path the toolbar buttons use. `.copyKeeping` must
    /// not close or clear anything.
    func performToolbarActionForTesting(_ action: CaptureToolbarAction) {
        toolbarAction(action)
    }

    // MARK: - Click-placement self-test hooks

    var nextCounterValueForTesting: Int { annotationStore.nextCounterValue }
    var counterHighWaterForTesting: Int { annotationStore.counterHighWater }
    /// Set by a sticker-tool click; the picker is suppressed offscreen, so the
    /// test asserts the anchor and then drives the pick through the same path.
    var pendingStickerAnchorForTesting: CGPoint? { pendingStickerAnchor }

    /// Same code path as `StickerPickerController.onPick`: the emoji lands at
    /// the anchor the picker was opened at.
    @discardableResult
    func pickStickerForTesting(_ emoji: String) -> Bool {
        guard let anchor = pendingStickerAnchor else { return false }
        stickerPicker = nil
        pendingStickerAnchor = nil
        placeSticker(emoji, at: anchor)
        return true
    }

    // MARK: - Window-pick self-test hooks

    var isCrosshairVisibleForTesting: Bool { !crosshair.isHidden }
    /// Whether the crosshair is drawn *under* the selection's border and
    /// handles. AppKit paints later subviews on top, so this is the whole
    /// z-order contract the handles depend on.
    var isCrosshairBelowSelectionHandlesForTesting: Bool {
        guard let cross = subviews.firstIndex(of: crosshair),
              let border = subviews.firstIndex(of: selectionBorder)
        else { return false }
        return cross < border
    }
    /// Subview class names back-to-front, for diagnosing an ordering regression.
    var subviewOrderForTesting: [String] {
        subviews.map { String(describing: type(of: $0)) }
    }
    var crosshairPointForTesting: CGPoint? { crosshair.point }
    var isCrosshairFrozenForTesting: Bool { crosshair.isFrozen }
    var crosshairArmsForTesting: [(CGPoint, CGPoint)] {
        guard let point = crosshair.point else { return [] }
        return CrosshairView.segments(
            point: point,
            in: crosshair.bounds,
            frozenRect: crosshair.frozenRect,
            axes: crosshair.trackingAxes
        )
    }
    var crosshairExclusionRectsForTesting: [CGRect] { crosshair.exclusionRects }
    var isLoupeEnabledForTesting: Bool { showLoupe }
    var isLoupeVisibleForTesting: Bool { !loupe.isHidden }
    var loupePointForTesting: CGPoint? { loupe.point }
    var loupeFrameForTesting: CGRect {
        guard let point = loupe.point else { return .zero }
        return LoupeView.cardRect(for: point, in: bounds)
    }
    var loupeSourceRectForTesting: CGRect {
        guard let point = loupe.point else { return .zero }
        return loupe.sourceRect(for: point, in: bounds)
    }
    /// Offscreen renders have no snapshot; inject a synthetic one so the
    /// magnifier's geometry and pixels can be asserted.
    func setLoupeImageForTesting(_ image: CGImage?, scale: CGSize) {
        loupe.magnifiedImage = image
        loupe.imageScale = scale
        updateLoupe(at: lastPointerPoint)
    }
    /// Force the freeze without a synthetic drag, for the offscreen renders.
    func freezeCrosshairForTesting(at point: CGPoint, for rect: CGRect) {
        freezeCrosshair(for: rect, releasedAt: point)
    }
    var scrollProgressRatioForTesting: CGFloat { scrollProgressRatio }
    func updateScrollProgressForTesting(_ preview: ScrollPreviewFrame?) {
        updateScrollProgress(preview)
    }
    var scrollPodDrawnSizeForTesting: CGSize { scrollPod.drawnCardSize }
    var scrollPodScaleForTesting: CGFloat { scrollPod.scale }
    var scrollPodCardRectForTesting: CGRect { scrollPod.cardRect }
    var scrollPodIsFrozenForTesting: Bool { scrollPod.isFrozen }
    var dimmingHoleCornerRadiusForTesting: CGFloat { dimming.holeCornerRadius }
    var dimmingDimAlphaForTesting: CGFloat { dimming.dimAlpha }
    func dimmingCoversForTesting(_ point: CGPoint) -> Bool { dimming.covers(point) }
    var isWindowHighlightVisibleForTesting: Bool { !windowHighlight.isHidden }
    /// The rectangle the commit paths (Return / toolbar) would use right now.
    var committedRectForTesting: CGRect? { committedRect }
    /// The window armed by the first click, if any (region overlay only).
    var armedWindowIDForTesting: CGWindowID? {
        armedWindowPick.map { CGWindowID($0.candidate.windowNumber) }
    }
    var armedWindowFrameForTesting: CGRect? { armedWindowPick?.rect }
    var hoveredWindowIDForTesting: CGWindowID? {
        hoveredPick.map { CGWindowID($0.candidate.windowNumber) }
    }
    var windowHoverHintForTesting: String { windowHighlight.hint }
    var windowHoverFramesForTesting: [CGRect] { windowHighlight.entries.map(\.frame) }
    var windowSelectionBadgeNumbersForTesting: [Int] { windowHighlight.entries.compactMap(\.selectionOrder) }
    var dimmingSelectionRectForTesting: CGRect { dimming.selectionRect }
    var isToolbarSuppressedForTesting: Bool { toolbarSuppressed }
    var isWindowConfirmationModeForTesting: Bool { windowConfirmationOnly }
    var lockedAspectForTesting: CGFloat? { lockedAspect }
    var highlighterOpacityForTesting: CGFloat { style(for: .highlighter).opacity }
    var selectedWindowIDsForTesting: [CGWindowID] {
        windowSelection.windows.map(\.id).sorted()
    }
    var lastAnnotationColorForTesting: NSColor? {
        annotationStore.annotations.last?.color
    }
    var lastAnnotationFontSizeForTesting: CGFloat? {
        annotationStore.annotations.last?.fontSize
    }
    var lastAnnotationLineWidthForTesting: CGFloat? {
        annotationStore.annotations.last?.lineWidth
    }
    func setStyleForTesting(_ style: AnnotationStyle, for tool: AnnotationTool) {
        setStyle(style, for: tool)
    }

    /// Click at `point` exactly as a real mouse-up would, through the window-pick
    /// router. Used by the self-test to prove that a single click arms a window
    /// in scrolling mode without synthesising an NSEvent.
    func clickForWindowPickForTesting(at point: CGPoint) {
        resolveWindowTap(at: point, armedAtPress: nil)
    }

    /// Press Return through the same `keyDown` the overlay uses.
    func pressReturnForTesting() {
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ) else { return }
        keyDown(with: event)
    }

    /// True while a window is highlighted and waiting for the confirming Return.
    var hasArmedWindowForTesting: Bool { armedWindowPick != nil }

    /// The window the picker is currently highlighting (armed, or hovered when
    /// nothing is armed yet), for the click-to-arm check.
    var windowHighlightRectForTesting: CGRect? {
        armedWindowPick?.rect ?? hoveredPick?.rect
    }

    func setHoverPickerForTesting(_ picker: WindowHoverPicker) {
        hoverPicker = picker
        usesInjectedHoverPicker = true
        screenFrame = bounds
    }
    var hoverTaskForTesting: Task<Void, Never>? { hoverTask }
    func resignActiveForTesting() {
        applicationActivityChanged(Notification(name: NSApplication.didResignActiveNotification))
    }
    func setClickProbeForTesting(_ measure: @escaping WindowPickQueue.Measure) {
        clickProbeForTesting = measure
    }

    /// Feed the picker a synthetic window stack in view coordinates. Production
    /// builds the same values from `CGWindowListCopyWindowInfo`.
    func setWindowPickCandidatesForTesting(_ candidates: [WindowCandidate]) {
        windowPickCandidates = candidates
        candidateWindows = multiWindowCandidates(in: candidates)
        usesInjectedWindowCandidates = true
        windowSelection.keepMatching(candidates, on: screenFrame.isEmpty ? bounds : screenFrame)
    }

}
