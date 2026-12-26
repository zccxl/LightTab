import AppKit

/// 菜单开关、权限变化、权限窗口。会真的装上一小会儿按键拦截，期间 ⌘Tab 由测试进程接管，行为与正式版相同
func testApp() {
    let defaults = UserDefaults.standard, interceptKey = "LightTab.interceptEnabled"
    let scaleKey = "LightTab.panelScale"
    let oldMarks = "LightTab.hiddenWindowNumbers", oldLog = "/tmp/lighttab_trace.log"
    defaults.removeObject(forKey: interceptKey)
    defaults.set([1, 2], forKey: oldMarks)
    defaults.set(1.4, forKey: scaleKey)
    if !FileManager.default.fileExists(atPath: oldLog) { FileManager.default.createFile(atPath: oldLog, contents: Data()) }

    let delegate = AppDelegate()
    NSApp.delegate = delegate
    delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    var intercepting: Bool { HotkeyTap.shared?.installed == true }
    func toggle() { delegate.testToggleIntercept(); spin(0.05) }
    func watchdog() { delegate.testFireWatchdog(); spin(0.05) }

    check("启动后开始拦截 ⌘Tab", intercepting)
    check("清掉旧版本留下的使用日志和窗口标记",
          !FileManager.default.fileExists(atPath: oldLog) && defaults.object(forKey: oldMarks) == nil)

    // 菜单里的“面板大小”。面板全透明，只看状态
    let switcher = delegate.testSwitcher
    switcher.testPanel.alphaValue = 0
    switcher.testPanel.ignoresMouseEvents = true
    if let menu = delegate.testMenu, let size = delegate.testSizeView {
        func open() { menu.delegate?.menuWillOpen?(menu) }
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
        check("拖到默认大小附近会吸附过去", switcher.scale == 1 && size.testValue == 1 && size.testStatus.hasPrefix("默认"),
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
    check("运行中「辅助功能」被撤销：立刻拆掉拦截", !intercepting)
    Permissions.simulated = nil
    watchdog()
    check("重新授权：自动恢复拦截", intercepting)

    let window = delegate.testOpenPermissions()
    window?.alphaValue = 0
    spin(2.6)
    check("从菜单打开的权限窗口不会自己关掉", window?.isVisible == true)
    window?.close()

    let firstRun = OnboardingWindowController()
    firstRun.checkInterception = { .active }
    firstRun.window?.alphaValue = 0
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
    window?.close()
    toggle()
    check("缺少权限时也能关闭替换开关", !intercepting && defaults.object(forKey: interceptKey) as? Bool == false)
    Permissions.simulated = nil
    toggle()
    delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    check("退出时拆掉拦截", !intercepting)
    defaults.removeObject(forKey: interceptKey)
}
