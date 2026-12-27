import AppKit

/// 本地构造按键、窗口快照和激活通知，独立控制三者的顺序。
func testSwitchTiming() {
    let apps = (1...3).map { i in
        AppEntry(app: SampleApp(("App \(i)", NSImage()), pid: pid_t(i)), windowCount: 1, onscreenCount: 1)
    }
    var front: pid_t = 1
    var reads: [([AppEntry]) -> Void] = []
    var jumps: [pid_t] = []
    var cancellations = 0
    var callbacks: [(Bool) -> Void] = []
    var environment = SwitcherEnvironment.live
    environment.apps = { reads.append($0) }
    environment.screen = { nil }
    environment.isCommandHeld = { false }
    var pointer = NSPoint.zero
    environment.mouseLocation = { pointer }
    environment.frontmostPid = { front }
    environment.cancelActivation = { cancellations += 1 }
    environment.activate = { target, done in
        jumps.append(target.id.pid)
        callbacks.append(done)
    }
    let history = MRU(observeWorkspace: false)
    var messages: [String] = []
    environment.voiceOverEnabled = { true }
    environment.announce = { messages.append($0) }
    let switcher = SwitcherController(mru: history, environment: environment)
    func key(_ code: Int) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
        event.flags = .maskCommand
        _ = switcher.handle(event: event, type: .keyDown)
    }
    func release() {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: false)!
        event.flags = []
        _ = switcher.handle(event: event, type: .flagsChanged)
    }
    func tap() { key(Keys.tab); release() }
    func reply(_ snapshot: [AppEntry] = apps) {
        guard !reads.isEmpty else { return check("有待返回的查询", false) }
        reads.removeFirst()(snapshot)
    }
    func reset() {
        callbacks.last?(false)
        callbacks.removeAll()
        jumps.removeAll()
        cancellations = 0
        front = 1
        for entry in apps.reversed() { history.touch(entry.id) }
    }

    for early in [true, false] {
        reset()
        tap()
        reply()
        if !early { key(Keys.tab) }
        front = 2
        history.touch(front)
        callbacks.first?(true)
        if early { key(Keys.tab) }
        reply()
        release()
        check("激活通知在第二次按下\(early ? "前" : "后")到达，仍从 B 回 A", jumps == [2, 1], "\(jumps)")
    }
    reset()
    tap()
    tap()
    reply()
    check("两次松键都早于首次快照，最终留在 A", jumps.isEmpty && reads.isEmpty && !switcher.isActive)

    reset()
    tap()
    key(Keys.tab)
    key(Keys.escape)
    release()
    reply()
    check("取消第二次手势，仍执行第一次松键的选择", jumps == [2] && !switcher.isActive)
    reset()
    key(Keys.tab)
    key(Keys.tab)
    release()
    reply()
    tap()
    check("下一次松键时立即取消旧激活，即使新快照还在途中", cancellations == 1)
    reply()
    callbacks.first?(true)
    tap()
    reply()
    check("激活仍在途中，连续回切保留来源和目标，忽略旧回调", jumps == [3, 1, 3], "\(jumps)")
    reset()
    key(Keys.tab)
    key(Keys.tab)
    release()
    reply()
    callbacks.first?(false)
    tap()
    reply()
    check("跳到 C 失败后，下次快切仍选 B", jumps == [3, 2], "\(jumps)")
    reset()
    let full = AppEntry(app: apps[1].app, windowCount: 1, onscreenCount: 0, targetWindow: 20, fullScreenIndex: 0)
    for entry in [apps[2], full, apps[0]] { history.touch(entry.id) }
    for _ in 0..<7 { key(Keys.tab); key(Keys.escape); release() }
    tap()
    let first = reads.count
    reply([apps[0], apps[2]])
    let second = reads.count
    reply([apps[0], apps[2], full])
    check("七次取消再确认只执行两次查询，残缺的旧快照不改变顺序",
          first == 1 && second == 1 && reads.isEmpty && jumps == [2])
    reset()
    tap()
    switcher.tapWasInterrupted()
    reply()
    check("拦截中断后放弃未完成的跳转", jumps.isEmpty)

    reset()
    for entry in [apps[2], full, apps[0]] { history.touch(entry.id) }
    for _ in 0..<2 {
        key(Keys.tab)
        reply([apps[0], apps[2]])
        key(Keys.escape)
        release()
    }
    var ordered = [apps[0], apps[2], full, apps[1]]
    history.sort(&ordered)
    check("快照到达后再按 Esc，也不能清除全屏顺序", ordered[1].id == full.id)

    reset()
    key(Keys.tab)
    reply()
    switcher.testReveal()
    pointer.x = 20
    switcher.testHover(0)
    key(Keys.right)
    for _ in 1...4 { pointer.x += 1; switcher.testHover(0) }
    check("键盘改选后，鼠标累计偏移 4 点仍保留键盘目标", switcher.testSelection == "App 2")
    pointer.x += 1
    switcher.testHover(0)
    release()
    check("鼠标重新移动超过阈值才改变松键目标", jumps == [1])

    reset()
    spin(0.09)
    check("快速松键和面板关闭后均无滞后播报", messages.isEmpty)
    key(Keys.tab)
    reply()
    switcher.testReveal()
    key(Keys.right)
    key(Keys.right)
    spin(0.12)
    check("快速导航只播报最后一次选择和序号",
          messages == [WindowIndicator.visible.accessibilityLabel(for: "App 1", index: 0, count: 3)])
    key(Keys.right)
    key(Keys.escape)
    release()
    spin(0.12)
    check("Esc 取消待播报的选择", messages.count == 1)

    switcher.preview()
    reply()
    spin(0.12)
    check("缩放预览不会触发播报", switcher.isPreviewing && messages.count == 1)
    switcher.endPreview()

    let queue = DispatchQueue(label: "LightTab.Tests.activation")
    var actions: [String] = []
    queue.suspend()
    let old = DockActivator.Request()
    for action in ["press", "raise", "fallback"] {
        old.enqueue(on: queue) { actions.append(action) }
    }
    var fallbacks = 0
    DockActivator.resolvePress(.cannotComplete, app: apps[0].app, request: old, confirmed: { _ in }) {
        fallbacks += 1
    }
    let latest = DockActivator.Request()
    DockActivator.resolvePress(.noValue, app: apps[0].app, request: old, confirmed: { _ in }) {
        fallbacks += 1
    }
    DockActivator.resolvePress(.noValue, app: apps[1].app, request: latest, confirmed: { _ in }) {
        fallbacks += 1
    }
    spin(0.2)
    check("超时后出现新选择，旧轮询和迟到失败回调都不补跳，新请求仍可降级", fallbacks == 1)
    latest.enqueue(on: queue) { actions.append("latest") }
    queue.resume()
    queue.sync {}
    check("旧的 Dock 按压、窗口置前和失败降级在出队时失效", actions == ["latest"])
    DockActivator.Request.cancel()
    check("停用拦截时取消排队中的激活", !latest.current)
}

