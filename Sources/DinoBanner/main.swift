import AppKit
import Foundation

// MARK: - Config

let DEFAULT_LEAD_MIN: Double = 5.0  // minutes before meeting to fire (configurable)
let WINDOW_MIN: Double = 0.75       // tolerance window in minutes (poll catches event between [LEAD-WINDOW, LEAD])
let START_WINDOW_MIN: Double = 0.6  // tolerance for "at start" notification
let POLL_SECONDS: TimeInterval = 30
let DEFAULT_GWS_PATH = "/opt/homebrew/bin/gws"  // override via "gwsPath" in config.json
let DINO_WIDTH: CGFloat = 500
let NOTICE_DURATION: TimeInterval = 5
let TITLE_DURATION: TimeInterval = 15
let SLIDE_DURATION: TimeInterval = 0.6

// MARK: - Config file

struct UserConfig {
    var screenIndex: Int? = nil          // index into NSScreen.screens
    var screenName: String? = nil        // localizedName match (preferred over index)
    var posX: Double? = nil              // absolute global x for top-left of dino window
    var posY: Double? = nil              // absolute global y (Cocoa: bottom-left origin)
    // Bubble rect in IMAGE pixel coordinates (top-left origin), overrides hardcoded BUBBLE_*
    var bubbleX: Double? = nil
    var bubbleY: Double? = nil
    var bubbleW: Double? = nil
    var bubbleH: Double? = nil
    var leadMin: Double? = nil           // minutes before meeting (default 5)
    var notifyAtStart: Bool? = nil       // also fire when meeting starts
    var noticeImagePath: String? = nil   // override path for "with bubble word" image
    var emptyImagePath: String? = nil    // override path for empty-bubble image
    var chaosAtStart: Bool? = nil        // bounce around all screens at meeting start
    var gwsPath: String? = nil           // absolute path to the gws binary (default /opt/homebrew/bin/gws)
}

let configPath: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DinoBanner", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base.appendingPathComponent("config.json")
}()

func loadConfig() -> UserConfig {
    guard let data = try? Data(contentsOf: configPath),
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return UserConfig()
    }
    var c = UserConfig()
    c.screenIndex = raw["screenIndex"] as? Int
    c.screenName = raw["screenName"] as? String
    c.posX = raw["posX"] as? Double
    c.posY = raw["posY"] as? Double
    c.bubbleX = raw["bubbleX"] as? Double
    c.bubbleY = raw["bubbleY"] as? Double
    c.bubbleW = raw["bubbleW"] as? Double
    c.bubbleH = raw["bubbleH"] as? Double
    c.leadMin = raw["leadMin"] as? Double
    c.notifyAtStart = raw["notifyAtStart"] as? Bool
    c.noticeImagePath = raw["noticeImagePath"] as? String
    c.emptyImagePath = raw["emptyImagePath"] as? String
    c.chaosAtStart = raw["chaosAtStart"] as? Bool
    c.gwsPath = raw["gwsPath"] as? String
    return c
}

func saveConfig(_ c: UserConfig) {
    var dict: [String: Any] = [:]
    if let v = c.screenIndex { dict["screenIndex"] = v }
    if let v = c.screenName { dict["screenName"] = v }
    if let v = c.posX { dict["posX"] = v }
    if let v = c.posY { dict["posY"] = v }
    if let v = c.bubbleX { dict["bubbleX"] = v }
    if let v = c.bubbleY { dict["bubbleY"] = v }
    if let v = c.bubbleW { dict["bubbleW"] = v }
    if let v = c.bubbleH { dict["bubbleH"] = v }
    if let v = c.leadMin { dict["leadMin"] = v }
    if let v = c.notifyAtStart { dict["notifyAtStart"] = v }
    if let v = c.noticeImagePath { dict["noticeImagePath"] = v }
    if let v = c.emptyImagePath { dict["emptyImagePath"] = v }
    if let v = c.chaosAtStart { dict["chaosAtStart"] = v }
    if let v = c.gwsPath { dict["gwsPath"] = v }
    if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]) {
        try? data.write(to: configPath)
    }
}

func loadImage(name: String, override: String?) -> NSImage? {
    if let p = override, FileManager.default.fileExists(atPath: p),
       let img = NSImage(contentsOfFile: p) {
        return img
    }
    return Bundle.module.image(forResource: name)
}

func pickScreen(_ cfg: UserConfig) -> NSScreen? {
    let screens = NSScreen.screens
    if let name = cfg.screenName,
       let m = screens.first(where: { $0.localizedName == name }) {
        return m
    }
    if let idx = cfg.screenIndex, idx >= 0, idx < screens.count {
        return screens[idx]
    }
    return NSScreen.main ?? screens.first
}

// Speech-bubble rect inside the image, in *image pixel coordinates* (top-left
// origin), converted to view space at render time. Measured from the bundled
// dino_notice_empty.png by tracing the bubble's yellow ring (x 136–1299,
// y 189–524 in the 2816×1536 image) and insetting for a text margin.
let IMAGE_W: CGFloat = 2816
let IMAGE_H: CGFloat = 1536
let BUBBLE_X: CGFloat = 217
let BUBBLE_Y: CGFloat = 229
let BUBBLE_W: CGFloat = 1001
let BUBBLE_H: CGFloat = 255

// MARK: - Calendar

struct CalEvent {
    let id: String
    let title: String
    let start: Date
}

func iso8601(_ d: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: d)
}

