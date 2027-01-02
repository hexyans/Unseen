import AppKit
import CoreGraphics

extension WindowPick {
    var isolatedWindow: WindowIdentity? {
        isolatedWindowID.map { WindowIdentity(id: $0, ownerPID: candidate.ownerPID) }
    }
}

/// Root of one screen's capture overlay.
///
/// Its only jobs are: own the four child views, route mouse/keyboard events to
/// them, and keep their frames in sync with the selection. It draws nothing
/// except the optional crosshair (a separate child view). Every piece of
/// chrome lives in its own view, matching the iShot decomposition in
/// `Docs/iShot-capability-map.md` §2.
final class CaptureOverlayView: NSView, NSTextFieldDelegate {
    enum Mode {
        case region
        /// Click windows to add/remove them from a set; Return captures the
        /// set as one composited image. No resize handles by design.
        case multiWindow
    }

    // Window picking is a sub-state of the region overlay, not a third `Mode`.
    //
    // It is deliberately **not** a third `Mode`: the panel lifecycle, the
    // dimming veil, the event router and the whole `SelectionBorderView` drag
    // machine stay exactly as they are. Only this view's event layer changes
    // meaning: the first click on a window **arms** it (outline + "再次单击
    // 确认" capsule) and a second click on that same window captures it.
    //
    // `⌃⌥⌘W` (instant window) and the `窗口截图` overlay
    // (`startsInWindowPick`, one click confirms) never come through this path:
    // the instant one does not use this view at all, and the confirmation
    // overlay's `windowConfirmationOnly` branch returns before arming.

    // MARK: - Callbacks

    /// Selection confirmed with a **terminal** toolbar action (or Return /
    /// double-click, which map to `.copyClosing`). The rectangle is in this
    /// view's coordinates and the annotations are normalised to it, ready to be
    /// flattened into the captured pixels.
    var onConfirm: ((CGRect, [Annotation], CaptureToolbarAction) -> Void)?
    /// "Copy and keep": flatten + pasteboard, but the overlay must stay open.
    /// The view only reports the intent; the controller supplies the pixels
    /// (from the startup snapshot, or a temporary live capture).
    var onCopyKeeping: ((CGRect, [Annotation]) -> Void)?
    /// Multi-window mode: one click toggled a window in/out of the set.
    /// `position` is the view-local frame; the controller converts it.
    var onWindowToggled: ((CGWindowID, CGRect, Bool) -> Void)?
    /// Multi-window mode: Return pressed with the global frames in click order.
    var onWindowsConfirmed: (([MultiWindowSelection.Entry]) -> Void)?
    /// Window picking: the user clicked the highlighted window. The rectangle
    /// is that window's local frame (the controller converts it for delivery).
    var onWindowPicked: ((WindowIdentity, CGRect) -> Void)?
    /// Scroll entry: a finished new selection is reported here instead of
    /// `.ocr` auto-confirm.
    var onSelectionDrawn: ((CGRect, [Annotation]) -> Void)?
    var onStartScroll: ((CGRect) -> Void)? {
        didSet { layoutSelection() }
    }
    /// Toggle the centered automatic wheel control.
    var onScrollToggleAuto: (() -> Void)?
    /// Scrolling capture: 停止, Return, or the second press of the shortcut.
    var onScrollStop: (() -> Void)?
    /// Scrolling capture: 完成 (or Return) after the result is final. This is the
    /// confirmation that actually delivers the long image; until it arrives
    /// nothing has been copied or written.
    var onScrollConfirm: (() -> Void)?
    /// Scrolling capture: the finished result was thrown away (Esc, or the
    /// shortcut). Nothing is delivered and the overlay goes.
    var onScrollClose: (() -> Void)?
    /// Continue the current document when its wheel control or viewport is scrolled.
    var onScrollResume: (() -> Void)?
    /// Scrolling capture: a capture-toolbar action was pressed. The coordinator
    /// finishes the session and delivers the long image with that action.
    var onScrollAction: ((CaptureToolbarAction) -> Void)?
    /// Scrolling capture: 拷贝 with the session still running.
    var onScrollCopyCurrent: (([Annotation]) -> Void)?
    /// Scrolling capture: the user moved or resized the box. The session must
    /// sample the new rectangle (and restart its stitch).
    var onScrollRegionCommitted: ((CGRect) -> Void)?
    /// Available size of the document thumbnail, in points.
    var onScrollPreviewSizeChanged: ((CGSize) -> Void)?
    /// Scrolling capture: forward the wheel to the page under the overlay.
    var onScrollWheel: ((NSEvent) -> Void)?
    var onRecordingStop: (() -> Void)?
    var onCancel: (() -> Void)?

    // MARK: - Configuration

