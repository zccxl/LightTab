import AppKit
import ApplicationServices

/// 通过 AX 按下目标应用在 Dock 上的图标。
/// Dock 点击是“用户级”激活：完整携带切换桌面、还原最小化窗口的语义，
/// 而 LS/activate() 的后台激活在 macOS 26 上只会在原桌面置顶窗口、不切换视图。
enum DockActivator {
    /// AX 是跨进程同步调用，放到后台队列，不占用处理键盘事件的主线程
    private static let queue = DispatchQueue(label: "com.zxl.LightTab.dock", qos: .userInteractive)
    private static let activationPollAttempts = 20
    private static let recentItems: NSCache<NSString, AXUIElement> = {
        let items = NSCache<NSString, AXUIElement>()
        items.countLimit = 16
        return items
    }()

    /// 普通和精确跳转共用一个代次。查找、按压、置前、降级之间都可能有新的选择。
    final class Request {
        private static let lock = NSLock()
        private static var generation: UInt64 = 0
        private let number: UInt64

        init() {
            number = Self.lock.withLock {
                Self.generation &+= 1
                return Self.generation
            }
        }

        static func cancel() {
            lock.withLock { generation &+= 1 }
        }

        var current: Bool { Self.lock.withLock { number == Self.generation } }

        func enqueue(on queue: DispatchQueue, _ action: @escaping () -> Void) {
            queue.async { [self] in
                guard current else { return }
                action()
            }
        }
    }

    static func activate(_ app: NSRunningApplication) {
        activate(AppEntry(app: app, windowCount: 1, onscreenCount: 0)) { _ in }
    }

    static func activate(_ entry: AppEntry, completion: @escaping (Bool) -> Void = { _ in }) {
        let request = Request()
        let app = entry.app
        guard !app.isTerminated else { return completion(false) }
        let wasHidden = app.isHidden
        if wasHidden { app.unhide() }
        guard let number = entry.targetWindow else {
            return activateApp(entry, request, wasHidden: wasHidden, completion)
        }
        request.enqueue(on: queue) {
            let window = WindowAccess.window(pid: app.processIdentifier, number: number, current: { request.current })
            request.enqueue(on: .main) {
                guard !app.isTerminated else { return completion(false) }
                // 用户明确指定了普通窗口。它已关闭时不能把同一进程的其他窗口顶上来。
                guard let window else {
                    if entry.choice != nil { return completion(false) }
                    return activateApp(entry, request, completion)
                }
                if !app.isActive { activateProcess(app) }
                whenActive(app, request) { active in
                    guard active else {
                        if entry.choice != nil { return completion(false) }
                        return activateApp(entry, request, completion)
                    }
                    request.enqueue(on: queue) {
                        guard WindowAccess.number(of: window) == number else {
                            return request.enqueue(on: .main) { completion(false) }
                        }
                        let raised = WindowAccess.raise(window, while: { request.current && app.isActive })
                        let focused = entry.choice == nil || WindowAccess.focusedNumber(pid: app.processIdentifier) == number
                        request.enqueue(on: .main) {
                            completion(raised && focused && app.isActive && !app.isTerminated)
                        }
                    }
                }
            }
        }
    }

