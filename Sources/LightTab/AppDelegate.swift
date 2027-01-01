import AppKit
import notify
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let interceptKey = "LightTab.interceptEnabled"
    private static let scaleKey = "LightTab.panelScale"

    private let mru = MRU()
    private lazy var switcher = SwitcherController(mru: mru)
    private let tap = HotkeyTap()
    private var statusItem: NSStatusItem?
    private var interceptItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var memoryItem: NSMenuItem?
    private var sizeView: PanelSizeView?
    private var isMenuOpen = false
    private let updates: UpdateController
    private var updateWindow: UpdateWindow?
    private var updateItems: (check: NSMenuItem, automatic: NSMenuItem, available: NSMenuItem)?
    // 懒创建：不弹权限引导就永远不构建这套窗口和约束
    private var onboarding: OnboardingWindowController?
    private func makeOnboarding() -> OnboardingWindowController {
        let controller = OnboardingWindowController()
        controller.onClose = { [weak self] in self?.onboarding = nil }
        controller.checkInterception = { [weak self] in
            guard let self else { return .blocked }
            if self.syncTap() { return self.tap.receivedShortcut ? .active : .verifying }
            return self.interceptEnabled ? .blocked : .turnedOff
        }
        return controller
    }
    private var watchdog: Timer?
    private var tccToken: Int32 = -1
    /// 旧系统允许在仅有输入监控时尝试一次。全局授权被撤销后必须先停止拦截。
    private var tapReliesOnAccessibility = false
    private var triedWithoutAccessibility = false

    init(updates: UpdateController? = nil) {
        self.updates = updates ?? UpdateController()
        super.init()
    }

    /// 用户要不要用 LightTab 替换系统切换器（菜单里的开关），重启后保持
    private var interceptEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.interceptKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.interceptKey) }
    }

    /// 用户在菜单里调的面板大小，重启后保持
    private var panelScale: CGFloat {
        get {
            let saved = UserDefaults.standard.object(forKey: Self.scaleKey) as? Double ?? 1
            guard saved.isFinite else { return 1 }
            return min(max(saved, SwitcherController.scaleRange.lowerBound), SwitcherController.scaleRange.upperBound)
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: Self.scaleKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        HotkeyTap.shared = tap
        tap.handler = switcher
        switcher.scale = panelScale
        removeLegacyData()
        installStatusItem()
        updates.onChange = { [weak self] in self?.refreshUpdateMenu() }
        updates.present = { [weak self] state in
            // Only an explicit click brings the window forward. The user may have
            // switched apps while the network request was in flight.
            self?.presentUpdate(state, activate: state == .checking)
        }
        updates.start()
        #if DEBUG
        runDebugFlags()
        #endif

        syncTap()
        if interceptEnabled && !(tap.installed && Permissions.axOK) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.interceptEnabled, !(self.tap.installed && Permissions.axOK),
                      self.onboarding?.window?.isVisible != true else { return }
                self.showOnboarding(closesWhenReady: true)
            }
        }

        // 授权或撤销授权时系统会立刻广播；权限状态可能稍后才生效，所以隔半秒再核对一次
        notify_register_dispatch("com.apple.tcc.access.changed", &tccToken, .main) { [weak self] _ in
            self?.syncTap()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.syncTap() }
        }

        // 自愈：tap 被系统禁用就重新启用（纯本地调用），漏掉广播时也能补上
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.syncTap() }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    /// 菜单栏图标可能被用户藏起来了，那时再打开一次 LightTab，就在鼠标旁边弹出同一个菜单
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 菜单关掉之前不会返回，所以放到这次系统事件处理完之后。不能放进主队列：
        // 那样菜单开着时主队列一直被占住，⌘Tab 的面板就弹不出来了
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.popUpMenu() }
        }
        return false
    }

    private func popUpMenu() {
        guard !isMenuOpen, let menu = statusItem?.menu else { return }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        NSApp.giveFocusBack() // 重新打开时，系统把 LightTab 变成了前台应用
    }

    func applicationWillTerminate(_ notification: Notification) {
        updates.stop()
        watchdog?.invalidate()
        notify_cancel(tccToken)
        switcher.tapWasInterrupted()
        tap.uninstall()
    }

    /// 让拦截状态符合“用户的开关 + 当前权限”。启动、开关、权限变化和看门狗都走这里。
    /// 返回拦截是否正在生效
    @discardableResult
    private func syncTap() -> Bool {
        let trusted = Permissions.axOK
        guard interceptEnabled, trusted || (!Permissions.scopedAccess && !tapReliesOnAccessibility) else {
            if tap.hasPort {
                switcher.tapWasInterrupted()
                tap.uninstall()
            }
            return false
        }
        if !trusted && !tap.hasPort {
            guard Permissions.listenOK, !triedWithoutAccessibility else { return false }
            triedWithoutAccessibility = true
        }
        if tap.hasPort && !tap.installed { switcher.tapWasInterrupted() }
        tapReliesOnAccessibility = trusted
        return tap.install()
    }

    /// 清掉旧版本留下的东西：/tmp 里的明文使用日志，和不再需要的窗口标记
    private func removeLegacyData() {
        unlink("/tmp/lighttab_trace.log")
        for key in ["LightTab.hiddenWindowNumbers", "LightTab.hiddenWindowNumbers.version"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - 菜单栏

    private func installStatusItem() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: "LightTab")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.imagePosition = .imageLeft
        item.menu = menu
        statusItem = item
        refreshUpdateMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.numberOfItems == 0 { buildMenu(menu) }
    }

    private func buildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let intercept = NSMenuItem(title: L10n.text("menu.replace"), action: #selector(toggleIntercept(_:)), keyEquivalent: "")
        let login = NSMenuItem(title: L10n.text("menu.login"), action: #selector(toggleLogin(_:)), keyEquivalent: "")
        let perm = NSMenuItem(title: L10n.text("menu.permissions"), action: #selector(showPermissions(_:)), keyEquivalent: "")
        let mem = NSMenuItem(title: L10n.text("menu.memory", "--"), action: nil, keyEquivalent: "")
        mem.isEnabled = false
        let size = NSMenuItem(), sizeView = PanelSizeView()
        sizeView.onChange = { [weak self] in self?.resizePanel(to: $0) ?? false }
        size.view = sizeView
        let quit = NSMenuItem(title: L10n.text("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let check = NSMenuItem(title: "", action: #selector(checkUpdates), keyEquivalent: "")
        let automatic = NSMenuItem(title: L10n.text("update.auto"), action: #selector(toggleAutomatic), keyEquivalent: "")
        automatic.toolTip = L10n.text("update.autoHelp")
        let available = NSMenuItem(title: "", action: #selector(showUpdate), keyEquivalent: "")

        for item in [intercept, login, perm, languageMenu(), NSMenuItem.separator(), size,
                     NSMenuItem.separator(), available, check, automatic,
                     NSMenuItem.separator(), mem, quit] {
            if item.action != nil && item !== quit { item.target = self }
            menu.addItem(item)
        }
        interceptItem = intercept
        loginItem = login
        memoryItem = mem
        self.sizeView = sizeView
        updateItems = (check, automatic, available)

        refreshUpdateMenu()
    }

    private func languageMenu() -> NSMenuItem {
        let item = NSMenuItem(title: L10n.text("menu.language"), action: nil, keyEquivalent: "")
        let languages = NSMenu()
        for language in Language.allCases {
            let option = languages.addItem(withTitle: language.title, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = language.rawValue
            option.state = language == Language.selection ? .on : .off
        }
        item.submenu = languages
        return item
    }

    @objc private func changeLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = Language(rawValue: raw),
              language != Language.selection else { return }
        Language.selection = language
        if let menu = statusItem?.menu { buildMenu(menu) }
        onboarding?.localize()
        if updateWindow?.window?.isVisible == true { updateWindow?.render() }
    }

    private func refreshUpdateMenu() {
        let title = updates.available.map { L10n.text("update.menuAvailable", $0.version) }
        statusItem?.button?.title = title == nil ? "" : "•"
        statusItem?.button?.toolTip = title ?? "LightTab"
        guard let updateItems else { return }
        updateItems.automatic.state = updates.automatic ? .on : .off
        updateItems.check.title = L10n.text(updates.checking ? "update.checking" : "update.check")
        updateItems.available.isHidden = title == nil
        if let title { updateItems.available.title = title }
    }

    @objc private func toggleAutomatic() { updates.automatic.toggle() }
    @objc private func checkUpdates() { updates.checkNow() }
    @objc private func showUpdate() {
        if updates.checking {
            updates.checkNow()
        } else if let release = updates.available {
            presentUpdate(.available(release), activate: true)
        }
    }

    private func presentUpdate(_ state: UpdateController.Presentation, activate: Bool) {
        if updateWindow == nil {
            let controller = UpdateWindow(updates: updates)
            controller.onClose = { [weak self] in self?.updateWindow = nil }
            updateWindow = controller
        }
        updateWindow?.show(state, activate: activate)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        refreshUpdateMenu()
        // 短横 = 开关开着，但还缺权限、没有真正生效
        interceptItem?.state = tap.installed ? .on : (interceptEnabled ? .mixed : .off)
        loginItem?.state = LoginItem.isEnabled ? .on : .off
        memoryItem?.title = L10n.text("menu.memory", String(format: "%.0f", MemoryFootprint.currentMB()))
        sizeView?.show(panelScale)
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        switcher.endPreview()
    }

    /// 拖动滑块时，把面板按新的大小摆在屏幕中间给用户看，菜单关掉才收起
    private func resizePanel(to scale: CGFloat) -> Bool {
        panelScale = scale
        switcher.scale = scale
        switcher.preview(avoiding: sizeView?.menuFrame) { [weak self] in
            guard let self else { return }
            self.sizeView?.show(self.panelScale, fillsScreen: self.switcher.fillsScreen)
        }
        return switcher.fillsScreen
    }

    @objc private func toggleIntercept(_ sender: NSMenuItem) {
        interceptEnabled.toggle()
        if !syncTap() && interceptEnabled { showOnboarding(closesWhenReady: true) }
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        LoginItem.setEnabled(!LoginItem.isEnabled)
    }

    @objc private func showPermissions(_ sender: NSMenuItem) { showOnboarding(closesWhenReady: false) }

    private func showOnboarding(closesWhenReady: Bool) {
        if onboarding == nil { onboarding = makeOnboarding() }
        onboarding?.show(closesWhenReady: closesWhenReady)
    }

    #if DEBUG
    // MARK: - 调试

    /// LightTab --show 直接弹出面板看样式；--stress N 反复呼出/收起 N 次查内存累积
    private func runDebugFlags() {
        let arguments = CommandLine.arguments
        if arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.switcher.showForDebug()
            }
        }
        if let index = arguments.firstIndex(of: "--stress"), let rounds = arguments[safe: index + 1].flatMap({ Int($0) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.runStress(rounds: rounds)
            }
        }
    }

    /// 压测：反复呼出/收起切换面板，验证无内存累积
    private func runStress(rounds: Int) {
        if rounds % 10 == 0 {
            print(String(format: "rounds=%d footprint=%.1fMB", rounds, MemoryFootprint.currentMB()))
        }
        guard rounds > 0 else {
            print(String(format: "stress done, footprint=%.1fMB", MemoryFootprint.currentMB()))
            exit(0)
        }
        switcher.showForDebug()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.switcher.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.runStress(rounds: rounds - 1)
            }
        }
    }
    #endif
}

#if TESTING
// 回归测试的观察口（见 Tests/），不会编译进正式版
extension AppDelegate {
    func testToggleIntercept() { toggleIntercept(NSMenuItem()) }
    func testFireWatchdog() { watchdog?.fire() }
    var testMenu: NSMenu? { statusItem?.menu }
    func testBuildMenu() -> NSMenu? {
        if statusItem == nil { installStatusItem() }
        if let menu = testMenu { menuNeedsUpdate(menu) }
        return testMenu
    }
    var testSizeView: PanelSizeView? { sizeView }
    var testSwitcher: SwitcherController { switcher }
    func testOpenPermissions() -> NSWindow? {
        showPermissions(NSMenuItem())
        return onboarding?.window
    }
}
#endif
