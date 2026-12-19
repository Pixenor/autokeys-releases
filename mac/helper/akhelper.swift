// AutoKeys engine helper for macOS.
// The Electron app starts this once and talks to it with one JSON object per line:
// commands come in on stdin, events and answers go out on stdout.
// It watches the keyboard and mouse (hotkeys, typed words, mouse buttons, the macro
// recorder) through a Quartz event tap, and it types, presses keys, clicks, scrolls,
// sends media keys and quits apps. Needs Accessibility permission for the app.

import Cocoa
import Carbon
import ApplicationServices

// Events this helper posts carry this mark, so the tap lets them through untouched.
let MARK: Int64 = 0x414B_4559

// ---------- output ----------
let outLock = NSLock()
func emit(_ obj: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: obj),
          var s = String(data: d, encoding: .utf8) else { return }
    s += "\n"
    outLock.lock()
    FileHandle.standardOutput.write(s.data(using: .utf8)!)
    outLock.unlock()
}

// ---------- keyboard layout ----------
// US positions, used when the current layout has no Latin letter for a key.
let ANSI: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
    "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
    "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
    "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
    ".": 47, "`": 50,
]

func layoutMap() -> [String: CGKeyCode] {
    var map = [String: CGKeyCode]()
    if let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
       let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            for code in 0..<128 {
                var dead: UInt32 = 0
                var len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let st = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
                if st == noErr && len > 0 {
                    let s = String(utf16CodeUnits: chars, count: len).lowercased()
                    if map[s] == nil { map[s] = CGKeyCode(code) }
                }
            }
        }
    }
    for (k, v) in ANSI where map[k] == nil { map[k] = v }
    return map
}
var charToCode = layoutMap()
func reverseMap(_ map: [String: CGKeyCode]) -> [CGKeyCode: String] {
    var m = [CGKeyCode: String]()
    for (k, v) in map where k.count == 1 && m[v] == nil { m[v] = k }
    return m
}
var codeToChar = reverseMap(charToCode)
// Text Input Sources may only be read on the main thread.
func reloadLayout() {
    let m = Thread.isMainThread ? layoutMap() : DispatchQueue.main.sync { layoutMap() }
    cfgLock.lock()
    charToCode = m
    codeToChar = reverseMap(m)
    cfgLock.unlock()
}

func codeFor(_ spec: [String: Any]) -> CGKeyCode? {
    if let c = spec["code"] as? Int { return CGKeyCode(c) }
    if let ch = spec["ch"] as? String { return charToCode[ch.lowercased()] }
    return nil
}

let MOD_MASK: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
func flagsFrom(_ any: Any?) -> CGEventFlags {
    var f = CGEventFlags()
    for m in (any as? [String]) ?? [] {
        switch m {
        case "cmd": f.insert(.maskCommand)
        case "alt": f.insert(.maskAlternate)
        case "ctrl": f.insert(.maskControl)
        case "shift": f.insert(.maskShift)
        default: break
        }
    }
    return f
}
func modLetters(_ f: CGEventFlags) -> String {
    var s = ""
    if f.contains(.maskControl) { s += "c" }
    if f.contains(.maskAlternate) { s += "a" }
    if f.contains(.maskShift) { s += "s" }
    if f.contains(.maskCommand) { s += "w" }
    return s
}

// ---------- what the tap listens for (guarded by cfgLock) ----------
struct KeyHK { let id: String; let code: CGKeyCode; let flags: CGEventFlags }
struct MediaHK { let id: String; let key: Int; let flags: CGEventFlags }
struct MouseHK { let id: String; let btn: String; let flags: CGEventFlags; let swallow: Bool }
struct HotString { let id: String; let s: String }

let cfgLock = NSLock()
var keyHKs: [KeyHK] = []
var mediaHKs: [MediaHK] = []
var mouseHKs: [MouseHK] = []
var hotStrings: [HotString] = []
var instant = false
var endChars = Set("-()[]{}':;\"/\\,.?! \n\t")
var paused = false
var recording = false
var buffer = ""
var swallowUp = Set<CGKeyCode>()
var swallowMouseUp = Set<Int64>()
var lastWheel: [String: TimeInterval] = [:]

func needTap() -> Bool {
    return recording || !keyHKs.isEmpty || !mediaHKs.isEmpty || !mouseHKs.isEmpty || !hotStrings.isEmpty
}

let NAV_CODES: Set<CGKeyCode> = [123, 124, 125, 126, 115, 119, 116, 121, 53, 117]

