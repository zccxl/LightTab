import AppKit

/// 选中谁、什么顺序、什么时候弹面板、什么时候跳转
func testSwitching() {
    let current = DummyApp("LTCurrent"), previous = DummyApp("LTPrevious"), older = DummyApp("LTOlder")
    DummyApp.launch(current, previous, older)
    let bench = Bench([current, previous, older])
    bench.use(current, previous, older)

    check("⌃⌘Tab 和 ⌥⌘Tab 交给系统", !bench.press(Keys.tab, [.maskCommand, .maskControl])
          && !bench.press(Keys.tab, [.maskCommand, .maskAlternate]) && !bench.switcher.isActive)
    bench.open()
    bench.cancel()
    bench.press(Keys.tab, isRepeat: true)
    bench.releaseCommand()
    check("Esc 后的 Tab 自动重复不能重新打开面板", !bench.switcher.isActive && bench.jumps.isEmpty)
    bench.open()
    bench.switcher.tapWasInterrupted()
    bench.releaseCommand()
    check("拦截中断时仍按着 ⌘，松开后也不跳转", !bench.switcher.isActive && bench.jumps.isEmpty)
    defaultSelection(bench, current, previous, older)
    bench.open()
    bench.hover(0, moving: 20)
    bench.press(Keys.right)
    bench.hover(0, moving: 1)
    check("鼠标选过一格后用键盘改选，1 点抖动不抢回", bench.selection == previous.name, bench.state)
    bench.hover(0, moving: 4)
    check("键盘改选后真正移动鼠标仍能选择", bench.selection == current.name, bench.state)
    bench.cancel()
    quickTap(bench, previous, older)
    spaceChange(bench)
    lostCommandRelease(bench)
    testPendingResults()
}

private func testPendingResults() {
    let data = sampleApps().prefix(3).enumerated().map { i, sample in
        AppEntry(app: SampleApp(sample, pid: pid_t(i + 1)), windowCount: 1, onscreenCount: 1)
    }
    var answers: [([AppEntry]) -> Void] = [], targets: [pid_t] = []
    var env = SwitcherEnvironment.live
    env.apps = { reply in answers.append(reply) }
    env.frontmostPid = { 1 }
    env.isCommandHeld = { true }
    env.activate = { target, done in targets.append(target.id.pid); done(false) }
    let history = MRU()
    for i in (0..<data.count).reversed() { history.touch(pid_t(i + 1)) }
    let switcher = SwitcherController(mru: history, environment: env)
    switcher.testPanel.alphaValue = 0
    switcher.testPanel.ignoresMouseEvents = true
    func send(_ key: Int, release: Bool = false) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: !release)!
        event.flags = release ? [] : .maskCommand
        _ = switcher.handle(event: event, type: release ? .flagsChanged : .keyDown)
    }
    send(Keys.tab)
    send(55, release: true)
    answers.removeFirst()(data)
    check("快切时先松开 ⌘ 后收到结果，仍只跳一次", targets == [2] && !switcher.isActive && switcher.testTiles.isEmpty)
    send(Keys.tab)
    send(Keys.escape)
    send(Keys.tab)
    send(Keys.tab)
    answers.removeFirst()(data)
    check("上一次的迟到结果不能影响新切换", switcher.isActive && !switcher.isPanelShown)
    answers.removeFirst()(data)
    send(55, release: true)
    check("等待快照时连按 Tab，保留全部步数", targets == [2, 3])
    switcher.preview()
    switcher.endPreview()
    answers.removeFirst()(data)
    check("关闭菜单后到达的结果不再显示预览", !switcher.isPreviewing && !switcher.testPanel.isVisible)
}

private func defaultSelection(_ bench: Bench, _ current: DummyApp, _ previous: DummyApp, _ older: DummyApp) {
    bench.open()
    check("默认选中上一个应用", bench.names == [current, previous, older].map(\.name) && bench.selection == previous.name, bench.state)
    check("Tab 抬起也被吞掉，不会漏给前台应用", bench.lift(Keys.tab))
    bench.releaseCommand()
    check("松开 ⌘：跳过去并收起面板", bench.jumps == [previous.name] && !bench.switcher.isActive, bench.state)

    bench.open([.maskCommand, .maskShift])
    check("⇧⌘Tab：从最后一个开始反向选", bench.selection == older.name, bench.state)
    bench.cancel()

    current.send(.close, thenShowing: false)
    bench.open()
    check("当前应用关掉最后一个窗口：立刻不列出，默认选中上一个应用",
          !bench.names.contains(current.name) && bench.selection == previous.name, bench.state)
    bench.cancel()

    current.send(.open, thenShowing: true)
    bench.open()
    check("重新打开窗口：立刻回到第一位", bench.names.first == current.name, bench.state)
    bench.cancel()

    current.send(.destroy, thenShowing: false)
    bench.open()
    bench.cancel()
    current.send(.open, thenShowing: true)
    bench.open()
    check("窗口彻底关闭后再新开一个：仍在第一位",
          bench.names.first == current.name && bench.selection == previous.name, bench.state)
    bench.cancel()
}

