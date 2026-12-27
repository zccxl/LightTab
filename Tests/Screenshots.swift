import AppKit

/// 把面板和权限窗口的各种状态截成图，肉眼检查样式。需要终端有「屏幕录制」权限
@MainActor func takeScreenshots() {
    guard let screen = testScreen else { return }
    let folder = testDirectory.appendingPathComponent("shots")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let icons = sampleApps()
    let cases: [(file: String, dark: Bool, background: Backdrop.Style, count: Int, selected: Int, key: Int?, scale: CGFloat)] = [
        ("panel-light", false, .plain(.white), 6, 1, nil, 1),
        ("panel-fullscreen", false, .plain(.white), 5, 1, nil, 1),
        ("panel-light-photo", false, .photo, 6, 3, nil, 1),
        ("panel-dark", true, .plain(NSColor(white: 0.1, alpha: 1)), 6, 1, nil, 1),
        ("panel-dark-on-white", true, .plain(.white), 6, 4, nil, 1),
        ("panel-one-app", false, .plain(.white), 1, 0, nil, 1),
        ("panel-twenty-apps", false, .plain(.white), 20, 12, nil, 1),
        ("panel-after-quit", false, .plain(.white), 6, 2, Keys.q, 1),
        ("panel-after-hide", false, .plain(.white), 6, 2, Keys.h, 1),
        ("panel-size-60", false, .plain(.white), 6, 3, nil, 0.6),
        ("panel-size-140", false, .plain(.white), 6, 3, nil, 1.4),
        ("panel-size-180", false, .plain(.white), 6, 3, nil, 1.8),
        ("panel-size-180-dark", true, .photo, 4, 0, nil, 1.8),
    ]
    let backdrop = Backdrop()
    for item in cases {
        NSApp.appearance = NSAppearance(named: item.dark ? .darkAqua : .aqua)
        var environment = SwitcherEnvironment.live
        let location = WindowIndicator.displayIdentifier(for: screen).map {
            SpaceProbe.Position(display: $0, offset: 2, displays: [$0])
        }
        environment.apps = { ready in
            ready((0..<item.count).map { i in
                if item.file == "panel-fullscreen", i == 1 || i == 2 {
                    return AppEntry(app: SampleApp(icons[1], pid: 2), windowCount: 1,
                                    onscreenCount: i == 1 ? 0 : 1, targetWindow: i,
                                    fullScreenIndex: i == 1 ? 0 : nil, position: i == 1 ? location : nil)
                }
                return AppEntry(app: SampleApp(icons[i % icons.count], pid: pid_t(i + 1)), windowCount: 1, onscreenCount: i % 5 == 3 ? 0 : 1)
            })
        }
        environment.screen = { screen }
        environment.frontmostPid = { 1 }
        environment.isCommandHeld = { true }
        let history = MRU()
        for i in (0..<item.count).reversed() {
            if item.file == "panel-fullscreen", i == 1 || i == 2 {
                history.touch(AppEntry.ID(pid: 2, fullScreenWindow: i == 1 ? 1 : nil))
            } else {
                history.touch(pid_t(i + 1))
            }
        }
        let switcher = SwitcherController(mru: history, environment: environment)
        switcher.scale = item.scale
        func press(_ key: Int) {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true)!
            event.flags = .maskCommand
            _ = switcher.handle(event: event, type: .keyDown)
        }
        press(Keys.tab)
        switcher.testReveal()
        if item.file != "panel-fullscreen" {
            for _ in 0..<item.count where switcher.testSelection != icons[item.selected % icons.count].name { press(Keys.right) }
        }
        if let key = item.key { press(key) }

        let panel = switcher.testPanel.frame
        let area = panel.insetBy(dx: -40, dy: -28).intersection(screen.frame)
        backdrop.show(item.background, in: area)
        spin(0.3)
        let top = (NSScreen.screens.first?.frame.height ?? 0) - area.maxY
        capture(["-R\(Int(area.minX)),\(Int(top)),\(Int(area.width)),\(Int(area.height))"], folder, item.file)
        check("\(item.count) 个应用时面板没有超出屏幕：\(item.file)", screen.visibleFrame.contains(panel), "\(panel)")
        switcher.dismiss()
        backdrop.orderOut(nil)
    }

    for (file, dark) in [("menu", false), ("menu-dark", true)] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let delegate = AppDelegate()
        guard let menu = delegate.testBuildMenu() else { continue }
        let timer = Timer(timeInterval: 0.4, repeats: false) { _ in
            for (window, layer) in windowsOnScreen(of: getpid()) where layer == NSWindow.Level.popUpMenu.rawValue {
                capture(["-o", "-l\(window)"], folder, file)
            }
            MainActor.assumeIsolated { delegate.testMenu?.cancelTracking() }
        }
        RunLoop.main.add(timer, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 60), in: nil)
        spin(0.2)
    }

    let states: [(file: String, dark: Bool, accessibility: Bool, listening: Bool, status: InterceptionStatus)] = [
        ("permissions-missing", false, false, false, .blocked), ("permissions-missing-dark", true, false, false, .blocked),
        ("permissions-need-listening", false, true, false, .blocked), ("permissions-need-restart", false, true, true, .blocked),
        ("permissions-verify", false, true, true, .verifying),
        ("permissions-ready", false, true, true, .active), ("permissions-turned-off", false, true, true, .turnedOff),
    ]
    for state in states {
        NSApp.appearance = NSAppearance(named: state.dark ? .darkAqua : .aqua)
        Permissions.simulated = (state.accessibility, state.listening)
        let controller = OnboardingWindowController()
        controller.checkInterception = { state.status }
        guard let window = controller.window else { continue }
        window.setFrameOrigin(NSPoint(x: screen.frame.midX - window.frame.width / 2, y: screen.frame.midY))
        window.level = .statusBar
        controller.show(closesWhenReady: false)
        window.orderFrontRegardless()
        spin(0.3)
        capture(["-o", "-l\(window.windowNumber)"], folder, state.file)
        window.close()
    }
    note("截图在 \(folder.path)")
}

