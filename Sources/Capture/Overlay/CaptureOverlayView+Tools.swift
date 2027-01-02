import AppKit

extension CaptureOverlayView {
    // MARK: - Crosshair freeze

    /// Whether the cross should be on screen at all.
    ///
    /// The crosshair is a *framing* aid: it helps while the user is choosing the
    /// region. A live scrolling capture is the opposite situation — the user is
    /// reading the page and dragging the wheel — so the cross is dropped for the
    /// whole session, including after the selection is confirmed.
    var crosshairWanted: Bool {
        showCrosshair && !isScrollActive && (recordingMode || !selectionBorder.hasSelection
            || selectionBorder.isCreatingSelection || selectionBorder.activeHandle != nil)
    }

    /// Choose the nearest corner of the finished crop so both guides lie along its edges.
    func freezeCrosshair(for rect: CGRect, releasedAt point: CGPoint) {
        guard showCrosshair, !windowConfirmationOnly,
              !rect.isEmpty else {
            unfreezeCrosshair()
            return
        }
        frozenCorner = FrozenCorner(
            onMaxX: abs(point.x - rect.maxX) <= abs(point.x - rect.minX),
            onMinY: abs(point.y - rect.minY) <= abs(point.y - rect.maxY)
        )
        applyFrozenCrosshair(for: rect)
        updateLoupe(at: lastPointerPoint)
    }

    /// Put the frozen cross on the corner `frozenCorner` names, for the
    /// selection as it is *now*.
    func applyFrozenCrosshair(for rect: CGRect) {
        guard let frozenCorner, !rect.isEmpty else { return }
        let corner = CGPoint(
            x: frozenCorner.onMaxX ? rect.maxX : rect.minX,
            y: frozenCorner.onMinY ? rect.minY : rect.maxY
        )
        frozenCrosshairPoint = corner
        crosshair.point = corner
        crosshair.frozenRect = rect
    }

    // MARK: - Loupe

    /// Show, move or hide the magnifier for one pointer position.
    ///
    /// It follows the crosshair only while the crosshair is *tracking*: while
    /// the user hunts for a region, drags a box out, or drags a handle. Once
    /// the selection is committed the cross freezes to the box's edge and the
    /// pointer stops naming a pixel of that box, so the magnifier goes away
    /// rather than showing a patch that no longer relates to the selection.
    /// It also steps aside for every piece of chrome it could cover (toolbar,
    /// size chip, viewfinder), because those are click targets.
    func updateLoupe(at point: CGPoint?) {
        guard showLoupe, privacyReview == nil,
              mode == .region,
              !windowConfirmationOnly,
              // The magnifier is a selection tool. A recording's box is locked
              // and the pointer is free to work in the recorded app, so the
              // loupe has nothing to say.
              !isRecordingLive,
              !crosshair.isFrozen,
              armedWindowPick == nil,
              windowSelection.windows.isEmpty,
              let point = point.map(selectionBorder.guidePoint(at:)),
              bounds.contains(point),
              loupe.magnifiedImage != nil,
              !isPointOnToolbar(point, padding: 6),
              indicator.isHidden || !indicator.frame.insetBy(dx: -6, dy: -6).contains(point),
              scrollPod.isHidden || !scrollPod.frame.insetBy(dx: -6, dy: -6).contains(point)
        else {
            loupe.isHidden = true
            loupe.point = nil
            return
        }
        loupe.point = point
        loupe.isHidden = false
    }

    /// Keep the crosshair out of the chrome it sits below.
    ///
    /// The cross is drawn above the veil and the annotations but *under* the
    /// selection border, its handles, the toolbar and the size chip — the
    /// chrome is translucent glass and the handles are click targets. Without
    /// this clip the frozen line showed straight through the plate — a bright
    /// 1.2 pt cut across the buttons. The view clips its stroke to the
    /// complement of these rects.
    func refreshCrosshairExclusions() {
        var rects: [CGRect] = []
        if !toolbar.isHidden, toolbar.frame.width > 0 {
            rects += toolbar.chromeFrames.map { toolbar.convert($0, to: self) }
        }
        if !indicator.isHidden, indicator.frame.width > 0 {
            rects.append(indicator.frame)
        }
        if !scrollPod.isHidden, scrollPod.frame.width > 0 {
            rects.append(scrollPod.frame)
        }
        crosshair.exclusionRects = rects
    }

