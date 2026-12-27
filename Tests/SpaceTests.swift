import AppKit
import ApplicationServices

/// 测试应用和面板都在内建屏。只把明确的同屏方位计入结果。
private func fullScreenOffsets(_ bench: Bench) -> [Int] {
    bench.switcher.testIndicators.compactMap {
        if case .spaces(let distance) = $0, distance != 0 { return distance }
        return nil
    }
}

/// 真的跨桌面跳转：在内建屏上临时建一个全屏假应用的桌面，来回跳几次，最后恢复原样。
/// 只有一块屏幕时，切换的就是这块屏幕的桌面
func testSpaces() {
    waitForIdleUser(seconds: 8, upTo: 240)
    guard let before = NSWorkspace.shared.frontmostApplication else { return }
    let desk = DummyApp("LTDesk"), full = DummyApp("LTFullScreen")
    DummyApp.launch(desk, full)
    let home = currentSpaces()
    full.send(.fullScreen)
    guard waitUntil(6, { currentSpaces() != home }) else { return check("假应用进入全屏", false, "桌面没有变化") }
    spin(1.2) // 等进入全屏的动画结束
    let away = currentSpaces()

    let bench = Bench([desk, full], jumpsForReal: true)
    func arrived(_ app: DummyApp, _ spaces: [Int]) -> Bool {
        waitUntil(3) { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid && currentSpaces() == spaces }
    }
    var selection = ""
    func jump(to app: DummyApp) {
        bench.open()
        bench.select(app, suffix: app === full ? " · " + L10n.text("window.full") : "")
        selection = bench.state
        bench.releaseCommand()
    }

    jump(to: desk)
    let returned = arrived(desk, home)
    spin(0.55)
    check("从全屏桌面跳回普通桌面，动画结束后焦点仍在目标应用",
          returned && desk.process.isActive && currentSpaces() == home,
          "\(away) → \(currentSpaces())，预期 \(home)，普通应用在前台 \(desk.process.isActive)，\(selection)")
    bench.open()
    bench.select(full, suffix: " · " + L10n.text("window.full"))
    let offsets = fullScreenOffsets(bench)
    let detail = offsets.first.flatMap { WindowIndicator.spaces($0).detail }
    check("其他空间的全屏窗口：角标和名称行显示同一方位",
          offsets.count == 1 && detail.map { bench.switcher.testNameLabel?.stringValue.hasSuffix($0) == true } == true, bench.state)
    bench.cancel()
    if let other = NSScreen.screens.first(where: { $0 != testScreen }) {
        let external = Bench([desk, full], screen: other)
        external.use(desk, full)
        external.open()
        let label = full.name + " · " + L10n.text("window.full")
        external.select(full, suffix: " · " + L10n.text("window.full"))
        check("面板换到外接屏：同一全屏目标改用跨屏标记和说明",
              external.switcher.testPanel.screen == other
                  && external.switcher.testNames(marked: .otherDisplay) == [label]
                  && external.switcher.testNameLabel?.stringValue == WindowIndicator.otherDisplay.label(for: label),
              external.state)
        external.cancel()
    }
    jump(to: full)
    check("跳到它所在的全屏桌面", arrived(full, away), "\(away) → \(currentSpaces())")
    spin(0.5)

    // 快速点一下跳走，桌面还在滑动（约 0.3 秒）时又按下 ⌘Tab，滑完才松手。
    // 滑动途中就松手的话第二次跳转会被程序坞忽略，系统自带的切换器也一样，所以不测那种情况
    bench.press(Keys.tab)
    spin(0.05)
    bench.releaseCommand()
    spin(0.15)
    bench.press(Keys.tab)
    spin(0.35)
    bench.releaseCommand()
    check("桌面还在滑动时又按下 ⌘Tab：照样跳回来", arrived(full, away), "\(away) → \(currentSpaces())")

    jump(to: desk)
    _ = arrived(desk, home)
    giveFocusBack(to: before)
    check("结束后桌面恢复原样", currentSpaces() == home, "\(home) → \(currentSpaces())")
    testMixedSpaces()
}