func parseISO(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

// Run a short, bounded helper command and return its trimmed stdout on a clean
// (exit 0) finish within `timeout`, else nil. Used for the quick PATH/locate
// queries below — not for the long-lived gws poll, which has its own handling.
func runCapturing(_ launchPath: String, _ args: [String],
                  env: [String: String]? = nil, timeout: TimeInterval = 8) -> String? {
    guard FileManager.default.isExecutableFile(atPath: launchPath) else { return nil }
    let task = Process()
    task.launchPath = launchPath
    task.arguments = args
    if let env = env { task.environment = env }
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = Pipe()
    do { try task.run() } catch { return nil }
    let killer = DispatchWorkItem { if task.isRunning { task.terminate() } }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
    task.waitUntilExit()
    killer.cancel()
    guard task.terminationStatus == 0 else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

// GUI-launched apps inherit a minimal PATH (/usr/bin:/bin:/usr/sbin:/sbin) that
// omits Homebrew and other user-installed locations. We need the user's real
// PATH for two reasons: to locate gws if it's not at the default, and — more
// subtly — because gws may be a `#!/usr/bin/env node` script whose shebang
// resolves `node` via PATH at launch. (It may also be a native binary, in which
// case PATH is harmless.) Resolve the login shell's PATH once and cache it.
let loginShellPath: String = {
    let fallback = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    if let out = runCapturing(shell, ["-lc", "echo $PATH"]), !out.isEmpty {
        return out
    }
    NSLog("DinoBanner: could not resolve login-shell PATH via \(shell); using defaults")
    return fallback
}()

// Build the environment handed to gws: prepend the directory gws lives in (so a
// node interpreter sitting next to it resolves) and the login-shell PATH.
func gwsEnvironment(gwsPath: String) -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    let gwsDir = (gwsPath as NSString).deletingLastPathComponent
    var parts = [gwsDir, loginShellPath]
    if let existing = env["PATH"], !existing.isEmpty { parts.append(existing) }
    // De-dupe while preserving order, drop empties.
    var seen = Set<String>()
    env["PATH"] = parts
        .flatMap { $0.split(separator: ":").map(String.init) }
        .filter { !$0.isEmpty && seen.insert($0).inserted }
        .joined(separator: ":")
    return env
}

// Resolve the gws binary: configured path if it's executable, else the default,
// else ask the login shell to locate it on PATH. Falls back to the configured
// (or default) path so a failed launch logs a clear "doesn't exist" error.
func resolveGwsPath(configured: String?) -> String {
    let fm = FileManager.default
    if let c = configured, fm.isExecutableFile(atPath: c) { return c }
    if fm.isExecutableFile(atPath: DEFAULT_GWS_PATH) { return DEFAULT_GWS_PATH }
    if let found = runCapturing("/usr/bin/which", ["gws"], env: ["PATH": loginShellPath]),
       !found.isEmpty, fm.isExecutableFile(atPath: found) {
        NSLog("DinoBanner: located gws via PATH at \(found)")
        return found
    }
    return configured ?? DEFAULT_GWS_PATH
}

func fetchEvents(gwsPath configuredPath: String = DEFAULT_GWS_PATH, timeout: TimeInterval = 20) -> [CalEvent] {
    let now = Date()
    let timeMin = iso8601(now)
    let timeMax = iso8601(now.addingTimeInterval(60 * 60 * 2))
    let params = """
    {"calendarId":"primary","timeMin":"\(timeMin)","timeMax":"\(timeMax)","maxResults":10,"orderBy":"startTime","singleEvents":true}
    """

    let gwsPath = resolveGwsPath(configured: configuredPath)
    let task = Process()
    task.launchPath = gwsPath
    task.arguments = ["calendar", "events", "list", "--params", params, "--format", "json"]
    task.environment = gwsEnvironment(gwsPath: gwsPath)
    let pipe = Pipe()
    let errPipe = Pipe()
    task.standardOutput = pipe
    task.standardError = errPipe
    do {
        try task.run()
    } catch {
        NSLog("DinoBanner: gws launch failed (path \(gwsPath)): \(error)")
        return []
    }

    // Enforce a timeout — kill the subprocess if it doesn't finish in time so
    // we never block the caller indefinitely. Reason: gws has hung in the
    // wild and frozen the whole app when this ran on the main thread.
    let timedOut = DispatchSemaphore(value: 0)
    let killer = DispatchWorkItem {
        if task.isRunning {
            NSLog("DinoBanner: gws timed out after \(timeout)s, terminating")
            task.terminate()
            // Give it a moment, then SIGKILL if still alive
            _ = timedOut.wait(timeout: .now() + 2)
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
    task.waitUntilExit()
    killer.cancel()
    timedOut.signal()

    if task.terminationStatus != 0 {
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errStr = String(data: errData, encoding: .utf8) ?? "<non-utf8>"
        NSLog("DinoBanner: gws exited \(task.terminationStatus): \(errStr)")
        return []
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let items = json["items"] as? [[String: Any]] else {
        return []
    }
    var out: [CalEvent] = []
    for it in items {
        guard let id = it["id"] as? String,
              let start = it["start"] as? [String: Any],
              let dt = (start["dateTime"] as? String) ?? (start["date"] as? String),
              let date = parseISO(dt) else { continue }
        let title = (it["summary"] as? String) ?? "(no title)"
        // Skip declined
        if let attendees = it["attendees"] as? [[String: Any]] {
            let me = attendees.first(where: { ($0["self"] as? Bool) == true })
            if let resp = me?["responseStatus"] as? String, resp == "declined" { continue }
        }
        out.append(CalEvent(id: id, title: title, start: date))
    }
    return out
}

// MARK: - Shown tracking

let shownPath: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DinoBanner", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base.appendingPathComponent("shown.json")
}()

func loadShown() -> [String: Date] {
    guard let data = try? Data(contentsOf: shownPath),
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
        return [:]
    }
    var out: [String: Date] = [:]
    for (k, v) in raw {
        if let d = parseISO(v) { out[k] = d }
    }
    // Drop entries older than 1 hour
    let cutoff = Date().addingTimeInterval(-3600)
    return out.filter { $0.value > cutoff }
}

func saveShown(_ s: [String: Date]) {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    let raw = s.mapValues { f.string(from: $0) }
    if let data = try? JSONSerialization.data(withJSONObject: raw) {
        try? data.write(to: shownPath)
    }
}

// MARK: - UI

final class DinoView: NSView {
    let imageView = NSImageView()
    let bubbleLabel = NSTextField(labelWithString: "")
    var onClick: (() -> Void)?
    var bubbleRectImagePx: NSRect = NSRect(x: BUBBLE_X, y: BUBBLE_Y, width: BUBBLE_W, height: BUBBLE_H)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .clear

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)

        bubbleLabel.isBezeled = false
        bubbleLabel.drawsBackground = false
        bubbleLabel.isEditable = false
        bubbleLabel.isSelectable = false
        bubbleLabel.alignment = .center
        bubbleLabel.lineBreakMode = .byWordWrapping
        bubbleLabel.maximumNumberOfLines = 0
        bubbleLabel.textColor = .white
        bubbleLabel.font = NSFont.systemFont(ofSize: 28, weight: .bold)
        bubbleLabel.isHidden = true
        addSubview(bubbleLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        layoutBubble()
    }

    func layoutBubble() {
        let scale = bounds.width / IMAGE_W
        let bx = bubbleRectImagePx.minX * scale
        let bw = bubbleRectImagePx.width * scale
        let bh = bubbleRectImagePx.height * scale
        let by = bounds.height - (bubbleRectImagePx.minY * scale) - bh
        bubbleLabel.frame = NSRect(x: bx, y: by, width: bw, height: bh)
    }

    func setText(_ s: String) {
        bubbleLabel.stringValue = s
        bubbleLabel.isHidden = false
        // Auto-shrink font to fit
        var size: CGFloat = 36
        let minSize: CGFloat = 14
        while size > minSize {
            bubbleLabel.font = NSFont.systemFont(ofSize: size, weight: .bold)
            let attr: [NSAttributedString.Key: Any] = [.font: bubbleLabel.font!]
            let bounding = (s as NSString).boundingRect(
                with: NSSize(width: bubbleLabel.frame.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attr)
            if bounding.height <= bubbleLabel.frame.height { break }
            size -= 2
        }
    }

    func clearText() {
        bubbleLabel.isHidden = true
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

final class BannerWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ChaosController {
    var window: BannerWindow?
    var displayLink: CVDisplayLink?
    var velocity: CGPoint = .zero
    var endAt: Date = .distantPast
    var config: UserConfig = UserConfig()
    let SPEED: CGFloat = 1400         // points per second while moving
    let MOVE_PHASE: TimeInterval = 3   // seconds of motion
    let PAUSE_PHASE: TimeInterval = 1  // seconds of rest
    let CYCLES: Int = 4                // total bursts; total ~ CYCLES * (MOVE+PAUSE) = 16s
    var phaseEnd: Date = .distantPast
    var moving: Bool = true
    var cyclesLeft: Int = 0

    func bounce(title: String) {
        guard window == nil else { return }
        let imgEmpty = loadImage(name: "dino_notice_empty", override: config.emptyImagePath)
        guard let imgEmpty = imgEmpty else { return }
        let aspect = imgEmpty.size.height / imgEmpty.size.width
        let w = DINO_WIDTH
        let h = w * aspect

        // Find primary screen for initial placement
        let primary = pickScreen(config) ?? NSScreen.main ?? NSScreen.screens.first!
        let pf = primary.visibleFrame
        let originX = pf.minX + (pf.width - w) / 2
        let originY = pf.minY + (pf.height - h) / 2

        let win = BannerWindow(
            contentRect: NSRect(x: originX, y: originY, width: w, height: h),
            styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.ignoresMouseEvents = false

        let view = DinoView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        if let bx = config.bubbleX, let by = config.bubbleY, let bw = config.bubbleW, let bh = config.bubbleH {
            view.bubbleRectImagePx = NSRect(x: bx, y: by, width: bw, height: bh)
        }
        view.imageView.image = imgEmpty
        view.layoutBubble()
        view.setText(title)
        view.onClick = { [weak self] in self?.stop() }
        win.contentView = view

        self.window = win
        win.orderFrontRegardless()

        let angle = Double.random(in: 0..<(2 * .pi))
        velocity = CGPoint(x: SPEED * CGFloat(cos(angle)), y: SPEED * CGFloat(sin(angle)))
        moving = true
        cyclesLeft = CYCLES
        phaseEnd = Date().addingTimeInterval(MOVE_PHASE)

        // Drive animation off the main run loop at 60fps
        var lastTick = Date()
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            guard let self = self, let win = self.window else { t.invalidate(); return }
            let now = Date()
            let dt = CGFloat(now.timeIntervalSince(lastTick))
            lastTick = now

            if now >= self.phaseEnd {
                if self.moving {
                    // Just finished a move phase -> rest
                    self.moving = false
                    self.phaseEnd = now.addingTimeInterval(self.PAUSE_PHASE)
                } else {
                    // Just finished rest -> next move phase, or done
                    self.cyclesLeft -= 1
                    if self.cyclesLeft <= 0 { self.stop(); t.invalidate(); return }
                    self.moving = true
                    self.phaseEnd = now.addingTimeInterval(self.MOVE_PHASE)
                    // Re-randomize direction so each burst goes somewhere new
                    let a = Double.random(in: 0..<(2 * .pi))
                    self.velocity = CGPoint(x: self.SPEED * CGFloat(cos(a)), y: self.SPEED * CGFloat(sin(a)))
                }
            }

            if self.moving {
                self.step(win: win, dt: dt)
            }
        }
    }

    func step(win: NSWindow, dt: CGFloat) {
        let f = win.frame
        var x = f.origin.x + velocity.x * dt
        var y = f.origin.y + velocity.y * dt

        // Compute the union of all visibleFrames as the bounce arena
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let arena = screens.dropFirst().reduce(screens[0].visibleFrame) { $0.union($1.visibleFrame) }

        // Bounce on arena edges (note: with multi-monitor, "inside arena" may include
        // dead zones between screens; this is acceptable for chaos mode)
        if x < arena.minX { x = arena.minX; velocity.x = abs(velocity.x) }
        if x + f.width > arena.maxX { x = arena.maxX - f.width; velocity.x = -abs(velocity.x) }
        if y < arena.minY { y = arena.minY; velocity.y = abs(velocity.y) }
        if y + f.height > arena.maxY { y = arena.maxY - f.height; velocity.y = -abs(velocity.y) }

        win.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func stop() {
        guard let win = self.window else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            win.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.window?.orderOut(nil)
            self?.window = nil
        })
    }
}

final class BannerController {
    var window: BannerWindow?
    var dinoView: DinoView?
    var dismissWorkItem: DispatchWorkItem?
    var config: UserConfig = UserConfig()

    func show(title: String) {
        guard window == nil else { return }
        guard let screen = pickScreen(config) else { NSLog("DinoBanner: no screen"); return }
        NSLog("DinoBanner: showing on screen \(screen.localizedName) frame=\(screen.frame) visible=\(screen.visibleFrame)")

        let imgNotice = loadImage(name: "dino_notice", override: config.noticeImagePath)
        let imgEmpty = loadImage(name: "dino_notice_empty", override: config.emptyImagePath)
        guard let imgNotice = imgNotice, let imgEmpty = imgEmpty else {
            NSLog("DinoBanner: image load failed")
            return
        }

        let aspect = imgNotice.size.height / imgNotice.size.width
        let w = DINO_WIDTH
        let h = w * aspect

        let visibleFrame = screen.visibleFrame
        let inset: CGFloat = 20
        // Use saved absolute position if available, otherwise top-left of selected screen
        let finalX: CGFloat
        let finalY: CGFloat
        if let px = config.posX, let py = config.posY {
            finalX = CGFloat(px)
            finalY = CGFloat(py)
        } else {
            finalX = visibleFrame.minX + inset
            finalY = visibleFrame.maxY - h - inset
        }
        // Skip the cross-screen slide animation — just place the window directly.
        // Multi-monitor coordinate spaces make sliding from off-screen unreliable.
        let startX = finalX
        let startY = finalY
        NSLog("DinoBanner: w=\(w) h=\(h) finalX=\(finalX) finalY=\(finalY)")

        let win = BannerWindow(
            contentRect: NSRect(x: startX, y: startY, width: w, height: h),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        win.ignoresMouseEvents = false

        let view = DinoView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        if let bx = config.bubbleX, let by = config.bubbleY, let bw = config.bubbleW, let bh = config.bubbleH {
            view.bubbleRectImagePx = NSRect(x: bx, y: by, width: bw, height: bh)
        }
        view.imageView.image = imgNotice
        view.onClick = { [weak self] in self?.slideOutAndClose() }
        win.contentView = view

        self.window = win
        self.dinoView = view

        // Fade-in instead of slide (multi-monitor cross-screen animation is unreliable)
        win.alphaValue = 0
        win.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = SLIDE_DURATION
            win.animator().alphaValue = 1.0
        })

        // After NOTICE_DURATION, swap to empty image and show title
        DispatchQueue.main.asyncAfter(deadline: .now() + NOTICE_DURATION) { [weak self] in
            guard let self = self, let v = self.dinoView else { return }
            v.imageView.image = imgEmpty
            v.layoutBubble()
            v.setText(title)
        }

        // Schedule dismiss
        let work = DispatchWorkItem { [weak self] in self?.slideOutAndClose() }
        self.dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NOTICE_DURATION + TITLE_DURATION, execute: work)
    }

    func slideOutAndClose() {
        dismissWorkItem?.cancel()
        guard let win = self.window else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = SLIDE_DURATION
            win.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.window?.orderOut(nil)
            self?.window = nil
            self?.dinoView = nil
        })
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let banner = BannerController()
    let chaos = ChaosController()
    var shownLead: [String: Date] = [:]   // event id -> when lead-time fired
    var shownStart: [String: Date] = [:]  // event id -> when at-start fired
    var timer: Timer?
    var statusItem: NSStatusItem!
    var statusOnImage: NSImage?
    var statusOffImage: NSImage?
    var nextEventLabel: NSMenuItem!
    var startToggleItem: NSMenuItem!
    var chaosToggleItem: NSMenuItem!
    var leadItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        let combined = loadShown()
        shownLead = combined
        shownStart = loadShownStart()
        banner.config = loadConfig()
        chaos.config = banner.config
        if CommandLine.arguments.contains("--test") {
            banner.show(title: "Test meeting: Discuss the dino banner project")
            return
        }
        if CommandLine.arguments.contains("--test-chaos") {
            chaos.bounce(title: "Now: Chaos test meeting")
            return
        }
        buildMenu()
        startPolling()
    }

    func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Build a small icon from the dino image
        if let img = loadImage(name: "dino_notice", override: banner.config.noticeImagePath) {
            let small = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
                img.draw(in: rect)
                return true
            }
            small.isTemplate = false
            statusItem.button?.image = small
        } else {
            statusItem.button?.title = "🦕"
        }

        let menu = NSMenu()
        nextEventLabel = NSMenuItem(title: "Next: (loading…)", action: nil, keyEquivalent: "")
        nextEventLabel.isEnabled = false
        menu.addItem(nextEventLabel)
        menu.addItem(.separator())

        // Lead-time submenu
        let leadHeader = NSMenuItem(title: "Notify before meeting", action: nil, keyEquivalent: "")
        leadHeader.isEnabled = false
        menu.addItem(leadHeader)
        for mins in [1.0, 2.0, 5.0, 10.0, 15.0] {
            let item = NSMenuItem(title: "  \(Int(mins)) minutes", action: #selector(setLead(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mins
            leadItems.append(item)
            menu.addItem(item)
        }
        startToggleItem = NSMenuItem(title: "Also notify at meeting start", action: #selector(toggleAtStart), keyEquivalent: "")
        startToggleItem.target = self
        menu.addItem(startToggleItem)
        chaosToggleItem = NSMenuItem(title: "Chaos mode at start (bounce around)", action: #selector(toggleChaos), keyEquivalent: "")
        chaosToggleItem.target = self
        menu.addItem(chaosToggleItem)
        menu.addItem(.separator())

        let testItem = NSMenuItem(title: "Test popup", action: #selector(testPopup), keyEquivalent: "t")
        testItem.target = self
        menu.addItem(testItem)
        let testChaos = NSMenuItem(title: "Test chaos mode", action: #selector(testChaosAction), keyEquivalent: "")
        testChaos.target = self
        menu.addItem(testChaos)
        let pickPos = NSMenuItem(title: "Set dino position…", action: #selector(pickPos), keyEquivalent: "")
        pickPos.target = self
        menu.addItem(pickPos)
        let pickBub = NSMenuItem(title: "Adjust speech bubble…", action: #selector(pickBub), keyEquivalent: "")
        pickBub.target = self
        menu.addItem(pickBub)
        let pickNotice = NSMenuItem(title: "Choose notice image…", action: #selector(pickNoticeImage), keyEquivalent: "")
        pickNotice.target = self
        menu.addItem(pickNotice)
        let pickEmpty = NSMenuItem(title: "Choose speech-bubble image…", action: #selector(pickEmptyImage), keyEquivalent: "")
        pickEmpty.target = self
        menu.addItem(pickEmpty)
        let resetImgs = NSMenuItem(title: "Reset images to default", action: #selector(resetImages), keyEquivalent: "")
        resetImgs.target = self
        menu.addItem(resetImgs)
        let identify = NSMenuItem(title: "Identify screens", action: #selector(identifyScreens), keyEquivalent: "")
        identify.target = self
        menu.addItem(identify)
        let pickGws = NSMenuItem(title: "Set gws path…", action: #selector(pickGwsPath), keyEquivalent: "")
        pickGws.target = self
        menu.addItem(pickGws)
        menu.addItem(.separator())

        let openConfig = NSMenuItem(title: "Reveal config in Finder", action: #selector(revealConfig), keyEquivalent: "")
        openConfig.target = self
        menu.addItem(openConfig)
        let quit = NSMenuItem(title: "Quit DinoBanner", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        refreshMenuChecks()
    }

    func refreshMenuChecks() {
        let cfg = banner.config
        let lead = cfg.leadMin ?? DEFAULT_LEAD_MIN
        for item in leadItems {
            if let m = item.representedObject as? Double {
                item.state = (abs(m - lead) < 0.01) ? .on : .off
            }
        }
        startToggleItem.state = (cfg.notifyAtStart ?? false) ? .on : .off
        chaosToggleItem.state = (cfg.chaosAtStart ?? false) ? .on : .off
        // Chaos requires at-start to be on
        chaosToggleItem.isEnabled = cfg.notifyAtStart ?? false
    }

    func startPolling() {
        tick()
        let t = Timer(timeInterval: POLL_SECONDS, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // Add to .common so the timer keeps firing even when menus are
        // tracking — and survives run-loop mode shifts after sleep/wake.
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // After laptop sleep, the polling timer can drift or skip. Force a
        // fresh tick on wake so the calendar state catches up immediately
        // instead of waiting up to POLL_SECONDS.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc func handleWake(_ n: Notification) {
        // Clear any stuck in-flight flag from a fetch that was mid-flight
        // when sleep hit, then trigger an immediate tick.
        fetchInFlight = false
        // Small delay to give the network a moment to come back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.tick()
        }
    }

    private var fetchInFlight = false
    private var fetchStartedAt: Date?
    private let fetchQueue = DispatchQueue(label: "com.adminofgits.dinobanner.fetch", qos: .utility)

    func tick() {
        // Run gws off the main thread — even with a timeout, a 20s stall
        // would freeze the menu bar UI. Skip if the previous fetch is still
        // running so we don't pile up subprocesses.
        if fetchInFlight {
            // Watchdog: if a fetch has been "in flight" longer than 2× the
            // subprocess timeout, something went sideways (e.g. sleep/wake
            // stranded the worker) — force-clear and let this tick proceed.
            if let started = fetchStartedAt, Date().timeIntervalSince(started) > 60 {
                NSLog("DinoBanner: clearing stuck fetchInFlight flag")
                fetchInFlight = false
            } else {
                return
            }
        }
        fetchInFlight = true
        fetchStartedAt = Date()
        // Read the configured gws path on the main thread before dispatching.
        let gwsPath = banner.config.gwsPath ?? DEFAULT_GWS_PATH
        fetchQueue.async { [weak self] in
            let events = fetchEvents(gwsPath: gwsPath)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.fetchInFlight = false
                self.fetchStartedAt = nil
                self.handleEvents(events)
            }
        }
    }

    func handleEvents(_ events: [CalEvent]) {
        let cfg = banner.config
        let lead = cfg.leadMin ?? DEFAULT_LEAD_MIN
        let alsoStart = cfg.notifyAtStart ?? false
        let now = Date()

        // Update menu label with the soonest upcoming event
        if let next = events.first(where: { $0.start > now }) {
            let mins = Int(next.start.timeIntervalSince(now) / 60)
            nextEventLabel.title = "Next: \(next.title) in \(mins)m"
        } else {
            nextEventLabel.title = "Next: (none in next 2h)"
        }

        for e in events {
            let mins = e.start.timeIntervalSince(now) / 60.0
            // Lead-time fire
            if mins <= lead && mins > (lead - WINDOW_MIN), shownLead[e.id] == nil {
                shownLead[e.id] = now
                saveShown(shownLead)
                banner.show(title: e.title)
                return
            }
            // At-start fire
            if alsoStart, mins <= 0, mins > -START_WINDOW_MIN, shownStart[e.id] == nil {
                shownStart[e.id] = now
                saveShownStart(shownStart)
                if cfg.chaosAtStart ?? false {
                    chaos.bounce(title: "Now: " + e.title)
                } else {
                    banner.show(title: "Now: " + e.title)
                }
                return
            }
        }
    }

    // MARK: Menu actions
    @objc func setLead(_ sender: NSMenuItem) {
        guard let m = sender.representedObject as? Double else { return }
        var c = banner.config
        c.leadMin = m
        banner.config = c
        chaos.config = c
        saveConfig(c)
        refreshMenuChecks()
    }
    @objc func toggleAtStart() {
        var c = banner.config
        c.notifyAtStart = !(c.notifyAtStart ?? false)
        banner.config = c
        chaos.config = c
        saveConfig(c)
        refreshMenuChecks()
    }
    @objc func toggleChaos() {
        var c = banner.config
        c.chaosAtStart = !(c.chaosAtStart ?? false)
        banner.config = c
        chaos.config = c
        saveConfig(c)
        refreshMenuChecks()
    }
    @objc func testPopup() {
        banner.show(title: "Test meeting: Discuss the dino banner project")
    }
    @objc func testChaosAction() {
        chaos.config = banner.config
        chaos.bounce(title: "Now: Chaos test meeting")
    }
    @objc func pickPos() { relaunchSelf(["--pick-position"]) }
    @objc func pickBub() { relaunchSelf(["--pick-bubble"]) }
    @objc func identifyScreens() { relaunchSelf(["--identify-screens"]) }
    @objc func pickNoticeImage() { chooseImage(forNotice: true) }
    @objc func pickEmptyImage() { chooseImage(forNotice: false) }
    @objc func resetImages() {
        var c = banner.config
        c.noticeImagePath = nil
        c.emptyImagePath = nil
        banner.config = c
        chaos.config = c
        saveConfig(c)
        refreshStatusIcon()
    }

    func chooseImage(forNotice: Bool) {
        let panel = NSOpenPanel()
        panel.title = forNotice ? "Choose notice image (with bubble word)" : "Choose speech-bubble image (empty bubble)"
        panel.allowedContentTypes = [.png, .jpeg, .image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let src = panel.url else { return }

        let dir = configPath.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let ext = src.pathExtension.isEmpty ? "png" : src.pathExtension
        let dest = dir.appendingPathComponent("\(forNotice ? "notice" : "empty")-\(stamp).\(ext)")
        do {
            try FileManager.default.copyItem(at: src, to: dest)
        } catch {
            NSLog("DinoBanner: failed to copy image: \(error)")
            return
        }
        var c = banner.config
        if forNotice { c.noticeImagePath = dest.path } else { c.emptyImagePath = dest.path }
        banner.config = c
        chaos.config = c
        saveConfig(c)
        refreshStatusIcon()
    }

    @objc func pickGwsPath() {
        let panel = NSOpenPanel()
        panel.title = "Choose the gws binary"
        panel.message = "Select the gws executable (find yours with `which gws` in a terminal)."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        // gws lives in dirs that are hidden by default (e.g. /opt, ~/.homebrew),
        // so show hidden files and start in the current gws directory.
        panel.showsHiddenFiles = true
        let current = banner.config.gwsPath ?? DEFAULT_GWS_PATH
        panel.directoryURL = URL(fileURLWithPath: current).deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Warn (but don't block) if the pick isn't an executable file — they may
        // know better, but it's almost always a mistake worth surfacing.
        if !FileManager.default.isExecutableFile(atPath: url.path) {
            let alert = NSAlert()
            alert.messageText = "That file isn't executable"
            alert.informativeText = "\(url.path)\n\nDinoBanner expects the gws binary. Use it anyway?"
            alert.addButton(withTitle: "Use Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return }
        }

        var c = banner.config
        c.gwsPath = url.path
        banner.config = c
        chaos.config = c
        saveConfig(c)
        // Re-poll immediately so a fixed path takes effect without waiting for
        // the next 30s tick.
        tick()
    }

    func refreshStatusIcon() {
        if let img = loadImage(name: "dino_notice", override: banner.config.noticeImagePath) {
            let small = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
                img.draw(in: rect); return true
            }
            statusItem.button?.image = small
        }
    }

    @objc func revealConfig() {
        NSWorkspace.shared.activateFileViewerSelecting([configPath])
    }
    @objc func quit() { NSApp.terminate(nil) }

    func relaunchSelf(_ args: [String]) {
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let task = Process()
        task.executableURL = exe
        task.arguments = args
        try? task.run()
        // Reload config after the helper exits (may have updated it)
        DispatchQueue.global().async {
            task.waitUntilExit()
            DispatchQueue.main.async {
                self.banner.config = loadConfig()
                self.refreshMenuChecks()
            }
        }
    }
}

let shownStartPath: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DinoBanner", isDirectory: true)
    return base.appendingPathComponent("shown_start.json")
}()

func loadShownStart() -> [String: Date] {
    guard let data = try? Data(contentsOf: shownStartPath),
          let raw = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
        return [:]
    }
    var out: [String: Date] = [:]
    for (k, v) in raw { if let d = parseISO(v) { out[k] = d } }
    let cutoff = Date().addingTimeInterval(-3600)
    return out.filter { $0.value > cutoff }
}
func saveShownStart(_ s: [String: Date]) {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    let raw = s.mapValues { f.string(from: $0) }
    if let data = try? JSONSerialization.data(withJSONObject: raw) {
        try? data.write(to: shownStartPath)
    }
}

// CLI commands that don't need the run loop
let args = CommandLine.arguments
if args.contains("--list-screens") {
    _ = NSApplication.shared  // initializes screen list
    let screens = NSScreen.screens
    print("Available screens:")
    for (i, s) in screens.enumerated() {
        let f = s.frame
        let main = (s == NSScreen.screens.first) ? " [primary]" : ""
        print("  [\(i)] \"\(s.localizedName)\"  \(Int(f.width))x\(Int(f.height)) at (\(Int(f.origin.x)),\(Int(f.origin.y)))\(main)")
    }
    print("\nConfig file: \(configPath.path)")
    let cfg = loadConfig()
    print("Current: screenIndex=\(cfg.screenIndex.map(String.init) ?? "nil") screenName=\(cfg.screenName ?? "nil")")
    exit(0)
}
if args.contains("--pick-bubble") {
    let appLocal = NSApplication.shared
    appLocal.setActivationPolicy(.regular)
    let imgEmpty = loadImage(name: "dino_notice_empty", override: loadConfig().emptyImagePath)!
    let aspect = imgEmpty.size.height / imgEmpty.size.width
    let w = DINO_WIDTH
    let h = w * aspect
    let cfg = loadConfig()
    let originX = CGFloat(cfg.posX ?? Double((NSScreen.main?.visibleFrame.minX ?? 0) + 50))
    let originY = CGFloat(cfg.posY ?? Double((NSScreen.main?.visibleFrame.maxY ?? 800) - h - 50))
    let win = NSWindow(contentRect: NSRect(x: originX, y: originY, width: w, height: h),
                       styleMask: [.borderless], backing: .buffered, defer: false)
    win.isOpaque = false
    win.backgroundColor = .clear
    win.hasShadow = false
    win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    final class BubblePickerView: NSView {
        let imageView = NSImageView()
        let textField = NSTextField(labelWithString: "Sample meeting title that shows wrapping")
        let resizeHandle = NSView()
        var bubbleRect: NSRect = .zero  // in view coordinates (bottom-left origin)
        var dragMode: String? = nil  // "move" | "resize"
        var dragStart: NSPoint = .zero
        var rectStart: NSRect = .zero
        var onSave: ((NSRect) -> Void)?  // returns rect in view coords (bottom-left origin)

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            imageView.frame = bounds
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.autoresizingMask = [.width, .height]
            addSubview(imageView)

            textField.isBezeled = false
            textField.drawsBackground = true
            textField.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.3)
            textField.textColor = .white
            textField.alignment = .center
            textField.font = .boldSystemFont(ofSize: 22)
            textField.maximumNumberOfLines = 0
            textField.lineBreakMode = .byWordWrapping
            textField.wantsLayer = true
            textField.layer?.borderColor = NSColor.systemRed.cgColor
            textField.layer?.borderWidth = 2
            addSubview(textField)

            resizeHandle.wantsLayer = true
            resizeHandle.layer?.backgroundColor = NSColor.systemRed.cgColor
            addSubview(resizeHandle)
        }
        required init?(coder: NSCoder) { fatalError() }

        func setBubbleRect(_ r: NSRect) {
            bubbleRect = r
            textField.frame = r
            resizeHandle.frame = NSRect(x: r.maxX - 16, y: r.minY, width: 16, height: 16)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount >= 2 { onSave?(bubbleRect); return }
            let pt = convert(event.locationInWindow, from: nil)
            dragStart = pt
            rectStart = bubbleRect
            if resizeHandle.frame.contains(pt) {
                dragMode = "resize"
            } else if bubbleRect.contains(pt) {
                dragMode = "move"
            } else {
                dragMode = nil
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let mode = dragMode else { return }
            let pt = convert(event.locationInWindow, from: nil)
            let dx = pt.x - dragStart.x
            let dy = pt.y - dragStart.y
            if mode == "move" {
                setBubbleRect(NSRect(x: rectStart.minX + dx, y: rectStart.minY + dy, width: rectStart.width, height: rectStart.height))
            } else {
                let newW = max(40, rectStart.width + dx)
                let newH = max(20, rectStart.height - dy)
                setBubbleRect(NSRect(x: rectStart.minX, y: rectStart.minY + dy, width: newW, height: newH))
            }
        }
        override func mouseUp(with event: NSEvent) { dragMode = nil }
    }

    let view = BubblePickerView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    view.imageView.image = imgEmpty
    // Initialize bubble rect from config (image px) or default, converted to view coords
    let scale = w / IMAGE_W
    let initImgRect: NSRect
    if let bx = cfg.bubbleX, let by = cfg.bubbleY, let bw = cfg.bubbleW, let bh = cfg.bubbleH {
        initImgRect = NSRect(x: bx, y: by, width: bw, height: bh)
    } else {
        initImgRect = NSRect(x: BUBBLE_X, y: BUBBLE_Y, width: BUBBLE_W, height: BUBBLE_H)
    }
    let viewRect = NSRect(
        x: initImgRect.minX * scale,
        y: h - (initImgRect.minY * scale) - (initImgRect.height * scale),
        width: initImgRect.width * scale,
        height: initImgRect.height * scale)
    view.setBubbleRect(viewRect)

    view.onSave = { r in
        // Convert view-coord rect (bottom-left origin) back to image-px (top-left origin)
        let imgX = Double(r.minX / scale)
        let imgY = Double((h - r.maxY) / scale)
        let imgW = Double(r.width / scale)
        let imgH = Double(r.height / scale)
        // Merge into the existing config so unrelated keys (gwsPath, leadMin,
        // images, …) survive — don't overwrite the whole file.
        var c = loadConfig()
        c.bubbleX = imgX
        c.bubbleY = imgY
        c.bubbleW = imgW
        c.bubbleH = imgH
        saveConfig(c)
        print("Saved bubble rect: x=\(imgX) y=\(imgY) w=\(imgW) h=\(imgH)")
        exit(0)
    }
    win.contentView = view
    win.makeKeyAndOrderFront(nil)
    appLocal.activate(ignoringOtherApps: true)
    appLocal.run()
    exit(0)
}
if args.contains("--pick-position") {
    // Open a draggable dino. User drags it where they want, then clicks to save.
    let appLocal = NSApplication.shared
    appLocal.setActivationPolicy(.regular)
    let imgNotice = loadImage(name: "dino_notice", override: loadConfig().noticeImagePath)!
    let aspect = imgNotice.size.height / imgNotice.size.width
    let w = DINO_WIDTH
    let h = w * aspect
    let screen = NSScreen.main!
    let win = NSWindow(contentRect: NSRect(x: screen.visibleFrame.minX + 50, y: screen.visibleFrame.maxY - h - 50, width: w, height: h),
                       styleMask: [.borderless], backing: .buffered, defer: false)
    win.isOpaque = false
    win.backgroundColor = .clear
    win.hasShadow = false
    win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    win.isMovableByWindowBackground = true

    final class PickerView: NSView {
        var onClick: (() -> Void)?
        override func mouseDown(with event: NSEvent) {
            if event.clickCount >= 2 { onClick?() } else { super.mouseDown(with: event); window?.performDrag(with: event) }
        }
    }
    let view = PickerView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    view.wantsLayer = true
    let iv = NSImageView(frame: view.bounds)
    iv.image = imgNotice
    iv.imageScaling = .scaleProportionallyUpOrDown
    iv.autoresizingMask = [.width, .height]
    view.addSubview(iv)

    let hint = NSTextField(labelWithString: "Drag me where I should appear, then DOUBLE-CLICK to save")
    hint.font = .boldSystemFont(ofSize: 18)
    hint.textColor = .white
    hint.backgroundColor = NSColor.black.withAlphaComponent(0.75)
    hint.drawsBackground = true
    hint.alignment = .center
    hint.frame = NSRect(x: 0, y: h - 40, width: w, height: 36)
    view.addSubview(hint)

    view.onClick = {
        let f = win.frame
        // Merge into the existing config so unrelated keys (gwsPath, leadMin,
        // bubble rect, …) survive — don't overwrite the whole file.
        var c = loadConfig()
        c.posX = Double(f.origin.x)
        c.posY = Double(f.origin.y)
        saveConfig(c)
        print("Saved position: x=\(f.origin.x) y=\(f.origin.y)")
        exit(0)
    }
    win.contentView = view
    win.makeKeyAndOrderFront(nil)
    appLocal.activate(ignoringOtherApps: true)
    appLocal.run()
    exit(0)
}
if args.contains("--identify-screens") {
    // Show a big labeled banner in the top-left of EACH screen for 6 seconds simultaneously
    let appLocal = NSApplication.shared
    appLocal.setActivationPolicy(.accessory)
    var windows: [NSWindow] = []
    for (i, screen) in NSScreen.screens.enumerated() {
        let vf = screen.visibleFrame
        let w: CGFloat = 600, h: CGFloat = 200
        let win = NSWindow(contentRect: NSRect(x: vf.minX + 20, y: vf.maxY - h - 20, width: w, height: h),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = NSColor.systemRed.withAlphaComponent(0.92)
        win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let label = NSTextField(labelWithString: "SCREEN [\(i)]\n\(screen.localizedName)")
        label.font = .boldSystemFont(ofSize: 36)
        label.textColor = .white
        label.alignment = .center
        label.maximumNumberOfLines = 0
        label.frame = NSRect(x: 10, y: 10, width: w - 20, height: h - 20)
        win.contentView?.addSubview(label)
        win.orderFrontRegardless()
        windows.append(win)
    }
    print("Showing labels on all \(NSScreen.screens.count) screens for 8 seconds...")
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(0) }
    appLocal.run()
    exit(0)
}
if let i = args.firstIndex(of: "--set-screen"), i + 1 < args.count {
    let val = args[i + 1]
    _ = NSApplication.shared
    let screens = NSScreen.screens
    // Merge into the existing config so unrelated keys (gwsPath, leadMin, …)
    // survive — don't overwrite the whole file.
    var c = loadConfig()
    if let idx = Int(val) {
        guard idx >= 0 && idx < screens.count else {
            FileHandle.standardError.write("Invalid screen index \(idx); have \(screens.count) screens\n".data(using: .utf8)!)
            exit(1)
        }
        c.screenIndex = idx
        c.screenName = screens[idx].localizedName
    } else {
        guard screens.contains(where: { $0.localizedName == val }) else {
            FileHandle.standardError.write("No screen named \"\(val)\"\n".data(using: .utf8)!)
            exit(1)
        }
        c.screenName = val
        c.screenIndex = nil  // setting by name supersedes any stale saved index
    }
    saveConfig(c)
    print("Saved screen config to \(configPath.path)")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
