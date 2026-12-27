import AppKit
import ApplicationServices

/// 纯快照测试，适合在没有桌面和辅助功能权限的构建环境中运行。
func testWindowRules() {
    let browser = [
        WindowRecord(pid: 1, layer: 0, width: 1512, height: 124, onscreen: true, number: 3),
        WindowRecord(pid: 1, layer: 0, width: 1512, height: 861, onscreen: true, number: 2),
        WindowRecord(pid: 1, layer: 0, width: 740, height: 947, onscreen: false, number: 1),
    ]
    let snapshot = SpaceProbe.Snapshot(visible: [1, 2, 3], fullScreenWindows: [2], onFullScreenSpaces: [2, 3])
    let (normal, full) = AppEnumerator.split(browser, snapshot: snapshot)
    check("Chrome 全屏工具栏不能成为普通窗口的跳转目标", normal.map(\.number) == [1] && full.map(\.number) == [2])
    let twoSpaces = SpaceProbe.Snapshot(visible: [1, 2, 3], fullScreenWindows: [1, 99, 2], onFullScreenSpaces: [1, 2, 3])
    let (other, both) = AppEnumerator.split(browser, snapshot: twoSpaces)
    check("两个全屏窗口按桌面顺序排列，忽略其他应用的窗口号", other.isEmpty && both.map(\.number) == [1, 2])
    let (fallback, separate) = AppEnumerator.split(browser, snapshot: nil)
    check("缺少桌面信息时退回应用级切换", fallback.map(\.number) == [3, 2, 1] && separate.isEmpty)

    func qualifies(_ side: Double, layer: Int = 0, onscreen: Bool = true) -> Bool {
        AppEnumerator.qualifies(WindowRecord(pid: 1, layer: layer, width: side, height: side, onscreen: onscreen, number: 1))
    }
    check("可见普通窗口最小为 40 点", qualifies(40) && !qualifies(39))
    check("置顶窗口至少 150 点", qualifies(150, layer: 1) && !qualifies(149, layer: 1))
    check("离屏小窗口需要进一步核实", !qualifies(64, onscreen: false) && qualifies(150, onscreen: false))
}

/// 哪些应用算“有窗口”，以及在 Dock 上找不找得到它们
func testDetection() {
    testWindowRules()
    MainActor.assumeIsolated { testUpdates() }
    let plain = DummyApp("LTPlain"), floating = DummyApp("LTFloating", floating: true)
    let minimized = DummyApp("LTMinimized"), closed = DummyApp("LTClosed")
    let samePrefix = DummyApp("LTPlain Music"), renamed = DummyApp("LTCode", fileName: "LTPlain Studio Code")
    DummyApp.launch(samePrefix, plain, floating, minimized, closed, renamed)
    minimized.send(.minimize, thenShowing: false)
    closed.send(.close, thenShowing: false)

    let entries = AppEnumerator.appsWithWindows(mru: nil, excludePid: getpid())
    func entry(_ app: DummyApp) -> AppEntry? { entries.first { app.owns($0.app) } }
    check("普通窗口：列出，当前桌面可见", (entry(plain)?.onscreenCount ?? 0) > 0)
    check("只有置顶窗口：也列出", (entry(floating)?.onscreenCount ?? 0) > 0)
    check("最小化：列出，标记为当前桌面看不到", entry(minimized)?.onscreenCount == 0)
    check("关到托盘、只剩隐藏窗口：不列出", entry(closed) == nil)

    plain.send(.shrink)
    spin(0.25)
    plain.send(.minimize, thenShowing: false)
    spin(0.5)
    let withSmall = AppEnumerator.appsWithWindows(mru: nil, excludePid: getpid())
    let small = AppEnumerator.allWindows().contains { $0.pid == plain.pid && $0.width > 200 && $0.height < 150 }
    check("高度不足 150 点的普通窗口最小化后仍可找到",
          small && withSmall.contains { plain.owns($0.app) && $0.onscreenCount == 0 })
    plain.send(.restore, thenShowing: true)
    spin(0.45)

    AppEnumerator.lookUpFails = true
    let during = AppEnumerator.appsWithWindows(mru: nil, excludePid: getpid())
    AppEnumerator.lookUpFails = false
    check("别的应用正在启动或退出、系统一时查不到应用：照样全部列出，不会按了 ⌘Tab 没反应",
          [plain, floating, minimized, samePrefix, renamed].allSatisfy { app in during.contains { app.owns($0.app) } },
          "\(during.count)/\(entries.count) 个")

    let windows = AppEnumerator.allWindows(), visible = SpaceProbe.visibleWindowsOnAllSpaces()
    func shown(_ app: DummyApp) -> Bool? {
        visible.map { set in windows.contains { $0.pid == app.pid && $0.width >= 150 && set.contains($0.number) } }
    }
    check("系统私有接口仍按预期工作（系统大版本更新后最可能变的就是它）",
          shown(plain) == true && shown(floating) == true && shown(minimized) == false && shown(closed) == false,
          "普通 \(String(describing: shown(plain))) 置顶 \(String(describing: shown(floating))) "
              + "最小化 \(String(describing: shown(minimized))) 关闭 \(String(describing: shown(closed)))")

    if let finder = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) {
        let elements = axValue(AXUIElementCreateApplication(finder.processIdentifier), kAXWindowsAttribute) as? [AXUIElement] ?? []
        let real = elements.filter { axValue($0, kAXRoleAttribute) as? String == kAXWindowRole }.count
        check("访达的桌面背景不算窗口（它现在有 \(real) 个真窗口）",
              entries.contains { $0.app.processIdentifier == finder.processIdentifier } == (real > 0))
    }

    func dockTitle(_ app: DummyApp) -> String? {
        DockActivator.item(for: app.process).flatMap { axValue($0, kAXTitleAttribute) as? String }
    }
    waitUntil(5) { dockTitle(renamed) != nil && dockTitle(plain) != nil } // 图标出现在 Dock 上需要一点时间
    check("Dock 图标：不会认成名字开头相同的另一个应用（QQ 与 QQ音乐）", dockTitle(plain) == "LTPlain", dockTitle(plain) ?? "没找到")
    check("Dock 图标：应用名和 Dock 上的名字对不上也能找到（VS Code）",
          dockTitle(renamed) == "LTPlain Studio Code", dockTitle(renamed) ?? "没找到")
    if let wrongItem = DockActivator.item(for: renamed.process) {
        DockActivator.testCacheItem(wrongItem, for: plain.process)
        check("Dock 缓存指向另一个应用时，重新按路径定位", dockTitle(plain) == "LTPlain")
    }
    DockActivator.testCacheItem(AXUIElementCreateSystemWide(), for: plain.process)
    check("旧 Dock 元素读不到路径时，重新查找图标", dockTitle(plain) == "LTPlain")
    let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    let missing = running.filter { DockActivator.item(for: $0) == nil && !$0.isTerminated }.map { $0.localizedName ?? "?" }
    check("Dock 图标：正在运行的 \(running.count) 个应用全都能找到", missing.isEmpty, "找不到 \(missing)")
}

