// Remote.swift: the square's sister on the phone. Mantra Remote's DOCK draws the Dock's apps on the whole phone screen
// and picks one here (Marko, 26.10.2026: "build a remote controller for my dock, so I'm not waiting for the dock and
// trying to find it on screen"). A small HTTP listener on :8861 that answers only the home network and Tailscale.
// macOS's Local Network privacy holds back connections from the home Wi-Fi unless the app is allowed there (System
// Settings → Privacy & Security → Local Network); through Tailscale (100.79.251.19) they always arrive, so the phone asks there first:
//   GET /apps           the square's apps in the square's order: {"apps":[{"id","name","running","front"}]}
//   GET /icon?id=<id>   the app's icon, PNG 192 px
//   GET /open?id=<id>   switch to it, or start it: the square's own open(), companions included
//   GET /menu           opens the menu bar of the app in front at its own menu (shown even when the bar hides itself);
//                       the phone's arrows then walk it (Marko, 26.10.2026: "open my menu bar if it's hidden. With
//                       arrows, I can navigate through the menu bar openings one by one, and then I can go down")
//   GET /dock?show=1|0  the Dock's own hiding switched off (1: the Dock stays shown) or on (0), straight in the Dock
//                       (its setting written and the Dock restarted; no ⌥⌘D, which lost its ⌥ over VNC and became
//                       iTerm's ⌘D, a new split pane), then where it stands: {"ok","hidden",
//                       "x","y","w","h" (the Dock's bar, fractions of its screen, top left 0,0)} (Marko, 8.11.2026:
//                       "dock button actually unhide the dock ... scroll my view down to the dock"); no show: state only
//   GET /windows        v16: every open window on the screens, in the VNC picture's pixels, left to right:
//                       {"windows":[{"app","title","x","y","w","h"}],"tw","th"} (Marko, 8.11.2026: "another action
//                       button called Apps ... it's like automatic pan and scanning. It targets each open window")
//   GET /menuclose      closes every open menu of the app in front (AXCancel; a second press would not)
//   GET /keys?after=N   the number of keys the Mac has seen (key downs and modifier changes, the ⌃⌃ tap's own events);
//                       held up to 3 s until it passes N, so the phone knows the moment its key landed (Marko, 26.10.2026:
//                       "it says not landed yet, but if you take a screenshot, it has landed")
//   POST /unlock        body "name=PIXEL 7&pin=…": the phone of that model on this Mac's USB cable is woken, its PIN pad
//                       brought up and the PIN typed, then its adb on TCP 5555 armed again, so the phone is reachable
//                       through Tailscale (Marko, 26.10.2026: "Yes, build that": after a restart a phone is off
//                       Tailscale until its first unlock, and only the cable reaches it). The PIN only in the body, never
//                       kept or logged; one try per 15 s, five failures stop it for 10 minutes.
import AppKit
import Network

let REMOTE_PORT: UInt16 = 8861

final class Remote {
    private var listener: NWListener?
    private let s: Switcher
    private var icons: [String: Data] = [:]
    private(set) var keys = 0
    private var waiting: [(c: NWConnection, after: Int)] = []

    /** Every key event the ⌃⌃ tap sees, the phone's included: the waiting questions are answered at once. */
    func keySeen() {
        keys += 1
        let ready = waiting.filter { keys > $0.after }
        waiting.removeAll { keys > $0.after }
        ready.forEach { reply($0.c, "200 OK", "application/json", Data("{\"keys\":\(keys)}".utf8)) }
    }
    init(_ s: Switcher) { self.s = s }

