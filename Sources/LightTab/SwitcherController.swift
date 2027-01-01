import AppKit

/// 切换器核心：呼出面板、键盘导航、激活目标应用。
/// 面板是纯展示（nonactivating、不抢焦点），所有按键都来自事件 tap。
///
/// 一次切换从按下 ⌘Tab 开始（`begin`），到松开 ⌘ 跳转（`commit`）或取消（`dismiss`）结束。
/// 面板按住一会儿才弹出（`reveal`）：快速点一下 ⌘Tab 就是想回到上一个应用，不需要看面板。
final class SwitcherController: NSObject, HotkeyTapHandling {
    /// 选择光标。对选中的应用按过 ⌘Q/⌘H 后就不再有选中项：此时松开 ⌘ 应当留在原地，
    /// 而不是把刚退出、刚隐藏的应用又叫回来。再次移动时从原来的位置接着走。
    private enum Cursor: Equatable {
        case on(Int)   // 选中这一格
        case left(Int) // 刚对这一格按过 ⌘Q/⌘H
        case gap(Int)  // 那一格已经移除，后一个应用顶到了这个下标
    }

    /// 仿系统 ⌘Tab：单行大图标、紧凑内边距、自适应深浅色。这里是默认大小，实际再乘以 `scale`
    private enum Metrics {
        static let tile: CGFloat = 115
        static let gap: CGFloat = 12
        static let pad: CGFloat = 18
        static let corner: CGFloat = 30
        /// 图标下方显示应用名的一行
        static let nameRow: CGFloat = 20
        static let nameInset: CGFloat = 14
        static let nameFont: CGFloat = 13
        /// 面板缩得再小，名字也要看得清
        static let minNameFont: CGFloat = 11
        /// 只有一两个应用时也给名字留够宽度
        static let minWidth: CGFloat = 180
        static let screenMargin: CGFloat = 40
        static let quittingAlpha: CGFloat = 0.35
    }

    /// 按住多久才弹出面板。系统自带的切换器实测约 170 毫秒出现，这里加上绘制时间后与它一致
    static let revealDelay: TimeInterval = 0.15

    static let scaleRange: ClosedRange<CGFloat> = 0.6...1.8
    /// 面板大小，1 是默认。由用户在菜单栏里调
    var scale: CGFloat = 1

    private let mru: MRU
    private let environment: SwitcherEnvironment

    private var panel: NSPanel?
    private var effectView: NSVisualEffectView?
    private var nameLabel: NSTextField?
    private var panelScreen: NSScreen?
    private var panelDisplay: String?
    private var panelCleanup: DispatchWorkItem?
    private var announcement: DispatchWorkItem?
    private var voiceOverEnabled = false
    private var tiles: [TileView] = []
    private var entries: [AppEntry] = []
    private var cursor = Cursor.on(0)

    /// 每按一次 ↓ 都有独立的请求。父列表只在展开后保存，↑ 直接恢复原顺序。
    private final class WindowList {
        let group: AppEntry.ID
        var parents: [AppEntry]?
        var work: DispatchWorkItem?
        var steps: Int

        deinit { work?.cancel() }

        init(group: AppEntry.ID, steps: Int) {
            self.group = group
            self.steps = steps
        }
    }
    private enum WindowNotice: String {
        case loading = "window.loading"
        case single = "window.single"
        case unavailable = "window.unavailable"
    }
    private var windowList: WindowList?
    private var windowNotice: WindowNotice?
    private var windowMessage: String? { windowNotice.map { L10n.text($0.rawValue) } }
    /// 应用名这一行的缩放，见 `layoutPanel`
    private var nameScale: CGFloat = 1
    /// 一次按住 ⌘ 期间累加步数。多次独立松键则按各次切换后的逻辑顺序继续。
    private struct Movement {
        let backwards: Bool
        var steps = 0
        var windowSteps: Int?

        func index(count: Int, hasFront: Bool) -> Int {
            let start = backwards ? count - 1 : (hasFront ? min(1, count - 1) : 0)
            return ((start + steps) % count + count) % count
        }
    }

    private final class Pending {
        var movement: Movement
        var committed: [Movement] = []
        var preceding: Activation?
        var reveal = false
        var revealAt = DispatchTime.now()

        init(backwards: Bool) { movement = Movement(backwards: backwards) }
    }