private func quickTap(_ bench: Bench, _ previous: DummyApp, _ older: DummyApp) {
    let delay = SwitcherController.revealDelay, panel = bench.switcher.testPanel

    var stayedHidden = false
    for _ in 0..<5 {
        bench.jumps = []
        let held = milliseconds {
            bench.press(Keys.tab)
            spin(0.04)
        }
        stayedHidden = !panel.isVisible && bench.switcher.testTiles.isEmpty
        bench.releaseCommand()
        if held < delay * 1000 - 20 { break } // 机器很忙时这一下就不算“快速”了，重来
    }
    spin(delay + 0.1)
    check("快速点一下 ⌘Tab：不弹面板，直接跳到上一个应用",
          stayedHidden && !panel.isVisible && bench.jumps == [previous.name], bench.state)

    let expected = (delay * 1000 - 20)...(delay * 1000 + 120)
    var appeared = 0.0
    for _ in 0..<3 where !expected.contains(appeared) { // 机器忙的时候会偏慢，多试几次；一次都不准才算错
        appeared = milliseconds {
            bench.press(Keys.tab)
            waitUntil(1) { panel.isVisible }
        }
        bench.cancel()
    }
    check("按住不放：从按键算起约 \(Int(delay * 1000)) 毫秒后弹出面板", expected.contains(appeared), "实际 \(Int(appeared)) 毫秒")

    bench.jumps = []
    bench.press(Keys.tab)
    bench.press(Keys.tab)
    check("没松手又按了一下 Tab：马上弹出面板，选到再前一个", panel.isVisible && bench.selection == older.name, bench.state)
    bench.cancel()

    bench.press(Keys.tab)
    bench.press(Keys.escape)
    spin(delay + 0.1)
    check("按下后马上 Esc：不跳转，面板也不会迟到弹出", !panel.isVisible && bench.jumps.isEmpty, bench.state)

    for _ in 0..<5 { // 要的是面板已经排好、还没弹出的那一刻；机器忙时可能错过，重来
        bench.press(Keys.tab)
        waitUntil(0.14) { !bench.switcher.testTiles.isEmpty }
        if !bench.switcher.isPanelShown { break }
        bench.cancel()
    }
    bench.mouse.x += 200
    bench.switcher.testReveal()
    bench.hover(0, moving: 0)
    check("面板弹出前动过鼠标：弹出时不会误选鼠标下的图标", bench.selection == previous.name, bench.state)
    bench.cancel()

    // 面板几乎全透明，肉眼看不到，但窗口动画照常
    panel.alphaValue = 0.02
    bench.open()
    waitUntil(1) { windowsOnScreen(of: getpid())[panel.windowNumber] != nil }
    spin(0.3)
    bench.cancel()
    let fade = milliseconds { waitUntil(1) { windowsOnScreen(of: getpid())[panel.windowNumber] == nil } }
    check("面板消失没有淡出动画", fade < 100, "用了 \(Int(fade)) 毫秒")
    panel.alphaValue = 0
}

private func spaceChange(_ bench: Bench) {
    func announce() { // 只在本进程内模拟系统广播，不会真的切换桌面
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
    }
    bench.open()
    bench.releaseCommand()
    bench.open()
    announce()
    check("刚跳到别的桌面又马上按 ⌘Tab：不会被迟到的“桌面变了”取消", bench.switcher.isActive, bench.state)
    bench.cancel()

    spin(1.1)
    bench.open()
    announce()
    check("切换途中自己换了桌面：收起面板", !bench.switcher.isActive, bench.state)
}

/// 松开 ⌘ 的事件可能丢失（拦截被系统暂停、进入密码输入状态等），面板不能因此占住键盘
private func lostCommandRelease(_ bench: Bench) {
    bench.jumps = []
    bench.open()
    let letters = [0, 1, 2, 3, 5, 6, 7, 8, 9, 11]
    let passed = letters.filter { !bench.press($0, []) }.count
    check("⌘ 松开的事件丢了：打字全部放行，面板收起，不误跳",
          passed == letters.count && !bench.switcher.isActive && bench.jumps.isEmpty, "放行 \(passed)/\(letters.count) \(bench.state)")

    bench.open()
    bench.commandHeld = false
    check("……一个键都没按：一秒内自动收起", waitUntil(1) { !bench.switcher.isActive } && bench.jumps.isEmpty, bench.state)

    bench.commandHeld = true
    bench.open()
    spin(0.8)
    check("一直按着 ⌘：面板不会误收", bench.switcher.isPanelShown, bench.state)

    bench.commandHeld = false
    bench.switcher.tapWasInterrupted()
    check("拦截中断过、⌘ 已经松开：只收起，不跳转", !bench.switcher.isActive && bench.jumps.isEmpty, bench.state)
}
