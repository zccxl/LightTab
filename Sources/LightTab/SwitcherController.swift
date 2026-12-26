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
    private var tiles: [TileView] = []
    private var entries: [AppEntry] = []
    private var cursor = Cursor.on(0)
    /// 应用名这一行的缩放，见 `layoutPanel`
    private var nameScale: CGFloat = 1
    /// 读取快照期间也可能连按 Tab、松开 ⌘ 或取消。只接受同一次请求的回调。
    private final class Pending {
        var steps = 0
        var reveal = false
        var committed = false
    }
    private var pending: Pending?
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
            case Keys.enter: commit()
            case Keys.escape: dismiss()
            case Keys.q where isAction: quitSelected()
            case Keys.h where isAction: hideSelected()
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

    private func begin(backwards: Bool) {
        let revealAt = DispatchTime.now() + Self.revealDelay // 从按键算起，不受下面查询耗时的影响
        endPreview()
        let frontPid = environment.frontmostPid()
        if let frontPid { mru.touch(frontPid) }
        guard let screen = environment.screen() else { return }
        panelScreen = screen
        isActive = true
        let request = Pending()
        pending = request
        startMonitors()
        environment.apps(mru) { [weak self] apps in
            guard let self, self.pending === request else { return }
            self.pending = nil
            guard !apps.isEmpty else { return self.dismiss() }
            // 当前应用关了最后一个窗口时，第一项就是上一个应用。
            let next = apps[0].id.pid == frontPid ? min(1, apps.count - 1) : 0
            let start = backwards ? apps.count - 1 : next
            let index = ((start + request.steps) % apps.count + apps.count) % apps.count
            if request.committed {
                self.jump(to: apps[index])
                return
            }
            self.entries = apps
            self.cursor = .on(index)
            if request.reveal || DispatchTime.now() >= revealAt {
                self.reveal()
            } else {
                self.scheduleReveal(at: revealAt)
            }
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
    }

    private func cancelRevealTimer() {
        revealTimer?.cancel()
        revealTimer = nil
    }

    /// 收起面板，结束这次切换，不跳转
    func dismiss() {
        guard isActive || pending != nil else { return }
        pending = nil
        isActive = false
        isPanelShown = false
        cancelRevealTimer()
        stopMonitors()
        clearPanel()
    }

    private func clearPanel() {
        panel?.orderOut(nil)
        // 立即释放图标与视图，不把上一次呼出的内容留到下次
        tiles.forEach { $0.removeFromSuperview() }
        tiles.removeAll()
        entries.removeAll()
        quitting.removeAll()
        fillsScreen = false
    }

    // MARK: - 调大小时的预览

    /// 按现在的 `scale` 摆出面板，不被菜单挡住。这不是一次切换：不接管按键，点它、松开 ⌘ 都不会跳转
    func preview(avoiding menuFrame: NSRect? = nil, onReady: (() -> Void)? = nil) {
        guard !isActive else { return }
        self.menuFrame = menuFrame
        if isPreviewing {
            if !entries.isEmpty { layoutPanel() }
            return
        }
        panelScreen = environment.screen()
        isPreviewing = true
        previewRequest &+= 1
        let request = previewRequest
        environment.apps(mru) { [weak self] apps in
            guard let self, self.isPreviewing, self.previewRequest == request else { return }
            self.entries = apps.isEmpty ? [AppEntry(app: .current, windowCount: 1, onscreenCount: 1)] : apps
            self.cursor = .on(min(1, self.entries.count - 1))
            self.layoutPanel()
            self.panel?.orderFrontRegardless()
            onReady?()
        }
    }

    func endPreview() {
        guard isPreviewing else { return }
        isPreviewing = false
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

    private func select(_ index: Int) {
        cursor = .on(index)
        refreshSelection()
    }

    private func advance(by delta: Int) {
        if let pending {
            pending.steps += delta
            return
        }
        guard !entries.isEmpty else { return }
        let next: Int
        switch cursor {
        case .on(let i), .left(let i): next = i + delta
        case .gap(let i): next = delta > 0 ? i : i - 1
        }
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
        cursor = .left(i)
        refreshSelection()
    }

    private func markHidden(_ pid: pid_t) {
        for i in entries.indices where entries[i].id.pid == pid {
            entries[i].onscreenCount = 0
            tiles[safe: i]?.showsDot = true
        }
    }

    /// 应用退出后从后往前移除它的所有格子，选中的其他窗口仍保持选中。
    private func remove(pid: pid_t) {
        guard isActive, entries.contains(where: { $0.id.pid == pid }) else { return }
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
        if let pending {
            pending.committed = true
            isActive = false
            stopMonitors()
            return
        }
        var target: AppEntry?
        if case .on(let i) = cursor { target = entries[safe: i] }
        dismiss()
        if let target { jump(to: target) }
    }

    private func jump(to target: AppEntry) {
        guard !target.app.isTerminated else { return }
        mru.touch(target.id)
        lastJump = Date()
        environment.activate(target)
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
        guard let visible = panelScreen?.visibleFrame else { return }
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
        let width = max(content + pad * 2, Metrics.minWidth * nameScale).rounded()
        let height = tile + pad * 2 + nameRow

        let frame = NSRect(x: (visible.midX - width / 2).rounded(), y: panelY(height: height, in: visible).rounded(),
                           width: width, height: height)
        let corner = Metrics.corner * scale
        if reuse, panel.frame == frame, panel.contentView?.layer?.cornerRadius == corner { return }
        panel.setFrame(frame, display: false)
        panel.contentView?.layer?.cornerRadius = corner

        let left = (width - content) / 2
        for (i, entry) in entries.enumerated() {
            let origin = NSPoint(x: (left + CGFloat(i) * step).rounded(), y: pad + nameRow)
            if reuse {
                tiles[i].resize(to: tile)
                tiles[i].setFrameOrigin(origin)
                continue
            }
            let view = TileView(name: entry.displayName, icon: entry.app.icon, size: tile,
                                showsDot: entry.onscreenCount == 0, isFullScreen: entry.fullScreenIndex != nil)
            view.setFrameOrigin(origin)
            if quitting.contains(entry.app.processIdentifier) { view.alphaValue = Metrics.quittingAlpha }
            view.onHover = { [weak self] in self?.hover(i) }
            view.onClick = { [weak self] in
                guard let self, self.isActive else { return }
                self.select(i)
                self.commit()
            }
            effectView?.addSubview(view)
            tiles.append(view)
        }
        refreshSelection()
        panel.invalidateShadow()
    }

    private func refreshSelection() {
        for (i, tile) in tiles.enumerated() { tile.isSelected = cursor == .on(i) }

        guard let nameLabel, let host = effectView, case .on(let i) = cursor, let tile = tiles[safe: i] else {
            nameLabel?.isHidden = true
            return
        }
        nameLabel.isHidden = false
        let entry = entries[safe: i]
        nameLabel.lineBreakMode = entry?.fullScreenIndex == nil ? .byTruncatingTail : .byTruncatingMiddle
        nameLabel.stringValue = entry?.displayName ?? ""
        nameLabel.sizeToFit()
        let inset = Metrics.nameInset * nameScale, size = nameLabel.frame.size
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
    var testDots: [String] { zip(testNames, tiles).filter(\.1.showsDot).map(\.0) }
    func testAlpha(of name: String) -> CGFloat? { zip(testNames, tiles).first { $0.0 == name }?.1.alphaValue }
    func testReveal() { reveal() }
}
#endif