    private final class Activation {
        let from: AppEntry.ID?
        let to: AppEntry.ID

        init(from: AppEntry.ID?, to: AppEntry.ID) {
            self.from = from
            self.to = to
        }
    }

    private var activation: Activation?
    private var origin: AppEntry.ID?
    private var observedFront: AppEntry.ID?
    private var pending: Pending?
    private var reading = false
    private var nextRead: (([AppEntry]) -> Void)?
    private var previewRequest = 0
    private var wasCmdDown = false
    private var swallowedKeyCodes = Set<Int>()

    private var outsideClickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var revealTimer: DispatchSourceTimer?
    private var releaseGuard: Timer?
    private var releaseMisses = 0
    private var pointerAnchor = NSPoint.zero
    private var pointerMoved = false
    /// 已经按过 ⌘Q、还没真正退出的应用，图标显示为变淡
    private var quitting = Set<pid_t>()
    private var lastJump = Date.distantPast

    /// 正在切换：已经按下 ⌘Tab，还没有跳转或取消
    private(set) var isActive = false
    /// 面板已经弹出来了
    private(set) var isPanelShown = false
    /// 用户正在菜单里调面板大小，面板只是摆出来给他看
    private(set) var isPreviewing = false
    /// 预览时菜单所在的位置，面板要避开它
    private var menuFrame: NSRect?
    /// 按现在的大小，一行已经占满屏幕，再调大也不会变
    private(set) var fillsScreen = false
    #if DEBUG
    /// 调试模式（--show）下忽略点击外部收起，便于截图检查样式
    private var debugStayVisible = false
    #else
    private let debugStayVisible = false
    #endif

    init(mru: MRU, environment: SwitcherEnvironment = .live) {
        self.mru = mru
        self.environment = environment
        super.init()
    }

    // MARK: - 事件处理（在主线程的事件 tap 回调里）

    func handle(event: CGEvent, type: CGEventType) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .flagsChanged:
            let cmdDown = event.flags.contains(.maskCommand)
            if isActive && wasCmdDown && !cmdDown { commit() } // 松开 ⌘ = 确认跳转
            wasCmdDown = cmdDown
            return pass

        case .keyDown:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let cmd = event.flags.contains(.maskCommand)
            let shift = event.flags.contains(.maskShift)

            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let otherModifiers = !event.flags.isDisjoint(with: [.maskControl, .maskAlternate])
            if !isActive {
                if repeated && swallowedKeyCodes.contains(code) { return nil }
                guard code == Keys.tab && cmd && !otherModifiers && !repeated else {
                    swallowedKeyCodes.remove(code) // 新的一次按下，对应的抬起也要交给前台应用
                    return pass
                }
                wasCmdDown = true
                begin(backwards: shift)
                swallowedKeyCodes.insert(code)
                return nil // 吞掉 ⌘Tab，阻止系统切换器
            }

            // 按键不带 ⌘，说明它早已松开、只是事件丢了：收起面板，把键盘还给用户
            if otherModifiers || (!cmd && !debugStayVisible) {
                dismiss()
                swallowedKeyCodes.remove(code)
                return pass
            }

            wasCmdDown = cmd
            // 本次按键才弹出的面板，用户还来不及看清目标。Q/H 必须等到下一次明确按下。
            let isAction = isPanelShown && cmd && !shift && !repeated
            if code != Keys.escape && code != Keys.enter { reveal() }
            switch code {
            case Keys.tab: advance(by: shift ? -1 : 1)
            case Keys.left: advance(by: -1)
            case Keys.right: advance(by: 1)
            case Keys.down where !repeated && !shift: expandWindows()
            case Keys.up where !repeated && !shift: returnToApps()
            case Keys.enter: commit()
            case Keys.escape: dismiss(keepingCommitted: true)
            case Keys.q where isAction && windowList == nil: quitSelected()
            case Keys.h where isAction && windowList == nil: hideSelected()
            default: break // 面板显示期间吞掉所有按键，避免误触到当前应用
            }
            if !repeated { swallowedKeyCodes.insert(code) }
            return nil

        case .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            return swallowedKeyCodes.remove(code) != nil ? nil : pass