    let mode: Mode

    /// Global AppKit (bottom-left) frame of the screen this overlay covers.
    /// The controller sets it before presenting; window hit testing needs it
    /// to translate Quartz window bounds into local coordinates.
    var screenFrame: CGRect = .zero

    /// Live crosshair state. Seeded from `AppSettings.capture.showCrosshair` and owned
    /// by the toolbar's small switch from there on, so the switch changes what
    /// this capture shows *and* the stored preference.
    var showCrosshair: Bool
    let rendersOffscreen: Bool
    /// The app's settings, when present. The overlay needs them for the two
    /// real controls in the toolbar's left auxiliary group (export shadow +
    /// crosshair).
    /// Optional so the offscreen harness can build an overlay without touching
    /// the user's defaults.
    let settings: AppSettings?
    /// OCR entry point: finishing the *drawing* of a new box confirms
    /// immediately with `.ocr`, without requiring a toolbar click. Resizing or
    /// moving an existing selection still goes through the toolbar.
    let autoConfirmOnSelectionEnd: Bool
    /// `.window` confirmation mode: the overlay is window-only. No rectangle
    /// drag, no F / ratio / Shift-multi; a single click confirms the highlighted
    /// window. `⌃⌥⌘W` does not use this view at all.
    let windowConfirmationOnly: Bool
    /// Whether a plain single click may resolve to a window. Off for OCR /
    /// scroll / recording / beautify / preset, where a stray click must stay a
    /// no-op instead of silently switching to window capture.
    let windowPickEnabled: Bool
    /// 设置 → 截图 → 显示放大镜. The loupe shows the pixels under the pointer at
    /// a fixed zoom while the crosshair is still following the mouse.
    let showLoupe: Bool
    /// Last pointer position in view coordinates. The loupe follows it, and
    /// the freeze/unfreeze paths reuse it so the loupe cannot be left behind.
    var lastPointerPoint: CGPoint? {
        didSet {
            if recordingMode { windowSelection.picks.trackRecordingPointer(in: self, at: lastPointerPoint) }
            updatePointerPresentation()
        }
    }
    /// Keep the selected region and compact toolbar available throughout capture.
    var scrollMode: Bool
    /// 设置 → 滚图 → 显示长图预览.
    let scrollPreviewEnabled: Bool
    /// Live controls have an independent hit target while the overlay passes
    /// wheels to the page. The document preview is always a subview.
    let externalScrollControls: Bool
    /// Region recording: the overlay behaves exactly like a region capture
    /// (drag, arrow nudge, window pick, size chip) but its delivery action is
    /// 开始录制 instead of 拷贝, and nothing starts until the user presses
    /// Return or the toolbar's record button. Closing without confirming never
    /// starts a stream.
    let recordingMode: Bool

    // MARK: - Children (one responsibility each)

    let dimming = DimmingView()
    /// Annotations sit above the veil and below the border, so the eight
    /// handles stay grabbable even where a stroke crosses them.
    let annotationCanvas = AnnotationCanvasView()
    let selectionBorder = SelectionBorderView()
    /// Multi-window mode only. Sits above the veil and replaces the selection
    /// border; hit testing stays on the root view.
    let windowHighlight = WindowHighlightView()
    weak var copyFailureHint: WindowHighlightView?

    let toolbar: CaptureToolbarView
    let indicator = SizeIndicatorView()
    let crosshair = CrosshairView()
    /// The loupe beside the pointer. Hidden unless there is a snapshot to
    /// magnify and the cross is still following the pointer.
    let loupe = LoupeView()
    /// The crosshair's frozen corner, expressed as *which* corner of the
    /// selection it is pinned to (AppKit: x = left/right, y = bottom/top).
    /// Stored as a role rather than a point on purpose: the box can be nudged,
    /// resized, rebuilt by F or by the size chip while the cross is frozen, and
    /// the cross must keep lying exactly on the selection's edges. Nil while
    /// the crosshair follows the pointer.
    struct FrozenCorner {
        var onMaxX: Bool
        var onMinY: Bool
    }
    var frozenCorner: FrozenCorner?
    /// Where the frozen cross currently sits, in view coordinates.
    var frozenCrosshairPoint: CGPoint?
    /// Captured length of the live session, in units of the selection's height.
    ///
    /// Deliberately data only. A live long-capture must not paint anything
    /// extra on the selection: the user asked for no boundary line, no end
    /// ticks, no progress pill and no "captured" tint. The fixed preview card
    /// is the whole progress affordance; the selection stays exactly the box
    /// the user drew.
    var scrollProgressRatio: CGFloat = 0
    /// The fixed viewfinder pod. Its frame is a pure function of the selection;
    /// the picture inside is what moves.
    let scrollPod = ScrollPreviewPod()
    let scrollWheelButton = ScrollWheelButton()
    var isScrollActive = false
    var scrollPhase: ScrollPreviewPod.Phase = .empty
    var reviewImage: CGImage?
    var reviewTopRow = 0
    var reviewViewportRows = 0
    var reviewPageOffset: CGFloat {
        reviewViewportRows > 0 ? CGFloat(reviewTopRow) / CGFloat(reviewViewportRows) : 0
    }
    var isEditingLongImage: Bool { isScrollActive && scrollPhase == .finished }
    var lastNotifiedScrollRect: CGRect?
    var scrollRegionCommitTask: Task<Void, Never>?
    var lastScrollBandSize: CGSize = .zero
    var scrollPointerIsOverToolbar = false
    var privacyReview: PrivacyReviewView?