/// 有应用卡死时不能拖住键盘。会让别的测试变慢，所以单独跑
func testHang() {
    let minimized = DummyApp("LTHangMinimized"), closedA = DummyApp("LTHangClosedA"), closedB = DummyApp("LTHangClosedB")
    let cold = DummyApp("LTHangCold")
    DummyApp.launch(minimized, closedA, closedB, cold)
    minimized.send(.minimize, thenShowing: false)
    closedA.send(.close, thenShowing: false)
    closedB.send(.close, thenShowing: false)

    var entries: [AppEntry] = []
    func measure() -> Double {
        milliseconds { entries = AppEnumerator.appsWithWindows(mru: nil, excludePid: getpid()) }
    }
    func listed(_ app: DummyApp) -> Bool { entries.contains { app.owns($0.app) } }

    let normal = (0..<7).map { _ in measure() }.sorted()[3]
    check("平时查询很快：\(Int(normal.rounded())) 毫秒", normal < 40 && listed(minimized) && !listed(closedA), "\(normal) 毫秒")

    cold.send(.minimize, thenShowing: false)
    spin(0.5)
    [minimized, closedA, closedB, cold].forEach { $0.freeze() }
    usleep(200_000)
    let hung = measure()
    check("4 个应用同时卡住，首次查询 \(Int(hung)) 毫秒", hung < 100, "\(hung) 毫秒")
    check("第一次最小化就卡住的窗口也能找到", listed(cold))
    let repeated = (0..<6).map { _ in measure() }.sorted()[3]
    check("重复切换合并未返回的请求，中位 \(Int(repeated)) 毫秒", repeated < 40)
    let switcher = SwitcherController(mru: MRU())
    let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(Keys.tab), keyDown: true)!
    event.flags = .maskCommand
    let elapsed = milliseconds { _ = switcher.handle(event: event, type: .keyDown) }
    switcher.dismiss()
    check("键盘事件回调立即返回，用时 \(Int(elapsed)) 毫秒", elapsed < 20)
    spin(0.3)
    check("取消切换后，晚到的查询不会再弹出面板", !switcher.isActive && !switcher.isPanelShown)
    check("卡死的应用沿用上次的结果", listed(minimized) && !listed(closedA) && !listed(closedB))
}