    func start() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: REMOTE_PORT),
              let l = try? NWListener(using: .tcp, on: port) else { return }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.stateUpdateHandler = { [weak self] st in
            if case .failed = st { self?.listener = nil }                // tried again by the 2 s timer
            // the phone dials 8861 by number, so it never moves: this app is written down as its one owner in the
            // Mac's port registry (MANTRA_PORTS v2, 27.10.2026), and `mantra-ports check` names a stranger on it
            if case .ready = st { Ports.record("remote", REMOTE_PORT, udp: false, health: "/apps") }
        }
        l.start(queue: .main)
        listener = l
    }

    // the phone comes from the home Wi-Fi (192.168/10/172.16) or Tailscale (100.64/10); nobody else
    private func allowed(_ c: NWConnection) -> Bool {
        guard case let .hostPort(host, _) = c.endpoint else { return false }
        let ip = "\(host)".replacingOccurrences(of: "::ffff:", with: "").components(separatedBy: "%")[0]
        if ip == "127.0.0.1" || ip == "::1" { return true }
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
            || (p[0] == 100 && (64...127).contains(p[1]))
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: .main)
        guard allowed(c) else { c.cancel(); return }
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self = self, let d = data, let text = String(data: d, encoding: .utf8),
                  let line = text.components(separatedBy: "\r\n").first else { c.cancel(); return }
            let parts = line.split(separator: " ")
            guard parts.count >= 2 else { self.reply(c, "400 Bad Request", "text/plain", Data()); return }
            let target = String(parts[1])
            if parts[0] == "POST", target.hasPrefix("/unlock") {
                let head = text.components(separatedBy: "\r\n\r\n").first ?? ""
                let body = text.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")
                let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                // the body may come in a second packet after the headers (Android's HttpURLConnection writes twice)
                if body.utf8.count < length {
                    c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { more, _, _, _ in
                        self.unlockForm(c, body + (more.flatMap { String(data: $0, encoding: .utf8) } ?? ""))
                    }
                    return
                }
                self.unlockForm(c, body)
                return
            }
            if let u = URLComponents(string: target), u.path == "/keys" {
                let after = Int(u.queryItems?.first { $0.name == "after" }?.value ?? "") ?? -1
                if self.keys > after { self.reply(c, "200 OK", "application/json", Data("{\"keys\":\(self.keys)}".utf8)); return }
                self.waiting.append((c, after))
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self, self.waiting.contains(where: { $0.c === c }) else { return }
                    self.waiting.removeAll { $0.c === c }
                    self.reply(c, "200 OK", "application/json", Data("{\"keys\":\(self.keys)}".utf8))
                }
                return
            }
            let (status, type, body) = self.answer(target)
            self.reply(c, status, type, body)
        }
    }

    // MARK: - a phone on this Mac's USB cable, unlocked with its PIN (POST /unlock)

    private func unlockForm(_ c: NWConnection, _ body: String) {
        var form: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
            if kv.count == 2 { form[kv[0]] = kv[1] }
        }
        unlock(name: form["name"] ?? "", pin: form["pin"] ?? "") { ok, note in
            let j = (try? JSONSerialization.data(withJSONObject: ["ok": ok, "note": note])) ?? Data()
            self.reply(c, ok ? "200 OK" : "409 Conflict", "application/json", j)
        }
    }

    private var lastUnlock = Date.distantPast
    private var failures = 0
    private var pausedUntil = Date.distantPast
    private let adb = NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"

    private func run(_ args: [String]) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: adb); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    private func unlock(name: String, pin: String, done: @escaping (Bool, String) -> Void) {
        let digits = pin.filter { $0.isNumber }
        let now = Date()
        if now < pausedUntil { done(false, "five wrong tries: paused until \(DateFormatter.localizedString(from: pausedUntil, dateStyle: .none, timeStyle: .short))"); return }
        if now.timeIntervalSince(lastUnlock) < 15 { done(false, "one try per 15 seconds"); return }
        if digits.isEmpty || digits.count > 16 { done(false, "no PIN"); return }
        lastUnlock = now
        DispatchQueue.global().async {
            // the phone of that model among the devices on the cable (a serial without ':' is USB)
            let want = name.uppercased().replacingOccurrences(of: " ", with: "")
            let serials = self.run(["devices"]).split(separator: "\n").dropFirst()
                .compactMap { l -> String? in let f = l.split(separator: "\t"); return f.count == 2 && f[1] == "device" && !f[0].contains(":") ? String(f[0]) : nil }
            guard let serial = serials.first(where: { s in
                self.run(["-s", s, "shell", "getprop", "ro.product.model"]).uppercased().replacingOccurrences(of: " ", with: "").contains(want) || want.isEmpty
            }) else { DispatchQueue.main.async { done(false, "\(name) is not on this Mac's USB cable") }; return }
            let locked = { self.run(["-s", serial, "shell", "dumpsys window | grep -m1 isKeyguardShowing"]).contains("=true") }
            if locked() {
                _ = self.run(["-s", serial, "shell", "input keyevent KEYCODE_WAKEUP; sleep 0.4; wm dismiss-keyguard; sleep 0.8; input text \(digits); sleep 0.2; input keyevent 66"])
                Thread.sleep(forTimeInterval: 1.5)
            }
            let ok = !locked()
            if ok { _ = self.run(["-s", serial, "tcpip", "5555"]) }      // the tunnel's port back (a restart loses it)
            DispatchQueue.main.async {
                if ok { self.failures = 0 } else {
                    self.failures += 1
                    if self.failures >= 5 { self.pausedUntil = Date().addingTimeInterval(600); self.failures = 0 }
                }
                done(ok, ok ? "\(name) unlocked, adb on 5555 again" : "the PIN did not open \(name)")
            }
        }
    }

    private func reply(_ c: NWConnection, _ status: String, _ type: String, _ body: Data) {
        var out = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    private func answer(_ target: String) -> (String, String, Data) {
        let u = URLComponents(string: target)
        let id = u?.queryItems?.first { $0.name == "id" }?.value
        let missing = ("404 Not Found", "text/plain", Data("no such app".utf8))
        switch u?.path ?? "" {
        case "/apps":
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let list: [[String: Any]] = s.dock.candidates().map {
                ["id": $0.id, "name": $0.name, "running": s.dock.running($0), "front": $0.id == front]
            }
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: ["apps": list])) ?? Data())
        case "/icon":
            // v20: any app of the switcher's history too, not only the Dock's (the phone draws the grid itself)
            if let a = s.dock.byId(id) { return ("200 OK", "image/png", icon(a)) }
            guard let e = s.board.history.list.first(where: { $0.id == id }) else { return missing }
            let img = NSWorkspace.shared.icon(forFile: e.path); img.size = NSSize(width: 128, height: 128)
            return ("200 OK", "image/png", icon(DockApp(id: e.id, name: e.name, path: e.path, icon: img)))
        case "/menu":
            let ok = openMenu()
            return (ok ? "200 OK" : "409 Conflict", "application/json", Data("{\"ok\":\(ok),\"trusted\":\(AXIsProcessTrusted())}".utf8))
        case "/dock":
            let show = u?.queryItems?.first { $0.name == "show" }?.value
            if let v = show { DockHiding.set(hidden: v != "1"); Thread.sleep(forTimeInterval: 0.3) }  // the Dock settles
            var j: [String: Any] = ["ok": DockHiding.available, "hidden": DockHiding.hidden]
            if let f = DockHiding.frame() { j["x"] = f.x; j["y"] = f.y; j["w"] = f.w; j["h"] = f.h }
            if let b = DockHiding.inPicture() { j["fx"] = b.x; j["fy"] = b.y; j["fw"] = b.w; j["fh"] = b.h; j["tw"] = b.tw; j["th"] = b.th }
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: j)) ?? Data())
        case "/windows":
            let (list, tw, th) = DockHiding.windows()
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: ["windows": list, "tw": tw, "th": th])) ?? Data())
        case "/switcher/open":                                   // v19: the APPLICATION SWITCHER (Switchboard.swift)
            func d(_ k: String) -> Double? { u?.queryItems?.first { $0.name == k }?.value.flatMap(Double.init) }
            if s.row != nil { s.close() }                        // the ⌃ square, if open, goes
            let j = s.board.open(px: d("px"), py: d("py"), aspect: d("aspect"))
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: j)) ?? Data())
        case "/switcher/close":
            s.board.close(restore: true)
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: s.board.state())) ?? Data())
        case "/switcher/state":
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: s.board.state())) ?? Data())
        case "/switcher/list":
            return ("200 OK", "application/json", (try? JSONSerialization.data(withJSONObject: ["apps": s.board.list()])) ?? Data())
        case "/menuclose":
            closeMenus()
            return ("200 OK", "application/json", Data("{\"ok\":true}".utf8))
        case "/open":
            if s.row != nil { s.close() }                        // the square, if it is open on the Mac, goes
            if let a = s.dock.byId(id) { s.open(a) }
            else if let e = s.board.history.list.first(where: { $0.id == id }) { s.board.onPick?(e) }   // v20: any app of the history
            else { return missing }
            return ("200 OK", "application/json", Data("{\"ok\":true}".utf8))
        default:
            return missing
        }
    }

    // the front app's menu bar, its own menu (after the Apple menu), pressed by Accessibility. The press can wait until
    // the menu closes, so it runs aside with a short timeout; the menu stays open for the arrows.
    private func openMenu() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        let app = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success, let menuBar = bar else { return false }
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success,
              let items = kids as? [AXUIElement], !items.isEmpty else { return false }
        let item = items[min(1, items.count - 1)]
        DispatchQueue.global().async {
            AXUIElementSetMessagingTimeout(item, 0.5)
            AXUIElementPerformAction(item, kAXPressAction as CFString)
        }
        return true
    }

    private func closeMenus() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let app = AXUIElementCreateApplication(pid)
        var bar: CFTypeRef?, kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &bar) == .success, let b = bar,
              AXUIElementCopyAttributeValue(b as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success,
              let items = kids as? [AXUIElement] else { return }
        DispatchQueue.global().async {
            for item in items {
                var menus: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &menus)
                for m in (menus as? [AXUIElement]) ?? [] { AXUIElementSetMessagingTimeout(m, 0.3); AXUIElementPerformAction(m, kAXCancelAction as CFString) }
            }
        }
    }

    private func icon(_ a: DockApp) -> Data {
        if let d = icons[a.id] { return d }
        let size = 192
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return Data() }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        a.icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        let d = rep.representation(using: .png, properties: [:]) ?? Data()
        icons[a.id] = d
        return d
    }
}

