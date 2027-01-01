import AppKit

/// 检查已安装、正在运行的 LightTab，发送的是真实的按键：先按住 ⌘Tab 看面板有没有弹出来，按 Esc 取消；
/// 再在两个假应用之间快速来回切换，检查单次松键的延迟和独立双击的最终焦点。
/// 最后打开菜单，用真实的鼠标拖一下“面板大小”，测完恢复用户原来的大小和鼠标位置
func testLive() {
    guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.zxl.LightTab" }),
          let path = app.bundleURL?.path else { skip("LightTab 没有在运行") }
    let pid = app.processIdentifier
    let version = Bundle(path: path)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    note("LightTab \(version)，\(path)")

    check("签名有效", runTool("/usr/bin/codesign", ["--verify", "--strict", path]).isEmpty)
    // 临时签名显示为 (adhoc,runtime)，自签名显示为 (runtime)。
    let signature = runTool("/usr/bin/codesign", ["-dv", path])
    let flags = signature.split(separator: "\n").first { $0.hasPrefix("CodeDirectory ") }
    check("开启了强化运行时", flags?.split(whereSeparator: { "(),".contains($0) }).contains("runtime") == true)

    var count: UInt32 = 0
    CGGetEventTapList(0, nil, &count)
    var taps = [CGEventTapInformation](repeating: .init(), count: Int(count))
    CGGetEventTapList(count, &taps, &count)
    guard taps.contains(where: { $0.tappingProcess == pid && $0.enabled && $0.options == .defaultTap }) else {
        return check("正在拦截 ⌘Tab", false, "没有拦截：菜单里可能关闭了替换，或者缺少控制其他应用的权限")
    }
    check("正在拦截 ⌘Tab", true)

    let one = DummyApp("LTOne"), two = DummyApp("LTTwo")
    DummyApp.launch(one, two)
    waitForIdleUser(seconds: 4, upTo: 90)
    guard let before = NSWorkspace.shared.frontmostApplication else { return }
    let command: CGKeyCode = 55, tab = CGKeyCode(Keys.tab), escape = CGKeyCode(Keys.escape)
    func post(_ key: CGKeyCode, down: Bool, _ flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: key, keyDown: down)!
        if key == command { event.type = .flagsChanged }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
    var panelShown: Bool { windowsOnScreen(of: pid).values.contains(NSWindow.Level.statusBar.rawValue) }
    var front: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    let original = front
    post(command, down: true, .maskCommand)
    usleep(20_000)
    post(tab, down: true, .maskCommand)
    let appeared = milliseconds { waitUntil(1.5) { panelShown } }, shown = panelShown
    post(tab, down: false, .maskCommand)
    usleep(150_000)
    post(escape, down: true, .maskCommand)
    let vanished = milliseconds { waitUntil(1.5) { !panelShown } }, gone = !panelShown
    post(escape, down: false, .maskCommand)
    post(command, down: false, [])
    spin(0.3)

    let expected = SwitcherController.revealDelay * 1000
    check("按住真实的 ⌘Tab：\(Int(appeared)) 毫秒后弹出面板", shown && appeared > expected - 20 && appeared < expected + 150)
    check("Esc：面板 \(Int(vanished)) 毫秒内消失", gone && vanished < 120)
    check("没有跳转", front == original)

    for app in [one, two] { // 让它们成为最近用过的两个应用
        DockActivator.activate(app.process)
        waitUntil(2) { front == app.pid }
        spin(0.3)
    }
    func quickTap(held: useconds_t) {
        post(command, down: true, .maskCommand)
        post(tab, down: true, .maskCommand)
        post(tab, down: false, .maskCommand)
        usleep(held)
        post(command, down: false, [])
    }
    func measureTaps(held: useconds_t) -> Bool {
        var times: [Double] = []
        var flashed = false
        for index in 0..<20 {
            let source = index.isMultiple(of: 2) ? two : one
            let target = index.isMultiple(of: 2) ? one : two
            guard front == source.pid, target.isRunning else { break }
            quickTap(held: held)
            let elapsed = milliseconds {
                let deadline = Date().addingTimeInterval(1)
                while front != target.pid && Date() < deadline {
                    if !flashed { flashed = panelShown }
                    spin(0.002)
                }
            }
            waitUntil(0.09) { flashed = flashed || panelShown; return false }
            guard front == target.pid else { break }
            times.append(elapsed)
        }
        let passed = times.count == 20 && !flashed
        check("同桌面按住 \(held / 1000) 毫秒，快切 \(times.count)/20 次到达目标，面板未闪现", passed)
        if !times.isEmpty {
            let sorted = times.sorted(), p95 = Int(ceil(Double(times.count) * 0.95)) - 1
            note(String(format: "松键到前台 P50 %.1f 毫秒，P95 %.1f 毫秒，最慢 %.1f 毫秒",
                        sorted[times.count / 2], sorted[p95], sorted.last!))
        }
        return passed
    }
    let singlesPassed = measureTaps(held: 50_000) && measureTaps(held: 5_000)
    let gaps: [useconds_t] = [0, 5_000, 12_000, 25_000, 50_000, 80_000]
    var returned = 0
    for gap in gaps {
        guard singlesPassed, front == two.pid, one.isRunning else { break }
        quickTap(held: 5_000)
        usleep(gap)
        quickTap(held: 5_000)
        spin(0.45)
        guard front == two.pid, !panelShown else { break }
        returned += 1
    }
    check("同桌面连续两次独立松键回到起点 \(returned)/\(gaps.count) 组", returned == gaps.count)
    giveFocusBack(to: before)

    // 菜单里的“面板大小”
    func frame(of level: NSWindow.Level) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == level.rawValue }
            .flatMap { $0[kCGWindowBounds as String] as? NSDictionary }.flatMap { CGRect(dictionaryRepresentation: $0) }
    }
    func frame(of level: NSWindow.Level, within limit: TimeInterval) -> CGRect? {
        waitUntil(limit) { frame(of: level) != nil }
        spin(0.1)
        return frame(of: level)
    }
    var panelSize: CGSize? { frame(of: .statusBar)?.size }
    /// 再打开一次 LightTab，等鼠标旁边弹出菜单，返回里面的滑块
    func openMenu() -> AXUIElement? {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
        guard let menu = frame(of: .popUpMenu, within: 3) else { return nil }
        for y in stride(from: menu.minY, to: menu.maxY, by: 5) { // 弹出式菜单不在应用的辅助功能树里，只能按位置找
            var element: AXUIElement?
            AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(menu.midX), Float(y), &element)
            if let element, axValue(element, kAXRoleAttribute) as? String == kAXSliderRole { return element }
        }
        return nil
    }
    func tapEscape() {
        post(escape, down: true, [])
        post(escape, down: false, [])
    }
    func value(_ slider: AXUIElement) -> Double { (axValue(slider, kAXValueAttribute) as? NSNumber)?.doubleValue ?? 0 }

    waitForIdleUser(seconds: 3, upTo: 60)
    let user = NSWorkspace.shared.frontmostApplication
    guard let slider = openMenu(), let position = axValue(slider, kAXPositionAttribute), let extent = axValue(slider, kAXSizeAttribute) else {
        tapEscape()
        return check("再打开一次 LightTab：鼠标旁边弹出菜单，里面有滑块", false)
    }
    check("再打开一次 LightTab：鼠标旁边弹出菜单，里面有滑块", true)
    var origin = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(position as! AXValue, .cgPoint, &origin)
    AXValueGetValue(extent as! AXValue, .cgSize, &size)
    let saved = value(slider), pointer = CGEvent(source: nil)?.location ?? .zero
    check("只打开菜单时不弹出预览", panelSize == nil)
    func mouse(_ type: CGEventType, _ fraction: CGFloat) {
        let point = CGPoint(x: origin.x + 12 + (size.width - 24) * fraction, y: origin.y + size.height * 0.4)
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: point,
                mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    var widths: [CGFloat] = [], values: [Double] = []
    mouse(.leftMouseDown, 0.05)
    for step in 0...30 {
        mouse(.leftMouseDragged, 0.05 + CGFloat(step) * 0.02)
        spin(0.016)
        if step % 5 == 0 {
            spin(0.06)
            widths.append(panelSize?.width ?? 0)
            values.append(value(slider))
        }
    }
    mouse(.leftMouseUp, 0.65)
    spin(0.1)
    CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
            mouseCursorPosition: pointer, mouseButton: .left)?.post(tap: .cghidEventTap)
    check("用真实的鼠标拖滑块：屏幕上的面板跟着变大",
          (widths.first ?? 0) > 0 && widths.last! > widths.first! && zip(widths, widths.dropFirst()).allSatisfy { $0 <= $1 },
          "宽度 \(widths) 滑块 \(values)")
    note("滑块 \(values.map { "\(Int(($0 * 100).rounded()))%" }.joined(separator: " → "))，面板宽 \(widths.map { "\(Int($0))" }.joined(separator: " → "))")
    AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, 0.8 as CFNumber)
    spin(0.1)
    tapEscape()
    check("关掉菜单：预览收起，焦点回到 \(user?.localizedName ?? "原来的应用")",
          waitUntil(1.5) { panelSize == nil && front == user?.processIdentifier }, "前台是 \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")

    post(command, down: true, .maskCommand)
    usleep(20_000)
    post(tab, down: true, .maskCommand)
    waitUntil(1.5) { panelShown }
    let height = panelSize?.height ?? 0
    post(tab, down: false, .maskCommand)
    post(escape, down: true, .maskCommand)
    post(escape, down: false, .maskCommand)
    post(command, down: false, [])
    check("之后按住 ⌘Tab：面板就是刚调的 80%", height == 137, "高 \(height)")

    spin(0.2)
    if let slider = openMenu() {
        AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, saved as CFNumber)
        spin(0.1)
        check("恢复你原来的大小（\(Int((saved * 100).rounded()))%）", abs(value(slider) - saved) < 0.001, "\(value(slider))")
    } else {
        check("恢复你原来的大小（\(saved)）", false, "菜单没有打开，请手动调回来")
    }
    tapEscape()
    spin(0.2)
}
