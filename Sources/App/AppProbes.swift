import AppKit

extension AppDelegate {
    func runStandaloneProbe() -> Bool {
        #if UNSEEN_SELFTEST
        // Offscreen overlay verification. Gated by an environment variable;
        // it renders PNGs and drives synthetic events, then exits without
        // touching the database or the window server.
        if OverlaySelfTest.isRequested {
            NSApp.setActivationPolicy(OverlaySelfTest.isOffscreenOnly ? .prohibited : .accessory)
            DispatchQueue.main.async {
                // The harness is async now: the recording group records real
                // SCStream sessions and reads the files back with AVURLAsset.
                Task { @MainActor in
                    let code = await OverlaySelfTest.run()
                    exit(code)
                }
            }
            return true
        }
        #endif

        // Support hook: report what this exact bundle is allowed to do, then
        // exit. Used to tell whether TCC grants survived an install/move.
        if ProcessInfo.processInfo.environment["UNSEEN_PERMCHECK"] != nil {
            print("bundle          : \(Bundle.main.bundlePath)")
            print("identifier      : \(Bundle.main.bundleIdentifier ?? "?")")
            print("screen capture  : \(ScreenCapture.hasScreenRecordingPermission)")
            print("accessibility   : \(PasteboardWriter.isAccessibilityTrusted)")
            let probe = AppSettings()
            print("showInDock      : \(probe.showInDock)")
            print("menuBarIcon     : \(probe.menuBarIconVisible)")
            print("appearanceStyle : \(probe.appearanceStyle)")
            let raw = UserDefaults.standard.bool(forKey: "showInDock")
            print("rawShowInDock   : \(raw)")
            exit(0)
        }

        #if UNSEEN_SELFTEST
        // Support hook: run one real scrolling capture over a fixed rectangle
        // instead of the interactive selection, and dump every sampled frame.
        if ScrollCaptureProbe.isRequested {
            ScrollCaptureProbe.run()
        }

        // Support hook: answer "which window would 窗口截图 pick here, and why
        // not the others?" without running an interactive capture.
        // `UNSEEN_PICK_PROBE` is either `pointer` (default) or an
        // AppKit global `x,y`.
        if let raw = ProcessInfo.processInfo.environment["UNSEEN_PICK_PROBE"] {
            let point: CGPoint
            if raw.isEmpty || raw == "pointer" {
                point = NSEvent.mouseLocation
            } else {
                let parts = raw.split(separator: ",").compactMap { Double($0) }
                guard parts.count == 2 else {
                    print("pick-probe : unreadable point \(raw); expected 'pointer' or 'x,y'")
                    exit(2)
                }
                point = CGPoint(x: parts[0], y: parts[1])
            }
            Task { @MainActor in
                _ = await self.printWindowPickLedger(at: point, label: "pick-probe")
                exit(0)
            }
            return true
        }

        // Support hook: run the real zero-UI window capture at a point (or at
        // the pointer) and report the pixels that landed on the pasteboard.
        // `UNSEEN_INSTANT_PROBE` is `pointer` or an AppKit `x,y`.
        if let raw = ProcessInfo.processInfo.environment["UNSEEN_INSTANT_PROBE"] {
            let point: CGPoint
            if raw.isEmpty || raw == "pointer" {
                point = NSEvent.mouseLocation
            } else {
                let parts = raw.split(separator: ",").compactMap { Double($0) }
                guard parts.count == 2 else {
                    print("instant-probe: unreadable point \(raw); expected 'pointer' or 'x,y'")
                    exit(2)
                }
                point = CGPoint(x: parts[0], y: parts[1])
            }
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async {
                Task { @MainActor in
                    let coordinator = CaptureCoordinator(settings: AppSettings())
                    guard let task = coordinator.startInstant(.window, pointer: point) else {
                        print("instant-probe: coordinator refused (busy)")
                        exit(1)
                    }
                    let result = await task.value
                    print("instant-probe: succeeded=\(result.succeeded) "
                        + "window=\(result.windowNumber.map(String.init) ?? "-") "
                        + "pixels=\(Int(result.pixelSize.width))×\(Int(result.pixelSize.height)) "
                        + "error=\(result.error?.localizedDescription ?? "-")")
                    let pasted = NSPasteboard.general
                        .readObjects(forClasses: [NSImage.self], options: nil)?
                        .first as? NSImage
                    let reps = pasted?.representations.compactMap { $0 as? NSBitmapImageRep } ?? []
                    print("instant-probe: pasteboard="
                        + "\(reps.map(\.pixelsWide).max() ?? 0)×\(reps.map(\.pixelsHigh).max() ?? 0)")
                    exit(result.succeeded ? 0 : 1)
                }
            }
            return true
        }
        #endif
        return false
    }

