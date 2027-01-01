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
    testWindowNumbersCancellation()
    testRequestWindowsCancellation()
}

private final class ChoiceApp: NSRunningApplication, @unchecked Sendable {
    private let name: String
    private let pid: pid_t
    private let initiallyHidden: Bool
    var ended = false

    init(_ name: String, pid: pid_t, hidden: Bool = false) {
        self.name = name
        self.pid = pid
        initiallyHidden = hidden
        super.init()
    }

    override var localizedName: String? { name }
    override var processIdentifier: pid_t { pid }
    override var isHidden: Bool { initiallyHidden }
    override var isTerminated: Bool { ended }
    override var isActive: Bool { false }
}

private func testWindowNumbersCancellation() {
    enum Phase: CaseIterable { case before, fetch, number, attributes, fallback }
    for phase in Phase.allCases {
        var active = phase != .before
        var extraReads = 0
        func visit(_ step: Phase) {
            if !active { extraReads += 1 }
            if step == phase { active = false }
        }
        let answer = StowedWindows.windowNumbers(
            candidates: [1, 2], shouldContinue: { active },
            fetchWindows: { visit(.fetch); return [1, 2] },
            windowID: { visit(.number); return $0 },
            readAttributes: { _ in visit(.attributes); return (.attributeUnsupported, nil, false) },
            readRole: { _ in visit(.fallback); return kAXWindowRole })
        check("在 \(phase) 阶段取消后不再读取，也不返回部分结果", answer == nil && !active && extraReads == 0)
    }

    var numbers: [Int] = [], reads: [Int] = []
    let early = StowedWindows.windowNumbers(
        candidates: [2], shouldContinue: { true }, fetchWindows: { [1, 2, 3] },
        windowID: { numbers.append($0); return $0 },
        readAttributes: { reads.append($0); return (.success, kAXWindowRole, true) },
        readRole: { _ in nil })
    check("只核验候选，确认后提前结束并保留最小化状态",
          early?.numbers == [2] && early?.minimized == [2] && numbers == [1, 2] && reads == [2])

    var fallbackCalls = 0
    let fallback = StowedWindows.windowNumbers(
        candidates: [7], shouldContinue: { true }, fetchWindows: { [kAXSheetRole, kAXWindowRole] },
        windowID: { _ in 7 },
        readAttributes: { $0 == kAXSheetRole ? (.success, $0, false) : (.attributeUnsupported, nil, false) },
        readRole: { fallbackCalls += 1; return $0 })
    check("同号非窗口元素不遮蔽真窗口，批量读取不支持时回退",
          fallback?.numbers == [7] && fallback?.minimized == [] && fallbackCalls == 1)

    for timedOut in [true, false] {
        let failed = StowedWindows.windowNumbers(
            candidates: [7], shouldContinue: { true }, fetchWindows: { [7] },
            windowID: { timedOut ? $0 : nil },
            readAttributes: { _ in timedOut ? (.cannotComplete, nil, false) : (.success, kAXWindowRole, false) },
            readRole: { _ in fallbackCalls += 1; return kAXWindowRole })
        check(timedOut ? "辅助功能超时后不再回退读取" : "真窗口缺少编号时放弃结果",
              failed == nil && fallbackCalls == 1)
    }
}

