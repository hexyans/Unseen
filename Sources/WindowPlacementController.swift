import AppKit

enum WindowPlacementMode {
    case held, controlHeld, menu
}

struct WindowPlacementPointer {
    let location: CGPoint
    let screenFrame: CGRect
    let visibleFrame: CGRect
}

struct WindowPlacementChoice: Equatable {
    let zone: WindowPlacementZone
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let maximizeAt: ContinuousClock.Instant?
    private let windowSize: CGSize
    var cycle = 0

    var frame: CGRect { zone.frame(in: visibleFrame, cycle: cycle, windowSize: windowSize) }

    init?(_ pointer: WindowPlacementPointer?, windowSize: CGSize, previous: WindowPlacementChoice? = nil,
          now: ContinuousClock.Instant = .now) {
        guard let pointer, !pointer.visibleFrame.isEmpty else { return nil }
        let prior = previous?.screenFrame == pointer.screenFrame ? previous : nil
        guard let hit = WindowPlacementLayout.zone(at: pointer.location, in: pointer.screenFrame,
                                                   previous: prior?.zone) else { return nil }
        // Use the same deadline on motion, timer wake-up and release. A delayed
        // wake-up must not change which action a release selects.
        if hit == .center {
            let deadline = prior?.maximizeAt ?? now + .milliseconds(600)
            maximizeAt = deadline
            zone = now >= deadline ? .maximize : .center
        } else {
            maximizeAt = nil
            zone = hit
        }
        self.windowSize = windowSize
        screenFrame = pointer.screenFrame
        visibleFrame = pointer.visibleFrame
    }
}

@MainActor
protocol WindowPlacementSurface: AnyObject {
    var keyWindow: NSWindow? { get }
    func sample() -> WindowPlacementPointer?
    func start(mode: WindowPlacementMode, _ event: @escaping (WindowPlacementInputEvent) -> Void)
    func preview(_ choice: WindowPlacementChoice)
    func stop()
}

@MainActor
private final class DesktopPlacementSurface: WindowPlacementSurface {
    private let overlay = WindowPlacementOverlay()
    private let input = WindowPlacementInput()

    var keyWindow: NSWindow? { NSApp.keyWindow }

    func sample() -> WindowPlacementPointer? {
        let location = NSEvent.mouseLocation
        let screens = NSScreen.screens
        // CGRect excludes its maximum edges. Keep the outermost top/right pixel
        // selectable without changing which display owns a shared boundary.
        guard let screen = screens.first(where: { $0.frame.contains(location) }) ??
                screens.first(where: { WindowPlacementLayout.zone(at: location, in: $0.frame) != nil }) else { return nil }
        return WindowPlacementPointer(location: location, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    func start(mode: WindowPlacementMode, _ event: @escaping (WindowPlacementInputEvent) -> Void) {
        input.start(capturesInput: mode != .controlHeld, onEvent: event)
    }

    func preview(_ choice: WindowPlacementChoice) {
        overlay.show(choice)
    }

    func stop() {
        input.stop()
        overlay.hide()
    }
}

@MainActor
final class WindowPlacementController {
    private struct Session {
        let id = UUID()
        let target: WindowResizeTarget
        let mode: WindowPlacementMode
        var choice: WindowPlacementChoice
    }

    private let service: WindowResizeService
    private let surface: any WindowPlacementSurface
    private let selectionFeedback: @MainActor () -> Void
    private let report: @MainActor (Error) -> Void
    private var session: Session?
    private var dwellTask: Task<Void, Never>?
    private var applying = false

    init(service: WindowResizeService = WindowResizeService(),
         surface: any WindowPlacementSurface = DesktopPlacementSurface(),
         selectionFeedback: @escaping @MainActor () -> Void = {
             NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
         },
         report: @escaping @MainActor (Error) -> Void) {
        self.service = service
        self.surface = surface
        self.selectionFeedback = selectionFeedback
        self.report = report
    }

    // The passive Control monitor also sees the capture toolbar shortcut.
    // Do not let target lookup fall through the panel to the window behind it.
    // Live recording and scroll passthrough leave the desktop interactive.
    private func captureOwnsControl(_ mode: WindowPlacementMode) -> Bool {
        guard mode == .controlHeld, let panel = surface.keyWindow as? CaptureOverlayPanel else { return false }
        return !panel.ignoresMouseEvents
    }

    func begin(for pid: pid_t?, mode: WindowPlacementMode) {
        guard session == nil, !applying, !captureOwnsControl(mode) else { return }
        do {
            guard let pid else { throw WindowResizeError.noWindow }
            let target = try service.resolve(pid: pid)
            guard let choice = WindowPlacementChoice(surface.sample(), windowSize: target.currentSize) else { return }
            let started = Session(target: target, mode: mode, choice: choice)
            session = started
            surface.start(mode: mode) { [weak self] event in
                guard let self, self.session?.id == started.id else { return }
                self.handle(event)
            }
            if let active = session, active.id == started.id {
                preview(active.choice, feedback: true)
            }
        } catch {
            // Control also starts ordinary app shortcuts. A passive hold over
            // the desktop or a nonresizable window must leave focus untouched.
            if mode != .controlHeld { report(error) }
        }
    }

    func releaseHotKey() {
        if let session, session.mode != .menu { confirm() }
    }

    func cancelHotKey() {
        if let session, session.mode != .menu { cancel() }
    }

    func cancel() {
        guard session != nil else { return }
        dwellTask?.cancel()
        dwellTask = nil
        session = nil
        surface.stop()
    }

    private func preview(_ choice: WindowPlacementChoice, feedback: Bool) {
        dwellTask?.cancel()
        dwellTask = nil
        // A stationary pointer sends no move events. Re-sample once at the
        // deadline in case the pointer has already left the hub.
        if choice.zone == .center, let deadline = choice.maximizeAt {
            dwellTask = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !Task.isCancelled else { return }
                self?.updateSelection()
            }
        }
        surface.preview(choice)
        if feedback { selectionFeedback() }
    }

    private func handle(_ event: WindowPlacementInputEvent) {
        switch event {
        case .pointerMoved: updateSelection()
        case .cycle: updateSelection(cycling: true)
        case .click:
            if session?.mode == .held { updateSelection(cycling: true) } else { confirm() }
        case .confirm: confirm()
        case .cancel: cancel()
        }
    }

    /// Re-sample on a click or release as well: a final pointer move can arrive
    /// after the Carbon release event. The preview and the commit use one mapping.
    @discardableResult
    private func updateSelection(cycling: Bool = false, feedback: Bool = true) -> Bool {
        guard let active = session else { return false }
        let previous = active.choice
        guard !captureOwnsControl(active.mode),
              var current = WindowPlacementChoice(surface.sample(), windowSize: active.target.currentSize,
                                                  previous: previous) else {
            cancel()
            return false
        }
        let sameSector = current.zone == previous.zone && current.screenFrame == previous.screenFrame
        if sameSector { current.cycle = previous.cycle }
        if cycling && current.zone.supportsCycle { current.cycle = (current.cycle + 1) % 3 }
        if current != previous {
            session?.choice = current
            preview(current, feedback: feedback && (!sameSector || current.cycle != previous.cycle))
        }
        return true
    }

    private func confirm() {
        guard updateSelection(feedback: false), let finished = session else { return }
        applying = true
        cancel()
        Task {
            defer { applying = false }
            do {
                _ = try await service.place(finished.target, in: finished.choice.frame,
                                            zone: finished.choice.zone, visibleFrame: finished.choice.visibleFrame)
            }
            catch { report(error) }
        }
    }
}
