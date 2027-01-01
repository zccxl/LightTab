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
    let partial = SpaceProbe.Snapshot(visible: [1, 2, 3], fullScreenWindows: [2], onFullScreenSpaces: [])
    let (uncertain, primary) = AppEnumerator.split(browser, snapshot: partial)
    check("缺少全屏桌面成员时，仅保留能确认的全屏目标",
          uncertain.isEmpty && primary.map(\.number) == [2])
    let failed = SpaceProbe.Snapshot(visible: [1, 2, 3], fullScreenWindows: [2], onFullScreenSpaces: nil)
    let (lost, known) = AppEnumerator.split(browser, snapshot: failed)
    check("全屏成员查询失败时，工具栏也不会冒充普通窗口", lost.isEmpty && known.map(\.number) == [2])
    let left = WindowRecord(pid: 1, layer: 0, width: 760, height: 861, onscreen: true, number: 1)
    let right = browser[1]
    let focused = AppEnumerator.focusedTarget(regular: [], full: [left, right], active: true) { 2 }
    let mixed = AppEnumerator.focusedTarget(regular: [left], full: [right], active: true) { 1 }
    check("分屏和双屏同时可见时，以实际焦点校准枚举顺序", focused == 2 && mixed == 1)
    let stale = AppEnumerator.focusedTarget(regular: [browser[2]], full: [left, right], active: true) { 99 }
    check("焦点与可见窗口不匹配时退回原有排序", stale == nil)
    var readFocus = false
    _ = AppEnumerator.focusedTarget(regular: [left], full: [], active: true) { readFocus = true; return 1 }
    _ = AppEnumerator.focusedTarget(regular: [browser[2]], full: [right], active: true) { readFocus = true; return 1 }
    _ = AppEnumerator.focusedTarget(regular: [left], full: [right], active: false) { readFocus = true; return 1 }
    check("普通、单个可见及后台目标不额外查询焦点", !readFocus)
    testWindowPositions()
    testWindowChoices()
    testWindowHistory()
    testProcessCache()
    testSwitchTiming()
    testStowedCache()

    func qualifies(_ side: Double, layer: Int = 0, onscreen: Bool = true) -> Bool {
        AppEnumerator.qualifies(WindowRecord(pid: 1, layer: layer, width: side, height: side, onscreen: onscreen, number: 1))
    }
    check("可见普通窗口最小为 40 点", qualifies(40) && !qualifies(39))
    check("置顶窗口至少 150 点", qualifies(150, layer: 1) && !qualifies(149, layer: 1))
    check("离屏小窗口需要进一步核实", !qualifies(64, onscreen: false) && qualifies(150, onscreen: false))

    var direct = AppEntry(app: .current, windowCount: 1, onscreenCount: 1)
    let directOrdinary = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.isHidden = true
    let directHidden = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.isHidden = false
    direct.isMinimized = true
    let directMinimized = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.isMinimized = false
    direct.onscreenCount = 0
    let directOffscreen = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.onscreenCount = 1
    direct.otherSpaceWindow = 7
    let directOtherSpace = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.otherSpaceWindow = nil
    direct.targetWindow = 7
    let directExact = DockActivator.usesDirectActivation(direct, wasHidden: false)
    direct.targetWindow = nil
    direct.multipleInstances = true
    let directMulti = DockActivator.usesDirectActivation(direct, wasHidden: false)
    let directWasHidden = DockActivator.usesDirectActivation(
        AppEntry(app: .current, windowCount: 1, onscreenCount: 1), wasHidden: true)
    check("同屏可见普通应用直接激活，隐藏、最小化、其他桌面和精确窗口仍走 Dock",
          directOrdinary && !directHidden && !directMinimized && !directOffscreen
              && !directOtherSpace && !directExact && !directMulti && !directWasHidden)
}

private func testProcessCache() {
    final class Process: NSRunningApplication, @unchecked Sendable {
        var ended = false
        override var processIdentifier: pid_t { getpid() }
        override var isTerminated: Bool { ended }
    }
    let process = Process()
    check("同一进程可以复用应用引用", AppEnumerator.testCachedApp(process, for: getpid()) === process)
    check("不同进程号不能复用应用引用", AppEnumerator.testCachedApp(process, for: .max) !== process)
    process.ended = true
    check("进程退出后即使进程号相同也不复用旧引用", AppEnumerator.testCachedApp(process, for: getpid()) !== process)
}

private func testWindowHistory() {
    func item(_ pid: pid_t, _ window: Int? = nil) -> AppEntry {
        let app = SampleApp(("sample", NSImage()), pid: pid)
        return AppEntry(app: app, windowCount: 1, onscreenCount: 0,
                        targetWindow: window, fullScreenIndex: window == nil ? nil : 1)
    }
    let a = item(900001), b = item(900002), c = item(900003)
    let full = item(900002, 20), other = item(900002, 21)
    let history = MRU(observeWorkspace: false)
    func order(_ entries: [AppEntry]) -> [AppEntry.ID] {
        var copy = entries
        history.sort(&copy)
        return copy.map(\.id)
    }
    let unknown = AppEntry(app: SampleApp(("Alpha", NSImage()), pid: 900004), windowCount: 1, onscreenCount: 1)
    history.recordFront(a.id, in: [c, b, a])
    history.recordFront(b.id, in: [c, a])
    check("已知目标优先，未记录的应用按名称排列，同名时保留窗口顺序",
          order([c, b, unknown, a]) == [a.id, unknown.id, c.id, b.id])
    history.touch(b.id)
    check("同一应用新增全屏窗口后仍可分别匹配普通和全屏目标",
          order([other, full, a, b]) == [b.id, a.id, other.id, full.id])
    for entry in [c, b, a] { history.touch(entry.id) }
    check("只知道进程号时，唯一的全屏窗口继承应用名次", order([a, c, full]) == [a.id, full.id, c.id])
    for entry in [other, c, full, a] { history.touch(entry.id) }
    check("一个应用的两个全屏目标分别排序", order([a, other, c, full]) == [a.id, full.id, c.id, other.id])
    check("退出全屏后，唯一普通目标继承最近的名次", order([a, c, b]) == [a.id, b.id, c.id])
    _ = order([a, c])
    history.recordFront(a.id, in: [a, c])
    check("不完整的快照不能清掉全屏历史", order([a, other, c, full]) == [a.id, full.id, c.id, other.id])
    history.recordFront(a.id, in: [a, b, c, full, other])
    check("同一进程普通窗口和两个全屏目标互不挤占", order([a, b, c, full, other]) == [a.id, full.id, c.id, other.id, b.id])
    for _ in 0..<2 { history.recordFront(a.id, in: [a, b, c]) }
    check("全屏还原后清理失效窗口号，仍保留普通目标名次", order([c, b, a]) == [a.id, b.id, c.id])
    check("旧窗口号再次出现时没有过期名次", order([full, a, c, b]) == [a.id, b.id, c.id, full.id])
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
    check("最小化：列出，显示短横标记", entry(minimized)?.indicator(on: nil) == .minimized)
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
    let obsolete = DockActivator.Request()
    DockActivator.Request.cancel()
    check("过期跳转不再查询或使用缓存的 Dock 图标",
          DockActivator.item(for: plain.process, request: obsolete) == nil && dockTitle(plain) == "LTPlain")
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
