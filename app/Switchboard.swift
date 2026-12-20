// v19, the APPLICATION SWITCHER (Marko, 20.12.2026: "this button when it's pressed invites Application Switcher ... the
// application which is going to be open in full screen on Mac and then my remote viewer is going to focus on this. It
// shows up applications in the grid view without any space. It's like a grid of buttons with icons and names of the
// apps. And then I can take the thumb and scroll through the list and press on the application I want to focus on. And
// this also application stores the history of open applications. And what is now open is at the top, at the bottom is
// what was open before but it's now closed. The order is changing depending on which last application I was opening.
// That one becomes top left.")
//
// The phone's key APPLICATION SWITCHER calls GET /switcher/open?aspect=<phone w/h>&px=&py= (a point of the monitor it
// views, in the VNC picture's pixels): a full-screen panel on that screen, dark, with a column of the phone's portrait
// shape in its middle: square tiles with no gaps, three across, icon and name. First the apps open NOW, the one used
// last at top left; then a strip, then the apps that were open before and are closed now, the one closed last first.
// A drag or the wheel scrolls; a click without a drag switches to (or starts) that app and closes the switcher; a click
// beside the column, ESC or /switcher/close closes it. /switcher/state tells the phone what was picked (seq counts).
// The history lives in ~/.config/dock.json under "history" (at most 60 apps), so it survives a restart.
// The ⌃ double-tap square (Grid.swift) is a different thing and is untouched.
import AppKit

let HISTORY_CAP = 60

final class AppHistory {
    struct Entry { var id: String; var name: String; var path: String; var used: Double; var closed: Double }   // closed 0: open
    private(set) var list: [Entry] = []
    private let me = Bundle.main.bundleIdentifier ?? ""

    func load() {
        let raw = Store.load()["history"] as? [[String: Any]] ?? []
        list = raw.compactMap { d in
            guard let id = d["id"] as? String, let path = d["path"] as? String else { return nil }
            return Entry(id: id, name: d["name"] as? String ?? id, path: path, used: num(d["used"]) ?? 0, closed: num(d["closed"]) ?? 0)
        }
        // what is open now; an app the file calls open that is not running was closed while this app was off
        let now = Date().timeIntervalSince1970
        let running = Set(regular().compactMap { $0.bundleIdentifier })
        for i in list.indices where list[i].closed == 0 && !running.contains(list[i].id) { list[i].closed = list[i].used > 0 ? list[i].used : now - 1 }
        for a in regular() { note(a, used: a.isActive ? now : nil) }
        save()
    }
    func save() {
        let out: [[String: Any]] = list.map { ["id": $0.id, "name": $0.name, "path": $0.path, "used": $0.used, "closed": $0.closed] }
        Store.update { $0["history"] = out }
    }
    private func regular() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != me && $0.bundleURL != nil }
    }
    /// an app is open (launched or activated): into the list, open; `used` set when it came to the front
    private func note(_ a: NSRunningApplication, used: Double?) {
        guard a.activationPolicy == .regular, let id = a.bundleIdentifier, id != me, let url = a.bundleURL else { return }
        let name = a.localizedName ?? url.deletingPathExtension().lastPathComponent
        if let i = list.firstIndex(where: { $0.id == id }) {
            list[i].closed = 0; list[i].name = name; list[i].path = url.path
            if let u = used { list[i].used = u }
        } else {
            list.append(Entry(id: id, name: name, path: url.path, used: used ?? 0, closed: 0))
        }
        trim()
    }
    private func trim() {
        guard list.count > HISTORY_CAP else { return }
        // the oldest closed ones go first
        let closed = list.filter { $0.closed > 0 }.sorted { $0.closed < $1.closed }
        for e in closed.prefix(list.count - HISTORY_CAP) { list.removeAll { $0.id == e.id } }
    }
    func activated(_ a: NSRunningApplication) { note(a, used: Date().timeIntervalSince1970); save() }
    func launched(_ a: NSRunningApplication) { note(a, used: nil); save() }
    func terminated(_ a: NSRunningApplication) {
        guard let id = a.bundleIdentifier, let i = list.firstIndex(where: { $0.id == id }) else { return }
        // another copy of it still running: still open
        if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { !$0.isTerminated && $0 != a }) { return }
        list[i].closed = Date().timeIntervalSince1970; save()
    }
    /// the open ones, the last used first; then the closed ones, the last closed first
    func ordered() -> (open: [Entry], closed: [Entry]) {
        let running = Set(regular().compactMap { $0.bundleIdentifier })
        let open = list.filter { running.contains($0.id) }.sorted { $0.used > $1.used }
        let closed = list.filter { !running.contains($0.id) }.sorted { max($0.closed, $0.used) > max($1.closed, $1.used) }
        return (open, closed)
    }
}