func testStowedCache() {
    let window = WindowRecord(pid: 10, layer: 0, width: 320, height: 175, onscreen: false, number: 1)
    let other = WindowRecord(pid: 10, layer: 0, width: 320, height: 175, onscreen: false, number: 2)
    let clock = NSLock()
    var time = DispatchTime.now()
    var calls = 0
    var answer: Set<Int>? = [1]
    let cache = StowedWindows(now: { clock.withLock { time } }) { _, _ in
        clock.withLock {
            calls += 1
            return answer.map { StowedWindows.Answer(numbers: $0) }
        }
    }
    func advance(_ ms: Int, returning next: Set<Int>?) {
        clock.withLock {
            time = time + .milliseconds(ms)
            answer = next
        }
    }
    func query(_ item: WindowRecord = window, hidden: Bool = false) -> Set<Int>? {
        cache.check([10: [item]], hidden: hidden ? [10] : [])[10]?.numbers
    }
    let first = query()
    let hot = (1...12).map { _ in query() }
    check("同号窗口短时间重复查询复用已确认结果", first == [1] && hot.allSatisfy { $0 == [1] } && calls == 1)
    advance(5, returning: [])
    check("隐藏状态改变立即核验，允许正结果转为空集", query(hidden: true) == [] && calls == 2)
    advance(5, returning: [1])
    check("再次显示时不沿用空集", query() == [1] && calls == 3)
    advance(5, returning: [2])
    check("候选窗口号变化立即重新查询", query(other) == [2] && calls == 4)
    advance(1, returning: nil)
    _ = cache.check([:])
    check("候选消失后不沿用旧值，读取失败与确认空集有别", query(other) == nil && calls == 5)
    advance(200, returning: [])
    check("失败冷却期间不重复阻塞", query(other) == nil && calls == 5)
    advance(301, returning: [])
    check("失败冷却结束后重新检查", query(other) == [] && calls == 6)

    advance(2100, returning: nil)
    check("长时间无法复核时，过期空集退回未知状态", query(other) == nil)

    // usleep 只保证最短等待时间。CI 繁忙时实际返回可能晚于首次查询的 40 ms 截止时间。
    // 固定缓存时钟，确保超时后的复查只能拿到同一次查询的结果。
    let cacheTime = DispatchTime.now()
    var answeredAt: DispatchTime?
    let firstContact = StowedWindows(now: { cacheTime }) { _, _ in
        usleep(28_000)
        clock.withLock { answeredAt = .now() }
        return StowedWindows.Answer()
    }
    let deadline = DispatchTime.now() + .milliseconds(40)
    let closed = firstContact.check([10: [window]])[10]
    let returnedAt = DispatchTime.now()
    if closed == nil {
        let late = clock.withLock { (answeredAt ?? .distantFuture) >= deadline }
        check("首次查询只有在等待满 40 毫秒且结果迟到时才可返回未知", returnedAt >= deadline && late)
        check("首次查询超时后仍缓存已关闭窗口的结果", waitUntil(1) {
            firstContact.check([10: [window]])[10]?.numbers == []
        })
    } else {
        check("首次查询略慢时仍识别已关闭的窗口，避免误判为最小化", closed?.numbers == [])
    }

    let gate = DispatchSemaphore(value: 0)
    let entered = DispatchSemaphore(value: 0)
    var count = 0
    let slow = StowedWindows(now: { clock.withLock { time } }) { _, _ in
        let attempt = clock.withLock { count += 1; return count }
        if attempt == 1 { return StowedWindows.Answer(numbers: [1]) }
        entered.signal()
        _ = gate.wait(timeout: .now() + 1)
        return StowedWindows.Answer()
    }
    func read() -> Set<Int>? { slow.check([10: [window]])[10]?.numbers }
    _ = read()
    advance(110, returning: nil)
    var warm: Set<Int>?
    let elapsed = milliseconds { warm = read() }
    let started = entered.wait(timeout: .now() + 1) == .success
    let concurrent = read()
    gate.signal()
    let updated = waitUntil(1) { read() == [] }
    check("热缓存异步复核，慢查询只发一次，完成后更新同号窗口状态",
          started && elapsed < 20 && warm == [1] && concurrent == [1] && updated && count == 2, "\(elapsed) ms")
}