    func runLaunchProbe() -> Bool {
        #if UNSEEN_SELFTEST
        // Support hook: prove, inside the real app, that the window picker
        // treats the app's own main window as capturable while every capture
        // surface stays excluded. Runs instead of the interactive session and
        // exits when done. Test-only; see `scheduleOwnWindowProbe`.
        if ProcessInfo.processInfo.environment["UNSEEN_OWN_PROBE"] != nil {
            scheduleOwnWindowProbe()
            return true
        }

        // Support hook: open straight to a page, e.g. UNSEEN_OPEN=pins,
        // or to a settings page by name, e.g. UNSEEN_OPEN=ocr.
        //
        // The four capture modes are no longer left-column pages: they are rows
        // of 截图 → 截图. Every old name therefore opens that one page with
        // the matching row selected — including the pre-2026-10 "screenshot".
        scheduleStatusMenuProbeIfRequested()
        let legacyCaptureTools = CaptureToolMode.legacyOpenNames
        var openedPage = false
        if let raw = ProcessInfo.processInfo.environment["UNSEEN_OPEN"] {
            if let tool = legacyCaptureTools[raw] {
                app.navigation.captureTool = tool
                app.mainWindow.show(section: .capture)
                openedPage = true
            } else if let section = NavigationSection(rawValue: raw) {
                app.mainWindow.show(section: section)
                openedPage = true
            } else if let page = SettingsSection(rawValue: raw),
                      let item = NavItem(rawValue: page.rawValue) {
                // Settings pages are navigation *items*, not sections, so set
                // the item directly — `show(.settings)` alone lands on 通用.
                app.navigation.item = item
                app.mainWindow.show(section: .settings)
                openedPage = true
            }
        }
        if openedPage {
            // Optional companion to UNSEEN_OPEN: jumps straight to one
            // settings group. Used by the UI checks in Scripts.
            if let group = ProcessInfo.processInfo.environment["UNSEEN_GROUP"], !group.isEmpty {
                app.navigation.groupID = group
            }
            scheduleCaptureProbeIfRequested()
            return true
        }

        // Support hook: fire one global-hotkey handler by name, then exit. Lets
        // an automated check exercise a real hotkey path (open the panel, start
        // a capture…) without synthesising key events, which needs its own
        // Accessibility grant. `UNSEEN_FIRE_HOTKEY=openPanel`.
        if let name = ProcessInfo.processInfo.environment["UNSEEN_FIRE_HOTKEY"] {
            guard let action = Self.hotKeyAction(named: name) else {
                print("fired=false action=\(name) (unknown, nothing fired)")
                exit(1)
            }
            let fired = GlobalHotKeyCenter.shared.fireForTesting(action)
            print("fired=\(fired) action=\(name)")
            // A scrolling capture is a *session*, not a one-shot panel: exiting
            // here would tear down the overlay before it could be used, so the
            // probe stays resident for it and quits for everything else.
            if action != .scroll {
                exit(fired ? 0 : 1)
            }
        }

        scheduleCaptureProbeIfRequested()
        return false
        #else
        return false
        #endif
    }