func handleKeyDown(_ ev: CGEvent) -> Bool {   // true = swallow
    let code = CGKeyCode(ev.getIntegerValueField(.keyboardEventKeycode))
    // Modifier keys on their own (sent as key events by AutoKeys itself) mean nothing here.
    if code >= 54 && code <= 63 { return false }
    let flags = ev.flags.intersection(MOD_MASK)
    if recording {
        if code == 101 { emit(["e": "rstop"]); return true }   // F9 stops
        var len = 0
        var chars = [UniChar](repeating: 0, count: 8)
        ev.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &chars)
        let ch = len > 0 ? String(utf16CodeUnits: chars, count: len) : ""
        emit(["e": "rk", "code": Int(code), "mods": modLetters(flags), "ch": ch, "base": codeToChar[code] ?? ""])
        return false
    }
    if paused { return false }
    if ev.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
        for hk in keyHKs where hk.code == code && hk.flags == flags {
            swallowUp.insert(code)
            emit(["e": "hk", "id": hk.id])
            buffer = ""
            return true
        }
    } else if keyHKs.contains(where: { $0.code == code && $0.flags == flags }) {
        return true
    }
    if hotStrings.isEmpty { return false }
    if flags.contains(.maskCommand) || flags.contains(.maskControl) { buffer = ""; return false }
    if code == 51 { if !buffer.isEmpty { buffer.removeLast() }; return false }
    if NAV_CODES.contains(code) { buffer = ""; return false }
    var ch = ""
    if code == 36 || code == 76 { ch = "\n" } else if code == 48 { ch = "\t" } else {
        var len = 0
        var chars = [UniChar](repeating: 0, count: 8)
        ev.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &len, unicodeString: &chars)
        if len == 0 { return false }
        ch = String(utf16CodeUnits: chars, count: len)
    }
    if ch.count == 1 && endChars.contains(ch.first!) {
        let typed = buffer.lowercased()
        buffer = ""
        if !instant, let hs = hotStrings.first(where: { $0.s == typed }) {
            swallowUp.insert(code)
            emit(["e": "hs", "id": hs.id, "n": typed.count])
            return true
        }
        return false
    }
    if ch.unicodeScalars.contains(where: { $0.value < 32 }) { buffer = ""; return false }
    buffer += ch
    if buffer.count > 80 { buffer.removeFirst(buffer.count - 80) }
    if instant {
        let typed = buffer.lowercased()
        if let hs = hotStrings.first(where: { $0.s == typed }) {
            buffer = ""
            // The last letter still reaches the app; it is erased with the rest.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { emit(["e": "hs", "id": hs.id, "n": typed.count]) }
        }
    }
    return false
}

func mouseName(_ type: CGEventType, _ ev: CGEvent) -> String? {
    switch type {
    case .leftMouseDown: return "left"
    case .rightMouseDown: return "right"
    case .otherMouseDown:
        switch ev.getIntegerValueField(.mouseEventButtonNumber) {
        case 2: return "middle"
        case 3: return "x1"
        case 4: return "x2"
        default: return nil
        }
    default: return nil
    }
}

func handleMouse(_ type: CGEventType, _ ev: CGEvent) -> Bool {
    let flags = ev.flags.intersection(MOD_MASK)
    if type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp {
        let b = ev.getIntegerValueField(.mouseEventButtonNumber)
        if swallowMouseUp.contains(b) { swallowMouseUp.remove(b); return true }
        return false
    }
    if type == .scrollWheel {
        let dy = ev.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let dx = ev.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        let name = dy > 0 ? "wup" : dy < 0 ? "wdown" : dx > 0 ? "wleft" : dx < 0 ? "wright" : ""
        if name.isEmpty { return false }
        if recording { if name == "wup" || name == "wdown" { emit(["e": "rw", "d": name == "wup" ? "Up" : "Down"]) }; return false }
        if paused { return false }
        for hk in mouseHKs where hk.btn == name && hk.flags == flags {
            // A trackpad sends a stream of small scrolls: count one per 0.35 s.
            let now = Date().timeIntervalSince1970
            let continuous = ev.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            if !continuous || now - (lastWheel[name] ?? 0) > 0.35 {
                lastWheel[name] = now
                emit(["e": "mb", "id": hk.id])
            }
            return hk.swallow
        }
        return false
    }
    buffer = ""
    guard let name = mouseName(type, ev) else { return false }
    if recording {
        let p = ev.location
        let b = name == "left" ? "Left" : name == "right" ? "Right" : name == "middle" ? "Middle" : ""
        if !b.isEmpty { emit(["e": "rm", "b": b, "x": Int(p.x.rounded()), "y": Int(p.y.rounded())]) }
        return false
    }
    if paused { return false }
    for hk in mouseHKs where hk.btn == name && hk.flags == flags {
        emit(["e": "mb", "id": hk.id])
        if hk.swallow { swallowMouseUp.insert(ev.getIntegerValueField(.mouseEventButtonNumber)) }
        return hk.swallow
    }
    return false
}

