import Foundation
import Cocoa
import CoreGraphics

let args = CommandLine.arguments

func die(_ s: String) -> Never {
    if let d = ("winid: " + s + "\n").data(using: .utf8) {
        FileHandle.standardError.write(d)
    }
    exit(1)
}

func out(_ s: String) {
    if let d = (s + "\n").data(using: .utf8) {
        FileHandle.standardOutput.write(d)
    }
}


struct Win {
    let id: Int
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    let pid: Int
    let owner: String
    let layer: Int

    var area: Double { w * h }
    var line: String {
        [id, Int(x.rounded()), Int(y.rounded()), Int(w.rounded()), Int(h.rounded()), pid]
            .map(String.init)
            .joined(separator: "|") + "|" + owner
    }
}

func windows(_ opts: CGWindowListOption = [.optionAll]) -> [Win] {
    guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
        return []
    }
    var res: [Win] = []
    for w in list {
        guard
            let id = (w[kCGWindowNumber as String] as? NSNumber)?.intValue,
            let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.intValue,
            let bd = w[kCGWindowBounds as String] as? [String: Any],
            let rect = CGRect(dictionaryRepresentation: bd as CFDictionary),
            rect.width > 0, rect.height > 0
        else { continue }
        res.append(Win(
            id: id,
            x: rect.origin.x,
            y: rect.origin.y,
            w: rect.width,
            h: rect.height,
            pid: pid,
            owner: (w[kCGWindowOwnerName as String] as? String) ?? "",
            layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        ))
    }
    return res
}

func bundleMatches(pid: Int, needle: String) -> Bool {
    guard let app = NSRunningApplication(processIdentifier: pid_t(pid)) else { return false }
    // bundle id only — localizedName can carry a parent name in parentheses
    // (e.g. "LocalAuthenticationRemoteService (iPhone Mirroring)"), which would
    // pull in XPC helper windows we must never tap.
    let bundle = (app.bundleIdentifier ?? "").lowercased()
    if bundle.contains(needle) { return true }
    let aliases: [String: [String]] = [
        "iphone mirroring": ["com.apple.screencontinuity"],
    ]
    return (aliases[needle] ?? []).contains(bundle)
}

let mode = args.count > 1 ? args[1] : "window"

switch mode {

case "perms":
    let ax = AXIsProcessTrusted()
    let sc = CGPreflightScreenCaptureAccess()
    out("ax=\(ax ? 1 : 0) screencapture=\(sc ? 1 : 0)")
    exit((ax && sc) ? 0 : 2)

case "request-perms":
    let ax = AXIsProcessTrusted()
    if !ax { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
    let sc = CGPreflightScreenCaptureAccess()
    if !sc { _ = CGRequestScreenCaptureAccess() }
    out("ax=\(AXIsProcessTrusted() ? 1 : 0) screencapture=\(CGPreflightScreenCaptureAccess() ? 1 : 0)")
    exit(0)

case "frontpid":
    guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
        die("no frontmost application")
    }
    out("\(pid)")
    exit(0)

case "all":
    for w in windows().sorted(by: { $0.area > $1.area }) { out(w.line) }
    exit(0)

case "windows":
    let needle = args.count > 2
        ? args[2...].joined(separator: " ").lowercased()
        : "iphone mirroring"
    let minSize: CGFloat = 200
    func select(_ list: [Win]) -> [Win] {
        list
            .filter { $0.w >= minSize && $0.h >= minSize }
            .filter { $0.owner.lowercased().contains(needle) || bundleMatches(pid: $0.pid, needle: needle) }
            .sorted { a, b in
                if (a.layer == 0) != (b.layer == 0) { return a.layer == 0 }
                return a.area > b.area
            }
    }
    let onscreen = select(windows([.optionOnScreenOnly]))
    let ids = Set(onscreen.map { $0.id })
    let rest = select(windows([.optionAll])).filter { !ids.contains($0.id) }
    for w in onscreen + rest { out(w.line) }
    exit(onscreen.isEmpty && rest.isEmpty ? 1 : 0)

case "window":
    let needle = args.count > 2
        ? args[2...].joined(separator: " ").lowercased()
        : "iphone mirroring"
    let minSize: CGFloat = 200
    func select(_ list: [Win]) -> [Win] {
        list
            .filter { $0.w >= minSize && $0.h >= minSize }
            .filter { $0.owner.lowercased().contains(needle) || bundleMatches(pid: $0.pid, needle: needle) }
            .sorted { a, b in
                if (a.layer == 0) != (b.layer == 0) { return a.layer == 0 }
                return a.area > b.area
            }
    }
    // Prefer windows that are actually on screen — an offscreen window has no
    // backing store and captures as pure black.
    var found = select(windows([.optionOnScreenOnly]))
    if found.isEmpty { found = select(windows([.optionAll])) }
    guard let best = found.first else {
        die("no window matching \"\(needle)\" (size >= \(Int(minSize))x\(Int(minSize)))")
    }
    out(best.line)
    exit(0)

case "press":
    let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49,
        "delete": 51, "backspace": 51, "forward-delete": 117, "fwd-delete": 117,
        "esc": 53, "escape": 53,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "arrow-left": 123, "arrow-right": 124, "arrow-down": 125, "arrow-up": 126,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]
    let modifiers: [String: CGEventFlags] = [
        "cmd": .maskCommand, "command": .maskCommand, "meta": .maskCommand,
        "shift": .maskShift,
        "alt": .maskAlternate, "option": .maskAlternate,
        "ctrl": .maskControl, "control": .maskControl,
        "fn": .maskSecondaryFn,
    ]
    guard args.count > 2 else { die("usage: winid press <key>[+<modifier>...]") }

    var flags: CGEventFlags = []
    var keyName: String?
    for part in args[2].split(separator: "+").map({ String($0).lowercased() }) {
        if let f = modifiers[part] { flags.insert(f) }
        else if keyCodes[part] != nil { keyName = part }
        else { die("unknown key \"\(part)\"") }
    }
    guard let key = keyName, let code = keyCodes[key] else { die("no key specified in \"\(args[2])\"") }

    let src = CGEventSource(stateID: .hidSystemState)
    guard
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
    else { die("could not create key events (Accessibility permission?)") }
    down.flags = flags
    down.post(tap: .cghidEventTap)
    usleep(15000)
    up.flags = flags
    up.post(tap: .cghidEventTap)
    usleep(15000)
    exit(0)