private func capture(_ arguments: [String], _ folder: URL, _ name: String) {
    let file = folder.appendingPathComponent(name + ".png")
    try? FileManager.default.removeItem(at: file)
    runTool("/usr/sbin/screencapture", ["-x"] + arguments + [file.path])
    if !FileManager.default.fileExists(atPath: file.path) { check("截图 \(name)", false, "终端可能没有「屏幕录制」权限") }
}

func sampleApps() -> [(name: String, icon: NSImage)] {
    let names = ["Finder", "Safari", "Mail", "Notes", "Calendar", "Music", "Maps", "Photos", "Reminders", "Messages",
                 "Weather", "Clock", "Podcasts", "Stocks", "Shortcuts", "Books", "Home", "Calculator", "Preview", "TextEdit"]
    let folders = ["/System/Library/CoreServices", "/System/Applications", "/System/Cryptexes/App/System/Applications", "/Applications"]
    return names.compactMap { name in
        folders.map { "\($0)/\(name).app" }.first(where: FileManager.default.fileExists)
            .map { (name, NSWorkspace.shared.icon(forFile: $0)) }
    }
}

/// 只有名字和图标的假应用，⌘Q、⌘H 对它没有任何作用
final class SampleApp: NSRunningApplication, @unchecked Sendable {
    private let sample: (name: String, icon: NSImage), number: pid_t
    init(_ sample: (name: String, icon: NSImage), pid: pid_t) {
        self.sample = sample
        number = pid
        super.init()
    }
    override var localizedName: String? { sample.name }
    override var icon: NSImage? { sample.icon }
    override var bundleIdentifier: String? { "lighttab.test.sample" }
    override var processIdentifier: pid_t { number }
    override var isTerminated: Bool { false }
    override var isActive: Bool { false }
    override func terminate() -> Bool { true }
    override func hide() -> Bool { true }
}

/// 垫在面板后面的纯色或彩色背景，让每次截图的底色一致
private final class Backdrop: NSWindow {
    enum Style { case plain(NSColor), photo }

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        contentView = Fill()
    }

    func show(_ style: Style, in area: NSRect) {
        (contentView as? Fill)?.style = style
        setFrame(area, display: true)
        orderFrontRegardless()
    }

    private final class Fill: NSView {
        var style = Style.plain(.white) { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            switch style {
            case .plain(let color):
                color.setFill()
                bounds.fill()
            case .photo:
                NSGradient(colors: [NSColor(srgbRed: 0.13, green: 0.35, blue: 0.75, alpha: 1),
                                    NSColor(srgbRed: 0.85, green: 0.45, blue: 0.55, alpha: 1),
                                    NSColor(srgbRed: 0.98, green: 0.75, blue: 0.4, alpha: 1)])?.draw(in: bounds, angle: 20)
            }
        }
    }
}