func handleSystem(_ ev: CGEvent) -> Bool {
    guard let ns = NSEvent(cgEvent: ev), ns.subtype.rawValue == 8 else { return false }
    let key = (ns.data1 & 0xFFFF0000) >> 16
    let down = ((ns.data1 & 0xFF00) >> 8) == 0xA
    if paused || recording { return false }
    let flags = ev.flags.intersection(MOD_MASK)
    for hk in mediaHKs where hk.key == key && hk.flags == flags {
        if down && (ns.data1 & 0x1) == 0 { emit(["e": "hk", "id": hk.id]) }
        return true
    }
    return false
}

// ---------- the tap ----------
let debugEvents = ProcessInfo.processInfo.environment["AKHELPER_DEBUG"] != nil
var tap: CFMachPort?
var tapLoop: CFRunLoop?

let tapCallback: CGEventTapCallBack = { _, type, ev, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(ev)
    }
    if ev.getIntegerValueField(.eventSourceUserData) == MARK { return Unmanaged.passUnretained(ev) }
    cfgLock.lock()
    defer { cfgLock.unlock() }
    var swallow = false
    switch type {
    case .keyDown: swallow = handleKeyDown(ev)
    case .keyUp:
        let code = CGKeyCode(ev.getIntegerValueField(.keyboardEventKeycode))
        if swallowUp.contains(code) { swallowUp.remove(code); swallow = true }
    case .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .scrollWheel:
        if debugEvents && (type == .otherMouseDown || type == .otherMouseUp) {
            emit(["e": "dbg", "type": Int(type.rawValue), "btn": Int(ev.getIntegerValueField(.mouseEventButtonNumber)), "flags": Int(ev.flags.intersection(MOD_MASK).rawValue)])
        }
        swallow = handleMouse(type, ev)
    default:
        if type.rawValue == 14 { swallow = handleSystem(ev) }
    }
    return swallow ? nil : Unmanaged.passUnretained(ev)
}

func startTap() -> Bool {
    if tap != nil { return true }
    if !AXIsProcessTrusted() { return false }
    var mask: CGEventMask = 0
    for t: CGEventType in [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                           .otherMouseDown, .otherMouseUp, .scrollWheel] {
        mask |= CGEventMask(1) << CGEventMask(t.rawValue)
    }
    mask |= CGEventMask(1) << 14   // system-defined: media keys
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: mask, callback: tapCallback, userInfo: nil) else { return false }
    tap = t
    let ready = DispatchSemaphore(value: 0)
    let th = Thread {
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        tapLoop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(tapLoop, src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        ready.signal()
        CFRunLoopRun()
    }
    th.start()
    ready.wait()
    emit(["e": "tap", "on": true])
    return true
}

// Until Accessibility is allowed, check again every 2 seconds.
var waitingForTrust = false
func ensureTap() {
    if tap != nil || !needTap() { return }
    if startTap() { return }
    if waitingForTrust { return }
    waitingForTrust = true
    emit(["e": "needperm"])
    func again() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            cmdQueue.async {
                if startTap() { waitingForTrust = false } else { again() }
            }
        }
    }
    again()
}

