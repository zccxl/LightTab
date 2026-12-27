import AppKit

/// 面板里的 ⌘Q、⌘H、鼠标，以及应用中途退出
func testActions() {
    let front = DummyApp("LTFront"), hidden = DummyApp("LTHidden"), kept = DummyApp("LTKept"), stuck = DummyApp("LTStuck")
    let quitA = DummyApp("LTQuitA"), quitB = DummyApp("LTQuitB"), leaving = DummyApp("LTLeaving")
    DummyApp.launch(front, hidden, kept, stuck, quitA, quitB, leaving)
    let bench = Bench([front, hidden, kept, stuck, quitA, quitB, leaving], neverQuit: kept)
    bench.use(front, hidden, quitA, quitB, kept, stuck, leaving)
    let switcher = bench.switcher!

    bench.press(Keys.tab)
    let swallowed = bench.press(Keys.q)
    check("面板尚未显示时按 Q：只弹出面板，目标仍在", swallowed && switcher.isPanelShown
          && bench.selection == hidden.name && switcher.testAlpha(of: hidden.name) == 1)
    bench.press(Keys.q, [.maskCommand, .maskShift])
    spin(0.15)
    check("按住 Shift 再按 Q：不会退出应用", hidden.isRunning && bench.selection == hidden.name)
    bench.cancel()
    bench.press(Keys.tab)
    bench.press(Keys.h)
    spin(0.15)
    check("面板尚未显示时按 H：保留目标", !hidden.process.isHidden && bench.selection == hidden.name)
    bench.cancel()

    // ⌘H
    bench.open()
    bench.select(hidden)
    bench.press(Keys.h)
    check("⌘H：应用隐藏，图标出现隐藏标记，不再有选中项",
          waitUntil(2) { hidden.process.isHidden && switcher.testNames(marked: .hidden) == [hidden.name] } && bench.selection == nil, bench.state)
    bench.releaseCommand()
    spin(0.3)
    check("⌘H 后松开 ⌘：留在原地，应用保持隐藏", bench.jumps.isEmpty && hidden.process.isHidden, bench.state)
    bench.open()
    check("隐藏的应用仍然列出，带隐藏标记", switcher.testNames(marked: .hidden) == [hidden.name], bench.state)
    bench.cancel()

    // ⌘Q
    bench.open()
    bench.select(quitA)
    bench.press(Keys.q)
    bench.releaseCommand()
    let quit = waitUntil(4) { !quitA.isRunning }
    spin(0.8)
    check("⌘Q 后立刻松开 ⌘：应用退出，没有被重新打开", quit && !quitA.isRunning && bench.jumps.isEmpty, bench.state)

    bench.open()
    bench.select(quitB)
    bench.press(Keys.q)
    (0..<6).forEach { _ in bench.press(Keys.q, isRepeat: true) }
    check("⌘Q 后图标移除，没有选中项，面板还开着",
          waitUntil(4) { !bench.names.contains(quitB.name) } && bench.selection == nil && switcher.isPanelShown, bench.state)
    bench.press(Keys.q)
    (0..<6).forEach { _ in bench.press(Keys.q, isRepeat: true) }
    spin(0.6)
    check("继续长按 Q：不会接着退出别的应用", [front, hidden, kept, stuck, leaving].allSatisfy(\.isRunning))
    bench.press(Keys.tab)
    check("再按 Tab：从原来的位置接着选", bench.selection == kept.name, bench.state)
    bench.press(Keys.q)
    spin(0.5)
    check("受保护的应用（正式版里是访达）：⌘Q 不会退出它",
          kept.isRunning && bench.selection == kept.name && switcher.testAlpha(of: kept.name) == 1, bench.state)
    bench.select(leaving)
    let capturedLock = bench.press(Keys.q, [.maskCommand, .maskControl])
    spin(0.5)
    check("⌃⌘Q 交给系统并取消切换", leaving.isRunning && !switcher.isActive && !capturedLock)
    bench.open()

    // 别的应用中途退出，面板重排
    stuck.freeze()
    bench.select(stuck)
    bench.press(Keys.q)
    check("按了 ⌘Q、还没退出的应用变淡", isDimmed(stuck, in: switcher), bench.state)
    bench.hover(0, moving: 50) // 先用鼠标选过，再对卡住的那个按 ⌘Q
    bench.select(stuck)
    bench.press(Keys.q)
    leaving.process.terminate()
    check("别的应用退出：面板重排，隐藏标记和变淡都还在",
          waitUntil(4) { !bench.names.contains(leaving.name) } && switcher.testNames(marked: .hidden) == [hidden.name] && isDimmed(stuck, in: switcher), bench.state)
    bench.hover(0, moving: 0)
    check("重排后图标正好落在静止的鼠标下：不抢选择", bench.selection == nil, bench.state)
    bench.hover(0, moving: 2)
    check("手抖碰了一下鼠标：也不抢选择", bench.selection == nil, bench.state)
    bench.hover(0, moving: 10)
    check("移动鼠标到图标上：选中它", bench.selection == bench.names[0], bench.state)
    let clicked = bench.names[1]
    switcher.testTiles[1].onClick?()
    check("点击图标：直接跳转", bench.jumps == [clicked] && !switcher.isActive, bench.state)
    stuck.thaw()
    waitUntil(3) { !stuck.isRunning }

    // 全部退出
    bench.open()
    [front, hidden, kept].forEach { $0.process.terminate() }
    check("切换途中应用全部退出：面板自动收起", waitUntil(4) { !switcher.isActive }, bench.state)
    bench.press(Keys.tab)
    check("一个窗口都没有时按 ⌘Tab：什么都不弹", !switcher.isActive)
}

private func isDimmed(_ app: DummyApp, in switcher: SwitcherController) -> Bool {
    (switcher.testAlpha(of: app.name) ?? 1) < 0.5
}
