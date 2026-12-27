import AppKit
import ApplicationServices

/// 通过 AX 按下目标应用在 Dock 上的图标。
/// Dock 点击是“用户级”激活：完整携带切换桌面、还原最小化窗口的语义，
/// 而 LS/activate() 的后台激活在 macOS 26 上只会在原桌面置顶窗口、不切换视图。
enum DockActivator {
    /// AX 是跨进程同步调用，放到后台队列，不占用处理键盘事件的主线程
    private static let queue = DispatchQueue(label: "com.zxl.LightTab.dock", qos: .userInteractive)
    private static var request = 0
    private static let recentItems: NSCache<NSString, AXUIElement> = {
        let items = NSCache<NSString, AXUIElement>()
        items.countLimit = 16
        return items
    }()

    /// Dock 按钮只能定位应用。同一应用的不同桌面或同一路径多开时，先激活进程，再让目标窗口成为主窗口。
    static func activate(_ entry: AppEntry) {
        request &+= 1
        let current = request
        let app = entry.app
        guard let number = entry.targetWindow else { return activate(app) }
        if app.isHidden { app.unhide() }
        queue.async {
            let window = WindowAccess.window(pid: app.processIdentifier, number: number)
            DispatchQueue.main.async {
                guard current == request, !app.isTerminated else { return }
                guard let window else { return activate(app) }
                if !app.isActive {
                    if #available(macOS 14.0, *) { app.activate() }
                    else { app.activate(options: []) }
                }
                raiseWhenActive(window, app: app, current: current, retries: 15)
            }
        }
    }

    private static func raiseWhenActive(_ window: AXUIElement, app: NSRunningApplication, current: Int, retries: Int) {
        guard current == request, !app.isTerminated else { return }
        if app.isActive {
            queue.async { WindowAccess.raise(window) }
        } else if retries > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                raiseWhenActive(window, app: app, current: current, retries: retries - 1)
            }
        } else {
            activate(app)
        }
    }

    /// 把应用切到前台：按下它的 Dock 图标，Dock 上找不到时才降级
    static func activate(_ app: NSRunningApplication) {
        #if DEBUG
        logger.debug("activate \(app.localizedName ?? "?")")
        #endif
        if app.isHidden { app.unhide() }
        // AX 按下 Dock 图标 = 完整的用户级激活（正确切换 Space、退出全屏 Space、还原最小化）。
        // 实测 LS openApplication / activate() / AXRaise 从后台 accessory 应用发起时，
        // 都只会在原桌面置顶窗口、不切换视图
        press(app) { pressed in
            guard !pressed, !app.isTerminated else { return }
            #if DEBUG
            logger.debug("dock item not found, falling back to LaunchServices")
            #endif
            if let url = app.bundleURL {
                let conf = NSWorkspace.OpenConfiguration()
                conf.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: conf) { _, error in
                    #if DEBUG
                    if let error { logger.debug("LaunchServices error: \(error.localizedDescription)") }
                    #endif
                }
            } else if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: [.activateAllWindows])
            }
        }
    }

    /// 按下该应用的 Dock 图标，完成后在主线程回调是否成功
    static func press(_ app: NSRunningApplication, completion: @escaping (Bool) -> Void) {
        queue.async {
            var pressed = false
            if let item = item(for: app) {
                AXUIElementSetMessagingTimeout(item, 2)
                pressed = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                // 缓存的元素下次还要读取属性，长超时只用于本次按下。
                AXUIElementSetMessagingTimeout(item, 0)
                if !pressed, let url = app.bundleURL {
                    recentItems.removeObject(forKey: canonicalPath(url) as NSString)
                }
            }
            DispatchQueue.main.async { completion(pressed) }
        }
    }

    /// 按应用包路径匹配。名字不可靠：按前缀比会把 QQ 认成 QQ音乐；
    /// VS Code 在 Dock 上叫 “Visual Studio Code”、进程名却是 “Code”，根本对不上。
    static func item(for app: NSRunningApplication) -> AXUIElement? {
        let path = app.bundleURL.map(canonicalPath)
        func matches(_ item: AXUIElement) -> Bool {
            guard let path else { return false }
            return attribute(item, "AXURL", as: URL.self).map(canonicalPath) == path
        }

        // Dock 重排、重启后旧元素可能失效。每次都重新核对路径，失败时再遍历当前列表。
        if let path, let cached = recentItems.object(forKey: path as NSString) {
            if matches(cached) { return cached }
            recentItems.removeObject(forKey: path as NSString)
        }
        let items = dockItems()
        if let path, let match = items.first(where: matches) {
            recentItems.setObject(match, forKey: path as NSString)
            return match
        }
        // 运行期间应用被移动过时路径会对不上，退而求其次：名字完全相同且正在运行
        guard let name = app.localizedName, !name.isEmpty else { return nil }
        return items.first {
            attribute($0, kAXTitleAttribute, as: String.self) == name
                && attribute($0, "AXIsApplicationRunning", as: Bool.self) == true
        }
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