// ---------- output: keys, text, mouse ----------
let src = CGEventSource(stateID: .privateState)
// Only the build check turns this off, to act like a real keyboard.
var markEvents = true
func post(_ ev: CGEvent?) {
    guard let ev = ev else { return }
    if markEvents { ev.setIntegerValueField(.eventSourceUserData, value: MARK) }
    ev.post(tap: .cghidEventTap)
}
// Modifier keys, in the order a person presses them.
let MOD_KEYS: [(CGEventFlags, CGKeyCode)] = [(.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55)]
// Press (or let go of) the modifier keys themselves, not just flags on the key event. With flags
// alone macOS kept thinking Cmd was held after a combo, so the next real click became a Cmd-click.
func modsDown(_ flags: CGEventFlags) {
    var held = CGEventFlags()
    for (f, code) in MOD_KEYS where flags.contains(f) {
        held.insert(f)
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        e?.flags = held
        post(e)
    }
}
func modsUp(_ flags: CGEventFlags) {
    var held = flags.intersection(MOD_MASK)
    for (f, code) in MOD_KEYS.reversed() where flags.contains(f) {
        held.remove(f)
        let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        e?.flags = held
        post(e)
    }
}
func pressKey(_ code: CGKeyCode, _ flags: CGEventFlags) {
    let mods = flags.intersection(MOD_MASK)
    if !mods.isEmpty { modsDown(mods); usleep(2000) }
    let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
    d?.flags = flags
    post(d)
    usleep(4000)
    let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
    u?.flags = flags
    post(u)
    usleep(4000)
    if !mods.isEmpty { modsUp(mods); usleep(2000) }
}
func typeText(_ text: String) {
    for ch in text {
        if ch == "\n" || ch == "\r\n" { pressKey(36, []); continue }
        if ch == "\r" { continue }
        if ch == "\t" { pressKey(48, []); continue }
        var units = Array(String(ch).utf16)
        let d = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
        d?.flags = []
        d?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
        post(d)
        let u = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
        u?.flags = []
        u?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
        post(u)
        usleep(3000)
    }
}
func sendMedia(_ key: Int) {
    for down in [true, false] {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        let data1 = (key << 16) | ((down ? 0xA : 0xB) << 8)
        let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                   windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
        e?.cgEvent?.post(tap: .cghidEventTap)
        usleep(10000)
    }
}

// Mouse events made from our private source would carry the modifier flags of the last
// key combo we sent (a click after Cmd + End became a Cmd-click). Give them only the
// modifiers the user really holds.
func mouseEv(_ type: CGEventType, _ p: CGPoint, _ btn: CGMouseButton) -> CGEvent? {
    let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: btn)
    e?.flags = CGEventSource.flagsState(.combinedSessionState).intersection(MOD_MASK)
    return e
}
func mouseLocation() -> CGPoint { return CGEvent(source: nil)?.location ?? .zero }
func screensUnion() -> CGRect {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)
    return ids.reduce(CGRect.null) { $0.union(CGDisplayBounds($1)) }
}
var held: Set<String> = []
func buttonInfo(_ b: String) -> (CGMouseButton, CGEventType, CGEventType, CGEventType) {
    switch b {
    case "right", "r": return (.right, .rightMouseDown, .rightMouseUp, .rightMouseDragged)
    case "middle", "m": return (.center, .otherMouseDown, .otherMouseUp, .otherMouseDragged)
    default: return (.left, .leftMouseDown, .leftMouseUp, .leftMouseDragged)
    }
}
func moveTo(_ p: CGPoint) {
    var type = CGEventType.mouseMoved
    var btn = CGMouseButton.left
    if held.contains("l") { type = .leftMouseDragged } else if held.contains("r") { type = .rightMouseDragged; btn = .right }
    else if held.contains("m") { type = .otherMouseDragged; btn = .center }
    post(mouseEv(type, p, btn))
}
func click(at p: CGPoint, _ b: String, _ n: Int) {
    let (btn, downT, upT, _) = buttonInfo(b)
    for i in 1...max(1, n) {
        let d = mouseEv(downT, p, btn)
        d?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
        d?.flags = []
        post(d)
        usleep(15000)
        let u = mouseEv(upT, p, btn)
        u?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
        u?.flags = []
        post(u)
        usleep(30000)
    }
}

