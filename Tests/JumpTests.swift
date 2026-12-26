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
    if idleSeconds() > Date().timeIntervalSince(started) { testTwoProcesses(plain) }
    giveFocusBack(to: before)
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
}