        default:
            return pass
        }
    }

    /// 拦截中断期间 ⌘ 可能已经松开。那次 ⌘Tab 也已经漏给了系统切换器，
    /// 所以这里只收起面板，不再跳转，免得连切两次
    func tapWasInterrupted() {
        #if DEBUG
        logger.debug("tap interrupted, active=\(self.isActive)")
        #endif
        swallowedKeyCodes.removeAll()
        activation = nil
        environment.cancelActivation()
        wasCmdDown = environment.isCommandHeld()
        dismiss()
    }

    // MARK: - 开始 / 弹出 / 结束

    #if DEBUG
    /// 调试用：直接显示面板（配合 --show 参数，验证样式不需要权限）
    func showForDebug() {
        guard !isActive else { return }
        debugStayVisible = true
        begin(backwards: false)
        reveal()
    }
    #endif

    /// 一个查询在途时只保留最新的等待者。旧结果在排序、改历史前就丢弃。
    private func loadSnapshot(_ completion: @escaping ([AppEntry]) -> Void) {
        if reading {
            nextRead = completion
            return
        }
        reading = true
        environment.apps { [weak self] snapshot in
            guard let self else { return }
            self.reading = false
            if let next = self.nextRead {
                self.nextRead = nil
                self.loadSnapshot(next)
            } else {
                completion(snapshot)
            }
        }
    }

    private func begin(backwards: Bool) {
        let revealAt = DispatchTime.now() + Self.revealDelay
        endPreview()
        panelScreen = environment.screen()
        #if TESTING
        // 离线时序测试直接传入事件，不注册系统监听，也不显示面板。
        if panelScreen != nil { startMonitors() }
        #else
        guard panelScreen != nil else { return }
        startMonitors()
        #endif
        cancelPanelCleanup()
        isActive = true
        if let pending {
            // 上一次已松键，查询尚未返回。共用这份快照，保留上一次已确认的选择。
            pending.movement = Movement(backwards: backwards)
            pending.revealAt = revealAt
            pending.reveal = false
            return
        }
        let request = Pending(backwards: backwards)
        request.revealAt = revealAt
        pending = request
        loadSnapshot { [weak self] apps in
            guard let self, self.pending === request else { return }
            self.pending = nil
            self.receive(apps, for: request)
            self.schedulePanelCleanup()
        }
    }

    private func receive(_ snapshot: [AppEntry], for request: Pending) {
        guard !snapshot.isEmpty else { return dismiss() }
        var apps = snapshot
        let front = environment.frontmostPid()
        mru.sort(&apps)
        // 在同一个时点确定前台和排序基准。同一进程内的全屏切换未必有应用激活通知。
        let actual = apps.filter { $0.id.pid == front }.min { $0.frontRank < $1.frontRank }?.id
        observedFront = actual
        origin = actual
        func moveFirst(_ id: AppEntry.ID?) {
            guard let id, let index = apps.firstIndex(where: { $0.id == id }), index != 0 else { return }
            apps.insert(apps.remove(at: index), at: 0)
        }
        moveFirst(actual)
        if let activation = request.preceding ?? activation,
           front == activation.from?.pid || front == activation.to.pid,
           apps.contains(where: { $0.id == activation.to }) {
            // 前一次还在激活中。保留来源和目标的相对次序，三次连按也能来回切换。
            moveFirst(activation.from)
            moveFirst(activation.to)
            origin = activation.to
        }
        let initial = origin
        for movement in request.committed {
            let index = movement.index(count: apps.count, hasFront: origin != nil)
            apps.insert(apps.remove(at: index), at: 0)
            origin = apps[0].id
        }
        if !request.committed.isEmpty {
            mru.recordFront(actual, in: apps)
            observedFront = nil
            if request.committed.count == 1 || origin != initial || request.preceding != nil {
                jump(to: apps[0], from: initial)
            }
        }
        guard isActive else { return }
        entries = apps
        cursor = .on(request.movement.index(count: apps.count, hasFront: origin != nil))
        if request.reveal || DispatchTime.now() >= request.revealAt {
            reveal()
            if let steps = request.movement.windowSteps { expandWindows(steps: steps) }
        } else {
            scheduleReveal(at: request.revealAt)
        }
    }

    private func scheduleReveal(at revealAt: DispatchTime) {
        // LightTab 平时在后台待命，系统可能为省电推迟普通定时器；strict 保证面板准时弹出
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: revealAt, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.reveal() }
        timer.activate()
        revealTimer = timer
        // 给快速点按留出时间，只为仍在按住的用户预排版。
        DispatchQueue.main.asyncAfter(deadline: revealAt - .milliseconds(45)) { [weak self] in
            guard let self, !timer.isCancelled else { return }
            self.prepare()
        }
    }

    private func prepare() {
        if isActive && tiles.isEmpty { layoutPanel() }
    }

    private func reveal() {
        guard isActive, !isPanelShown else { return }
        if let pending {
            pending.reveal = true
            return
        }
        cancelRevealTimer()
        prepare()
        isPanelShown = true
        anchorPointer() // 弹出之前的鼠标移动不算数
        panel?.orderFrontRegardless()
        voiceOverEnabled = environment.voiceOverEnabled()
        announceSelection()
    }

    /// 连续导航只读最后一次停留的选择，快切、预排版和大小预览均不播报。
    private func announceSelection() {
        guard voiceOverEnabled, isPanelShown else { return }
        announcement?.cancel()
        guard case .on(let index) = cursor, let entry = entries[safe: index] else { return }
        let indicator = entry.indicator(on: panelDisplay)
        let message = windowMessage ?? indicator.accessibilityLabel(
            for: entry.spokenName(for: indicator), index: index, count: entries.count)
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isPanelShown, self.cursor == .on(index) else { return }
            self.environment.announce(message)
            self.announcement = nil
        }
        announcement = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(65), execute: item)
    }

    private func cancelRevealTimer() {
        revealTimer?.cancel()
        revealTimer = nil
    }

    /// 收起面板，结束这次切换，不跳转
    func dismiss(keepingCommitted: Bool = false) {
        guard isActive || pending != nil else { return }
        let hasCommit = pending.map { !$0.committed.isEmpty } ?? false
        if !keepingCommitted || !hasCommit {
            pending = nil
            nextRead = nil
        }
        isActive = false
        isPanelShown = false
        cancelRevealTimer()
        stopMonitors()
        clearPanel()
    }

    private func clearPanel() {
        announcement?.cancel()
        announcement = nil
        voiceOverEnabled = false
        panelDisplay = nil
        windowList = nil
        windowNotice = nil
        if panel?.isVisible == true { panel?.orderOut(nil) }
        // 立即释放图标与视图，不把上一次呼出的内容留到下次
        tiles.forEach { $0.removeFromSuperview() }
        tiles.removeAll()
        entries.removeAll()
        quitting.removeAll()
        fillsScreen = false
        schedulePanelCleanup()
    }

    /// 面板闲置一段时间后释放窗口和材质层，避免常驻进程一直保留 WindowServer 与图层缓存。
    /// 快速连续切换时任务会被取消，面板继续复用。
    private func cancelPanelCleanup() {
        panelCleanup?.cancel()
        panelCleanup = nil
    }

    private func schedulePanelCleanup() {
        guard panel != nil, !isActive, !isPreviewing, pending == nil, panelCleanup == nil else { return }
        let cleanup = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panelCleanup = nil
            guard !self.isActive, !self.isPreviewing, self.pending == nil,
                  self.panel?.isVisible != true else { return }
            self.panel?.close()
            self.panel = nil
            self.effectView = nil
            self.nameLabel = nil
            self.panelScreen = nil
            self.panelDisplay = nil
        }
        panelCleanup = cleanup
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: cleanup)
    }

    // MARK: - 调大小时的预览

    /// 按现在的 `scale` 摆出面板，不被菜单挡住。这不是一次切换：不接管按键，点它、松开 ⌘ 都不会跳转
    func preview(avoiding menuFrame: NSRect? = nil, onReady: (() -> Void)? = nil) {
        guard !isActive, pending == nil else { return }
        cancelPanelCleanup()
        self.menuFrame = menuFrame
        if isPreviewing {
            if !entries.isEmpty { layoutPanel() }
            return
        }
        panelScreen = environment.screen()
        isPreviewing = true
        previewRequest &+= 1
        let request = previewRequest
        loadSnapshot { [weak self] apps in
            guard let self, self.isPreviewing, self.previewRequest == request else { return }
            self.entries = apps.isEmpty ? [AppEntry(app: .current, windowCount: 1, onscreenCount: 1)] : apps
            self.mru.sort(&self.entries)
            self.cursor = .on(min(1, self.entries.count - 1))
            self.layoutPanel()
            self.panel?.orderFrontRegardless()
            onReady?()
        }
    }

    func endPreview() {
        guard isPreviewing else { return }
        isPreviewing = false
        nextRead = nil
        menuFrame = nil
        clearPanel()
    }

    /// 平时在屏幕正中。预览时如果菜单也在中间，就摆到菜单上方或下方宽敞的那一边。
    /// 按最大的面板来判断，免得拖到一半面板突然跳走
    private func panelY(height: CGFloat, in visible: NSRect) -> CGFloat {
        let center = visible.midY - height / 2
        let tallest = (Metrics.tile + Metrics.pad * 2 + Metrics.nameRow) * Self.scaleRange.upperBound, gap: CGFloat = 16
        guard let menu = menuFrame, menu.maxY + gap > visible.midY - tallest / 2,
              menu.minY - gap < visible.midY + tallest / 2 else { return center }
        let beside = menu.midY > visible.midY ? menu.minY - gap - height : menu.maxY + gap
        return min(max(beside, visible.minY), visible.maxY - height)
    }

    // MARK: - 选择

    private func expandWindows(steps: Int = 0) {
        if let pending {
            pending.movement.windowSteps = 0
            return
        }
        guard isActive, isPanelShown, windowList == nil,
              case .on(let i) = cursor, let group = entries[safe: i],
              group.fullScreenIndex == nil, !quitting.contains(group.id.pid) else { return }
        let list = WindowList(group: group.id, steps: steps)
        windowList = list
        windowNotice = .loading
        refreshSelection()
        list.work = environment.windows(group.app) { [weak self, weak list] choices in
            guard let self, let list, self.windowList === list, self.isActive else { return }
            guard choices.count > 1 else {
                self.windowList = nil
                self.windowNotice = choices.isEmpty ? .unavailable : .single
                self.refreshSelection()
                return
            }
            list.parents = self.entries
            self.windowNotice = nil
            self.entries = choices
            if list.parents?.first(where: { $0.id == list.group })?.isHidden == true {
                for i in self.entries.indices {
                    self.entries[i].isHidden = true
                    self.entries[i].onscreenCount = 0
                }
            }
            let index = ((list.steps % choices.count) + choices.count) % choices.count
            self.cursor = .on(index)
            self.layoutPanel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak list] in
            guard let self, let list, self.windowList === list, list.parents == nil else { return }
            self.windowList = nil
            self.windowNotice = .unavailable
            self.refreshSelection()
        }
    }

    private func returnToApps() {
        pending?.movement.windowSteps = nil
        windowNotice = nil
        let list = windowList
        windowList = nil
        guard let list, let parents = list.parents else {
            refreshSelection()
            return
        }
        entries = parents
        cursor = .on(parents.firstIndex { $0.id == list.group } ?? 0)
        layoutPanel()
    }

    private func select(_ index: Int) {
        if windowList?.parents == nil { windowList = nil }
        windowNotice = nil
        cursor = .on(index)
        refreshSelection()
    }

    private func advance(by delta: Int) {
        if let pending {
            if pending.movement.windowSteps != nil { pending.movement.windowSteps? += delta }
            else { pending.movement.steps += delta }
            return
        }
        if let list = windowList, list.parents == nil {
            list.steps += delta
            return
        }
        guard !entries.isEmpty else { return }
        let next: Int
        switch cursor {
        case .on(let i), .left(let i): next = i + delta
        case .gap(let i): next = delta > 0 ? i : i - 1
        }
        anchorPointer()
        select((next % entries.count + entries.count) % entries.count)
    }

    /// 指针移到哪个图标就选中哪个，始终只有一个高亮。
    /// 面板弹出或重新排布时，图标可能正好落在静止的指针下面，没真正移动过鼠标就不抢键盘的选择
    private func hover(_ index: Int) {
        guard isActive else { return }
        if !pointerMoved {
            let now = environment.mouseLocation()
            pointerMoved = hypot(now.x - pointerAnchor.x, now.y - pointerAnchor.y) > 4
        }
        if pointerMoved && cursor != .on(index) { select(index) }
    }

    private func anchorPointer() {
        pointerAnchor = environment.mouseLocation()
        pointerMoved = false
    }

    // MARK: - 对选中应用的操作

    private func quitSelected() {
        guard case .on(let i) = cursor, let entry = entries[safe: i],
              !environment.neverQuit.contains(entry.app.bundleIdentifier ?? "") else { return }
        guard entry.app.terminate() else { return }
        anchorPointer()
        quitting.insert(entry.id.pid)
        for index in entries.indices where entries[index].id.pid == entry.id.pid {
            tiles[safe: index]?.alphaValue = Metrics.quittingAlpha
        }
        cursor = .left(i)
        refreshSelection()
    }

    private func hideSelected() {
        guard case .on(let i) = cursor, let entry = entries[safe: i] else { return }
        let hidden = entry.app.hide()
        if hidden || entry.app.isHidden { markHidden(entry.id.pid) }
        anchorPointer()
        cursor = .left(i)
        refreshSelection()
    }

    private func markHidden(_ pid: pid_t) {
        if let list = windowList, var parents = list.parents {
            for i in parents.indices where parents[i].id.pid == pid {
                parents[i].isHidden = true
                parents[i].onscreenCount = 0
            }
            list.parents = parents
        }
        var changed = false
        for i in entries.indices where entries[i].id.pid == pid && !entries[i].isHidden {
            entries[i].onscreenCount = 0
            entries[i].isHidden = true
            tiles[safe: i]?.markHidden(name: entries[i].spokenName(for: .hidden), index: i, count: entries.count)
            if cursor == .on(i) { changed = true }
        }
        if changed { refreshSelection() }
    }

    /// 应用退出后从后往前移除它的所有格子，选中的其他窗口仍保持选中。
    private func remove(pid: pid_t) {
        guard isActive else { return }
        if let list = windowList {
            if list.group.pid == pid { returnToApps() }
            else { list.parents?.removeAll { $0.id.pid == pid } }
        }
        guard entries.contains(where: { $0.id.pid == pid }) else { return }
        for index in entries.indices.reversed() where entries[index].id.pid == pid {
            removeEntry(at: index)
        }
        guard !entries.isEmpty else { return dismiss() }
        if !tiles.isEmpty { layoutPanel() }
    }

    private func removeEntry(at gone: Int) {
        entries.remove(at: gone)
        switch cursor {
        case .on(let i): cursor = i == gone ? .gap(i) : .on(i > gone ? i - 1 : i)
        case .left(let i): cursor = i == gone ? .gap(i) : .left(i > gone ? i - 1 : i)
        case .gap(let i): cursor = .gap(i > gone ? i - 1 : i)
        }
    }

    // MARK: - 确认跳转

    private func commit() {
        guard isActive else { return }
        // 窗口尚未列出时，松键不能误跳到同一应用的另一个窗口。
        if pending?.movement.windowSteps != nil || windowNotice == .loading || windowNotice == .unavailable {
            return dismiss(keepingCommitted: true)
        }
        if let pending {
            pending.committed.append(pending.movement)
            if let activation {
                // 已经松键确认，旧跳转不能趁查询尚未返回时补跳。只保留它作为回切基准。
                pending.preceding = activation
                self.activation = nil
                environment.cancelActivation()
            }
            isActive = false
            stopMonitors()
            return
        }
        var target: AppEntry?
        if case .on(let i) = cursor { target = entries[safe: i] }
        if let observedFront { mru.recordFront(observedFront, in: windowList?.parents ?? entries) }
        dismiss()
        if let target { jump(to: target, from: origin) }
    }

    private func jump(to target: AppEntry, from source: AppEntry.ID?) {
        guard !target.app.isTerminated else { return }
        let intent = Activation(from: source, to: target.id)
        activation = intent
        lastJump = Date()
        environment.activate(target) { [weak self] success in
            guard let self, self.activation === intent else { return }
            self.activation = nil
            if success, self.environment.frontmostPid() == intent.to.pid { self.mru.touch(intent.to) }
        }
    }

    // MARK: - 面板 UI

    private func ensurePanel() -> NSPanel {
        if let p = panel { return p }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 112),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.animationBehavior = .none // 出现和消失都要干脆，默认的淡出要拖约 0.25 秒

        // 关键：NSVisualEffectView 的系统材质不受自身 layer 圆角裁剪，
        // 必须用容器 layer（masksToBounds）裁切子视图，圆角外才会真正透明
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 112))
        container.wantsLayer = true
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true

        // 不强制深色：跟随系统外观（浅色模式 = 浅磨砂，与系统切换器一致）
        let ev = NSVisualEffectView(frame: container.bounds)
        ev.material = .menu
        ev.blendingMode = .behindWindow
        ev.state = .active
        ev.autoresizingMask = [.width, .height]
        container.addSubview(ev)
        p.contentView = container

        let label = NSTextField(labelWithString: "")
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        ev.addSubview(label)

        panel = p
        effectView = ev
        nameLabel = label
        return p
    }

    private func layoutPanel() {
        guard let panelScreen else { return }
        let visible = panelScreen.visibleFrame
        if panelDisplay == nil, let position = entries.first(where: { $0.position != nil })?.position {
            if position.displays == ["MAIN"], NSScreen.screens.count == 1 {
                panelDisplay = "MAIN"
            } else {
                panelDisplay = WindowIndicator.displayIdentifier(for: panelScreen)
            }
        }
        let panel = ensurePanel()
        let reuse = isPreviewing && tiles.count == entries.count
        if !reuse {
            tiles.forEach { $0.removeFromSuperview() }
            tiles.removeAll()
        }
        anchorPointer()

        let count = CGFloat(entries.count)
        let gapRatio = Metrics.gap / Metrics.tile
        let row = count + (count - 1) * gapRatio // 一行有多宽，以图标的边长为单位
        // 调大之后屏幕放不下时，整个面板停在刚好放得下的大小
        let largest = (visible.width - Metrics.screenMargin * 2) / (Metrics.tile * row + Metrics.pad * 2)
        let limit = max(Self.scaleRange.lowerBound, largest)
        let scale = min(self.scale, limit)
        let pad = (Metrics.pad * scale).rounded()
        // 用上限处的留白计算固定容量，避免拖大时留白进位、图标反而缩小。
        let reserved = (Metrics.pad * min(limit, Self.scaleRange.upperBound)).rounded()
        let available = visible.width - (Metrics.screenMargin + reserved) * 2
        let wanted = (Metrics.tile * self.scale).rounded()
        let tile = min((Metrics.tile * scale).rounded(), (available / row).rounded(.down))
        fillsScreen = tile < wanted

        nameScale = max(scale, Metrics.minNameFont / Metrics.nameFont)
        nameLabel?.font = .systemFont(ofSize: Metrics.nameFont * nameScale, weight: .medium)
        let nameRow = (Metrics.nameRow * nameScale).rounded()

        let step = tile * (1 + gapRatio)
        let content = step * (count - 1) + tile
        let minimumWidth = windowList?.parents == nil ? Metrics.minWidth : 360
        let width = max(content + pad * 2, min(minimumWidth * nameScale, visible.width)).rounded()
        let height = tile + pad * 2 + nameRow

        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: panelY(height: height, in: visible).rounded(),
                           width: width, height: height)
        let corner = Metrics.corner * scale
        let frameChanged = panel.frame != frame
        let cornerChanged = panel.contentView?.layer?.cornerRadius != corner
        if reuse, !frameChanged, !cornerChanged { return }
        if frameChanged { panel.setFrame(frame, display: false) }
        if cornerChanged { panel.contentView?.layer?.cornerRadius = corner }

        let left = (width - content) / 2
        var icons: [pid_t: NSImage?] = [:]
        for (i, entry) in entries.enumerated() {
            let origin = NSPoint(x: (left + CGFloat(i) * step).rounded(), y: pad + nameRow)
            if reuse {
                tiles[i].resize(to: tile)
                tiles[i].setFrameOrigin(origin)
                continue
            }
            let indicator = entry.indicator(on: panelDisplay)
            let pid = entry.app.processIdentifier
            let icon: NSImage?
            if let cached = icons[pid] {
                icon = cached
            } else {
                icon = entry.app.icon
                icons.updateValue(icon, forKey: pid)
            }
            let view = TileView(name: entry.spokenName(for: indicator), icon: icon, size: tile,
                                indicator: indicator, isFullScreen: entry.fullScreenIndex != nil,
                                index: i, count: entries.count, windowNumber: entry.choice?.index)
            view.setFrameOrigin(origin)
            if quitting.contains(entry.app.processIdentifier) { view.alphaValue = Metrics.quittingAlpha }
            if !isPreviewing {
                view.onHover = { [weak self] in self?.hover(i) }
                view.onClick = { [weak self, weak view] in
                    guard let self, self.isPanelShown, let view, self.tiles[safe: i] === view else { return }
                    self.select(i)
                    self.commit()
                }
            }
            effectView?.addSubview(view)
            tiles.append(view)
        }
        refreshSelection()
        if frameChanged || cornerChanged { panel.invalidateShadow() }
    }

    private func refreshSelection() {
        announceSelection()
        for (i, tile) in tiles.enumerated() { tile.isSelected = cursor == .on(i) }

        guard let nameLabel, let host = effectView, case .on(let i) = cursor, let tile = tiles[safe: i] else {
            nameLabel?.isHidden = true
            return
        }
        nameLabel.isHidden = false
        let entry = entries[safe: i]
        nameLabel.lineBreakMode = entry?.fullScreenIndex == nil && entry?.choice == nil && tile.indicator == .visible
            ? .byTruncatingTail : .byTruncatingMiddle
        nameLabel.stringValue = windowMessage ?? entry?.caption(for: tile.indicator) ?? ""
        let inset = Metrics.nameInset * nameScale
        let size = nameLabel.cell?.cellSize ?? nameLabel.fittingSize
        let width = min(size.width.rounded(.up), host.bounds.width - inset * 2)
        let x = min(max(tile.frame.midX - width / 2, inset), host.bounds.width - inset - width)
        // 图标下方的空白，名字上面留四成、下面留六成
        let y = (tile.frame.minY - size.height) * 0.59
        nameLabel.frame = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: size.height)
    }

    // MARK: - 切换期间的监听

    private func startMonitors() {
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
                [weak self] _ in
                // 切换途中换了桌面，列表已经过时，收起面板。但跳到别的桌面有动画，这个通知可能迟到：
                // 刚跳转完马上又按 ⌘Tab 时，不能让它把新的一次切换取消掉
                guard let self, Date().timeIntervalSince(self.lastJump) > 1 else { return }
                self.dismiss()
            },
            center.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.markHidden(app.processIdentifier)
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.remove(pid: app.processIdentifier)
            },
        ]
        guard !debugStayVisible else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self else { return }
            let frame = self.isPanelShown ? self.panel?.frame ?? .zero : .zero
            if !frame.insetBy(dx: 24, dy: 24).contains(NSEvent.mouseLocation) { self.dismiss() }
        }
        // 兜底：松开 ⌘ 的事件可能丢失（拦截被系统暂停、进入密码输入状态等），面板不能因此
        // 一直开着、占住整个键盘。连续两次都没按着才收起，避免抢在正常的松开事件前面
        releaseMisses = 0
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.releaseMisses = self.environment.isCommandHeld() ? 0 : self.releaseMisses + 1
            if self.releaseMisses >= 2 { self.dismiss() }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseGuard = timer
    }

    private func stopMonitors() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m); outsideClickMonitor = nil }
        releaseGuard?.invalidate()
        releaseGuard = nil
    }
}

#if TESTING
// 回归测试的观察口（见 Tests/），不会编译进正式版
extension SwitcherController {
    var testHasPanel: Bool { panel != nil }
    var testNames: [String] { entries.map(\.displayName) }
    var testTiles: [TileView] { tiles }
    var testTarget: Int? {
        guard case .on(let i) = cursor else { return nil }
        return entries[safe: i]?.targetWindow
    }
    var testPanel: NSPanel { ensurePanel() }
    var testNameLabel: NSTextField? { nameLabel }
    var testSelection: String? {
        if case .on(let i) = cursor { return testNames[safe: i] }
        return nil
    }
    var testIndicators: [WindowIndicator] { tiles.map(\.indicator) }
    func testNames(marked indicator: WindowIndicator) -> [String] {
        zip(testNames, testIndicators).filter { $0.1 == indicator }.map(\.0)
    }
    func testAlpha(of name: String) -> CGFloat? { zip(testNames, tiles).first { $0.0 == name }?.1.alphaValue }
    func testReveal() { reveal() }
    func testHover(_ index: Int) { hover(index) }
}
#endif