// ---------- windows and apps ----------
func axWindowInfo() -> [String: Any] {
    guard let app = NSWorkspace.shared.frontmostApplication else { return [:] }
    var out: [String: Any] = ["app": app.localizedName ?? "", "bundle": app.bundleIdentifier ?? ""]
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    var w: CFTypeRef?
    if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &w) == .success, let win = w {
        let el = win as! AXUIElement
        var t: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &t) == .success, let s = t as? String { out["title"] = s }
        var pv: CFTypeRef?
        var sv: CFTypeRef?
        var pt = CGPoint.zero
        var sz = CGSize.zero
        if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pv) == .success, let p = pv {
            AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        }
        if AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sv) == .success, let s = sv {
            AXValueGetValue(s as! AXValue, .cgSize, &sz)
        }
        out["x"] = Int(pt.x); out["y"] = Int(pt.y); out["w"] = Int(sz.width); out["h"] = Int(sz.height)
    }
    return out
}
func pressClose(_ win: AXUIElement) -> Bool {
    var b: CFTypeRef?
    if AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute as CFString, &b) == .success, let btn = b {
        return AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString) == .success
    }
    return false
}
func closeFrontWindow() {
    if let app = NSWorkspace.shared.frontmostApplication {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var w: CFTypeRef?
        if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &w) == .success, let win = w,
           pressClose(win as! AXUIElement) { return }
    }
    pressKey(13, .maskCommand)   // Cmd + W
}
func closeFinderWindows() {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder") {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var ws: CFTypeRef?
        if AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &ws) == .success, let list = ws as? [AXUIElement] {
            for w in list { _ = pressClose(w) }
        }
    }
}
func flat(_ s: String) -> String { return s.lowercased().filter { $0.isLetter || $0.isNumber } }
func quitApps(names: [String], bundles: [String], all: Bool, except: [String]) -> Int {
    var n = 0
    let me = ProcessInfo.processInfo.processIdentifier
    let parent = getppid()
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
        if app.processIdentifier == me || app.processIdentifier == parent { continue }
        let bid = app.bundleIdentifier ?? ""
        if except.contains(bid) { continue }
        let name = (app.localizedName ?? "").lowercased()
        let file = (app.bundleURL?.deletingPathExtension().lastPathComponent ?? "").lowercased()
        var hit = all || bundles.contains(bid)
        if !hit {
            for raw in names {
                let w = raw.lowercased()
                if w.isEmpty { continue }
                if w == name || w == file || (flat(w).count >= 3 && (flat(name).contains(flat(w)) || flat(file).contains(flat(w)))) { hit = true; break }
            }
        }
        if hit && app.terminate() { n += 1 }
    }
    return n
}

// ---------- commands ----------
let cmdQueue = DispatchQueue(label: "akhelper.commands")

func setConfig(_ j: [String: Any]) {
    cfgLock.lock()
    if let ks = j["keys"] as? [[String: Any]] {
        keyHKs = ks.compactMap { k in
            guard let id = k["id"] as? String, let c = codeFor(k) else { return nil }
            return KeyHK(id: id, code: c, flags: flagsFrom(k["mods"]))
        }
    }
    if let ms = j["media"] as? [[String: Any]] {
        mediaHKs = ms.compactMap { k in
            guard let id = k["id"] as? String, let key = k["key"] as? Int else { return nil }
            return MediaHK(id: id, key: key, flags: flagsFrom(k["mods"]))
        }
    }
    if let ms = j["mouse"] as? [[String: Any]] {
        mouseHKs = ms.compactMap { k in
            guard let id = k["id"] as? String, let b = k["btn"] as? String else { return nil }
            return MouseHK(id: id, btn: b, flags: flagsFrom(k["mods"]), swallow: (k["swallow"] as? Bool) ?? true)
        }
    }
    if let ss = j["strings"] as? [[String: Any]] {
        hotStrings = ss.compactMap { k in
            guard let id = k["id"] as? String, let s = k["s"] as? String, !s.isEmpty else { return nil }
            return HotString(id: id, s: s.lowercased())
        }
    }
    if let i = j["instant"] as? Bool { instant = i }
    buffer = ""
    cfgLock.unlock()
    ensureTap()
}