/// 同一进程保留一个普通窗口，另开两个全屏窗口。检查 Space、前台进程和键盘焦点三个条件。
private func testMixedSpaces() {
    waitForIdleUser(seconds: 8, upTo: 90)
    guard let before = NSWorkspace.shared.frontmostApplication else { skip("无法取得当前前台应用") }
    let home = currentSpaces()
    let desk = DummyApp("LTMixedDesk"), app = DummyApp("LTMixedBrowser")
    DummyApp.launch(desk, app)
    defer {
        giveFocusBack(to: before)
        check("多窗口测试结束后恢复桌面", waitUntil(3) { currentSpaces() == home })
    }
    let bench = Bench([desk, app], jumpsForReal: true)
    let root = AXUIElementCreateApplication(app.pid)
    func windows() -> [WindowRecord] {
        AppEnumerator.allWindows().filter { $0.pid == app.pid && $0.width >= 150 && $0.height >= 150 }
    }
    func addFullScreen() -> Int? {
        let previous = Set(windows().map(\.number))
        app.send(.addWindow)
        guard waitUntil(3, { windows().contains { $0.onscreen && !previous.contains($0.number) } }),
              let number = windows().first(where: { $0.onscreen && !previous.contains($0.number) })?.number else {
            note("新窗口没有出现在测试桌面")
            return nil
        }
        spin(0.4)
        app.send(.fullScreen)
        guard waitUntil(5, { currentSpaces() != home && SpaceProbe.snapshot()?.fullScreenWindows.contains(number) == true }) else {
            note("测试窗口未进入全屏，当前桌面 \(currentSpaces())，原桌面 \(home)")
            return nil
        }
        spin(1)
        guard let destination = AppEnumerator.scan(excludePid: getpid()).first(where: { desk.owns($0.app) }) else {
            note("全屏已建立，测试桌面的目标未出现在窗口列表中")
            return nil
        }
        DockActivator.activate(destination)
        let returned = waitUntil(3) { currentSpaces() == home && desk.process.isActive }
        spin(0.55)
        guard returned, currentSpaces() == home, desk.process.isActive else {
            note("全屏已建立，切回原桌面 \(currentSpaces() == home)，普通应用仍在前台 \(desk.process.isActive)")
            return nil
        }
        return number
    }
    func jump(to number: Int, quick: Bool = false) -> Bool {
        bench.press(Keys.tab)
        if !quick {
            bench.switcher.testReveal()
            for _ in 0..<bench.names.count where bench.switcher.testTarget != number { bench.press(Keys.tab) }
        }
        guard bench.switcher.testTarget == number else { bench.cancel(); return false }
        bench.releaseCommand()
        let reached = waitUntil(3) {
            guard app.process.isActive, windows().contains(where: { $0.number == number && $0.onscreen }),
                  let focus = axValue(root, kAXFocusedWindowAttribute) else { return false }
            return WindowAccess.number(of: focus as! AXUIElement) == number
        }
        spin(0.5)
        return reached
    }

    guard let ordinary = windows().first?.number, let full = addFullScreen() else {
        return check("建立同一应用的普通与全屏窗口", false)
    }
    bench.open()
    check("同一应用的普通与全屏窗口分别列出，只有全屏带方位",
          bench.names.contains(app.name) && bench.names.count == 3 && fullScreenOffsets(bench).count == 1
              && bench.switcher.testNames(marked: .visible).contains(app.name), bench.state)
    bench.cancel()
    check("选中全屏窗口后，键盘焦点落在对应窗口", jump(to: full))
    check("选中普通窗口后，键盘焦点回到普通窗口", jump(to: ordinary))
    check("快速点按可以回到同一应用的全屏窗口", jump(to: full, quick: true))
    guard jump(to: ordinary, quick: true), currentSpaces() == home else {
        return check("快速点按返回普通窗口", false)
    }
    check("快速点按返回普通窗口", true)
    guard let second = addFullScreen() else { return check("建立第二个全屏窗口", false) }
    bench.open()
    let labels = bench.names.filter { $0.hasPrefix(app.name) }
    check("普通窗口一格，两个全屏窗口各一格，文字可区分",
          labels.count == 3 && Set(labels).count == 3 && Set(fullScreenOffsets(bench)).count == 2, bench.state)
    bench.cancel()
    check("第二个全屏窗口可单独激活", jump(to: second))
    check("两个全屏窗口间直接切换，焦点正确", jump(to: full))
    check("从全屏回到原普通窗口", jump(to: ordinary))
}
