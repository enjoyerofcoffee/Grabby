import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Settings

enum Modifier: String, CaseIterable {
    case command, option, control
    var flag: CGEventFlags {
        switch self {
        case .command: return .maskCommand
        case .option:  return .maskAlternate
        case .control: return .maskControl
        }
    }
    var title: String {
        switch self {
        case .command: return "⌘ Command"
        case .option:  return "⌥ Option"
        case .control: return "⌃ Control"
        }
    }
}

let allModifierFlags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

// MARK: - Accessibility helpers

func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success,
          let v = v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}

func axSize(_ el: AXUIElement, _ attr: String) -> CGSize? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success,
          let v = v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}

func axSetPoint(_ el: AXUIElement, _ p: CGPoint) {
    var p = p
    if let v = AXValueCreate(.cgPoint, &p) {
        AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v)
    }
}

func axSetSize(_ el: AXUIElement, _ s: CGSize) {
    var s = s
    if let v = AXValueCreate(.cgSize, &s) {
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v)
    }
}

func axRole(_ el: AXUIElement) -> String? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .success else { return nil }
    return v as? String
}

func axIsSettable(_ el: AXUIElement, _ attr: String) -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(el, attr as CFString, &settable) == .success && settable.boolValue
}

/// Finds the window under a point (global, top-left origin coordinates).
func window(at p: CGPoint) -> AXUIElement? {
    let system = AXUIElementCreateSystemWide()
    var found: AXUIElement?
    guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &found) == .success,
          var cur = found else { return nil }

    for _ in 0..<25 {
        if axRole(cur) == (kAXWindowRole as String) { return cur }
        var w: CFTypeRef?
        if AXUIElementCopyAttributeValue(cur, kAXWindowAttribute as CFString, &w) == .success,
           let w = w, CFGetTypeID(w) == AXUIElementGetTypeID() {
            return (w as! AXUIElement)
        }
        var parent: CFTypeRef?
        guard AXUIElementCopyAttributeValue(cur, kAXParentAttribute as CFString, &parent) == .success,
              let parent = parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
        cur = parent as! AXUIElement
    }
    return nil
}

// MARK: - Background AX worker
// Slow apps (Java, Electron) answer Accessibility calls slowly. Doing those calls on the
// event-tap thread would stall the mouse, so moves are queued here and coalesced to the latest.

final class AXWorker {
    private let queue = DispatchQueue(label: "grabby.ax", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: (win: AXUIElement, pos: CGPoint?, size: CGSize?)?
    private var running = false

    func submit(_ w: AXUIElement, pos: CGPoint?, size: CGSize?) {
        lock.lock()
        if let p = pending, CFEqual(p.win, w) {
            pending = (w, pos ?? p.pos, size ?? p.size)
        } else {
            pending = (w, pos, size)
        }
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let p = pending else { running = false; lock.unlock(); return }
            pending = nil
            lock.unlock()
            if let pos = p.pos { axSetPoint(p.win, pos) }
            if let size = p.size { axSetSize(p.win, size) }
        }
    }

    /// Waits until everything queued so far has been applied.
    func flush() { queue.sync { } }
}

// MARK: - Snap preview overlay

final class SnapPreview {
    private let w: NSWindow
    init() {
        w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .statusBar
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        v.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
        v.layer?.borderWidth = 2
        v.layer?.cornerRadius = 10
        w.contentView = v
    }
    func show(_ r: CGRect) {
        w.setFrame(r.insetBy(dx: 6, dy: 6), display: true)
        w.orderFrontRegardless()
    }
    func hide() { w.orderOut(nil) }
}

// MARK: - Window mover

final class Grabby {
    enum Mode { case none, move, resize }

    var enabled = true
    var snapEnabled = true
    var modifier: Modifier = .command
    private lazy var preview = SnapPreview()
    private let worker = AXWorker()
    private var restoreTarget: CGSize?   // size to restore on the first drag of a snapped window
    private var memory: [(win: AXUIElement, original: CGSize, snapped: CGSize)] = []
    private var snapRectNS: CGRect?   // target frame in AppKit (bottom-left origin) coordinates
    private var mode = Mode.none
    private var win: AXUIElement?
    private var startMouse = CGPoint.zero
    private var startOrigin = CGPoint.zero
    private var startSize = CGSize.zero
    private var anchorLeft = false   // resizing from the left edge
    private var anchorTop = false    // resizing from the top edge
    private(set) var tap: CFMachPort?

