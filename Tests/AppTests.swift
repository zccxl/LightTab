import AppKit

/// 菜单开关、权限变化、权限窗口。会真的装上一小会儿按键拦截，期间 ⌘Tab 由测试进程接管，行为与正式版相同
@MainActor func testApp() {
    let defaults = UserDefaults.standard, interceptKey = "LightTab.interceptEnabled"
    let scaleKey = "LightTab.panelScale"
    let oldMarks = "LightTab.hiddenWindowNumbers", oldLog = "/tmp/lighttab_trace.log"
    defaults.removeObject(forKey: interceptKey)
    defaults.set([1, 2], forKey: oldMarks)
    defaults.set(1.4, forKey: scaleKey)
    if !FileManager.default.fileExists(atPath: oldLog) { FileManager.default.createFile(atPath: oldLog, contents: Data()) }

    let suite = "LightTab.MenuTests.\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    let updates = UpdateController(defaults: preferences, installed: "1.7.0") {
        try await Task.sleep(nanoseconds: 100_000_000)
        return UpdateRelease(tagName: "v1.8.0", body: "Notes\n---\n说明", draft: false, prerelease: false)
    }
    let delegate = AppDelegate(updates: updates)
    NSApp.delegate = delegate
    delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    var intercepting: Bool { HotkeyTap.shared?.installed == true }
    func toggle() { delegate.testToggleIntercept(); spin(0.05) }
    func watchdog() { delegate.testFireWatchdog(); spin(0.05) }

    check("启动后开始拦截 ⌘Tab", intercepting)
    HotkeyTap.shared?.testDisable()
    check("系统禁用拦截后不再显示为启用", !intercepting)
    watchdog()
    check("自检重新启用被暂停的拦截", intercepting)
    HotkeyTap.shared?.testInvalidate()
    watchdog()
    check("端口失效后重建拦截并重新等待快捷键验证", intercepting && HotkeyTap.shared?.receivedShortcut == false)
    check("清掉旧版本留下的使用日志和窗口标记",
          !FileManager.default.fileExists(atPath: oldLog) && defaults.object(forKey: oldMarks) == nil)

    // 菜单里的“面板大小”。面板全透明，只看状态
    let switcher = delegate.testSwitcher
    switcher.testPanel.alphaValue = 0
    switcher.testPanel.ignoresMouseEvents = true
    check("首次展开菜单前暂缓创建缩放控件", delegate.testSizeView == nil)
    if let menu = delegate.testMenu { menu.delegate?.menuNeedsUpdate?(menu) }
    if let menu = delegate.testMenu, let size = delegate.testSizeView {
        func open() {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.delegate?.menuWillOpen?(menu)
        }
        func close() { menu.delegate?.menuDidClose?(menu) }
        open()
        check("启动后沿用上次调的面板大小", switcher.scale == 1.4 && size.testValue == 1.4 && size.testStatus.hasPrefix("140%"),
              "\(switcher.scale) \(size.testValue) \(size.testStatus)")
        check("……只打开菜单、不动滑块：不弹出预览", !switcher.isPreviewing)
        size.testDrag(to: 0.753)
        check("拖动滑块：立刻生效、存下来，并弹出预览",
              switcher.scale == 0.75 && defaults.double(forKey: scaleKey) == 0.75 && size.testStatus.hasPrefix("75%")
                  && switcher.isPreviewing && waitUntil(1) { switcher.testPanel.isVisible }, "\(switcher.scale) \(size.testStatus)")
        size.testDrag(to: 1.03)
        check("拖到默认大小附近会吸附过去", switcher.scale == 1 && size.testValue == 1 && size.testStatus.hasPrefix(L10n.text("size.default")),
              "\(switcher.scale) \(size.testStatus)")
        close()
        check("关掉菜单：预览收起", !switcher.isPreviewing && !switcher.testPanel.isVisible)
        for (saved, expected) in [(99.0 as Any, 1.8), (-1.0, 0.6), ("坏数据", 1.0)] {
            defaults.set(saved, forKey: scaleKey)
            open()
            check("存的大小是 \(saved)：按 \(expected) 处理", size.testValue == expected, "\(size.testValue)")
            close()
        }
    } else {
        check("菜单里有“面板大小”", false)
    }
    defaults.removeObject(forKey: scaleKey)

    toggle()
    check("菜单里关闭替换：停止拦截", !intercepting)
    watchdog()
    watchdog()
    check("……定时自检不会擅自打开它", !intercepting)
    check("……重启后保持关闭", defaults.object(forKey: interceptKey) as? Bool == false)
    toggle()
    check("再次打开：恢复拦截", intercepting)

    Permissions.simulated = (accessibility: false, listening: true)
    watchdog()
    check("运行中全局授权被撤销：立刻拆掉拦截", !intercepting)
    Permissions.simulated = nil
    watchdog()
    check("重新授权：自动恢复拦截", intercepting)

    let window = delegate.testOpenPermissions()
    window?.alphaValue = 0
    if let menu = delegate.testMenu {
        testUpdateMenu(menu, updates: updates, permissions: window)
    }
    spin(2.6)
    check("从菜单打开的权限窗口不会自己关掉", window?.isVisible == true)
    window?.close()
    spin(0.1)
    let reopened = delegate.testOpenPermissions()
    reopened?.alphaValue = 0
    check("关闭权限窗口后释放控制器，再次打开时重建", reopened != nil && reopened !== window)
    reopened?.close()

    let firstRun = OnboardingWindowController()
    firstRun.checkInterception = { .verifying }
    firstRun.window?.alphaValue = 0
    firstRun.show(closesWhenReady: true)
    spin(1.7)
    check("尚未收到 ⌘Tab 时保留验证提示", firstRun.window?.isVisible == true)
    firstRun.checkInterception = { .active }
    firstRun.show(closesWhenReady: true)
    spin(0.8)
    let stayed = firstRun.window?.isVisible == true
    check("首次引导授权完成：先提示已就绪，再自动关闭", stayed && waitUntil(2) { firstRun.window?.isVisible == false })

    firstRun.show(closesWhenReady: true)
    firstRun.window?.close()
    firstRun.show(closesWhenReady: false)
    spin(1.7)
    check("重新打开权限窗口后，之前的自动关闭任务已取消", firstRun.window?.isVisible == true)
    firstRun.window?.close()

    toggle()
    Permissions.simulated = (accessibility: false, listening: false)
    toggle()
    delegate.testOpenPermissions()?.close()
    toggle()
    check("缺少权限时也能关闭替换开关", !intercepting && defaults.object(forKey: interceptKey) as? Bool == false)
    Permissions.simulated = nil
    toggle()
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    check("退出时拆掉拦截", !intercepting)
    defaults.removeObject(forKey: interceptKey)
}

