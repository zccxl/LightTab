import AppKit
import ApplicationServices

// MARK: - 结果

private var failures = 0

func check(_ name: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
    print(passed ? "  ✓ \(name)" : "  ✗ \(name)　→ \(detail())")
    if !passed { failures += 1 }
}

func note(_ text: String) { print("    \(text)") }

/// 条件不满足，这一组没法测（不算失败）
func skip(_ reason: String) -> Never {
    print("  – 没有测：\(reason)")
    DummyApp.quitAll()
    exit(77)
}

func finish() -> Never {
    DummyApp.quitAll()
    exit(failures == 0 ? 0 : 1)
}

// MARK: - 等待

/// 让主循环跑一会儿，定时器和系统通知都靠它
func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

/// 等到条件成立；超时返回 false
@discardableResult
func waitUntil(_ limit: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: limit)
    while !condition() {
        guard Date() < deadline else { return false }
        spin(0.01)
    }
    return true
}

func milliseconds(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
}

/// 要抢焦点或模拟真实按键的测试，先等用户停手
func waitForIdleUser(seconds: Double, upTo limit: TimeInterval) {
    guard waitUntil(limit, { idleSeconds() >= seconds }) else { skip("你一直在用电脑，这一组会短暂抢焦点，就不打扰了") }
}

func idleSeconds() -> Double {
    [CGEventType.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .scrollWheel]
        .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
}

// MARK: - 环境

/// 测试产物目录，由 scripts/test.sh 创建，跑完清理
let testDirectory = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()

/// 假窗口和面板都放在内建屏，尽量不挡主屏；没有内建屏时用最后一块
let testScreen: NSScreen? = NSScreen.screens.first {
    ($0.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID).map { CGDisplayIsBuiltin($0) != 0 } ?? false
} ?? NSScreen.screens.last

@discardableResult
func runTool(_ path: String, _ arguments: [String]) -> String {
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    guard (try? process.run()) != nil else { return "" }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

func axValue(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

/// 屏幕上此刻显示着的窗口（窗口号 → 层级）
func windowsOnScreen(of pid: pid_t) -> [Int: Int] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var found: [Int: Int] = [:]
    for w in list where w[kCGWindowOwnerPID as String] as? pid_t == pid {
        if let number = w[kCGWindowNumber as String] as? Int { found[number] = w[kCGWindowLayer as String] as? Int }
    }
    return found
}

/// 每块屏幕当前显示的桌面
func currentSpaces() -> [Int] {
    typealias Connection = @convention(c) () -> UInt32
    typealias Displays = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    let anyImage = UnsafeMutableRawPointer(bitPattern: -2)
    guard let connection = dlsym(anyImage, "CGSMainConnectionID"), let displays = dlsym(anyImage, "CGSCopyManagedDisplaySpaces"),
          let list = unsafeBitCast(displays, to: Displays.self)(unsafeBitCast(connection, to: Connection.self)())?
              .takeRetainedValue() as? [[String: Any]] else { return [] }
    return list.map { (($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.intValue ?? 0 }
}

// MARK: - 假应用

/// 遥控一个假应用（Tests/DummyApp）。每个都是独立的应用包和进程
final class DummyApp {
    enum Command: String { case open, addWindow, shrink, close, destroy, minimize, restore, fullScreen }

    let name: String
    private let id: String
    private let bundle: URL
    private let arguments: [String]
    private(set) var process: NSRunningApplication!
    private static var launched: [DummyApp] = []

    /// fileName：应用包的文件名，也就是 Dock 上显示的名字；默认和应用名相同
    init(_ name: String, fileName: String? = nil, floating: Bool = false) {
        let group = CommandLine.arguments[1]
        self.name = name
        id = "lighttab.test.\(group).\(name.replacingOccurrences(of: " ", with: "-"))"
        bundle = testDirectory.appendingPathComponent("apps/\(group)/\(fileName ?? name).app")
        arguments = floating ? ["--floating"] : []

        let contents = bundle.appendingPathComponent("Contents"), binary = contents.appendingPathComponent("MacOS/dummy")
        let info: NSDictionary = [
            "CFBundleExecutable": "dummy", "CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
            "CFBundleName": name, "CFBundleDisplayName": name,
            "LSBackgroundOnly": true, // 启动时不抢焦点，见 DummyApp/main.swift
        ]
        do {
            try? FileManager.default.removeItem(at: bundle)
            try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: testDirectory.appendingPathComponent("dummy"), to: binary)
            try info.write(to: contents.appendingPathComponent("Info.plist"))
        } catch { fatalError("建不出假应用 \(name)：\(error)") }
        runTool("/usr/bin/codesign", ["--force", "--sign", "-", bundle.path])
    }

    /// 在后台启动，等它们的窗口都出现
    static func launch(_ apps: DummyApp...) {
        launched += apps
        for app in apps { runTool("/usr/bin/open", ["-g", "-n", app.bundle.path, "--args"] + app.arguments) }
        let ready = waitUntil(12) {
            for app in apps where app.process == nil { app.process = app.lookUp() }
            return apps.allSatisfy { $0.process != nil && $0.isShowing }
        }
        guard ready else { skip("假应用的窗口没有出现，内建屏可能正显示着全屏应用") }
        spin(0.3)
    }

    static func quitAll() {
        for app in launched where app.process != nil {
            kill(app.pid, SIGCONT)
            kill(app.pid, SIGKILL)
        }
        launched.removeAll()
    }

    var pid: pid_t { process.processIdentifier }

    /// 有窗口正显示在屏幕上
    var isShowing: Bool { AppEnumerator.allWindows().contains { $0.pid == pid && $0.onscreen && $0.width >= 150 } }

    /// 还在运行，或者退出后又被重新打开了
    var isRunning: Bool { lookUp() != nil }

    /// 系统按 bundle id 查询，在别的应用启动、退出时偶尔会落空，多试几次才算真的没有
    private func lookUp() -> NSRunningApplication? {
        for _ in 0..<5 {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated }) {
                return app
            }
            usleep(10_000)
        }
        return nil
    }

    func send(_ command: Command) {
        DistributedNotificationCenter.default().postNotificationName(
            .init(id), object: command.rawValue, userInfo: nil, deliverImmediately: true)
    }

    /// 发出命令并等窗口出现或消失
    func send(_ command: Command, thenShowing showing: Bool) {
        send(command)
        if !waitUntil(4, { isShowing == showing }) { check("假应用 \(name) 执行 \(command.rawValue)", false, "窗口状态没有变化") }
        spin(0.1)
    }

    /// 模拟应用卡死 / 恢复
    func freeze() { kill(pid, SIGSTOP) }
    func thaw() { kill(pid, SIGCONT) }

    func owns(_ app: NSRunningApplication) -> Bool { app.bundleIdentifier == id }
}