    private let minSize = CGSize(width: 120, height: 60)

    func start() -> Bool {
        guard tap == nil else { return true }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                    .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let mover = Unmanaged<Grabby>.fromOpaque(refcon!).takeUnretainedValue()
            return mover.handle(type: type, event: event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    private func forget(_ w: AXUIElement) {
        memory.removeAll { CFEqual($0.win, w) }
    }

    private func remember(_ w: AXUIElement, original: CGSize, snapped: CGSize) {
        forget(w)
        memory.append((w, original, snapped))
        if memory.count > 64 { memory.removeFirst() }
    }

    /// The pre-snap size, if this window is still in the state we snapped it to.
    private func originalSize(for w: AXUIElement, current: CGSize) -> CGSize? {
        guard let m = memory.first(where: { CFEqual($0.win, w) }) else { return nil }
        if abs(m.snapped.width - current.width) <= 4 && abs(m.snapped.height - current.height) <= 4 {
            return m.original
        }
        forget(w)   // resized by something else since; don't override that
        return nil
    }

    private func updateSnap(at p: CGPoint) {
        guard snapEnabled, let r = snapZone(for: p) else {
            snapRectNS = nil
            preview.hide()
            return
        }
        snapRectNS = r
        preview.show(r)
    }

    /// Returns the target frame (AppKit coordinates) for a cursor position (global, top-left origin).
    private func snapZone(for p: CGPoint) -> CGRect? {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let ns = CGPoint(x: p.x, y: primaryH - p.y)
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(ns) }) else { return nil }
        let f = screen.frame, v = screen.visibleFrame
        let t: CGFloat = 6      // edge trigger distance
        let c: CGFloat = 100    // corner trigger size

        var h = 0, vt = 0       // h: -1 left, 1 right; vt: 1 top, -1 bottom
        if ns.x <= f.minX + t { h = -1 } else if ns.x >= f.maxX - t { h = 1 }
        if ns.y >= f.maxY - t { vt = 1 } else if ns.y <= f.minY + t { vt = -1 }
        if h != 0 && vt == 0 {
            if ns.y >= f.maxY - c { vt = 1 } else if ns.y <= f.minY + c { vt = -1 }
        }
        if vt != 0 && h == 0 {
            if ns.x <= f.minX + c { h = -1 } else if ns.x >= f.maxX - c { h = 1 }
        }

        let hw = v.width / 2, hh = v.height / 2
        if h != 0 && vt != 0 {
            return CGRect(x: h < 0 ? v.minX : v.midX, y: vt > 0 ? v.midY : v.minY, width: hw, height: hh)
        } else if h != 0 {
            return CGRect(x: h < 0 ? v.minX : v.midX, y: v.minY, width: hw, height: v.height)
        } else if vt > 0 {
            return v   // top edge: maximize
        }
        return nil
    }

    private func modifiersMatch(_ flags: CGEventFlags) -> Bool {
        // Required modifier held, and no other modifiers.
        return flags.contains(modifier.flag) && flags.intersection(allModifierFlags) == modifier.flag
    }

    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass

        case .leftMouseDown, .rightMouseDown:
            guard enabled, modifiersMatch(event.flags) else { return pass }
            let loc = event.location
            guard let w = window(at: loc),
                  axIsSettable(w, kAXPositionAttribute as String),
                  let origin = axPoint(w, kAXPositionAttribute as String),
                  let size = axSize(w, kAXSizeAttribute as String) else { return pass }

            win = w
            startMouse = loc
            startOrigin = origin
            startSize = size
            mode = (type == .leftMouseDown) ? .move : .resize
            if mode == .resize { forget(w) }
            restoreTarget = (mode == .move) ? originalSize(for: w, current: size) : nil
            anchorLeft = loc.x < origin.x + size.width / 2
            anchorTop = loc.y < origin.y + size.height / 2

            // Raise and focus, like click-to-focus.
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            var pid: pid_t = 0
            AXUIElementGetPid(w, &pid)
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appEl, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
            return nil   // swallow the click

        case .leftMouseDragged, .rightMouseDragged:
            guard mode != .none, let w = win else { return pass }
            let loc = event.location
            let dx = loc.x - startMouse.x
            let dy = loc.y - startMouse.y

