import AppKit

/// 排序与按键分别使用真实数据结构。只回送模拟的应用和 AX 结果，不发送系统按键。
func testWindowChoices() {
    let app = SampleApp(("Browser", NSImage()), pid: 91)
    let source = SampleApp(("Editor", NSImage()), pid: 92)
    let group = AppEntry(app: app, windowCount: 2, onscreenCount: 2)
    let root = [AppEntry(app: source, windowCount: 1, onscreenCount: 1), group]
    func record(_ number: Int, visible: Bool = true, layer: Int = 0, pid: pid_t = 91) -> WindowRecord {
        WindowRecord(pid: pid, layer: layer, width: 1200, height: 800, onscreen: visible, number: number)
    }
    let snapshot = SpaceProbe.Snapshot(visible: [4, 6, 8, 9, 10], fullScreenWindows: [8], onFullScreenSpaces: [8, 9])
    let windows = [record(4, visible: false), record(6), record(6), record(7, visible: false),
                   record(8), record(9), record(10), record(11, layer: 3), record(12, pid: 92),
                   record(13, visible: false)]
    var checked = Set<Int>()
    let choices = AppEnumerator.ordinaryWindows(of: app, windows: windows, snapshot: snapshot, hidden: false) {
        checked = $0
        return StowedWindows.Answer(numbers: [7], minimized: [7])
    }
    check("普通窗口去重并排除全屏、工具栏、悬浮层、托盘残留和其他进程",
          choices.map(\.targetWindow) == [6, 10, 4, 7])
    check("只核验存疑窗口，混合列表保留另一空间和最小化目标",
          checked == [7, 13] && choices.map { $0.indicator(on: nil) } == [.visible, .visible, .unknown, .minimized])
    check("窗口独立编号，最近使用历史按应用合并",
          choices.compactMap { $0.choice?.index } == [1, 2, 3, 4] && choices.allSatisfy { $0.id == group.id })
    let hidden = AppEnumerator.ordinaryWindows(of: app, windows: windows, snapshot: snapshot, hidden: true) { _ in nil }
    check("隐藏状态优先，AX 核验超时只保留已确认的普通窗口",
          hidden.map(\.targetWindow) == [6, 10, 4] && hidden.allSatisfy { $0.indicator(on: nil) == .hidden })
    let broken = SpaceProbe.Snapshot(visible: [8], fullScreenWindows: [8], onFullScreenSpaces: nil)
    let none = AppEnumerator.ordinaryWindows(of: app, windows: windows, snapshot: broken, hidden: false) { _ in nil }
    check("空间成员表损坏时拒绝展开，避免把工具栏当窗口", none.isEmpty)
    guard choices.count == 4 else { return }
    let original = Language.selection
    defer { Language.selection = original }
    for lang in [Language.chinese, .english] {
        Language.selection = lang
        let title = choices[1].caption(for: .visible)
        check("展开提示、序号、尺寸和返回提示 \(lang.rawValue)",
              group.caption(for: .visible).contains("↓") && title.contains("1200 × 800") && title.contains("↑")
                  && title.contains(lang == .chinese ? "窗口 2" : "Window 2"))
    }

    var environment = SwitcherEnvironment.live
    var snapshots: [([AppEntry]) -> Void] = []
    var reads: [([AppEntry]) -> Void] = []
    var jumps: [AppEntry] = []
    environment.screen = { nil }
    environment.mouseLocation = { .zero }
    environment.frontmostPid = { source.processIdentifier }
    environment.isCommandHeld = { false }
    environment.voiceOverEnabled = { false }
    environment.apps = { snapshots.append($0) }
    environment.windows = { _, done in
        reads.append(done)
        return nil
    }
    environment.activate = { target, done in jumps.append(target); done(false) }
    let history = MRU(observeWorkspace: false)
    history.touch(group.id)
    history.touch(root[0].id)
    let switcher = SwitcherController(mru: history, environment: environment)
    func press(_ code: Int, shift: Bool = false) {
        let key = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        key.flags = shift ? [.maskCommand, .maskShift] : .maskCommand
        _ = switcher.handle(event: key, type: .keyDown)
    }
    func release() {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: false)!
        event.flags = []
        _ = switcher.handle(event: event, type: .flagsChanged)
    }
    func reply(_ results: [AppEntry] = choices) {
        guard !reads.isEmpty else { return check("未收到展开请求", false) }
        reads.removeFirst()(results)
    }
    func open(_ items: [AppEntry]? = nil) {
        press(Keys.tab)
        snapshots.removeFirst()(items ?? root)
        switcher.testReveal()
    }
    open()
    release()
    check("普通快切不读取窗口明细，也不指定任意窗口",
          reads.isEmpty && jumps.count == 1 && jumps[0].targetWindow == nil)
    jumps.removeAll()
    open()
    press(Keys.down)
    press(Keys.down)
    press(Keys.right)
    check("重复 ↓ 只查询一次", reads.count == 1)
    reply()
    check("查询途中按右键，在展开行定位第二个窗口", switcher.testTarget == 10 && switcher.testNames.count == 4)
    press(Keys.h)
    press(Keys.q)
    check("展开时 Q 和 H 不作用于整个应用", switcher.testTarget == 10)
    press(Keys.up)
    check("↑ 返回原顺序并保留选中的应用", switcher.testSelection == "Browser" && switcher.testNames == ["Editor", "Browser"])
    press(Keys.down)
    reply()
    press(Keys.tab, shift: true)
    release()
    check("展开后反向循环并精确跳转，松键只确认一次",
          jumps.count == 1 && jumps.first?.targetWindow == 7 && jumps.first?.id == group.id && !switcher.isActive)
    jumps.removeAll()

    open()
    press(Keys.down)
    press(Keys.up)
    press(Keys.down)
    reply(Array(choices.suffix(2)))
    check("上次展开查询晚到，新请求仍在等待", switcher.testNames == ["Editor", "Browser"])
    reply()
    press(Keys.escape)
    release()
    check("Esc 取消整次选择", jumps.isEmpty && !switcher.isActive)
    open()
    press(Keys.down)
    release()
    reply()
    check("还未展开时松键，迟到结果不会误跳或重新打开", jumps.isEmpty && !switcher.isActive)
    open()
    press(Keys.down)
    switcher.tapWasInterrupted()
    reply()
    check("拦截中断取消展开", jumps.isEmpty && !switcher.isActive)
    open()
    press(Keys.down)
    spin(0.55)
    reply()
    check("查询超时后忽略迟到的窗口列表", switcher.testNames == ["Editor", "Browser"])
    release()
    check("查询超时后直接松键不误跳", jumps.isEmpty && !switcher.isActive)
    open()
    press(Keys.down)
    reply([])
    press(Keys.down)
    reply([choices[0]])
    check("查询失败或只剩一扇窗口，仍能继续选应用", switcher.testNames == ["Editor", "Browser"])
    press(Keys.escape)
    press(Keys.tab)
    press(Keys.down)
    press(Keys.tab)
    snapshots.removeFirst()(root)
    reply()
    press(Keys.enter)
    release()
    check("主快照迟到时仍按顺序处理 ↓ 和 Tab，回车只提交一次", jumps.map(\.targetWindow) == [10])
    let full = AppEntry(app: app, windowCount: 1, onscreenCount: 0, targetWindow: 8, fullScreenIndex: 0)
    open([root[0], full])
    press(Keys.down)
    check("已独立列出的全屏窗口不重复展开", reads.isEmpty && switcher.testTarget == 8)
    press(Keys.escape)
    check("回到原应用且用户未操作时允许一次焦点恢复",
          DockActivator.canRestoreFocus(source: 1, front: 1, age: 0.42, idle: 2))
    check("新的输入、第三方应用和长延迟都阻止焦点恢复",
          !DockActivator.canRestoreFocus(source: 1, front: 1, age: 0.42, idle: 0.1)
              && !DockActivator.canRestoreFocus(source: 1, front: 2, age: 0.42, idle: 1)
              && !DockActivator.canRestoreFocus(source: 1, front: 1, age: 1.2, idle: 2))
}