final class SwitchPanel: NSPanel {
    var onKey: ((NSEvent) -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func keyDown(with e: NSEvent) { onKey?(e) }
    override func cancelOperation(_ sender: Any?) {}
}

final class SwitchView: NSView {
    weak var board: Switchboard?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func draw(_ r: NSRect) { board?.draw(bounds) }
    override func mouseMoved(with e: NSEvent) { board?.hover(convert(e.locationInWindow, from: nil)) }
    override func mouseDown(with e: NSEvent) { board?.down(convert(e.locationInWindow, from: nil)) }
    override func mouseDragged(with e: NSEvent) { board?.dragged(convert(e.locationInWindow, from: nil)) }
    override func mouseUp(with e: NSEvent) { board?.up(convert(e.locationInWindow, from: nil)) }
    override func scrollWheel(with e: NSEvent) { board?.wheel(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 24) }
}

final class Switchboard {
    let history = AppHistory()
    var onPick: ((AppHistory.Entry) -> Void)?
    private var panel: SwitchPanel?
    private var view: SwitchView?
    private var cells: [(rect: NSRect, entry: AppHistory.Entry, closed: Bool)] = []
    private var column = NSRect.zero, contentH: CGFloat = 0, offset: CGFloat = 0
    private var aspect: CGFloat = 0.45
    private var pressAt: NSPoint?, pressOffset: CGFloat = 0, dragging = false, hoverId = ""
    private var icons: [String: NSImage] = [:]
    private var frontAtOpen: NSRunningApplication?
    private(set) var seq = 0
    private(set) var picked: AppHistory.Entry?
    var isOpen: Bool { panel != nil }

    static let COLS = 3
    static let BG = NSColor(white: 0.04, alpha: 0.96)
    static let TILE = NSColor(white: 0.10, alpha: 1), TILE_LIT = NSColor(white: 0.20, alpha: 1)
    static let LINE = NSColor(white: 0.22, alpha: 1)
    static let AMBER = NSColor(red: 1, green: 0.69, blue: 0, alpha: 1)

    // ------------------------------------------------------------ the screen the phone views, in picture pixels
    // Apple's server places every screen at its top-left in POINTS and draws it at its PIXEL size (DockHiding.inPicture)
    struct Scr { let s: NSScreen; let left: CGFloat; let top: CGFloat; let w: CGFloat; let h: CGFloat; let k: CGFloat }
    static func screens() -> (list: [Scr], minL: CGFloat, minT: CGFloat) {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let l = NSScreen.screens.map { Scr(s: $0, left: $0.frame.minX, top: mainH - $0.frame.maxY, w: $0.frame.width, h: $0.frame.height, k: $0.backingScaleFactor) }
        return (l, l.map { $0.left }.min() ?? 0, l.map { $0.top }.min() ?? 0)
    }
    static func screen(px: Double?, py: Double?) -> Scr? {
        let (l, minL, minT) = screens()
        if let x = px, let y = py {
            for s in l {
                let ox = Double(s.left - minL), oy = Double(s.top - minT)
                if x >= ox && x < ox + Double(s.w * s.k) && y >= oy && y < oy + Double(s.h * s.k) { return s }
            }
        }
        let m = NSEvent.mouseLocation
        return l.first { $0.s.frame.contains(m) } ?? l.first
    }