            if mode == .move {
                if let target = restoreTarget, hypot(dx, dy) > 4 {
                    // First real movement of a snapped window: restore its old size,
                    // keeping the cursor at the same relative spot in the window.
                    restoreTarget = nil
                    forget(w)
                    let relX = startSize.width > 0 ? (startMouse.x - startOrigin.x) / startSize.width : 0.5
                    let relY = startSize.height > 0 ? (startMouse.y - startOrigin.y) / startSize.height : 0.5
                    let newOrigin = CGPoint(x: loc.x - relX * target.width, y: loc.y - relY * target.height)
                    worker.submit(w, pos: newOrigin, size: target)
                    startMouse = loc
                    startOrigin = newOrigin
                    startSize = target
                    return nil
                }
                worker.submit(w, pos: CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy), size: nil)
                updateSnap(at: loc)
            } else {
                var newW = anchorLeft ? startSize.width - dx : startSize.width + dx
                var newH = anchorTop ? startSize.height - dy : startSize.height + dy
                newW = max(minSize.width, newW)
                newH = max(minSize.height, newH)
                let newX = anchorLeft ? startOrigin.x + startSize.width - newW : startOrigin.x
                let newY = anchorTop ? startOrigin.y + startSize.height - newH : startOrigin.y
                worker.submit(w, pos: (anchorLeft || anchorTop) ? CGPoint(x: newX, y: newY) : nil,
                              size: CGSize(width: newW, height: newH))
            }
            return nil

        case .leftMouseUp, .rightMouseUp:
            guard mode != .none else { return pass }
            worker.flush()
            if mode == .move, let w = win, let r = snapRectNS {
                let primaryH = NSScreen.screens.first?.frame.height ?? 0
                let origin = CGPoint(x: r.minX, y: primaryH - r.maxY)
                axSetSize(w, r.size)
                axSetPoint(w, origin)
                axSetSize(w, r.size)   // some apps clamp the first resize
                remember(w, original: startSize, snapped: axSize(w, kAXSizeAttribute as String) ?? r.size)
            }
            snapRectNS = nil
            restoreTarget = nil
            preview.hide()
            mode = .none
            win = nil
            return nil

        default:
            return pass
        }
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate {
    let mover = Grabby()
    var item: NSStatusItem!
    var pollTimer: Timer?
    let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ n: Notification) {
        if let raw = defaults.string(forKey: "modifier"), let m = Modifier(rawValue: raw) { mover.modifier = m }
        if defaults.object(forKey: "enabled") != nil { mover.enabled = defaults.bool(forKey: "enabled") }
        if defaults.object(forKey: "snap") != nil { mover.snapEnabled = defaults.bool(forKey: "snap") }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "Grabby")
        rebuildMenu()

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts) {
            _ = mover.start()
        } else {
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
                guard let self = self, AXIsProcessTrusted() else { return }
                if self.mover.start() { t.invalidate(); self.rebuildMenu() }
            }
        }
    }

    func rebuildMenu() {
        let menu = NSMenu()
        let trusted = AXIsProcessTrusted()
        if !trusted {
            let warn = NSMenuItem(title: "Grant Accessibility access…", action: #selector(openPrivacy), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        let en = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "")
        en.target = self
        en.state = mover.enabled ? .on : .off
        menu.addItem(en)

        let snap = NSMenuItem(title: "Snap to screen edges", action: #selector(toggleSnap), keyEquivalent: "")
        snap.target = self
        snap.state = mover.snapEnabled ? .on : .off
        menu.addItem(snap)

        let modMenu = NSMenu()
        for m in Modifier.allCases {
            let mi = NSMenuItem(title: m.title, action: #selector(pickModifier(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = m.rawValue
            mi.state = (m == mover.modifier) ? .on : .off
            modMenu.addItem(mi)
        }
        let modItem = NSMenuItem(title: "Modifier key", action: nil, keyEquivalent: "")
        modItem.submenu = modMenu
        menu.addItem(modItem)

        let login = NSMenuItem(title: "Launch at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let hint = NSMenuItem(title: "Modifier + left-drag: move/snap  ·  right-drag: resize", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
    }

    @objc func toggleEnabled() {
        mover.enabled.toggle()
        defaults.set(mover.enabled, forKey: "enabled")
        rebuildMenu()
    }

    @objc func toggleSnap() {
        mover.snapEnabled.toggle()
        defaults.set(mover.snapEnabled, forKey: "snap")
        rebuildMenu()
    }

    @objc func pickModifier(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String, let m = Modifier(rawValue: raw) else { return }
        mover.modifier = m
        defaults.set(raw, forKey: "modifier")
        rebuildMenu()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
        rebuildMenu()
    }

    @objc func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