case "scroll":
    guard args.count > 3, let dx = Int32(args[2]), let dy = Int32(args[3]) else {
        die("usage: winid scroll <dx> <dy> [shift]")
    }
    let shift = args.count > 4 && ["shift", "1", "yes", "true"].contains(args[4].lowercased())
    let src = CGEventSource(stateID: .hidSystemState)
    guard let ev = CGEvent(
        scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1,
        wheel1: dy, wheel2: dx, wheel3: 0
    ) else { die("could not create scroll event") }
    if shift { ev.flags = .maskShift }
    ev.post(tap: .cghidEventTap)
    usleep(20000)
    exit(0)

case "black":
    guard args.count > 2 else { die("usage: winid black <image>") }
    let url = URL(fileURLWithPath: args[2])
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        die("cannot read image \(args[2])")
    }
    let side = 32
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: 0, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { die("could not create bitmap context") }
    ctx.interpolationQuality = .low
    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let data = ctx.data else { die("no bitmap data") }
    let px = data.assumingMemoryBound(to: UInt8.self)
    var maxV = 0, sum = 0
    for i in 0..<(side * side) {
        let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2])
        let lum = (r * 299 + g * 587 + b * 114) / 1000
        sum += lum
        if lum > maxV { maxV = lum }
    }
    let avg = sum / (side * side)
    out("max=\(maxV) avg=\(avg)")
    exit(maxV < 5 ? 3 : 0)

case "req-screen":
    // Always asks the system (prompts the user if not yet granted).
    // true  → grant exists for the responsible app
    // false → prompt was just shown / still denied
    let granted = CGRequestScreenCaptureAccess()
    out("screencapture=\(granted ? 1 : 0) preflight=\(CGPreflightScreenCaptureAccess() ? 1 : 0)")
    exit(granted ? 0 : 2)

case "type":
    guard args.count > 2 else { die("usage: winid type <text>") }
    let text = args[2]
    // iPhone Mirroring ignores keyboardSetUnicodeString (it forwarded the raw
    // keycode 0 = "a" instead), so type real keycodes character by character.
    let base: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        " ": 49,
    ]
    // characters produced by Shift + another key
    let shifted: [Character: CGKeyCode] = [
        "!": 18, "@": 19, "#": 20, "$": 21, "^": 22, "%": 23,
        "&": 26, "*": 28, "(": 25, ")": 26, "_": 27, "+": 24,
        "?": 44, ":": 41, "\"": 39, "<": 43, ">": 47, "~": 50,
        "{": 33, "}": 30, "|": 42, "\n": 36,
    ]
    let src = CGEventSource(stateID: .hidSystemState)
    let shiftKey: CGKeyCode = 56
    func post(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        guard let ev = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else {
            die("could not create key events (Accessibility permission?)")
        }
        ev.flags = flags
        ev.post(tap: .cghidEventTap)
    }
    func tap(_ code: CGKeyCode, shift: Bool) {
        // Flags alone are not honoured by iPhone Mirroring ("!" arrived as "1"),
        // so press a real Shift key down/up around the key like hardware would.
        if shift { post(shiftKey, true, .maskShift); usleep(30000) }
        post(code, true, shift ? .maskShift : [])
        usleep(80000)
        post(code, false, shift ? .maskShift : [])
        usleep(40000)
        // release with EMPTY flags — a key-up that still carries .maskShift
        // leaves the modifier latched on (every later key came out shifted)
        if shift { post(shiftKey, false, []); usleep(30000) }
    }
    // clear any modifier left latched by an earlier run
    for m in [shiftKey, 58, 62, 59] { post(m, false, []); usleep(20000) }
    for ch in text {
        if ch == "\n" { tap(36, shift: false); continue }
        var key = ch, shift = false
        if ch.isLetter && ch.isUppercase { key = Character(ch.lowercased()); shift = true }
        guard let code = base[key] ?? shifted[ch] else { die("unsupported character \"\(ch)\"") }
        if shifted[ch] != nil { shift = true }
        tap(code, shift: shift)
    }
    exit(0)

case "activatepid":
    guard args.count > 2, let pid = Int(args[2]) else { die("usage: winid activatepid <pid>") }
    guard let app = NSRunningApplication(processIdentifier: pid_t(pid)) else { die("no app with pid \(pid)") }
    if !app.activate(options: []) { die("could not activate pid \(pid)") }
    exit(0)

default:
    die("unknown mode \"\(mode)\" — expected window|windows|perms|req-screen|frontpid|all|press|scroll|black|activatepid")
}