// The Dock's hiding, set inside the Dock itself (the private CoreDock calls System Settings uses), and the Dock's bar
// by Accessibility, as fractions of the screen it stands on, so the phone can find it at any zoom.
enum DockHiding {
    // v13: CoreDockSetAutoHideEnabled and System Events' "autohide of dock preferences" are both ignored on this Mac
    // (macOS 15, measured 8.11.2026); the setting written and the Dock started again is what it obeys (about 1 s)
    static let available = true
    static var hidden: Bool {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return (CFPreferencesCopyAppValue("autohide" as CFString, "com.apple.dock" as CFString) as? Bool) ?? false
    }
    static func set(hidden h: Bool) {
        guard h != hidden else { return }
        CFPreferencesSetAppValue("autohide" as CFString, h as CFBoolean, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/killall"); k.arguments = ["Dock"]
        try? k.run(); k.waitUntilExit()
        // the new Dock is up when its bar stands where it should: on the screen when shown, past its edge when hiding
        // (the first answers come from the old Dock, measured 8.11.2026)
        Thread.sleep(forTimeInterval: 0.3)
        for _ in 0..<40 {
            if let f = frame(), h ? f.y + f.h > 1.001 : f.y + f.h <= 1.001 { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    static func frame() -> (x: Double, y: Double, w: Double, h: Double)? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &kids) == .success,
              let list = (kids as? [AXUIElement])?.first(where: { role($0) == "AXList" }) else { return nil }
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &sv) == .success else { return nil }
        var p = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &sz)
        // AX is top-left of the main screen; NSScreen is bottom-left: find the screen holding the bar's middle
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let mid = CGPoint(x: p.x + sz.width / 2, y: mainH - (p.y + sz.height / 2))
        guard let scr = NSScreen.screens.first(where: { $0.frame.contains(mid) }) ?? NSScreen.screens.first else { return nil }
        let f = scr.frame, top = mainH - f.maxY                  // the screen's top in AX coordinates
        return ((p.x - f.minX) / f.width, (p.y - top) / f.height, sz.width / f.width, sz.height / f.height)
    }
    // v15: the bar in the VNC picture's own pixels. Apple's server places every screen at its top-left in POINTS (the
    // arrangement of System Settings) and draws it at its full PIXEL size: measured 8.11.2026, the BenQ 2560x1440 at 0,0,
    // the Retina 3024x1964 at 2560,397, the picture 5584x2361. tw/th: the picture's size by this rule, to check.
    static func inPicture() -> (x: Double, y: Double, w: Double, h: Double, tw: Double, th: Double)? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &kids) == .success,
              let list = (kids as? [AXUIElement])?.first(where: { role($0) == "AXList" }) else { return nil }
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &sv) == .success else { return nil }
        var p = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &sz)
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        // every screen: its top-left in AX points, its size in points and its scale
        let scr = NSScreen.screens.map { (left: $0.frame.minX, top: mainH - $0.frame.maxY, w: $0.frame.width, h: $0.frame.height, k: $0.backingScaleFactor) }
        guard let minL = scr.map({ $0.left }).min(), let minT = scr.map({ $0.top }).min() else { return nil }
        let tw = scr.map { $0.left - minL + $0.w * $0.k }.max() ?? 0
        let th = scr.map { $0.top - minT + $0.h * $0.k }.max() ?? 0
        let mid = CGPoint(x: p.x + sz.width / 2, y: p.y + sz.height / 2)
        // the bar's screen: the one holding its middle, or (hiding, past the edge) the one above it
        guard let s = scr.first(where: { mid.x >= $0.left && mid.x < $0.left + $0.w && mid.y >= $0.top && mid.y < $0.top + $0.h })
                ?? scr.first(where: { mid.x >= $0.left && mid.x < $0.left + $0.w }) else { return nil }
        let ox = s.left - minL, oy = s.top - minT
        return (Double(ox + (p.x - s.left) * s.k), Double(oy + (p.y - s.top) * s.k), Double(sz.width * s.k), Double(sz.height * s.k), Double(tw), Double(th))
    }

    // v16: the open windows (layer 0, on screen, larger than 120x80 points, not this app's), mapped like the Dock's
    // bar; ordered by screen left to right, then by their middles left to right and top to bottom
    static func windows() -> ([[String: Any]], Double, Double) {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let scr = NSScreen.screens.map { (left: $0.frame.minX, top: mainH - $0.frame.maxY, w: $0.frame.width, h: $0.frame.height, k: $0.backingScaleFactor) }
        guard let minL = scr.map({ $0.left }).min(), let minT = scr.map({ $0.top }).min() else { return ([], 0, 0) }
        let tw = Double(scr.map { $0.left - minL + $0.w * $0.k }.max() ?? 0)
        let th = Double(scr.map { $0.top - minT + $0.h * $0.k }.max() ?? 0)
        let me = ProcessInfo.processInfo.processIdentifier
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var out: [(Int, Double, Double, [String: Any])] = []
        for (z, w) in info.enumerated() {                       // v18: z = 0 is the window in front (the list is front to back)
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 120, r.height > 80, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            let mid = CGPoint(x: r.midX, y: r.midY)
            guard let si = scr.firstIndex(where: { mid.x >= $0.left && mid.x < $0.left + $0.w && mid.y >= $0.top && mid.y < $0.top + $0.h }) else { continue }
            let s = scr[si]
            // only the part of the window on its own screen
            let vis = r.intersection(CGRect(x: s.left, y: s.top, width: s.w, height: s.h))
            let x = Double(s.left - minL + (vis.minX - s.left) * s.k), y = Double(s.top - minT + (vis.minY - s.top) * s.k)
            out.append((si, Double(s.left), Double(mid.x * 10000 + mid.y), [
                "app": w[kCGWindowOwnerName as String] as? String ?? "", "title": w[kCGWindowName as String] as? String ?? "",
                "x": x, "y": y, "w": Double(vis.width * s.k), "h": Double(vis.height * s.k), "z": z]))
        }
        let sorted = out.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map { $0.3 }
        return (sorted, tw, th)
    }

    private static func role(_ e: AXUIElement) -> String? {
        var r: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &r); return r as? String
    }
}