@MainActor
private func testUpdateMenu(_ menu: NSMenu, updates: UpdateController, permissions: NSWindow?) {
    func choose(_ title: String) {
        guard let index = menu.items.firstIndex(where: { !$0.isHidden && $0.title == title }) else {
            return check("菜单包含 \(title)", false)
        }
        menu.performActionForItem(at: index)
    }
    func select(_ language: Language) {
        guard let submenu = menu.items.first(where: { $0.hasSubmenu })?.submenu,
              let index = submenu.items.firstIndex(where: { $0.representedObject as? String == language.rawValue }) else {
            return check("语言菜单包含 \(language.title)", false)
        }
        submenu.performActionForItem(at: index)
    }
    func windows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.title == L10n.text("update.title") }
    }
    func button(_ title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        for child in view.subviews {
            if let match = button(title, in: child) { return match }
        }
        return nil
    }

    let original = Language.selection
    defer { select(original) }
    select(.english)
    choose("Check Automatically")
    check("从菜单开启自动检查，发现新版只显示菜单提示",
          waitUntil(2) { updates.available != nil } && windows().isEmpty && updates.automatic)
    choose("LightTab 1.8.0 Available…")
    guard let window = windows().first, let view = window.contentView else {
        return check("从菜单打开更新窗口", false)
    }
    select(.chinese)
    check("切换语言后权限窗口、更新窗口和菜单立即同步",
          permissions?.title == "LightTab 权限设置" && window.title == "LightTab 软件更新" &&
          button("跳过此版本", in: view) != nil && menu.item(withTitle: "自动检查更新")?.state == .on)
    choose("检查更新…")
    choose("发现新版 1.8.0…")
    check("检查中点击旧提醒，仍只有一个可取消的窗口",
          windows().count == 1 && button("取消", in: view) != nil)
    window.close()
    spin(0.25)
    check("关闭后检查结束也不会重新弹窗", !updates.checking && windows().isEmpty)
    choose("自动检查更新")
    choose("发现新版 1.8.0…")
    guard let reopened = windows().first, let newView = reopened.contentView else {
        return check("重新打开更新窗口", false)
    }
    check("关闭更新窗口后释放控制器，再次打开时重建", reopened !== window)
    button("稍后提醒", in: newView)?.performClick(nil)
    check("从窗口推迟提醒，关闭窗口并隐藏菜单提示",
          !updates.automatic && windows().isEmpty && updates.available == nil &&
          menu.item(withTitle: "发现新版 1.8.0…")?.isHidden == true)
}