    // ------------------------------------------------------------ open, close
    /// opens on that screen; answers the column's rectangle in the picture's pixels and the picture's size
    func open(px: Double?, py: Double?, aspect a: Double?) -> [String: Any] {
        if let a = a, a > 0.2, a < 3 { aspect = CGFloat(a) }
        guard let sc = Self.screen(px: px, py: py) else { return ["ok": false] }
        close(restore: false)
        frontAtOpen = NSWorkspace.shared.frontmostApplication
        let f = sc.s.frame
        let p = SwitchPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.acceptsMouseMovedEvents = true
        p.title = "Application Switcher"
        p.onKey = { [weak self] e in if e.keyCode == 53 { self?.close(restore: true) } }
        let v = SwitchView(frame: NSRect(origin: .zero, size: f.size)); v.board = self
        p.contentView = v
        // the column: the phone's shape, the full height of the screen, in the middle
        let colW = min(f.width, f.height * aspect)
        column = NSRect(x: (f.width - colW) / 2, y: 0, width: colW, height: f.height)
        offset = 0; hoverId = ""
        panel = p; view = v
        layout()
        p.orderFrontRegardless(); p.makeKey()
        let (_, minL, minT) = Self.screens()
        let ox = Double(sc.left - minL), oy = Double(sc.top - minT), k = Double(sc.k)
        let all = Self.screens().list
        let tw = all.map { Double($0.left - minL + $0.w * $0.k) }.max() ?? 0
        let th = all.map { Double($0.top - minT + $0.h * $0.k) }.max() ?? 0
        return ["ok": true, "open": true, "x": ox + Double(column.minX) * k, "y": oy + Double(column.minY) * k,
                "w": Double(column.width) * k, "h": Double(column.height) * k, "tw": tw, "th": th, "seq": seq,
                "apps": cells.count]
    }
    func close(restore: Bool) {
        guard let p = panel else { return }
        p.orderOut(nil); panel = nil; view = nil; cells = []
        if restore { frontAtOpen?.activate() }
    }
    func state() -> [String: Any] {
        var j: [String: Any] = ["open": isOpen, "seq": seq]
        if let e = picked { j["picked"] = ["id": e.id, "name": e.name] }
        return j
    }
    func list() -> [[String: Any]] {
        let (o, c) = history.ordered()
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return o.map { ["id": $0.id, "name": $0.name, "open": true, "front": $0.id == front] } + c.map { ["id": $0.id, "name": $0.name, "open": false, "front": false] }
    }
    /// the order changes while it is open (an app activated or closed): drawn again
    func refresh() { if isOpen { layout() } }

    // ------------------------------------------------------------ layout and drawing
    private var tile: CGFloat { floor(column.width / CGFloat(Self.COLS)) }
    private var strip: CGFloat { max(28, round(tile * 0.26)) }

    private func layout() {
        let (o, c) = history.ordered()
        let t = tile, x0 = column.minX + (column.width - t * CGFloat(Self.COLS)) / 2
        cells = []
        var y = strip                                            // the title strip on top
        func place(_ list: [AppHistory.Entry], closed: Bool) {
            for (i, e) in list.enumerated() {
                let r = NSRect(x: x0 + CGFloat(i % Self.COLS) * t, y: y + CGFloat(i / Self.COLS) * t, width: t, height: t)
                cells.append((r, e, closed))
            }
            y += CGFloat((list.count + Self.COLS - 1) / Self.COLS) * t
        }
        place(o, closed: false)
        if !c.isEmpty { y += strip; place(c, closed: true) }
        contentH = y
        offset = min(max(0, offset), max(0, contentH - column.height))
        view?.needsDisplay = true
    }

    private func icon(_ e: AppHistory.Entry) -> NSImage {
        if let i = icons[e.id] { return i }
        let i = NSWorkspace.shared.icon(forFile: e.path); i.size = NSSize(width: 256, height: 256)
        icons[e.id] = i; return i
    }