    /// Back to tracking the pointer.
    func unfreezeCrosshair() {
        if frozenCorner != nil || frozenCrosshairPoint != nil || crosshair.isFrozen {
            frozenCorner = nil
            frozenCrosshairPoint = nil
            crosshair.frozenRect = nil
        }
        updateLoupe(at: lastPointerPoint)
    }


    // MARK: - Inline text input

    /// Click target for `.text` / `.note`: inside the selection, not on a
    /// resize handle (the P0 handle precedence still wins).
    func canBeginText(at point: CGPoint) -> Bool {
        guard currentTool.isTextTool, let rect = committedRect else { return false }
        guard selectionBorder.handle(at: point) == nil else { return false }
        return rect.contains(point)
    }

    func beginTextInput(at point: CGPoint) {
        guard currentTool.isTextTool, canBeginText(at: point) else { return }
        commitTextInput()

        // Top-left of the field (AppKit y-up) sits exactly on the click; the
        // field is normally 28 pt tall, and `layoutTextInputField` may push it
        // back inside the screen, which the commit then follows.
        let style = style(for: currentTool)
        let fontSize = style.fontSize
        let fieldHeight = max(28, ceil(fontSize * 1.45))
        let field = NSTextField(frame: CGRect(
            x: point.x,
            y: point.y - fieldHeight,
            width: 180,
            height: fieldHeight
        ))
        field.focusRingType = .none
        field.isBordered = false
        field.bezelStyle = .squareBezel
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.sendsActionOnEndEditing = false

        if currentTool == .note {
            field.drawsBackground = true
            field.backgroundColor = NSColor(
                srgbRed: 1.00,
                green: 0.96,
                blue: 0.72,
                alpha: 1
            )
            field.wantsLayer = true
            field.layer?.cornerRadius = 6
            field.layer?.borderWidth = 1
            field.layer?.borderColor = NSColor(
                srgbRed: 0.52,
                green: 0.42,
                blue: 0.14,
                alpha: 1
            ).cgColor
            field.placeholderString = "输入备注，回车确认"
        } else {
            field.drawsBackground = false
            field.placeholderString = "输入文字，回车确认"
        }

        field.delegate = self
        field.target = self
        field.action = #selector(textFieldAction(_:))
        addSubview(field)
        textInputField = field
        textInputAnchor = point
        updateTextInputStyle(style)
        installTextKeyMonitor()

        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func updateTextInputStyle(_ style: AnnotationStyle) {
        guard let field = textInputField else { return }
        let font = NSFont.systemFont(ofSize: style.fontSize, weight: .semibold)
        field.font = font
        field.textColor = style.color.withAlphaComponent(1)
        field.alphaValue = style.opacity
        var frame = field.frame
        let top = frame.maxY
        frame.size.height = max(28, ceil(style.fontSize * 1.45))
        frame.origin.y = top - frame.height
        field.frame = frame
        layoutTextInputField()
    }

    /// Size the field to its content without letting it run off the screen.
    ///
    /// This is also the only place that moves the field after the click: near a
    /// screen edge it is pushed back inside the screen, and `commitTextInput`
    /// reads the resulting origin so the text follows the box.
    func layoutTextInputField() {
        guard let field = textInputField else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: field.font ?? NSFont.systemFont(ofSize: AnnotationRenderer.textFontSize)
        ]
        let measured = (field.stringValue as NSString).size(withAttributes: attributes)
        let padding: CGFloat = currentTool == .note ? 24 : 14
        let width = min(max(measured.width + padding, 120), 520)
        var frame = field.frame
        frame.size.width = width
        let maxX = max(bounds.minX, bounds.maxX - frame.width)
        let maxY = max(bounds.minY, bounds.maxY - frame.height)
        frame.origin.x = min(max(frame.origin.x, bounds.minX), maxX)
        frame.origin.y = min(max(frame.origin.y, bounds.minY), maxY)
        field.frame = frame
    }