    /// 只在实际到达前台后确认历史。等待发生在按压之后，不阻塞下一次操作。
    private static func whenActive(_ app: NSRunningApplication, _ request: Request,
                                   retries: Int = activationPollAttempts,
                                   _ done: @escaping (Bool) -> Void) {
        guard request.current else { return }
        if app.isTerminated { return done(false) }
        if app.isActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            return done(true)
        }
        guard retries > 0 else { return done(false) }
        let interval = retries > 15 ? 0.003 : 0.009
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            whenActive(app, request, retries: retries - 1, done)
        }
    }

    @discardableResult
    private static func activateProcess(_ app: NSRunningApplication) -> Bool {
        if #available(macOS 14.0, *) { return app.activate() }
        return app.activate(options: [])
    }

    /// 按 Dock 图标能跨桌面并还原最小化窗口。多个进程共用同一路径时只能按进程激活。
    private static func activateApp(_ entry: AppEntry, _ request: Request,
                                    wasHidden: Bool = false,
                                    _ completion: @escaping (Bool) -> Void) {
        let app = entry.app
        guard request.current, !app.isTerminated else { return completion(false) }
        let remote = entry.targetWindow == nil ? entry.otherSpaceWindow : nil
        let source = remote == nil ? nil : NSWorkspace.shared.frontmostApplication?.processIdentifier
        let started = remote == nil ? 0 : ProcessInfo.processInfo.systemUptime
        func confirmed(_ active: Bool) {
            guard let remote else {
                // 降级到应用级激活时，没有证据表明到达了指定窗口。
                return completion(active && entry.targetWindow == nil)
            }
            confirmSpaceChange(app, window: remote, source: source, started: started,
                               request: request, completion: completion)
        }
        if entry.multipleInstances {
            activateProcess(app)
            return whenActive(app, request, confirmed)
        }
        if usesDirectActivation(entry, wasHidden: wasHidden), activateProcess(app) {
            return whenActive(app, request, confirmed)
        }
        guard !app.isTerminated else { return completion(false) }
        press(app, request: request) { result in
            resolvePress(result, app: app, request: request, confirmed: confirmed) {
                if let url = app.bundleURL {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                        request.enqueue(on: .main) { whenActive(app, request, confirmed) }
                    }
                } else {
                    activateProcess(app)
                    whenActive(app, request, confirmed)
                }
            }
        }
    }

    /// 跨空间动画中短暂成为前台，不能说明动画结束时仍能接收键盘输入。
    /// 只在目标已出现在屏幕上、焦点仍在出发应用且用户没有新操作时补一次进程激活。
    private static func confirmSpaceChange(_ app: NSRunningApplication, window: Int, source: pid_t?,
                                           started: TimeInterval, request: Request,
                                           completion: @escaping (Bool) -> Void) {
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 0.42 - elapsed)) {
            guard request.current else { return }
            guard !app.isTerminated, !app.isHidden else { return completion(false) }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front == app.processIdentifier && app.isActive { return completion(true) }
            guard let source, front == source else { return completion(false) }
            request.enqueue(on: queue) {
                let visible = AppEnumerator.allWindows(onlyPid: app.processIdentifier).contains {
                    $0.number == window && $0.onscreen
                }
                request.enqueue(on: .main) {
                    let age = ProcessInfo.processInfo.systemUptime - started
                    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    let events: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                                 .otherMouseDown, .mouseMoved, .scrollWheel]
                    let idle = events.map {
                        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
                    }.min() ?? 0
                    guard visible, !app.isTerminated, !app.isHidden,
                          canRestoreFocus(source: source, front: front, age: age, idle: idle) else { return completion(false) }
                    activateProcess(app)
                    whenActive(app, request, completion)
                }
            }
        }
    }

    static func canRestoreFocus(source: pid_t, front: pid_t?, age: TimeInterval, idle: TimeInterval) -> Bool {
        front == source && age <= 0.65 && idle >= age
    }

    /// 当前桌面已有可见普通窗口时可直接按进程激活；其余情况仍走 Dock/AX。
    static func usesDirectActivation(_ entry: AppEntry, wasHidden: Bool) -> Bool {
        entry.targetWindow == nil && entry.otherSpaceWindow == nil && !entry.multipleInstances
            && entry.onscreenCount > 0 && !entry.isMinimized && !entry.isHidden && !wasHidden
    }

    /// 超时也可能已经生效。先等前台通知，只允许仍有效且未到达的请求补跳。
    static func resolvePress(_ result: AXError, app: NSRunningApplication, request: Request,
                             confirmed: @escaping (Bool) -> Void, fallback: @escaping () -> Void) {
        let retries = result == .success || result == .cannotComplete ? activationPollAttempts : 0
        whenActive(app, request, retries: retries) { active in
            if !active, result != .success, !app.isTerminated {
                fallback()
            } else {
                confirmed(active)
            }
        }
    }

    private static func press(_ app: NSRunningApplication, request: Request, completion: @escaping (AXError) -> Void) {
        request.enqueue(on: queue) {
            var result = AXError.noValue
            if let item = item(for: app, request: request), request.current, !app.isTerminated {
                AXUIElementSetMessagingTimeout(item, 0.35)
                if request.current { result = AXUIElementPerformAction(item, kAXPressAction as CFString) }
                AXUIElementSetMessagingTimeout(item, 0)
                if result != .success, let url = app.bundleURL {
                    recentItems.removeObject(forKey: canonicalPath(url) as NSString)
                }
            }
            let reply = result
            request.enqueue(on: .main) { completion(reply) }
        }
    }

    #if DEBUG
    static func press(_ app: NSRunningApplication, completion: @escaping (Bool) -> Void) {
        press(app, request: Request()) { completion($0 == .success) }
    }
    #endif

    /// 按应用包路径匹配。名字不可靠：按前缀比会把 QQ 认成 QQ音乐；
    /// VS Code 在 Dock 上叫 “Visual Studio Code”、进程名却是 “Code”，根本对不上。
    static func item(for app: NSRunningApplication, request: Request? = nil) -> AXUIElement? {
        guard request?.current != false else { return nil }
        let path = app.bundleURL.map(canonicalPath)
        func matches(_ item: AXUIElement) -> Bool {
            guard let path else { return false }
            return attribute(item, "AXURL", as: URL.self).map(canonicalPath) == path
        }

        // Dock 重排、重启后旧元素可能失效。每次都重新核对路径，失败时再遍历当前列表。
        if let path, let cached = recentItems.object(forKey: path as NSString) {
            if matches(cached) { return cached }
            guard request?.current != false else { return nil }
            recentItems.removeObject(forKey: path as NSString)
        }
        let items = dockItems()
        if let path {
            for item in items {
                guard request?.current != false else { return nil }
                if matches(item) {
                    recentItems.setObject(item, forKey: path as NSString)
                    return item
                }
            }
        }
        // 运行期间应用被移动过时路径会对不上，退而求其次：名字完全相同且正在运行
        guard let name = app.localizedName, !name.isEmpty else { return nil }
        for item in items {
            guard request?.current != false else { return nil }
            if attribute(item, kAXTitleAttribute, as: String.self) == name,
               attribute(item, "AXIsApplicationRunning", as: Bool.self) == true {
                return item
            }
        }
        return nil
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    #if TESTING
    static func testCacheItem(_ item: AXUIElement, for app: NSRunningApplication) {
        guard let url = app.bundleURL else { return }
        recentItems.setObject(item, forKey: canonicalPath(url) as NSString)
    }
    #endif

    private static func dockItems() -> [AXUIElement] {
        guard let pid = dockPid() else { return [] }
        return children(AXUIElementCreateApplication(pid)).flatMap(children)
    }

    /// 按 bundle id 直接查最快，但别的应用启动、退出的瞬间偶尔会落空，那次就跳不过去了，
    /// 所以落空时再从运行列表里找一遍
    static func dockPid() -> pid_t? {
        let id = "com.apple.dock"
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
            ?? NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }
        return dock?.processIdentifier
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute, as: [AXUIElement].self) ?? []
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String, as type: T.Type) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    #if DEBUG
    /// 调试：转储 Dock 的 AX 树结构
    static func dumpTree() -> [String] {
        dockItems().map { item in
            let title = attribute(item, kAXTitleAttribute, as: String.self) ?? "-"
            let role = attribute(item, kAXSubroleAttribute, as: String.self) ?? "?"
            let path = attribute(item, "AXURL", as: URL.self)?.path ?? "-"
            let running = attribute(item, "AXIsApplicationRunning", as: Bool.self) ?? false
            return "[\(role)] \(title)  \(path)  running=\(running)"
        }
    }
    #endif
}