func handle(_ j: [String: Any]) {
    let c = j["c"] as? String ?? ""
    markEvents = !((j["raw"] as? Bool) ?? false)
    defer { markEvents = true }
    var reply: [String: Any] = ["r": c]
    if let q = j["q"] { reply["q"] = q }
    switch c {
    case "ping": reply["ok"] = true; reply["trusted"] = AXIsProcessTrusted()
    case "config": setConfig(j); reply["tap"] = tap != nil
    case "pause":
        cfgLock.lock(); paused = (j["on"] as? Bool) ?? !paused; buffer = ""; reply["paused"] = paused; cfgLock.unlock()
    case "record":
        cfgLock.lock(); recording = (j["on"] as? Bool) ?? false; cfgLock.unlock()
        ensureTap()
        reply["tap"] = tap != nil
    case "trusted":
        if (j["prompt"] as? Bool) == true {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            reply["ok"] = AXIsProcessTrustedWithOptions(opts)
        } else { reply["ok"] = AXIsProcessTrusted() }
        ensureTap()
    case "layout":
        reloadLayout()
    case "type": typeText(j["text"] as? String ?? "")
    case "bs":
        let n = min(200, max(0, j["n"] as? Int ?? 0))
        for _ in 0..<n { pressKey(51, []) }
    case "key":
        let fl = flagsFrom(j["mods"])
        if let code = codeFor(j) { pressKey(code, fl) } else { reply["error"] = "unknown key" }
    case "keydown", "keyup":
        if let code = codeFor(j) {
            let fl = flagsFrom(j["mods"])
            if c == "keydown" { modsDown(fl) }
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: c == "keydown")
            e?.flags = fl
            post(e)
            if c == "keyup" { modsUp(fl) }
        }
    case "media": sendMedia(j["key"] as? Int ?? 16)
    case "pos":
        let p = mouseLocation()
        reply["x"] = Int(p.x.rounded()); reply["y"] = Int(p.y.rounded())
        reply["mods"] = Int(CGEventSource.flagsState(.combinedSessionState).intersection(MOD_MASK).rawValue)
    case "click":
        let old = mouseLocation()
        var p = old
        if let x = j["x"] as? Double, let y = j["y"] as? Double { p = CGPoint(x: x, y: y) }
        if p != old { moveTo(p); usleep(30000) }
        click(at: p, j["btn"] as? String ?? "left", j["n"] as? Int ?? 1)
        if (j["restore"] as? Bool) == true && p != old { usleep(30000); moveTo(old) }
    case "move":
        let old = mouseLocation()
        var p = CGPoint(x: old.x + CGFloat(j["dx"] as? Double ?? 0), y: old.y + CGFloat(j["dy"] as? Double ?? 0))
        if let x = j["x"] as? Double, let y = j["y"] as? Double { p = CGPoint(x: x, y: y) }
        let r = screensUnion()
        if !r.isNull {
            p.x = min(max(p.x, r.minX), r.maxX - 1)
            p.y = min(max(p.y, r.minY), r.maxY - 1)
        }
        moveTo(p)
    case "down", "up":
        let b = j["btn"] as? String ?? "l"
        let (btn, downT, upT, _) = buttonInfo(b)
        let key = String(b.prefix(1))
        if c == "down" { held.insert(key) } else { held.remove(key) }
        let e = mouseEv(c == "down" ? downT : upT, mouseLocation(), btn)
        e?.setIntegerValueField(.mouseEventClickState, value: 1)
        post(e)
    case "xbutton":
        // The mouse Back button (button 4 on a Mac mouse), n quick presses.
        let p = mouseLocation()
        for i in 1...max(1, min(3, j["n"] as? Int ?? 1)) {
            for t in [CGEventType.otherMouseDown, .otherMouseUp] {
                let e = mouseEv(t, p, CGMouseButton(rawValue: 3) ?? .center)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                post(e)
                usleep(20000)
            }
            usleep(60000)
        }
    case "scroll":
        let dy = Int32(max(-100, min(100, j["dy"] as? Int ?? 0)))
        let dx = Int32(max(-100, min(100, j["dx"] as? Int ?? 0)))
        let e = CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
        e?.flags = CGEventSource.flagsState(.combinedSessionState).intersection(MOD_MASK)
        post(e)
    case "front": reply.merge(axWindowInfo()) { a, _ in a }
    case "closewin": closeFrontWindow()
    case "focustext":
        var f: CFTypeRef?
        if AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &f) == .success, let el = f {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(el as! AXUIElement, kAXValueAttribute as CFString, &v) == .success, let s = v as? String { reply["text"] = s }
        }
    case "finder": closeFinderWindows()
    case "quit":
        reply["n"] = quitApps(names: j["names"] as? [String] ?? [], bundles: j["bundles"] as? [String] ?? [],
                              all: (j["all"] as? Bool) ?? false, except: j["except"] as? [String] ?? [])
    case "exit": exit(0)
    default: reply["error"] = "unknown command"
    }
    emit(reply)
}

// The app watches the layout: typed words and hotkeys follow the keyboard in use.
DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                                    object: nil, queue: .main) { _ in
    reloadLayout()
}

let stdinThread = Thread {
    while let line = readLine(strippingNewline: true) {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
        cmdQueue.async { handle(j) }
    }
    // The app is gone: stop too.
    exit(0)
}
stdinThread.start()
emit(["e": "ready", "trusted": AXIsProcessTrusted()])
let nsapp = NSApplication.shared
nsapp.setActivationPolicy(.prohibited)
nsapp.run()
