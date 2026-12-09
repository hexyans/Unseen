import AppKit

enum WindowPlacementMode {
    case held, menu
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
    var cycle = 0

    var frame: CGRect { zone.frame(in: visibleFrame, cycle: cycle) }

    init?(_ pointer: WindowPlacementPointer?) {
        guard let pointer, !pointer.visibleFrame.isEmpty,
              let zone = WindowPlacementLayout.zone(at: pointer.location, in: pointer.screenFrame)
        else { return nil }
        self.zone = zone
        screenFrame = pointer.screenFrame
        visibleFrame = pointer.visibleFrame
    }
}

@MainActor
protocol WindowPlacementSurface: AnyObject {
    func sample() -> WindowPlacementPointer?
    func start(_ event: @escaping (WindowPlacementInputEvent) -> Void)
    func preview(_ choice: WindowPlacementChoice)
    func stop()
}

@MainActor
private final class DesktopPlacementSurface: WindowPlacementSurface {
    private let overlay = WindowPlacementOverlay()
    private let input = WindowPlacementInput()

    func sample() -> WindowPlacementPointer? {
        let location = NSEvent.mouseLocation
        let screens = NSScreen.screens
        // CGRect excludes its maximum edges. Keep the outermost top/right pixel
        // selectable without changing which display owns a shared boundary.
        guard let screen = screens.first(where: { $0.frame.contains(location) }) ??
                screens.first(where: { WindowPlacementLayout.zone(at: location, in: $0.frame) != nil }) else { return nil }
        return WindowPlacementPointer(location: location, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    func start(_ event: @escaping (WindowPlacementInputEvent) -> Void) { input.start(onEvent: event) }

    func preview(_ choice: WindowPlacementChoice) {
        overlay.show(zone: choice.zone, screenFrame: choice.screenFrame,
                     visibleFrame: choice.visibleFrame, cycle: choice.cycle)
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
    private let report: @MainActor (Error) -> Void
    private var session: Session?
    private var applying = false

    init(service: WindowResizeService = WindowResizeService(),
         surface: any WindowPlacementSurface = DesktopPlacementSurface(),
         report: @escaping @MainActor (Error) -> Void) {
        self.service = service
        self.surface = surface
        self.report = report
    }

    func begin(for pid: pid_t?, mode: WindowPlacementMode) {
        guard session == nil, !applying else { return }
        do {
            guard let pid else { throw WindowResizeError.noWindow }
            let target = try service.resolve(pid: pid)
            guard let choice = WindowPlacementChoice(surface.sample()) else { return }
            let started = Session(target: target, mode: mode, choice: choice)
            session = started
            surface.start { [weak self] event in
                guard let self, self.session?.id == started.id else { return }
                self.handle(event)
            }
            if let active = session, active.id == started.id { surface.preview(active.choice) }
        } catch { report(error) }
    }

    func releaseHotKey() {
        if session?.mode == .held { confirm() }
    }

    func cancelHotKey() {
        if session?.mode == .held { cancel() }
    }

    func cancel() {
        guard session != nil else { return }
        session = nil
        surface.stop()
    }

    private func handle(_ event: WindowPlacementInputEvent) {
        switch event {
        case .pointerMoved: updateSelection()
        case .cycle: cycle()
        case .click:
            if session?.mode == .held { cycle() } else { confirm() }
        case .confirm: confirm()
        case .cancel: cancel()
        }
    }

    /// Re-sample on a click or release as well: a final pointer move can arrive
    /// after the Carbon release event. The preview and the commit use one mapping.
    @discardableResult
    private func updateSelection() -> Bool {
        guard let previous = session?.choice else { return false }
        guard var current = WindowPlacementChoice(surface.sample()) else {
            cancel()
            return false
        }
        if current.zone == previous.zone && current.screenFrame == previous.screenFrame {
            current.cycle = previous.cycle
        }
        if current != previous {
            session?.choice = current
            surface.preview(current)
        }
        return true
    }

    private func cycle() {
        guard updateSelection(), var choice = session?.choice, choice.zone.supportsCycle else { return }
        choice.cycle = (choice.cycle + 1) % 3
        session?.choice = choice
        surface.preview(choice)
    }

    private func confirm() {
        guard updateSelection(), let finished = session else { return }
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
