import AppKit

/// 真的跳转到假应用。会短暂抢走焦点，所以等用户停手才跑，结束后把焦点还回去；
/// 假窗口都在内建屏，不会切换主屏的桌面
func testJump() {
    waitForIdleUser(seconds: 5, upTo: 90)
    let hidden = DummyApp("LTPlain"), minimized = DummyApp("LTCode", fileName: "LTPlain Studio Code"), plain = DummyApp("LTPlain Music")
    DummyApp.launch(plain, hidden, minimized)
    hidden.process.hide()
    minimized.send(.minimize, thenShowing: false)
    waitUntil(3) { !hidden.isShowing }
    waitForIdleUser(seconds: 4, upTo: 60)
    guard let before = NSWorkspace.shared.frontmostApplication else { return }

    let bench = Bench([hidden, minimized, plain], jumpsForReal: true)
    let started = Date()
    for (app, what) in [(hidden, "⌘H 隐藏的应用"), (minimized, "最小化的应用"), (plain, "普通窗口")] {
        guard idleSeconds() > Date().timeIntervalSince(started) else { note("你回来操作了，剩下的没有测"); break }
        bench.open()
        bench.select(app)
        bench.releaseCommand()
        let took = milliseconds { waitUntil(2) { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid } }
        let front = NSWorkspace.shared.frontmostApplication
        check("跳到\(what)：\(Int(took)) 毫秒",
              front?.processIdentifier == app.pid && waitUntil(2) { app.isShowing }, "前台是 \(front?.localizedName ?? "?")")
    }
    if idleSeconds() > Date().timeIntervalSince(started) { testOrdinaryWindows(plain, from: hidden) }
    if idleSeconds() > Date().timeIntervalSince(started) { testTwoProcesses(plain) }
    giveFocusBack(to: before)
}

private func testOrdinaryWindows(_ app: DummyApp, from source: DummyApp) {
    func numbers() -> Set<Int> {
        Set(AppEnumerator.allWindows().filter {
            $0.pid == app.pid && $0.layer == 0 && $0.onscreen && $0.width >= 150 && $0.height >= 150
        }.map(\.number))
    }
    let original = numbers()
    app.send(.addWindow)
    guard waitUntil(3, { numbers().count > original.count }),
          let second = numbers().subtracting(original).first else {
        return check("为展开测试新建第二个普通窗口", false)
    }
    defer { app.send(.destroy) }
    DockActivator.activate(source.process)
    guard waitUntil(2, { source.process.isActive }) else { return check("切换到展开测试的起点", false) }
    let bench = Bench([source, app], jumpsForReal: true)
    bench.open()
    bench.select(app)
    bench.press(Keys.down)
    guard waitUntil(1, { bench.switcher.testTarget != nil && bench.names.count == 2 }) else {
        bench.cancel()
        return check("↓ 展开同一应用的两个普通窗口", false, bench.state)
    }
    check("↓ 展开同一应用的两个普通窗口，编号可区分", Set(bench.names).count == 2)
    bench.press(Keys.up)
    check("↑ 回到原来的应用列表", bench.selection == app.name && bench.names.contains(source.name))
    app.send(.minimize)
    guard waitUntil(2, { !numbers().contains(second) }) else {
        bench.cancel()
        return check("最小化第二个普通窗口", false)
    }
    spin(0.2)
    bench.press(Keys.down)
    guard waitUntil(1, { bench.switcher.testIndicators.contains(.minimized) }) else {
        bench.cancel()
        return check("再次展开同时列出可见和已最小化的普通窗口", false, bench.state)
    }
    for _ in 0..<bench.names.count where bench.switcher.testTarget != second { bench.press(Keys.tab) }
    guard bench.switcher.testTarget == second else {
        bench.cancel()
        return check("Tab 选中已最小化的窗口", false, bench.state)
    }
    bench.releaseCommand()
    check("松键还原对应的普通窗口并把键盘焦点交给它", waitUntil(2) {
        app.process.isActive && numbers().contains(second) && WindowAccess.focusedNumber(pid: app.pid) == second
    })
}

private func testTwoProcesses(_ first: DummyApp) {
    guard let url = first.process.bundleURL, let id = first.process.bundleIdentifier else {
        return check("读取测试应用标识", false)
    }
    runTool("/usr/bin/open", ["-g", "-n", url.path])
    func other() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            $0.processIdentifier != first.pid && $0.bundleURL == url && !$0.isTerminated
        }
    }
    guard waitUntil(5, { other() != nil }), let second = other() else {
        return check("启动同路径第二个实例", false)
    }
    defer { second.terminate() }
    var targets: [AppEntry] = []
    guard waitUntil(4, {
        targets = AppEnumerator.appsWithWindows(mru: nil, excludePid: getpid()).filter { first.owns($0.app) }
        return targets.count == 2 && targets.allSatisfy { $0.targetWindow != nil }
    }) else { return check("两个独立进程各自匹配窗口", false) }
    for process in [second, first.process!] {
        guard let target = targets.first(where: { $0.id.pid == process.processIdentifier }) else {
            return check("按进程取得跳转目标", false)
        }
        DockActivator.activate(target)
        check("同路径应用多开，激活选中的进程", waitUntil(2) { process.isActive })
        spin(0.2)
    }
    // 使用一个不存在的窗口号，让精确查找失败，只能按进程回退。
    if var missing = targets.first(where: { $0.id.pid == second.processIdentifier }) {
        missing.targetWindow = -1
        DockActivator.activate(missing)
        check("同路径多开且窗口号失效时，按进程激活指定实例", waitUntil(2) { second.isActive })
    }
}