    #if UNSEEN_SELFTEST
    /// Support hook: pop the status-bar menu open after launch so a screenshot
    /// shows the real menu (used by the 菜单栏 verification captures). Test-only.
    private func scheduleStatusMenuProbeIfRequested() {
        guard ProcessInfo.processInfo.environment["UNSEEN_STATUS_MENU"] == "1" else { return }
        step(after: 1.0) { [weak self] in
            guard let self, let button = self.statusItem.button,
                  let menu = self.statusItem.menu else { return }
            DebugLog.log("status menu probe: popping up the status menu")
            menu.popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: button.bounds.height + 6),
                in: button
            )
        }
    }

    /// Support hook: start one capture mode shortly after launch so the live
    /// overlay can be inspected. `UNSEEN_CAPTURE_PROBE=region` or
    /// `fullScreen`. Test-only.
    private func scheduleCaptureProbeIfRequested() {
        guard let raw = ProcessInfo.processInfo.environment["UNSEEN_CAPTURE_PROBE"],
              let mode = CaptureMode(rawValue: raw) else { return }
        step(after: 1.4) { [weak self] in
            DebugLog.log("capture probe: starting \(raw)")
            self?.commands.send(.capture(.selection(mode)))
        }
    }

    // MARK: - Own-window probe

    /// Support hook: prove this app's own-window rule on the real app.
    ///
    /// The window picker must keep the capture surfaces (overlay, clipboard
    /// panel, pins, HUDs) out of the candidate set, while the app's own main
    /// window — ordinary content the user may want to screenshot — stays
    /// selectable. `UNSEEN_OWN_PROBE=main` prints the picker ledger for
    /// the main window's centre and captures it; `=all` also opens the panel, a
    /// pin and the region overlay and prints their ledgers. Test-only: it exits
    /// when done, so nothing else in the app runs.
    private func scheduleOwnWindowProbe() {
        let all = ProcessInfo.processInfo.environment["UNSEEN_OWN_PROBE"] == "all"
        Task { @MainActor in
            // The window must be on screen before the window server lists it.
            // A probe launched from a script can land in the background, and a
            // window behind another app's window is a different (correct) pick
            // — so ask for the same activation a user click would give us.
            app.mainWindow.show(section: .history)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(nanoseconds: 900_000_000)
            // Activation may land a beat later; make sure the main window is
            // the front window of the front app before measuring.
            if let main = NSApp.windows.first(where: { $0 is MainWindow }) {
                main.orderFrontRegardless()
            }
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let window = NSApp.windows.first(where: { $0 is MainWindow }),
                  window.isVisible,
                  window.windowNumber > 0
            else {
                print("own-probe  : no visible MainWindow — refusing")
                exit(1)
            }
            let point = CGPoint(x: window.frame.midX, y: window.frame.midY)
            print("own-probe  : main window #\(window.windowNumber) "
                + "frame=\(NSStringFromRect(window.frame)) "
                + "capturable=\(OwnWindowCapture.capturableWindowNumbers.sorted())")
            let outcome = await self.printWindowPickLedger(at: point, label: "own-probe")
            guard let pick = outcome.pick else {
                print("own-probe  : NO PICK on the app's own main window")
                exit(1)
            }
            print("own-probe  : PICK owner=\(pick.candidate.ownerName) "
                + "title=\"\(pick.candidate.windowName)\" "
                + "rect=\(NSStringFromRect(pick.rect)) trimmed=\(pick.trimmed)")
            do {
                let shot = try await ScreenCapture.captureWindow(
                    CGWindowID(pick.candidate.windowNumber), expectedOwnerPID: pick.candidate.ownerPID
                )
                let expectedWidth = Int((pick.rect.width * shot.scale).rounded())
                let expectedHeight = Int((pick.rect.height * shot.scale).rounded())
                let matches = shot.image.width == expectedWidth
                    && shot.image.height == expectedHeight
                print("own-probe  : captured=\(shot.image.width)×\(shot.image.height) "
                    + "expected=\(expectedWidth)×\(expectedHeight) "
                    + "scale=\(shot.scale) → \(matches ? "MATCH" : "MISMATCH")")
            } catch {
                print("own-probe  : capture failed: \(error.localizedDescription)")
                exit(1)
            }

            guard all else { exit(0) }

            // 1. The history panel (⌥⌘V): a floating own window in front of the
            //    main one. It must be rejected, never selected.
            app.panelController.show()
            try? await Task.sleep(nanoseconds: 700_000_000)
            if let panel = NSApp.windows.first(where: { $0 is ClipboardPanel }),
               panel.isVisible {
                print("own-probe  : clipboard panel #\(panel.windowNumber) "
                    + "frame=\(NSStringFromRect(panel.frame))")
                _ = await self.printWindowPickLedger(
                    at: CGPoint(x: panel.frame.midX, y: panel.frame.midY),
                    label: "own-probe/panel"
                )
            } else {
                print("own-probe  : clipboard panel did not appear")
            }
            app.panelController.hide()
            try? await Task.sleep(nanoseconds: 300_000_000)

            // 2. A pin (钉图): same rule.
            let pinImage = NSImage(size: NSSize(width: 160, height: 100))
            pinImage.lockFocus()
            NSColor.systemTeal.setFill()
            NSRect(x: 0, y: 0, width: 160, height: 100).fill()
            pinImage.unlockFocus()
            if app.model.pinboard.pinImage(pinImage),
               let record = app.model.pinboard.pins.last,
               let panel = app.model.pinboard.panelForTesting(record.id) {
                try? await Task.sleep(nanoseconds: 500_000_000)
                print("own-probe  : pin #\(panel.windowNumber) "
                    + "frame=\(NSStringFromRect(panel.frame))")
                _ = await self.printWindowPickLedger(
                    at: CGPoint(x: panel.frame.midX, y: panel.frame.midY),
                    label: "own-probe/pin"
                )
                app.model.pinboard.unpin(record.id)
            } else {
                print("own-probe  : pin did not appear")
            }

            // 3. The region overlay (⌃⌥⌘A): full-screen own panels above
            //    everything. The pick must walk past them to the main window.
            commands.send(.capture(.selection(.region)))
            try? await Task.sleep(nanoseconds: 900_000_000)
            let overlayNumbers = NSApp.windows
                .compactMap { $0 as? CaptureOverlayPanel }
                .filter(\.isVisible)
                .map { "#\($0.windowNumber)" }
            print("own-probe  : overlay panels="
                + (overlayNumbers.isEmpty ? "none" : overlayNumbers.joined(separator: ",")))
            _ = await self.printWindowPickLedger(at: point, label: "own-probe/overlay")
            app.capture.cancel()
            try? await Task.sleep(nanoseconds: 300_000_000)
            print("own-probe  : done")
            exit(0)
        }
    }

    /// The window picker's per-candidate ledger for one point, printed for the
    /// support probes. Returns the outcome so a caller can act on the pick.
    @discardableResult
    private func printWindowPickLedger(at point: CGPoint, label: String) async -> WindowPickOutcome {
        let stack = ScreenCapture.instantWindowStack(at: point)
        let capturable = OwnWindowCapture.capturableWindowNumbers
        print("\(label): point=\(NSStringFromPoint(point)) "
            + "screenHeight=\(Int(stack.screenHeight)) "
            + "candidates=\(stack.candidates.count) "
            + "ownCapturable=\(capturable.sorted())")
        let outcome = await stack.pick(ownCapturableWindowNumbers: capturable)
        for row in outcome.rows {
            print("\(label):   #\(row.windowNumber) "
                + "\(row.ownerName.isEmpty ? "?" : row.ownerName) "
                + "\(row.windowName.isEmpty ? "" : "\"\(row.windowName)\" ")"
                + "layer=\(row.layer) bounds=\(NSStringFromRect(row.bounds)) "
                + "→ \(row.reject?.rawValue ?? "SELECTED")")
        }
        if let pick = outcome.pick {
            print("\(label): PICK #\(pick.candidate.windowNumber) "
                + "owner=\(pick.candidate.ownerName) "
                + "layer=\(pick.candidate.layer) "
                + "rect=\(NSStringFromRect(pick.rect)) trimmed=\(pick.trimmed)")
        } else {
            print("\(label): NO PICK (the instant path reports 窗口已经关闭或不再可截取 "
                + "instead of capturing the screen)")
        }
        return outcome
    }

    /// Map the `UNSEEN_FIRE_HOTKEY` probe's name onto a real action. Only the
    /// actions a check can usefully drive are listed; an unknown name exits 1.
    static func hotKeyAction(named name: String) -> HotKeyAction? {
        switch name {
        case "openPanel": .openPanel
        case "pinLastImage": .pinLastImage
        case "openSettings": .openSettings
        case "scrollCapture": .scroll
        default: nil
        }
    }

    // MARK: - Debug probe

    /// `UNSEEN_DEBUG=1` fires a synthetic hotkey event shortly after
    /// launch, which exercises registration → Carbon handler → panel, then
    /// walks the keyboard path with synthetic key events.
    func scheduleDebugProbe() {
        step(after: 4.0) { self.probeHotKey() }
        step(after: 5.0) { self.probeState("after hotkey") }

        // A space must remain typeable while a multi-word query is in progress.
        step(after: 5.5) { self.app.model.selection.searchText = "seeded" }
        step(after: 6.0) { self.probeKey(49, "space while searching") }
        step(after: 6.5) { self.probePreview("space during search (want preview=false)") }

        step(after: 7.0) { self.app.model.selection.searchText = "" }
        step(after: 7.5) { self.probeKey(49, "space with empty search") }
        step(after: 8.0) { self.probePreview("space with empty search (want preview=true)") }

        step(after: 8.5) { self.probeKey(53, "escape (close preview)") }
        step(after: 9.0) { self.probeKey(35, "cmd+P (pin)", modifiers: .command) }
        step(after: 9.5) { self.probePinState("after cmd+P") }

        step(after: 10.0) { self.app.mainWindow.show(section: .pins) }
        step(after: 10.5) { self.probeWindow("main window @ pins") }
        step(after: 11.0) { self.app.mainWindow.show(section: .settings) }
        step(after: 11.5) { self.probeWindow("main window @ settings") }
        step(after: 12.0) { self.app.mainWindow.show(section: .history) }
        step(after: 12.5) { self.probeWindow("main window @ history") }

        // Leave the panel + preview on screen so they can be inspected.
        step(after: 13.5) { self.probeHotKey() }
        step(after: 14.5) { self.probeKey(49, "space (leave preview open)") }
        step(after: 15.0) { self.probePreview("final: preview left open") }

        // Leave the settings page open for inspection.
        step(after: 17.0) { self.app.mainWindow.show(section: .settings) }

        // Periodic heartbeat so an external driver can interleave actions.
        for index in 1...10 {
            step(after: 22.0 + Double(index) * 2.0) { self.probeState("t+\(22 + index * 2)s") }
        }
    }

    private func probeWindow(_ label: String) {
        DebugLog.log("\(label): mainWindowOpen=\(app.mainWindow.isOpen) section=\(app.navigation.section.rawValue)")
    }

    private func step(after delay: TimeInterval, _ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated(body)
        }
    }

    private func probeHotKey() {
        DebugLog.log("hotkeyErrors: \(app.model.hotKeyRegistrationErrors.values.sorted())")
        DebugLog.log("sending synthetic hot key event…")
        GlobalHotKeyCenter.postSyntheticHotKeyForDebugging()
    }

    private func probeState(_ label: String) {
        app.panelController.debugHitTest()
        DebugLog.log("\(label): db=\(app.model.history.storageURL.path) panel=\(app.panelController.isVisible) items=\(app.model.history.items.count) rows=\(app.model.selection.filteredItems.count) total=\(app.model.history.totalCount) selected=\(app.model.selection.selectedIndex) q=\"\(app.model.selection.searchText)\" error=\(app.model.lastError ?? "none") first=\(app.model.selection.selectedItem?.preview.prefix(18) ?? "-")")
    }

    private func probePreview(_ label: String) {
        DebugLog.log("\(label): preview=\(app.quickLook.isVisible) selected=\(app.model.selection.selectedItem?.kind.rawValue ?? "-")")
    }

    private func probePinState(_ label: String) {
        DebugLog.log("\(label): pins=\(app.model.pinboard.count) panel=\(app.panelController.isVisible)")
    }

    private func probeKey(_ keyCode: UInt16, _ label: String, modifiers: NSEvent.ModifierFlags = []) {
        DebugLog.log("posting synthetic key: \(label)")
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: app.panelController.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ) else { return }
        NSApp.postEvent(event, atStart: false)
    }
    #else
    func scheduleDebugProbe() {}
    #endif
}