    func draw(_ b: NSRect) {
        Self.BG.setFill(); b.fill()
        NSColor.black.setFill(); column.fill()
        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: column).addClip()
        let t = tile
        func label(_ s: String, _ r: NSRect, size: CGFloat, color: NSColor, lines: Int = 1) {
            let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineBreakMode = lines > 1 ? .byWordWrapping : .byTruncatingTail
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color, .paragraphStyle: p]
            (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a, context: nil)
        }
        // the title strip and the strip between open and closed
        let fs = strip * 0.42
        label("APPLICATION SWITCHER", NSRect(x: column.minX, y: (strip - fs * 1.25) / 2 - offset, width: column.width, height: fs * 1.3), size: fs, color: Self.AMBER)
        if let firstClosed = cells.first(where: { $0.closed }) {
            let y = firstClosed.rect.minY - strip - offset
            Self.LINE.setFill(); NSRect(x: column.minX, y: y, width: column.width, height: 1).fill()
            label("OPEN BEFORE, CLOSED NOW", NSRect(x: column.minX, y: y + (strip - fs * 1.25) / 2, width: column.width, height: fs * 1.3), size: fs, color: NSColor(white: 0.6, alpha: 1))
        }
        for (i, c) in cells.enumerated() {
            let r = c.rect.offsetBy(dx: 0, dy: -offset)
            guard r.maxY > 0, r.minY < column.height else { continue }
            (c.entry.id == hoverId ? Self.TILE_LIT : Self.TILE).setFill(); r.fill()
            Self.LINE.setStroke(); let edge = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); edge.lineWidth = 1; edge.stroke()
            let isz = round(t * 0.50)
            let ir = NSRect(x: r.midX - isz / 2, y: r.minY + t * 0.10, width: isz, height: isz)
            icon(c.entry).draw(in: ir, from: .zero, operation: .sourceOver, fraction: c.closed ? 0.45 : 1, respectFlipped: true, hints: nil)
            label(c.entry.name, NSRect(x: r.minX + t * 0.05, y: r.minY + t * 0.64, width: t * 0.90, height: t * 0.32),
                  size: max(11, round(t * 0.105)), color: c.closed ? NSColor(white: 0.55, alpha: 1) : NSColor(white: 0.95, alpha: 1), lines: 2)
            if i == 0 && !c.closed {                              // the app used last: top left, lit amber
                Self.AMBER.setStroke(); let p = NSBezierPath(rect: r.insetBy(dx: 2, dy: 2)); p.lineWidth = 4; p.stroke()
            }
        }
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    // ------------------------------------------------------------ the hand
    private func cell(at p: NSPoint) -> AppHistory.Entry? {
        let q = NSPoint(x: p.x, y: p.y + offset)
        return cells.first { $0.rect.contains(q) }?.entry
    }
    func hover(_ p: NSPoint) {
        let id = cell(at: p)?.id ?? ""
        if id != hoverId { hoverId = id; view?.needsDisplay = true }
    }
    func down(_ p: NSPoint) { pressAt = p; pressOffset = offset; dragging = false }
    func dragged(_ p: NSPoint) {
        guard let a = pressAt else { return }
        if !dragging && abs(p.y - a.y) < 8 { return }
        dragging = true
        offset = min(max(0, pressOffset - (p.y - a.y)), max(0, contentH - column.height))
        view?.needsDisplay = true
    }
    func up(_ p: NSPoint) {
        defer { pressAt = nil; dragging = false }
        guard !dragging else { return }
        guard column.contains(p) else { close(restore: true); return }   // a click beside the column: closed
        if let e = cell(at: p) { pick(e) }
    }
    func wheel(_ dy: CGFloat) {
        guard isOpen else { return }
        offset = min(max(0, offset - dy), max(0, contentH - column.height))
        view?.needsDisplay = true
    }
    func pick(_ e: AppHistory.Entry) {
        picked = e; seq += 1
        close(restore: false)
        onPick?(e)
    }
}
