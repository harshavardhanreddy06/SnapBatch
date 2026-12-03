import AppKit
import ApplicationServices
import Carbon
import ServiceManagement
import SnapBatchCore

@main struct SnapBatchMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let clock = ContinuousClock()
    private var batch = ScreenshotBatch()
    private let selector = RegionSelector()
    private let defaults = UserDefaults.standard
    private var status: NSStatusItem!
    private let menu = NSMenu()
    private var hotkeys: HotKeys?
    private var timer: Timer?
    private var captureTask: Task<Void, Never>?
    private var captureToken: UUID?
    private var selecting = false
    private var pasteTask: Task<Void, Never>?
    private var pasteToken: UUID?
    private var pasteboardSession: PasteboardSession?
    private var lastTarget: NSRunningApplication?
    private var message = "Ready"
    private var lastTitle = ""
    private var shortcuts: [ShortcutAction: ShortcutBinding] = [:]
    private var registeredShortcuts: Set<ShortcutAction> = []
    private var editingShortcut = false
    private var timeout: Int { max(1, min(3600, defaults.integer(forKey: "timeout"))) }
    private var interval: Int { max(150, min(5000, defaults.integer(forKey: "interval"))) }
    private var enabled: Bool { defaults.bool(forKey: "captureEnabled") }
    private var clearAfterPaste: Bool { defaults.bool(forKey: "clearAfterPaste") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["timeout": 30, "interval": 500, "captureEnabled": true,
                                     "clearAfterPaste": false])
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            let icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapBatch")
            icon?.isTemplate = true; button.image = icon; button.imagePosition = .imageLeading
        }
        menu.delegate = self; menu.autoenablesItems = false; status.menu = menu
        hotkeys = HotKeys { [weak self] id in
            guard let self, !self.editingShortcut else { return }
            switch id {
            case 1: self.captureArea(nil)
            case 2: self.pasteAll(nil)
            case 3: self.clearAll(nil)
            default: break
            }
        }
        loadShortcuts()
        registerHotkeys()
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { lastTarget = app }
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(woke(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        nc.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        updateStatus()
    }

    private func loadShortcuts() {
        for action in ShortcutAction.allCases {
            if let data = defaults.data(forKey: action.preferenceKey),
               let saved = try? JSONDecoder().decode(ShortcutBinding.self, from: data), saved.isAllowed {
                shortcuts[action] = saved
            } else {
                var binding = action.factoryBinding
                // Migrate the optional standard screenshot shortcut from v1.0.0.
                if action == .capture && defaults.bool(forKey: "standardShortcut") {
                    binding = ShortcutBinding(keyCode: kVK_ANSI_4, modifiers: cmdKey | shiftKey, keyName: "4")
                }
                saveShortcut(binding, for: action)
            }
        }
    }
    private func binding(for action: ShortcutAction) -> ShortcutBinding {
        shortcuts[action] ?? action.factoryBinding
    }
    private func saveShortcut(_ binding: ShortcutBinding, for action: ShortcutAction) {
        shortcuts[action] = binding
        if let data = try? JSONEncoder().encode(binding) { defaults.set(data, forKey: action.preferenceKey) }
    }
    private func unregisterHotkeys() {
        for action in ShortcutAction.allCases { hotkeys?.unregister(id: action.rawValue) }
        registeredShortcuts.removeAll()
    }
    @discardableResult private func register(_ action: ShortcutAction, binding: ShortcutBinding) -> Bool {
        registeredShortcuts.remove(action)
        guard binding.isAllowed, let hotkeys,
              hotkeys.register(id: action.rawValue, key: binding.keyCode, modifiers: binding.modifiers) else { return false }
        registeredShortcuts.insert(action)
        return true
    }
    private func registerHotkeys() {
        unregisterHotkeys()
        for action in ShortcutAction.allCases { register(action, binding: binding(for: action)) }
        if registeredShortcuts.count != ShortcutAction.allCases.count {
            message = "Shortcut unavailable — open Customize Shortcuts."
        }
    }
    private func shortcutLabel(_ action: ShortcutAction) -> String {
        binding(for: action).display + (registeredShortcuts.contains(action) ? "" : " (unavailable)")
    }
    @objc private func customizeShortcut(_ sender: NSMenuItem) {
        guard let action = ShortcutAction(rawValue: UInt32(sender.tag)), !editingShortcut,
              !selecting, captureTask == nil, pasteTask == nil else { return }
        let previous = frontTarget()
        let old = binding(for: action)
        editingShortcut = true
        unregisterHotkeys()
        NSApp.activate(ignoringOtherApps: true)
        defer {
            editingShortcut = false
            if let previous, !previous.isTerminated { _ = previous.activate(options: [.activateIgnoringOtherApps]) }
            tick()
        }
        let others = shortcuts.filter { $0.key != action }
        let candidate = ShortcutRecorder.record(action: action, current: old, others: others)
        // Restore unaffected bindings first. Test the new binding before persisting it.
        for other in ShortcutAction.allCases where other != action { register(other, binding: binding(for: other)) }
        guard let candidate else {
            register(action, binding: old)
            inform(registeredShortcuts.count == ShortcutAction.allCases.count ? "Shortcuts unchanged." : "Some shortcuts are unavailable.")
            return
        }
        let duplicate = others.first(where: { $0.value.matches(candidate) })
        var error: String?
        if !candidate.isAllowed { error = "This combination is reserved or unsupported." }
        else if let duplicate { error = "This combination is already assigned to \(duplicate.key.title)." }
        else if !register(action, binding: candidate) { error = "macOS did not allow this shortcut. It may be reserved by the system or another app." }
        if let error {
            let restored = register(action, binding: old)
            let alert = NSAlert(); alert.alertStyle = .warning; alert.messageText = "Shortcut not changed"
            alert.informativeText = error + (restored ? " Your previous shortcut was restored." : " Your previous preference was kept, but the shortcut is currently unavailable.")
            alert.addButton(withTitle: "OK"); alert.runModal()
            inform("Shortcut not changed.")
        } else {
            saveShortcut(candidate, for: action)
            inform("\(action.title): \(candidate.display)" + (registeredShortcuts.count == ShortcutAction.allCases.count ? "" : " (another shortcut is unavailable)"))
        }
    }

    @objc private func appActivated(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier { lastTarget = app }
    }
    @objc private func woke(_ note: Notification) { tick() }
    @objc private func willSleep(_ note: Notification) { stopPaste(); cancelCapture() }

    private func tick() {
        if batch.expire(at: clock.now) {
            stopPaste(); message = "Batch expired and cleared."
        }
        updateStatus()
        if batch.count == 0 { timer?.invalidate(); timer = nil }
    }
    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.1, target: self, selector: #selector(timerFired(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    @objc private func timerFired(_ timer: Timer) { tick() }
    private func updateStatus() {
        let count = batch.count
        let title = count == 0 ? "" : "\(count) · \(batch.secondsRemaining(at: clock.now))s"
        if title != lastTitle { status.button?.title = title; lastTitle = title }
        status.button?.toolTip = "SnapBatch — \(count) screenshot(s). \(message)"
    }
    private func inform(_ text: String, beep: Bool = false) {
        message = text; if beep { NSSound.beep() }; updateStatus()
    }

    @objc private func captureArea(_ sender: Any?) {
        tick()
        guard enabled else { inform("Capture is disabled.", beep: true); return }
        guard !selecting, captureTask == nil, pasteTask == nil else { return }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            inform("Allow Screen Recording in System Settings, then relaunch SnapBatch if needed.", beep: true)
            return
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        selecting = true
        selector.begin(screen: screen) { [weak self] region in
            guard let self else { return }
            self.selecting = false
            guard let region else { self.inform("Capture cancelled."); return }
            self.performCapture(region)
        }
    }
    private func performCapture(_ region: CaptureRegion) {
        let token = UUID(); captureToken = token
        captureTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.captureToken == token { self.captureTask = nil; self.captureToken = nil } }
            do {
                let (png, capturedAt) = try await CaptureEngine.screenshot(region: region)
                guard !Task.isCancelled, self.captureToken == token, self.enabled else { return }
                let result = self.batch.append(png, capturedAt: capturedAt, now: self.clock.now, timeout: self.timeout)
                switch result {
                case .added:
                    self.inform("Screenshot added."); self.startTimer()
                case .capacityExceeded: self.inform("Batch limit reached (100 images / 128 MiB).", beep: true)
                case .expired: self.inform("Screenshot expired before it could be stored.")
                }
                self.tick()
            } catch is CancellationError { }
            catch { if self.captureToken == token { self.inform("Capture failed: \(error.localizedDescription)", beep: true) } }
        }
    }
    private func cancelCapture() {
        captureToken = nil; captureTask?.cancel(); captureTask = nil
        if selecting { selector.cancel(); selecting = false }
    }

    private func frontTarget() -> NSRunningApplication? {
        let app = NSWorkspace.shared.frontmostApplication
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { return app }
        return lastTarget
    }
    @objc private func pasteAll(_ sender: Any?) {
        tick()
        guard !selecting, captureTask == nil, pasteTask == nil else { return }
        guard batch.count > 0 else { inform("No screenshots to paste.", beep: true); return }
        guard AXIsProcessTrusted() else { requestAccessibility(nil); return }
        guard let target = frontTarget(), !target.isTerminated else { inform("Focus an image-compatible application first.", beep: true); return }
        let pid = target.processIdentifier
        // Only activate the previous target if SnapBatch itself currently has focus.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            _ = target.activate(options: [.activateIgnoringOtherApps])
        }
        let token = UUID(); pasteToken = token
        let count = batch.count
        let delay = interval
        pasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var sent = 0
            defer {
                if self.pasteToken == token {
                    self.pasteboardSession?.restore(); self.pasteboardSession = nil
                    self.pasteTask = nil; self.pasteToken = nil
                    if sent == count && self.clearAfterPaste { self.batch.clear() }
                    self.tick()
                }
            }
            // Let the user release the global shortcut modifiers and the destination settle.
            do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
            guard self.canPaste(token: token, pid: pid) else { return }
            guard let session = PasteboardSession() else { self.inform("Clipboard cannot be safely backed up (32 MiB limit or unavailable data).", beep: true); return }
            self.pasteboardSession = session
            for index in 0..<count {
                guard self.canPaste(token: token, pid: pid) else { return }
                // Keep each image's local reference scoped to this synchronous operation.
                guard self.publishImage(index: index, session: session) else { self.inform("Paste stopped: clipboard changed or could not be written.", beep: true); return }
                guard self.canPaste(token: token, pid: pid), PasteboardSession.sendPaste() else { return }
                sent += 1
                do { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) } catch { return }
            }
            guard self.pasteToken == token else { return }
            self.inform("Sent \(sent) paste command(s).")
        }
    }
    private func publishImage(index: Int, session: PasteboardSession) -> Bool {
        guard let data = batch.image(at: index) else { return false }
        return session.publish(data)
    }
    private func canPaste(token: UUID, pid: pid_t) -> Bool {
        tick()
        guard !Task.isCancelled, pasteToken == token, batch.count > 0 else { return false }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            inform("Paste stopped because the active application changed.", beep: true); return false
        }
        if let session = pasteboardSession, !session.unchanged {
            inform("Paste stopped because the clipboard changed.", beep: true); return false
        }
        return true
    }
    private func stopPaste() {
        pasteToken = nil; pasteTask?.cancel(); pasteTask = nil
        pasteboardSession?.restore(); pasteboardSession = nil
    }
    @objc private func clearAll(_ sender: Any?) {
        stopPaste(); cancelCapture(); batch.clear(); tick(); inform("Batch cleared.")
    }

    func menuWillOpen(_ menu: NSMenu) { tick(); rebuildMenu() }
    private func item(_ title: String, _ action: Selector? = nil, enabled: Bool = true, state: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self; item.isEnabled = enabled
        if let state { item.state = state ? .on : .off }
        return item
    }
    private func rebuildMenu() {
        menu.removeAllItems()
        menu.addItem(item("SnapBatch  ·  \(batch.count) screenshot(s)", enabled: false))
        menu.addItem(item(batch.count == 0 ? "No active batch" : "Expires in \(batch.secondsRemaining(at: clock.now)) seconds", enabled: false))
        menu.addItem(item(message, enabled: false)); menu.addItem(.separator())
        menu.addItem(item("Capture Area    \(shortcutLabel(.capture))", #selector(captureArea(_:)), enabled: enabled && !selecting && captureTask == nil && pasteTask == nil))
        menu.addItem(item("Paste All    \(shortcutLabel(.paste))", #selector(pasteAll(_:)), enabled: batch.count > 0 && pasteTask == nil && captureTask == nil && !selecting))
        menu.addItem(item("Clear All    \(shortcutLabel(.clear))", #selector(clearAll(_:)), enabled: batch.count > 0 || pasteTask != nil || captureTask != nil || selecting))
        menu.addItem(.separator())
        menu.addItem(item("Auto-delete: \(timeout) seconds…", #selector(setTimeout(_:))))
        menu.addItem(item("Paste interval: \(interval) ms…", #selector(setInterval(_:))))
        menu.addItem(item("Clear after successful paste sequence", #selector(toggleClearAfter(_:)), state: clearAfterPaste))
        menu.addItem(item("Capture enabled", #selector(toggleCapture(_:)), state: enabled))
        let customize = item("Customize Shortcuts", enabled: !selecting && captureTask == nil && pasteTask == nil && !editingShortcut)
        let submenu = NSMenu(); submenu.autoenablesItems = false
        for action in ShortcutAction.allCases {
            let entry = item("\(action.title)    \(shortcutLabel(action))…", #selector(customizeShortcut(_:)))
            entry.tag = Int(action.rawValue); submenu.addItem(entry)
        }
        customize.submenu = submenu; menu.addItem(customize)
        menu.addItem(item("Launch at login", #selector(toggleLogin(_:)), state: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())
        menu.addItem(item("Screen Recording: \(CGPreflightScreenCaptureAccess() ? "Granted" : "Required")", #selector(requestScreen(_:))))
        menu.addItem(item("Accessibility: \(AXIsProcessTrusted() ? "Granted" : "Required")", #selector(requestAccessibility(_:))))
        menu.addItem(item("Quit SnapBatch", #selector(quit(_:))))
    }

    private func askNumber(title: String, detail: String, value: Int, range: ClosedRange<Int>) -> Int? {
        let previous = frontTarget()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = detail
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24)); field.stringValue = String(value)
        alert.accessoryView = field; alert.window.initialFirstResponder = field
        let answer = alert.runModal()
        if let previous, !previous.isTerminated { _ = previous.activate(options: [.activateIgnoringOtherApps]) }
        guard answer == .alertFirstButtonReturn else { return nil }
        guard let number = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), range.contains(number) else {
            inform("Enter a whole number from \(range.lowerBound) to \(range.upperBound).", beep: true); return nil
        }
        return number
    }
    @objc private func setTimeout(_ sender: Any?) {
        guard let number = askNumber(title: "Auto-delete delay", detail: "Seconds from the FIRST screenshot (1–3600). Changes apply from the original batch start.", value: timeout, range: 1...3600) else { return }
        defaults.set(number, forKey: "timeout")
        if batch.changeTimeout(number, now: clock.now) { stopPaste(); inform("Batch expired and cleared.") }
        else { inform("Auto-delete set to \(number) seconds.") }
        tick()
    }
    @objc private func setInterval(_ sender: Any?) {
        if let number = askNumber(title: "Paste interval", detail: "Milliseconds between paste commands (150–5000). Increase for slower apps.", value: interval, range: 150...5000) {
            defaults.set(number, forKey: "interval"); inform("Paste interval set to \(number) ms.")
        }
    }
    @objc private func toggleClearAfter(_ sender: Any?) { defaults.set(!clearAfterPaste, forKey: "clearAfterPaste") }
    @objc private func toggleCapture(_ sender: Any?) {
        defaults.set(!enabled, forKey: "captureEnabled")
        if !enabled { cancelCapture() }
        inform(enabled ? "Capture enabled." : "Capture disabled.")
    }
    @objc private func toggleLogin(_ sender: Any?) {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister(); inform("Launch at login disabled.")
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems(); inform("Approve SnapBatch in Login Items.")
            default:
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                inform("Login item registered. Check System Settings if approval is required.")
            }
        } catch { inform("Login item error: \(error.localizedDescription)", beep: true) }
    }
    @objc private func requestScreen(_ sender: Any?) {
        if CGPreflightScreenCaptureAccess() { inform("Screen Recording is granted.") }
        else { _ = CGRequestScreenCaptureAccess(); inform("Allow Screen Recording in Privacy & Security, then relaunch if needed.") }
    }
    @objc private func requestAccessibility(_ sender: Any?) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { inform("Accessibility is granted.") }
        else { inform("Allow Accessibility in System Settings to paste images.", beep: true) }
    }
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        stopPaste(); cancelCapture(); batch.clear(); timer?.invalidate(); timer = nil
        hotkeys = nil; NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