    // MARK: - Live recording state

    /// Set while a recording session owns this overlay.
    ///
    /// The overlay **is** the recording UI: the user confirms 开始录制 and the
    /// mask, the border, its eight handles, the size chip and (when enabled)
    /// the crosshair stay exactly as they were, so the screen still reads as
    /// the region selector. Only the capture toolbar changes: it is replaced by
    /// the recording HUD (dot / timer / pause / stop), which the controller
    /// centres on `recordingControlFrame`.
    ///
    /// The panels are made click-through for the session — the app being
    /// recorded has to stay usable — so the rectangle cannot be dragged: it is
    /// the stream's source rect. Everything that could still mutate it is
    /// guarded below.
    var isRecordingLive = false
    /// Where the capture toolbar sat when the session began, in this view's
    /// coordinates. The HUD is centred on it, so the toolbar is visually
    /// replaced in place.
    var recordingControlFrame: CGRect = .zero

    // MARK: - Annotation state

    let annotationStore = AnnotationStore()
    var currentTool: AnnotationTool = .move
    /// The stroke being dragged. Committed to the store on mouse-up.
    var activeStroke: Annotation?
    /// True while the mouse-down that started inside the selection is painting
    /// rather than moving/resizing.
    var isPainting = false

    // MARK: - Window hit testing

    var candidateWindows: [WindowCandidate] = []
    var hoverPicker = WindowHoverPicker()
    var usesInjectedHoverPicker = false
    var hoverTask: Task<Void, Never>?
    var pendingHoverPoint: CGPoint?
    var needsFreshHover = false
    var hoveredWindowID: CGWindowID?
    /// Window-pick candidates in this view's coordinates, front-most first.
    var windowPickCandidates: [WindowCandidate] = []
    /// Pointer-screen height for the picker's full-screen helper rules.
    var windowPickScreenHeight: CGFloat = 0
    /// The self test injects a deterministic stack; production must refresh it
    /// from the window server at click time instead.
    var usesInjectedWindowCandidates = false
    var clickProbeForTesting: WindowPickQueue.Measure?
    var clickStackForTesting: (() -> OverlayWindowStack?)?
    /// Region overlay only: the window the first click selected. A second
    /// click on the *same* window captures it; a click anywhere else (or a
    /// drag, or Esc) drops back to normal region drawing.
    var armedWindowPick: WindowPick?
    /// A picked display crop must not be matched to another window of the same size.
    var selectedWindowCrop: (rect: CGRect, window: WindowIdentity?)?
    /// The armed pick that was on screen when the mouse went down. Mouse-up
    /// needs it to tell "second click on the same window" from "clicked
    /// somewhere else", because mouse-down already clears the visual state.
    var armedPickAtPress: WindowPick?
    /// Window hovered by the pointer while no selection exists (iShot's
    /// pre-click highlight). Clicks arm the window; this is the preview.
    /// It carries the picker's rectangle, not the raw frame: a layered window is
    /// trimmed to its opaque content, and the highlight must match what will be
    /// captured.
    var hoveredPick: WindowPick?
    var hoverPoint: CGPoint?
    var selectionSnapping: SelectionSnapping?
    /// iShot's "tap Control to hide the toolbar" state.
    var toolbarSuppressed = false
    var toolbarControlTap = ControlShortcutRecording()
    // AppKit may try an unhandled key again as a key equivalent. Neither
    // pass through a buffered key should interrupt a newer Control press.
    var replayedKey: NSEvent?
    enum PointerCursorMode {
        case overlay, crosshair, arrow, iBeam
    }

    var pointerCursorMode: PointerCursorMode = .crosshair