    /// Commit the field into an `Annotation`. Empty text is discarded, exactly
    /// like a zero-length stroke.
    ///
    /// The annotation anchor is the **field's top-left corner**, not the click
    /// that opened it: near a screen edge the field is pushed back inside the
    /// screen, and committing the raw click made the text land up to a field
    /// width to the right / one field height below its own input box (the
    /// "text drifts right and down by ~20 pt" bug).
    func commitTextInput() {
        guard let field = textInputField, let clickAnchor = textInputAnchor else { return }
        let value = field.stringValue
        let boxOrigin = CGPoint(x: field.frame.minX, y: field.frame.maxY)
        removeTextInput()

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            window?.makeFirstResponder(self)
            return
        }

        guard let rect = committedRect, !rect.isEmpty else {
            window?.makeFirstResponder(self)
            return
        }
        let normalized = AnnotationCanvasView.normalized(boxOrigin, in: rect)
        let tool = currentTool
        let annotation = Annotation(
            tool: tool,
            points: [normalized, normalized],
            style: style(for: tool),
            text: trimmed
        )
        annotationStore.add(annotation.mappingY(offset: reviewPageOffset))
        DebugLog.log(
            "text: committed \(tool.rawValue) '\(trimmed)' "
            + "click=(\(Int(clickAnchor.x)),\(Int(clickAnchor.y))) "
            + "box=(\(Int(boxOrigin.x)),\(Int(boxOrigin.y)))"
        )
        window?.makeFirstResponder(self)
    }

    /// Escape path: drop the field, add nothing.
    func cancelTextInput() {
        guard textInputField != nil else { return }
        removeTextInput()
        window?.makeFirstResponder(self)
    }

    func removeTextInput() {
        if let textKeyMonitor {
            NSEvent.removeMonitor(textKeyMonitor)
            self.textKeyMonitor = nil
        }
        textInputField?.removeFromSuperview()
        textInputField = nil
        textInputAnchor = nil
    }

    /// The field editor's delegate path can be skipped by a non-activating
    /// panel, so Return/Escape are caught at the app's event queue. The monitor
    /// exists only while the field exists and sees only this app's key events.
    func installTextKeyMonitor() {
        guard textKeyMonitor == nil else { return }
        textKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let field = self.textInputField else { return event }
            if self.handleSharedEditorKey(event) { return nil }
            guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return event }
            switch event.keyCode {
            case 53: // esc
                self.cancelTextInput()
                return nil
            case 36, 76: // return / keypad enter
                self.commitTextInput()
                return nil
            default:
                return event
            }
        }
    }

    /// Fallback for the standard single-line Return action.
    @objc func textFieldAction(_ sender: Any?) {
        commitTextInput()
    }

    /// `NSTextFieldDelegate`: Enter commits, Escape discards. Kept as a
    /// secondary path for hosts where the field editor does forward commands.
    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        DebugLog.log("text: field command \(commandSelector)")
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitTextInput()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTextInput()
            return true
        }
        return false
    }

    func controlTextDidChange(_ notification: Notification) {
        layoutTextInputField()
    }

    // MARK: - Editable size chip

    /// A single click on the size capsule turns it into a two-field editor.
    ///
    /// The armed-window case is deliberately allowed: the chip already shows a
    /// committed size there, and typing a size is an explicit request for a
    /// rectangle, so committing turns the armed window into an ordinary
    /// selection (documented as a product choice).
    func beginSizeEditing() {
        guard !isEditingLongImage, !sizeEditActive, let rect = committedRect else { return }
        sizeEditActive = true
        // An annotation text field can never coexist (different tool / focus),
        // but committing keeps the responder chain unambiguous if it somehow
        // does.
        commitTextInput()
        dismissStickerPicker()
        indicator.beginEditing(
            width: rect.width, height: rect.height
        )
        installSizeEditKeyMonitor()
        indicator.focusField(0)
        layoutSelection()
        DebugLog.log(
            "size-chip: editing \(SizeIndicatorView.text(for: rect.size)) "
            + "armed=\(armedWindowPick != nil && !selectionBorder.hasSelection)"
        )
    }

    /// The toolbar's left-group chip and the overlay's floating chip are the same
    /// view, so a tap always lands in this one grammar.
    func handleSizeChipTap() {
        if sizeEditActive {
            indicator.focusField(indicator.activeField)
            return
        }
        beginSizeEditing()
    }

    /// One stepper press: both axes move by ±1 pt (Shift ±10), centre-anchored
    /// by the same `centeredResize` every other size commit uses. The steppers
    /// are a coarse nudge; the chip's editor remains the exact path.
    func stepSelectionSize(by delta: CGFloat) {
        guard !isEditingLongImage else { return }
        if sizeEditActive { commitSizeEdit() }
        guard let rect = committedRect else { return }
        let target = CGSize(
            width: rect.width + delta, height: rect.height + delta
        )
        let resized = resizeSelection(rect, to: target)
        DebugLog.log(
            "toolbar size-step: \(SizeIndicatorView.text(for: rect.size)) → "
            + "\(SizeIndicatorView.text(for: resized.size)) delta=\(delta)"
        )
    }

    /// The left group's export-shadow menu writes the real 截图阴影 preference
    /// (`captureShadowEnabled` + `captureShadowSize`), the pair `d92461f` added
    /// to the export decoration.
    func applyShadowLevel(_ level: CaptureToolbarShadowLevel) {
        settings?.capture.shadowEnabled = level.isEnabled
        if level.isEnabled {
            settings?.capture.shadowSize = level.size
        }
        DebugLog.log(
            "toolbar shadow: \(level.title) enabled=\(level.isEnabled) size=\(level.size)"
        )
    }

    /// The left group's switch is the real 显示十字线 preference. Changing it also
    /// updates the live capture, which is the point of having it here.
    func applyCrosshairVisibility(_ on: Bool) {
        showCrosshair = on
        crosshair.isHidden = !crosshairWanted
        updatePointerPresentation()
        settings?.capture.showCrosshair = on
        toolbar.setCrosshairOn(on)
        DebugLog.log("toolbar crosshair: \(on)")
    }

    /// Map the stored export-shadow pair onto the four menu choices.
    static func shadowLevel(for settings: AppSettings?) -> CaptureToolbarShadowLevel {
        guard let settings else { return .none }
        return CaptureToolbarShadowLevel.level(
            enabled: settings.capture.shadowEnabled,
            size: settings.capture.shadowSize
        )
    }

    /// Commit the typed size and leave the editor.
    ///
    /// Empty or non-numeric axes keep their current value; the whole rectangle
    /// is then fitted to the screen around its original centre.
    func commitSizeEdit() {
        guard sizeEditActive, let rect = committedRect else {
            finishSizeEditing()
            return
        }
        let values = indicator.editingValues()
        finishSizeEditing()

        let size = CGSize(width: values.width ?? rect.width, height: values.height ?? rect.height)
        let resized = resizeSelection(rect, to: size)
        DebugLog.log(
            "size-chip: commit \(SizeIndicatorView.text(for: rect.size)) → "
            + "\(SizeIndicatorView.text(for: resized.size)) "
            + "\(NSStringFromRect(resized))"
        )
    }

    /// Both editor commits and stepper presses turn an armed window into
    /// an explicit rectangle. Its old window identity no longer describes it.
    func resizeSelection(_ rect: CGRect, to target: CGSize) -> CGRect {
        let resized = SelectionBorderView.centeredResize(
            rect, to: target, within: bounds, pixelSide: selectionBorder.pixelSide
        )
        armedWindowPick = nil
        selectionBorder.setSelection(resized)
        layoutSelection()
        return resized
    }

    /// Escape path: drop the editor, leave the selection exactly as it was.
    func cancelSizeEdit() {
        guard sizeEditActive else { return }
        finishSizeEditing()
        DebugLog.log("size-chip: edit cancelled")
    }

    /// Tear down the editor without touching the selection.
    func finishSizeEditing() {
        guard sizeEditActive else {
            removeSizeEditKeyMonitor()
            return
        }
        sizeEditActive = false
        sizeEditConsumedClick = false
        removeSizeEditKeyMonitor()
        // Clear first responder before detaching the fields, so AppKit does not
        // tear down a field editor for a view that is already gone.
        window?.makeFirstResponder(self)
        indicator.endEditing()
        layoutSelection()
    }

    func toggleSizeEditField() {
        guard sizeEditActive else { return }
        indicator.focusField(indicator.activeField == 0 ? 1 : 0)
    }

    /// The field editor's delegate cannot be trusted for Return/Escape in a
    /// non-activating panel (same constraint as the inline text field), so the
    /// keys are caught at the app's event queue. The monitor lives only while
    /// the editor exists.
    func installSizeEditKeyMonitor() {
        guard sizeEditKeyMonitor == nil else { return }
        sizeEditKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.sizeEditActive else { return event }
            if self.handleSharedEditorKey(event) { return nil }
            switch event.keyCode {
            case 53: // esc
                self.cancelSizeEdit()
                return nil
            case 36, 76: // return / keypad enter
                self.commitSizeEdit()
                return nil
            case 48: // tab
                guard !event.modifierFlags.contains(.command) else { return event }
                self.toggleSizeEditField()
                return nil
            default:
                return event
            }
        }
    }

    func removeSizeEditKeyMonitor() {
        if let sizeEditKeyMonitor {
            NSEvent.removeMonitor(sizeEditKeyMonitor)
            self.sizeEditKeyMonitor = nil
        }
    }

    // MARK: - Click placement (counter / sticker)

    /// Counter and sticker place one anchor per click: inside the selection and
    /// never on a resize handle (the P0 handle precedence still wins).
    func canPlaceClickTool(at point: CGPoint) -> Bool {
        guard currentTool == .counter || currentTool == .sticker else { return false }
        guard let rect = committedRect else { return false }
        guard selectionBorder.handle(at: point) == nil else { return false }
        return rect.contains(point)
    }

    /// Stamp the next badge number. The number itself is decided by
    /// `AnnotationStore.nextCounterValue`, which applies the "highest + 1"
    /// rule including badges that were undone.
    func placeCounter(at point: CGPoint) {
        guard let rect = committedRect, !rect.isEmpty else { return }
        let normalized = AnnotationCanvasView.normalized(point, in: rect)
        let value = annotationStore.nextCounterValue
        let annotation = Annotation(
            tool: .counter,
            points: [normalized, normalized],
            style: style(for: .counter),
            text: String(value)
        )
        annotationStore.add(annotation.mappingY(offset: reviewPageOffset))
        DebugLog.log("counter: placed \(value) at (\(Int(point.x)),\(Int(point.y)))")
    }

    /// Drop the picked emoji at the anchor the picker was opened at.
    func placeSticker(_ emoji: String, at point: CGPoint) {
        guard let rect = committedRect, !rect.isEmpty else { return }
        let normalized = AnnotationCanvasView.normalized(point, in: rect)
        let annotation = Annotation(
            tool: .sticker,
            points: [normalized, normalized],
            style: style(for: .sticker),
            text: emoji
        )
        annotationStore.add(annotation.mappingY(offset: reviewPageOffset))
        DebugLog.log("sticker: placed \(emoji) at (\(Int(point.x)),\(Int(point.y)))")
    }

    /// Open the emoji grid next to the click. The popover is transient, so a
    /// click elsewhere (or Escape) cancels it without changing anything.
    func presentStickerPicker(at point: CGPoint) {
        // Close first: the old popover's delegate clears the pending anchor.
        dismissStickerPicker()
        pendingStickerAnchor = point

        // Offscreen harness (no window): a popover needs a window server. The
        // self test drives `placeSticker` through the same commit path.
        guard let window else {
            DebugLog.log("sticker: offscreen, picker suppressed")
            return
        }

        let picker = StickerPickerController()
        // Identity checks: a *previous* popover can finish closing after the
        // new one is already assigned, and its late `onClose` must not clear
        // the new picker or its pending anchor.
        picker.onPick = { [weak self, weak picker] emoji in
            guard let self, let picker, self.stickerPicker === picker else { return }
            let anchor = self.pendingStickerAnchor ?? point
            self.stickerPicker = nil
            self.pendingStickerAnchor = nil
            self.placeSticker(emoji, at: anchor)
        }
        picker.onClose = { [weak self, weak picker] in
            guard let self, let picker, self.stickerPicker === picker else { return }
            self.stickerPicker = nil
            self.pendingStickerAnchor = nil
        }
        stickerPicker = picker
        picker.present(
            anchorRect: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2),
            in: self
        )
        window.makeFirstResponder(self)
    }

    func dismissStickerPicker() {
        stickerPicker?.close()
        stickerPicker = nil
        pendingStickerAnchor = nil
    }

    // MARK: - Tools & history

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        toolStyles[tool] ?? .defaultStyle(for: tool)
    }

    func setStyle(_ style: AnnotationStyle, for tool: AnnotationTool) {
        let next = style.clamped(for: tool)
        toolStyles[tool] = next
        if tool == currentTool {
            updateAnnotationStyleBar()
            if tool.isTextTool { updateTextInputStyle(next) }
        }
    }

    // Control-clicking a tool transfers keyboard focus to its style slider.
    var styleSliderHasFocus: Bool {
        guard let slider = window?.firstResponder as? NSSlider, let bar = toolbar.styleBar else { return false }
        return slider.isDescendant(of: bar)
    }

    func updateAnnotationStyleBar() {
        let canEdit = !recordingMode && !windowConfirmationOnly && (!isScrollActive || isEditingLongImage)
        toolbar.setAnnotationStyle(canEdit && currentTool.supportsStyle ? style(for: currentTool) : nil)
    }

    /// Match one key-down against the configured annotation-tool shortcuts.
    ///
    /// The settings store is optional so the offscreen harness can build an
    /// overlay without touching the user's defaults; in that case the shipped
    /// defaults are the fallback. Bare digits keep their aspect-lock role until
    /// the user finishes selecting a region.
    func handleAnnotationToolShortcut(_ event: NSEvent) -> Bool {
        let carbon = KeyCodeFormatter.carbonModifiers(from: event.modifierFlags)
        let pressed = HotKeyConfiguration(
            keyCode: UInt32(event.keyCode),
            modifiers: carbon
        )
        guard pressed.isAnnotationShortcut else { return false }
        if pressed.annotationDigitIndex != nil, !selectionBorder.hasSelection || selectionBorder.isCreatingSelection { return false }

        // An explicit binding wins, otherwise 0 first releases an active aspect lock.
        let unlocksAspect = lockedAspect != nil && event.charactersIgnoringModifiers == "0"
        let tool: AnnotationTool?
        if let settings {
            tool = settings.annotationTool(matching: pressed, allowDefault: !unlocksAspect)
        } else {
            guard !unlocksAspect, let index = pressed.annotationDigitIndex else { return false }
            tool = AnnotationToolbarLayout.visibleTools.dropFirst(index).first
        }
        guard let tool else { return false }
        performAfterRegionPick { view in
            view.selectTool(tool)
            DebugLog.log("tool: \(pressed.displayString) → \(tool.rawValue)")
        }
        return true
    }

    func selectTool(_ tool: AnnotationTool) {
        if sizeEditActive { commitSizeEdit() }
        endAnnotationInput()
        currentTool = tool
        toolbar.setCurrentTool(tool)
        layoutSelection()
    }

    /// Preserve typed text, but a pending sticker or unfinished stroke has no final placement.
    func endAnnotationInput() {
        commitTextInput()
        dismissStickerPicker()
        if isPainting {
            isPainting = false
            activeStroke = nil
            annotationCanvas.draft = nil
        }
    }

    var hasPrivacyMask: Bool { annotationStore.annotations.contains { $0.isPrivacyMask } }

    var canStartScroll: Bool {
        onStartScroll != nil && selectionBorder.hasSelection && !isScrollActive && !hasPrivacyMask
    }

    // Only new, user-selected crops start a review. Layout, moves and resizes
    // must leave an applied or cancelled review alone.
    func scanPrivacyIfEnabled() {
        guard settings?.capture.autoPrivacyScan == true, mode == .region, windowSelection.windows.isEmpty,
              !selectionBorder.isCreatingSelection, !autoConfirmOnSelectionEnd, !windowConfirmationOnly else { return }
        scanPrivacy()
    }

    func scanPrivacy() {
        guard privacyReview == nil, !scrollMode, !isScrollActive, !recordingMode else { return }
        selectTool(.move)
        guard let rect = committedRect, !rect.isEmpty else { return }
        let image: CGImage?
        if let recovered = annotationCanvas.recoveredRegion, recovered.rect == rect {
            image = recovered.image
        } else if let base = annotationCanvas.mosaicBaseImage {
            image = CaptureOverlayController.crop(CapturedScreenshot(image: base, scale: 1),
                                                  localRect: rect, screenSize: bounds.size)
        } else {
            image = nil
        }
        let blockSize = style(for: .mosaic).lineWidth
        let review = PrivacyReviewView(frame: bounds, selection: rect, offscreen: rendersOffscreen)
        review.onPreview = { [weak self] regions in
            self?.annotationCanvas.draft = regions.isEmpty ? nil : .privacyMask(regions, blockSize: blockSize)
        }
        review.onFinish = { [weak self] regions in
            guard let self else { return }
            self.privacyReview?.removeFromSuperview()
            self.privacyReview = nil
            self.annotationCanvas.draft = nil
            self.toolbarIsRevealed = true
            self.layoutSelection()
            if self.committedRect == rect, !regions.isEmpty {
                self.annotationStore.add(.privacyMask(regions, blockSize: blockSize))
            }
        }
        privacyReview = review
        updateLoupe(at: nil)
        layoutSelection()
        addSubview(review)
        window?.makeFirstResponder(self)
        review.start(image: image)
    }

    func annotationsChanged() {
        // Adding or undoing a privacy mask changes the number of buttons and
        // can cross a wrapping threshold. Reposition the whole strip together.
        if toolbar.canStartScroll != canStartScroll { layoutSelection() }
        annotationCanvas.annotations = annotationStore.annotations
        let review: ScrollPreviewPod.Review?
        if let image = reviewImage, let rect = committedRect, reviewViewportRows > 0 {
            let ratio = CGFloat(reviewViewportRows) / CGFloat(image.height)
            let documentSize = CGSize(width: rect.width, height: rect.height / ratio)
            let top = reviewPageOffset * rect.height
            review = .init(annotations: annotationStore.annotations.map { $0.mappingY(scale: ratio) },
                           size: documentSize, visibleRows: top..<(top + rect.height))
        } else {
            review = nil
        }
        scrollPod.review = review
        // Keep a draft that predates a store change (undo during painting is
        // impossible from the UI, but the test hooks can do it).
        annotationCanvas.draft = activeStroke
        refreshHistoryButtons()
    }

    func refreshHistoryButtons() {
        toolbar.setHistoryState(
            canUndo: annotationStore.canUndo,
            canRedo: annotationStore.canRedo
        )
    }

    func undoAnnotation() {
        annotationStore.undo()
    }

    func redoAnnotation() {
        annotationStore.redo()
    }

    /// Export coordinates use the selection size and the document’s top-left origin.
    var annotationsForExport: [Annotation] { annotationStore.annotations }

    func finishAnnotationEditing() -> [Annotation] {
        commitTextInput()
        return annotationsForExport
    }

}