/// 关掉假应用，把焦点还给用户原来的应用。有的窗口管理工具会在窗口消失后自动切到下一个窗口，等它切完再还
func giveFocusBack(to app: NSRunningApplication) {
    DummyApp.quitAll()
    spin(0.5)
    DockActivator.activate(app)
    let back = waitUntil(2) { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }
    spin(0.3)
    check("焦点还给 \(app.localizedName ?? "原来的应用")",
          back && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
          "前台是 \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
}

// MARK: - 接在假环境上的切换器

/// 只看得见指定的假应用；跳转只记录、不执行；面板全透明、不接收鼠标。
/// 按键直接交给切换器，不经过系统；鼠标位置也是假的，不受用户正在用的鼠标影响
final class Bench {
    let mru = MRU()
    private(set) var switcher: SwitcherController!
    var jumps: [String] = []
    var commandHeld = true
    var mouse = NSPoint.zero
    private var order: [DummyApp] = []

    init(_ apps: [DummyApp], neverQuit: DummyApp? = nil, jumpsForReal: Bool = false,
         screen: NSScreen? = testScreen) {
        var environment = SwitcherEnvironment.live
        environment.apps = { ready in
            let all = AppEnumerator.scan(excludePid: getpid())
            ready(all.filter { entry in apps.contains { $0.owns(entry.app) } })
        }
        environment.screen = { screen }
        environment.isCommandHeld = { [unowned self] in commandHeld }
        environment.mouseLocation = { [unowned self] in mouse }
        environment.neverQuit = Set([neverQuit?.process.bundleIdentifier].compactMap { $0 })
        if !jumpsForReal {
            environment.frontmostPid = { [unowned self] in order.first?.pid }
            environment.activate = { [unowned self] entry, done in
                jumps.append(entry.displayName)
                done(false)
            }
        }
        switcher = SwitcherController(mru: mru, environment: environment)
        switcher.testPanel.alphaValue = 0
        switcher.testPanel.ignoresMouseEvents = true
    }

    /// 设定最近使用顺序，第一个是当前应用
    func use(_ order: DummyApp...) { self.order = order }

    var names: [String] { switcher.testNames }
    var selection: String? { switcher.testSelection }
    var state: String {
        "列表 \(names) 选中 \(selection ?? "无") 标记 \(switcher.testIndicators) 切换中 \(switcher.isActive) 面板 \(switcher.isPanelShown) 跳转 \(jumps)"
    }

    /// 按下一个键，返回它是否被吞掉（没有传给前台应用）
    @discardableResult
    func press(_ key: Int, _ modifiers: CGEventFlags = .maskCommand, isRepeat: Bool = false) -> Bool {
        // 测试期间用户点到、或系统自动激活了某个假应用，都会改变顺序，所以每次呼出前重新排好
        if !switcher.isActive { order.reversed().forEach { mru.touch($0.pid) } }
        return send(key, down: true, modifiers, isRepeat: isRepeat)
    }

    func lift(_ key: Int) -> Bool { send(key, down: false, .maskCommand) }

    private func send(_ key: Int, down: Bool, _ modifiers: CGEventFlags, isRepeat: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)!
        event.flags = modifiers
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return switcher.handle(event: event, type: down ? .keyDown : .keyUp) == nil
    }

    func releaseCommand() {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: false)!
        event.type = .flagsChanged
        event.flags = []
        _ = switcher.handle(event: event, type: .flagsChanged)
    }

    /// 按下 ⌘Tab 并立刻弹出面板，省掉按住等待的时间
    func open(_ modifiers: CGEventFlags = .maskCommand) {
        press(Keys.tab, modifiers)
        switcher.testReveal()
    }

    func cancel() { press(Keys.escape) }

    /// 鼠标移动一段距离，停在第几个图标上（移动 0 表示鼠标没动，是图标自己跑到了鼠标下面）
    func hover(_ index: Int, moving distance: CGFloat) {
        mouse.x += distance
        switcher.testTiles[index].onHover?()
    }

    /// 连按 Tab，直到选中某个应用
    func select(_ app: DummyApp, suffix: String = "") {
        for _ in 0..<names.count where selection != app.name + suffix { press(Keys.tab) }
    }
}