private func testRequestWindowsCancellation() {
    let slow = ChoiceApp("Slow", pid: 901)
    let fast = ChoiceApp("Fast", pid: 902, hidden: true)
    let snapshot = SpaceProbe.Snapshot(visible: [101, 201, 202], fullScreenWindows: [], onFullScreenSpaces: [])
    func win(_ pid: pid_t, _ number: Int, visible: Bool = true) -> WindowRecord {
        WindowRecord(pid: pid, layer: 0, width: 1000, height: 700, onscreen: visible, number: number)
    }
    let records = [win(901, 101), win(901, 102, visible: false)]
    for cancelBeforeRead in [true, false] {
        var active = !cancelBeforeRead, verified = false
        let choices = AppEnumerator.ordinaryWindows(of: slow, windows: records, snapshot: snapshot,
                                                    hidden: false, shouldContinue: { active }) { _ in
            verified = true
            active = false
            return .init(numbers: [102])
        }
        check(cancelBeforeRead ? "取消后不再核验普通窗口" : "核验期间取消则丢弃结果",
              choices.isEmpty && verified != cancelBeforeRead)
    }

    for cancelExplicitly in [true, false] {
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        var snapshots = 0, extraReads = 0, stale = false
        func block() {
            entered.signal()
            _ = resume.wait(timeout: .now() + 3)
        }
        let previous = AppEnumerator.requestWindows(of: slow, readWindows: { _ in
            if cancelExplicitly { block() }
            return records
        }, readSnapshot: {
            snapshots += 1
            return snapshot
        }, verify: { _, candidates, active in
            StowedWindows.windowNumbers(
                candidates: candidates, shouldContinue: active, fetchWindows: { [102, 103] },
                windowID: { number in
                    if number == 102 { block() } else { extraReads += 1 }
                    return number
                },
                readAttributes: { _ in extraReads += 1; return (.success, kAXWindowRole, false) },
                readRole: { _ in nil })
        }) { _ in stale = true }
        let started = entered.wait(timeout: .now() + 1) == .success
        if cancelExplicitly { previous?.cancel() }
        var result: [AppEntry]?
        _ = AppEnumerator.requestWindows(of: fast, readWindows: { pid in
            [win(pid, 201), win(901, 999), win(pid, 203, visible: false)]
        }, readSnapshot: { snapshot }, verify: { pid, unknown, active in
            guard active(), pid == 902, unknown == [203] else { return nil }
            return .init(numbers: [203], minimized: [203])
        }) { result = $0 }
        let ready = waitUntil(1) { result != nil }
        resume.signal()
        let finished = previous?.wait(timeout: .now() + 1) == .success
        var drained = false
        DispatchQueue.main.async { drained = true }
        check(cancelExplicitly ? "取消旧请求后新目标不等待旧窗口列表" : "新目标不等待上一个应用的辅助功能查询",
              started && ready && result?.map(\.targetWindow) == [201, 203] && result?.last?.isMinimized == true
                  && result?.allSatisfy { $0.isHidden && $0.id.pid == 902 } == true)
        check("旧查询停止后续读取，不投递过期结果（显式取消：\(cancelExplicitly)）",
              finished && waitUntil(1) { drained } && snapshots == (cancelExplicitly ? 0 : 1) && extraReads == 0 && !stale)
    }

    func request(_ app: NSRunningApplication, read: @escaping (pid_t) -> Void = { _ in },
                 done: @escaping ([AppEntry]) -> Void) -> DispatchWorkItem {
        AppEnumerator.requestWindows(of: app, readWindows: { pid in
            read(pid)
            return [win(pid, 201), win(pid, 202)]
        }, readSnapshot: { snapshot }, verify: { _, _, _ in nil }, completion: done)!
    }
    var lateResult = false
    let late = request(slow) { _ in lateResult = true }
    let posted = late.wait(timeout: .now() + 1) == .success
    late.cancel()
    var terminatedResult: [AppEntry]?
    let gone = ChoiceApp("Gone", pid: 904)
    let terminating = request(gone) { terminatedResult = $0 }
    let queued = terminating.wait(timeout: .now() + 1) == .success
    if queued { gone.ended = true }
    check("投递前取消的回调无效，退出的进程不能再提供目标",
          posted && queued && waitUntil(1) { terminatedResult != nil } && terminatedResult?.isEmpty == true && !lateResult)

    let blocked = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    var blockedJobs: [DispatchWorkItem] = []
    var stale = false, allStarted = true
    for _ in 0..<4 {
        blockedJobs.append(request(slow, read: { _ in
            blocked.signal()
            _ = release.wait(timeout: .now() + 3)
        }) { _ in stale = true })
        if blocked.wait(timeout: .now() + 1) != .success { allStarted = false }
    }
    let attempts = DispatchSemaphore(value: 0)
    let dropped = (0..<3).map { _ in request(slow, read: { _ in attempts.signal() }) { _ in stale = true } }
    var winner: [AppEntry]?
    _ = request(fast) { winner = $0 }
    release.signal()
    let delivered = waitUntil(1) { winner != nil }
    for _ in 1..<4 { release.signal() }
    let finished = blockedJobs.allSatisfy { $0.wait(timeout: .now() + 1) == .success }
    let coalesced = dropped.allSatisfy { $0.isCancelled && $0.wait(timeout: .now()) == .success }
    check("四个槽位满时只保留最新查询，释放一个槽位就能返回",
          allStarted && delivered && finished && coalesced
              && attempts.wait(timeout: .now()) == .timedOut && !stale && winner?.map(\.targetWindow) == [201, 202])

    let root = [ChoiceApp("Front", pid: 900), slow, fast].map { AppEntry(app: $0, windowCount: 2, onscreenCount: 2) }
    let history = MRU(observeWorkspace: false)
    for entry in root.reversed() { history.touch(entry.id) }
    var environment = SwitcherEnvironment.live
    environment.screen = { nil }
    environment.mouseLocation = { .zero }
    environment.frontmostPid = { 900 }
    environment.voiceOverEnabled = { false }
    environment.apps = { $0(root) }
    environment.activate = { _, done in done(false) }
    environment.windows = { app, done in
        request(app, read: { pid in
            if pid == 901 {
                blocked.signal()
                _ = release.wait(timeout: .now() + 3)
            }
        }, done: done)
    }
    let controller = SwitcherController(mru: history, environment: environment)
    func key(_ code: Int) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        event.flags = .maskCommand
        _ = controller.handle(event: event, type: .keyDown)
    }
    key(Keys.tab)
    controller.testReveal()
    key(Keys.down)
    let started = blocked.wait(timeout: .now() + 1) == .success
    key(Keys.up)
    key(Keys.right)
    key(Keys.down)
    let selected = waitUntil(1) { controller.testNames.count == 2 && controller.testTarget == 201 }
    release.signal()
    check("慢应用仍阻塞时 ↑ 返回并切换到另一个应用的普通窗口",
          started && selected && controller.testNames.allSatisfy { $0.hasPrefix("Fast") })
    key(Keys.escape)
}