    // A cursor rect belongs to this overlay window. AppKit restores the
    // receiving window's cursor when the pointer leaves or the overlay closes.
    static let transparentCursor = NSCursor(
        image: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true },
        hotSpot: NSPoint(x: 8, y: 8)
    )
    /// How far outside a committed window the pointer may roam before the arm
    /// is dropped. It has to clear the 12 pt gap to the toolbar, otherwise the
    /// toolbar could never be reached without cancelling the selection.
    static let armedLeaveSlop: CGFloat = 24
    /// Click → armed-highlight timing, off unless `UNSEEN_CLICK_TIMING`
    /// is set. The numbers land in the same trace file as the rest of `DebugLog`.
    static let clickTimingEnabled =
        ProcessInfo.processInfo.environment["UNSEEN_CLICK_TIMING"] != nil
    /// `mouseDown` of the click currently being resolved.
    var pressStartedAt: CFAbsoluteTime?
    /// iShot's 0.5 s toolbar popup delay. Offscreen renders and the self test
    /// bypass it so screenshots stay deterministic; production waits.
    static let toolbarRevealDelay: TimeInterval = 0.5
    var toolbarRevealTask: Task<Void, Never>?
    var toolbarIsRevealed = false
    /// iShot's number-key ratio lock (nil = free).
    var lockedAspect: CGFloat?
    /// Per-tool style overrides from the annotation style panel. Missing tools
    /// fall back to `AnnotationStyle.defaultStyle(for:)`.
    var toolStyles: [AnnotationTool: AnnotationStyle] = [:]
    /// A successful Shift selection or an invalidated pick consumed the gesture.
    var suppressMouseUp = false
    /// Mouse-down origin for the click-vs-drag decision.
    var pressOrigin: CGPoint?
    var draggedSelection = false
    /// The selection as it was at mouse-down, so mouse-up can tell a real
    /// gesture (which may freeze the crosshair) from a bare click.
    var pressSelectionRect: CGRect = .zero
    /// A click dismissing a box or continuing a missed pick may still
    /// start a new region, but may not pick a window on release.
    var pickOnRelease = false
    var confirmationTarget: WindowPick?
    var confirmationIntent: WindowPickQueue.Intent { .confirmation(ObjectIdentifier(self)) }
    var windowSelection = MultiWindowSelection()
    var lastWindowRefresh: TimeInterval = 0
    var trackingArea: NSTrackingArea?
    var cursorTrackingArea: NSTrackingArea?

    // MARK: - Inline text input

    /// The field editor for `.text` / `.note`, created on click and removed on
    /// Enter (commit) or Escape (discard).
    var textInputField: NSTextField?
    /// Click point in view coordinates: the annotation anchor.
    var textInputAnchor: CGPoint?
    /// Local key monitor active while the field exists. The field editor's
    /// delegate forwarding for Return/Escape is unreliable in a non-activating
    /// panel, so the monitor is the authoritative commit/cancel path.
    var textKeyMonitor: Any?

    // MARK: - Editable size chip

    /// True while the size chip is a two-field editor. The chip's click grammar
    /// lives at this event router (like window picking and the inline text
    /// field) so it can pre-empt the region drag machine entirely.
    var sizeEditActive = false
    /// The mouse cycle that opened the editor must not also start a box or
    /// resolve a window tap.
    var sizeEditConsumedClick = false
    /// Local key monitor active while editing: Return commits, Escape cancels,
    /// Tab moves between width and height. The field editor of a
    /// non-activating panel is not authoritative for these keys, exactly like
    /// the inline text field above.
    var sizeEditKeyMonitor: Any?

    // MARK: - Click placement (counter / sticker)

    /// The live emoji popover. Only one exists at a time; a second click on the
    /// sticker tool moves it rather than stacking popovers.
    var stickerPicker: StickerPickerController?
    /// View-space point the picker was opened at. The chosen emoji lands here.
    var pendingStickerAnchor: CGPoint?

    /// Allow slight pointer movement while clicking a window. An explicit
    /// rectangle drag is handled separately down to one physical pixel.
    static let singleTapSlop: CGFloat = 4

    // MARK: - Init

    init(
        frame: NSRect,
        mode: Mode,
        prefilledSelection: CGRect? = nil,
        showCrosshair: Bool,
        rendersOffscreen: Bool,
        baseImage: CGImage? = nil,
        baseImageScale: CGSize = .zero,
        autoConfirmOnSelectionEnd: Bool = false,
        startsInWindowPick: Bool = false,
        windowPickEnabled: Bool = true,
        showLoupe: Bool = true,
        scrollMode: Bool = false,
        scrollPreviewEnabled: Bool = true,
        externalScrollControls: Bool = false,
        recordingMode: Bool = false,
        settings: AppSettings? = nil
    ) {
        self.mode = mode
        self.showCrosshair = showCrosshair
        self.settings = settings
        self.rendersOffscreen = rendersOffscreen
        self.autoConfirmOnSelectionEnd = autoConfirmOnSelectionEnd
        self.windowConfirmationOnly = startsInWindowPick
        self.windowPickEnabled = windowPickEnabled
        self.showLoupe = showLoupe
        self.scrollMode = scrollMode
        self.scrollPreviewEnabled = scrollPreviewEnabled
        self.externalScrollControls = externalScrollControls
        self.recordingMode = recordingMode
        self.toolbar = CaptureToolbarView(offscreen: rendersOffscreen)
        super.init(frame: frame)
        selectionBorder.pixelScale = max(1, baseImageScale.width)

        // Set the recording tools before the plate's first measurement.
        toolbar.isRecordingMode = recordingMode
        if recordingMode { toolbar.setRecordingAudioSettings(settings?.recording) }
        toolbar.setToolShortcuts(settings: settings)

        wantsLayer = true

        dimming.frame = bounds
        dimming.autoresizingMask = [.width, .height]
        addSubview(dimming)

        annotationCanvas.frame = bounds
        annotationCanvas.autoresizingMask = [.width, .height]
        annotationCanvas.mosaicBaseImage = baseImage
        annotationCanvas.mosaicImageScale = baseImageScale
        addSubview(annotationCanvas)

        // The crosshair is a coordinate readout: it belongs above the veil, the
        // captured pixels and the annotations, but **under** every piece of
        // chrome the user has to see and grab. In particular it is under the
        // selection border, so the eight blue handles are never sliced by a
        // line that happens to run through a corner. Drawing order *is* the
        // z-order here; there is no separate layer for the handles.
        crosshair.frame = bounds
        crosshair.autoresizingMask = [.width, .height]
        crosshair.isHidden = !crosshairWanted
        addSubview(crosshair)

        selectionBorder.frame = bounds
        selectionBorder.autoresizingMask = [.width, .height]
        addSubview(selectionBorder)

        windowHighlight.frame = bounds
        windowHighlight.autoresizingMask = [.width, .height]
        windowHighlight.isHidden = true
        addSubview(windowHighlight)

        // Offscreen rendering uses the same thumbnail and wheel switch as the
        // live session's independent windows.
        scrollPod.isHidden = true
        addSubview(scrollPod)
        scrollWheelButton.isHidden = true
        addSubview(scrollWheelButton)
        scrollWheelButton.onPress = { [weak self] in
            guard let self else { return }
            if self.scrollPhase == .finished { self.onScrollResume?() }
            self.onScrollToggleAuto?()
        }
        scrollPod.onNavigateDocument = { [weak self] fraction in self?.navigateScrollDocument(to: fraction) }
        // The card can shrink once the page is longer than the selection, and
        // the session composes its band at exactly the size the card draws.
        scrollPod.onDrawnSizeChange = { [weak self] size in
            guard let self else { return }
            self.adoptScrollBandSize(ScrollPreviewPod.bandSize(forCardSize: size, backingScale: self.window?.backingScaleFactor ?? 1))
        }

        loupe.frame = bounds
        loupe.autoresizingMask = [.width, .height]
        loupe.isHidden = true
        loupe.magnifiedImage = baseImage
        loupe.imageScale = baseImageScale
        // The magnified pixels stay readable where the guides cross the card.
        addSubview(loupe)

        toolbar.isHidden = true
        addSubview(toolbar)

        indicator.isHidden = true
        addSubview(indicator)
        indicator.onFieldAction = { [weak self] in
            self?.commitSizeEdit()
        }
        indicator.onPreferredSizeChange = { [weak self] in
            // The chip changed width (read-only ↔ editor); re-run placement so
            // it still dodges the toolbar and the screen edge.
            self?.layoutSelection()
        }

        toolbar.onAction = { [weak self] action in
            self?.toolbarAction(action)
        }
        toolbar.onToolSelected = { [weak self] tool in
            self?.selectTool(tool)
        }
        if !scrollMode && !recordingMode && !windowConfirmationOnly {
            toolbar.onPrivacyScan = { [weak self] in self?.scanPrivacy() }
        }
        toolbar.onUndo = { [weak self] in
            self?.undoAnnotation()
        }
        toolbar.onRedo = { [weak self] in
            self?.redoAnnotation()
        }
        toolbar.onStyle = { [weak toolbar] in toolbar?.styleBar?.focusFirstControl() }
        toolbar.onStyleChange = { [weak self] style in
            guard let self else { return }
            self.setStyle(style, for: self.currentTool)
        }
        // Left auxiliary group: the chip is the same `SizeIndicatorView` the
        // overlay has always owned, placed in the plate's reserved slot. The
        // steppers, the shadow menu and the crosshair switch all report through
        // callbacks so the toolbar keeps knowing nothing about selections or
        // preferences.
        toolbar.onSizeChipTap = { [weak self] in
            self?.handleSizeChipTap()
        }
        toolbar.onStepSize = { [weak self] delta in
            self?.stepSelectionSize(by: delta)
        }
        // Other displays can change these preferences during the same capture.
        toolbar.shadowSelection = { [weak settings] in
            (Self.shadowLevel(for: settings), settings?.capture.shadowStyle ?? .light)
        }
        toolbar.onShadowLevelChanged = { [weak self] level in
            self?.applyShadowLevel(level)
        }
        toolbar.onShadowStyleChanged = { [weak self] style in
            self?.settings?.capture.shadowStyle = style
        }
        toolbar.onCrosshairToggled = { [weak self] on in
            self?.applyCrosshairVisibility(on)
        }
        toolbar.onUserMoved = { [weak self] in
            self?.layoutSelection()
        }
        // AppKit can consume the key-up while a context menu is tracking.
        toolbar.onControlClick = { [weak self] in self?.resetToolbarControlTap() }
        let radius: CGFloat = settings?.capture.cornerRadiusEnabled == true ? (settings?.capture.exportCornerRadius ?? 0) : 0
        indicator.cornerRadiusValue = radius
        selectionBorder.cornerRadius = radius
        dimming.holeCornerRadius = radius
        indicator.onCornerRadiusChanged = { [weak self] radius in
            guard let self else { return }
            self.selectionBorder.cornerRadius = radius
            self.dimming.holeCornerRadius = radius
            self.settings?.capture.cornerRadiusEnabled = radius > 0
            self.settings?.capture.cornerRadius = radius
        }
        toolbar.setCrosshairOn(showCrosshair)
        if !rendersOffscreen {
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(applicationActivityChanged(_:)),
                               name: NSApplication.didBecomeActiveNotification, object: NSApp)
            center.addObserver(self, selector: #selector(applicationActivityChanged(_:)),
                               name: NSApplication.didResignActiveNotification, object: NSApp)
        }

        annotationStore.onChange = { [weak self] in
            self?.annotationsChanged()
        }

        if let prefilledSelection, !prefilledSelection.isEmpty {
            selectionBorder.setSelection(prefilledSelection)
        }

        if mode == .multiWindow {
            dimming.dimAlpha = 0.30
            selectionBorder.isHidden = true
            annotationCanvas.isHidden = true
            windowHighlight.isHidden = false
            windowHighlight.hint = "点击窗口加入选择 · 回车合成 · Esc 取消"
        }

        // `.window` mode never presents this view: it captures immediately with
        // `InstantCaptureKind.window`. A single click inside ordinary region
        // capture is resolved by `mouseUp` below.

        layoutSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if isScrollActive {
            if let viewport = annotationCanvas.selectionImage, let rect = committedRect {
                context.draw(viewport, in: rect)
            }
        } else if !scrollMode, !recordingMode, !windowConfirmationOnly, mode == .region {
            if let recovered = annotationCanvas.recoveredRegion, recovered.rect == committedRect {
                context.draw(recovered.image, in: recovered.rect)
            } else if let image = annotationCanvas.mosaicBaseImage {
                context.draw(image, in: bounds)
            }
        }
    }

    func retainRegionPixels(_ image: CGImage, in rect: CGRect) {
        annotationCanvas.recoveredRegion = (rect, image)
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Layout

    override func layout() {
        super.layout()
        dimming.frame = bounds
        selectionBorder.frame = bounds
        windowHighlight.frame = bounds
        loupe.frame = bounds
        crosshair.frame = bounds
        layoutSelection()
    }

    /// Keep dimming, border, toolbar and indicator in agreement. Called after
    /// every drag tick so the toolbar visibly follows the selection; nothing
    /// is frozen at mouse-up.
    func layoutSelection() {
        defer { updatePointerPresentation() }
        if selectionBorder.hasSelection || armedWindowPick != nil || !windowSelection.windows.isEmpty { cancelRegionHover() }
        let rect = selectionBorder.selectionRect
        if selectedWindowCrop?.rect != rect { selectedWindowCrop = nil }
        if annotationCanvas.selectionRect != rect,
           annotationCanvas.recoveredRegion != nil || (isScrollActive && annotationCanvas.selectionImage != nil) {
            setNeedsDisplay(annotationCanvas.selectionRect)
            setNeedsDisplay(rect)
        }
        // No box, no freeze — unless a window is armed: an armed window *is* a
        // settled selection, it just lives in `armedWindowPick` instead of the
        // border. Unfreezing there was what put the cross back under the pointer
        // the moment a window was clicked.
        if !selectionBorder.hasSelection {
            if let armedWindowPick, frozenCorner != nil {
                applyFrozenCrosshair(for: armedWindowPick.rect)
            } else {
                unfreezeCrosshair()
            }
        } else if frozenCorner != nil {
            // The box moved without a drag (arrow-key nudge, F, the size chip,
            // the ratio lock). A frozen cross is a *coordinate readout*, so it
            // has to travel with the corners it names instead of being left
            // behind on the old ones.
            applyFrozenCrosshair(for: rect)
        }

        // An armed window and a live rectangle cannot coexist: any path that
        // produced a selection (drag, F, prefilled, test seam) means the user
        // went back to ordinary region drawing.
        if selectionBorder.hasSelection, armedWindowPick != nil {
            armedWindowPick = nil
        }

        if !isScrollActive {
            scrollPod.isHidden = true
            scrollWheelButton.isHidden = true
        }

        // A live recording keeps the selector's chrome and drops only the
        // capture toolbar, which the recording HUD replaces in place.
        if isRecordingLive {
            layoutRecordingChrome(for: rect)
            return
        }

        // Multi-window mode has no rectangle selection at all; the highlight
        // view owns the whole screen and the toolbar/indicator stay hidden.
        if mode == .multiWindow {
            dimming.selectionRect = .zero
            annotationCanvas.isHidden = true
            toolbar.isHidden = true
            indicator.isHidden = true
            crosshair.isHidden = true
            updateWindowHighlights()
            return
        }

        // A Shift set can temporarily cover a crop on a different display.
        // Keep its drafts intact until the user returns to that crop.
        let selectingWindows = !windowSelection.windows.isEmpty
        if selectionBorder.isHidden != selectingWindows { selectionBorder.isHidden = selectingWindows }
        if let field = textInputField, field.isHidden != selectingWindows { field.isHidden = selectingWindows }
        if let review = privacyReview, review.isHidden != selectingWindows { review.isHidden = selectingWindows }
        if selectingWindows {
            cancelToolbarReveal()
            // A hidden preview is no longer the window the next click can see.
            hoveredPick = nil
            hoverPoint = nil
            dimming.selectionRect = .zero
            annotationCanvas.selectionRect = .zero
            toolbar.isHidden = true
            indicator.isHidden = true
            crosshair.isHidden = true
            windowHighlight.isHidden = false
            updateWindowHighlights()
            return
        }

        // Armed: the first click picked this window. From here on it *is* the
        // selection: the same toolbar, indicator, Return key and annotation
        // surface as a dragged box, computed from `committedRect`. The capsule
        // still asks for the second click, and the crosshair is gone.
        if let armedWindowPick, !selectionBorder.hasSelection {
            let rect = armedWindowPick.rect
            dimming.selectionRect = rect
            annotationCanvas.selectionRect = rect
            crosshair.isHidden = true
            windowHighlight.isHidden = false
            windowHighlight.entries = [
                WindowHighlightView.Entry(
                    frame: rect,
                    selected: true,
                    hovered: true
                )
            ]
            // No window title / app name here: the highlight already says
            // *which* window is armed, and the owner's titles are their own
            // content (a terminal title is the command that is running, not
            // something this overlay should echo back).
            windowHighlight.hint = recordingMode
                ? "回车开始录制 · Esc 取消"
                : "再次单击确认截取 · Esc 取消"
            windowHighlight.hintAnchor = hoverPoint
            layoutCommittedChrome(for: rect, revealImmediately: true)
            return
        }

        // iShot's pre-click state: with no selection, the window under the
        // pointer is punched out of the veil and outlined, with a hint capsule.
        // It does not change the click semantics: mouse-up arms the window.
        if let hoveredPick, !selectionBorder.hasSelection {
            dimming.selectionRect = hoveredPick.rect
            annotationCanvas.selectionRect = .zero
            toolbar.isHidden = true
            indicator.isHidden = true
            crosshair.isHidden = !crosshairWanted
            windowHighlight.isHidden = false
            windowHighlight.entries = [
                WindowHighlightView.Entry(
                    frame: hoveredPick.rect,
                    selected: false,
                    hovered: true
                )
            ]
            // Size only, never the window's title or owner name. The title is
            // the *other* app's content (a terminal shows the running command,
            // an editor the file); echoing it back looked like the overlay was
            // advertising an unrelated name. The punched-out highlight plus the
            // outline is what identifies the target.
            let size = hoveredPick.rect.size
            if windowConfirmationOnly {
                windowHighlight.hint =
                    "单击确认 \(Int(size.width))×\(Int(size.height)) · Esc 退出"
            } else if recordingMode {
                windowHighlight.hint =
                    "单击选中 \(Int(size.width))×\(Int(size.height)) · 回车录制"
            } else {
                windowHighlight.hint =
                    "单击框选 \(Int(size.width))×\(Int(size.height))"
            }
            windowHighlight.hintAnchor = hoverPoint
            return
        }

        windowHighlight.entries = []
        windowHighlight.hint = ""
        windowHighlight.hintAnchor = nil
        windowHighlight.isHidden = true

        dimming.selectionRect = rect
        // The canvas scales stored normalised points to the new rect, so a
        // handle drag moves the annotations with the selection.
        annotationCanvas.selectionRect = rect

        let hasChrome = !rect.isEmpty
        indicator.isHidden = !hasChrome
        crosshair.isHidden = !crosshairWanted

        // A quick drag can enter review before the delayed toolbar reveal fires.
        guard hasChrome, privacyReview == nil else {
            cancelToolbarReveal()
            toolbar.isHidden = true
            if !hasChrome {
                toolbarIsRevealed = false
                toolbar.resetUserOffset()
            }
            indicator.isHidden = true
            refreshCrosshairExclusions()
            return
        }

        layoutCommittedChrome(for: rect, revealImmediately: false)
        if isScrollActive { layoutScrollPod(for: rect) }
        refreshCrosshairExclusions()
        if isScrollActive, rect != lastNotifiedScrollRect {
            scheduleScrollRegionCommit(rect)
        }
    }

    func scheduleToolbarReveal() {
        guard toolbarRevealTask == nil else { return }
        toolbarRevealTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(
                nanoseconds: UInt64(Self.toolbarRevealDelay * 1_000_000_000)
            )
            guard !Task.isCancelled else { return }
            self.toolbarRevealTask = nil
            self.toolbarIsRevealed = true
            self.toolbar.alphaValue = 0
            self.toolbar.isHidden = false
            self.refreshCrosshairExclusions()
            self.updatePointerPresentation()
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0.12
            self.toolbar.animator().alphaValue = 1
            NSAnimationContext.endGrouping()
        }
    }

    func cancelToolbarReveal() {
        toolbarRevealTask?.cancel()
        toolbarRevealTask = nil
    }

    // MARK: - The committed rectangle

    var selectionRevision: UInt64 { selectionBorder.selectionRevision }

    /// Screenshot edits use a single adjustable crop. Recording can also use
    /// the window it is tracking as its source rectangle.
    var committedRect: CGRect? {
        let selection = selectionBorder.selectionRect
        if selectionBorder.hasSelection {
            return selection
        }
        if let armedWindowPick, !selectionBorder.hasSelection {
            return armedWindowPick.rect
        }
        return nil
    }

    /// Lay out the floating chrome for one committed rectangle.
    ///
    /// `revealImmediately` is the armed-window rule: the click that commits the
    /// window is itself the "selection settled" event, so waiting another 0.5 s
    /// would hide the toolbar behind the user's next move. A dragged box keeps
    /// iShot's delayed reveal.
    func layoutCommittedChrome(for rect: CGRect, revealImmediately: Bool) {
        // Assigning either flag invalidates every button even when only the origin moves.
        let scrollAvailable = canStartScroll
        if toolbar.canStartScroll != scrollAvailable { toolbar.canStartScroll = scrollAvailable }
        let hadSliderFocus = styleSliderHasFocus
        if toolbarSuppressed {
            cancelToolbarReveal()
            toolbar.isHidden = true
        } else if revealImmediately || rendersOffscreen || toolbarIsRevealed {
            cancelToolbarReveal()
            toolbar.isHidden = false
            toolbar.alphaValue = 1
        } else {
            toolbar.isHidden = true
            scheduleToolbarReveal()
        }

        if toolbar.isScrollingCapture != isScrollActive { toolbar.isScrollingCapture = isScrollActive }
        updateAnnotationStyleBar()
        // AppKit leaves the panel itself as first responder when a focused
        // slider disappears. Keep subsequent shortcuts on this canvas.
        if hadSliderFocus, let window, window.firstResponder === window {
            window.makeFirstResponder(self)
        }
        let placement = toolbar.placement(for: rect, screenBounds: bounds)
        if toolbar.frame.size != placement.size {
            toolbar.frame = placement
        } else if toolbar.frame.origin != placement.origin {
            toolbar.setFrameOrigin(placement.origin)
        }
        toolbar.layoutSubtreeIfNeeded()

        indicator.text = SizeIndicatorView.text(for: rect.size)
        indicator.alphaValue = 1
        indicator.isHidden = toolbarSuppressed
        indicator.frame = indicator.placement(for: rect, screenBounds: bounds, avoiding: toolbar.frame)
        updateLoupe(at: lastPointerPoint)
    }

}
