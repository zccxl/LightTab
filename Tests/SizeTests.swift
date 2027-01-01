import AppKit

/// 面板大小：各种大小下的排版、调大小时的预览。用只有图标的样品应用，面板全透明，不影响用户
func testSize() {
    guard let screen = testScreen else { skip("没有屏幕") }
    let icons = sampleApps()
    var jumps = 0

    func makeSwitcher(_ count: Int, on visible: NSScreen = screen) -> SwitcherController {
        var environment = SwitcherEnvironment.live
        environment.apps = { ready in
            ready((0..<count).map { AppEntry(app: SampleApp(icons[$0 % icons.count], pid: pid_t($0 + 1)), windowCount: 1, onscreenCount: 1) })
        }
        environment.screen = { visible }
        environment.frontmostPid = { 1 }
        environment.isCommandHeld = { true }
        environment.activate = { _, _ in jumps += 1 }
        let history = MRU()
        for i in (0..<count).reversed() { history.touch(pid_t(i + 1)) }
        let switcher = SwitcherController(mru: history, environment: environment)
        switcher.testPanel.alphaValue = 0
        switcher.testPanel.ignoresMouseEvents = true
        return switcher
    }
    func send(_ key: Int, _ switcher: SwitcherController, _ flags: CGEventFlags = .maskCommand) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true)!
        event.flags = flags
        return switcher.handle(event: event, type: .keyDown) == nil
    }

    let six = makeSwitcher(6)
    func size(at scale: CGFloat) -> (panel: NSSize, tile: CGFloat, font: CGFloat) {
        six.scale = scale
        six.preview()
        return (six.testPanel.frame.size, six.testTiles[0].frame.width, six.testNameLabel?.font?.pointSize ?? 0)
    }
    let normal = size(at: 1)
    check("默认大小和以前一样：图标 115，面板 786 × 171", normal.tile == 115 && normal.panel == NSSize(width: 786, height: 171), "\(normal)")
    let firstView = six.testTiles.first
    let small = size(at: 0.6)
    check("拖动时复用图标视图", firstView === six.testTiles.first)
    check("最小：图标 69，应用名不小于 11 号字", small.tile == 69 && small.font == 11, "\(small)")
    let large = size(at: 1.5)
    check("放大到 150%：图标、留白、应用名一起变大",
          large.tile == 173 && abs(large.panel.width / normal.panel.width - 1.5) < 0.01
              && abs(large.panel.height / normal.panel.height - 1.5) < 0.01 && large.font == 19.5, "\(large)")
    check("……还没占满屏幕", !six.fillsScreen)
    six.endPreview()

    // 每种大小、每种数量都排一遍
    var problems: [String] = [], widest: CGFloat = 0, setback: CGFloat = 0
    for visible in NSScreen.screens {
        for count in 1...40 {
            let switcher = makeSwitcher(count, on: visible)
            var last: CGFloat = 0
            for percent in stride(from: 60, through: 180, by: 5) {
                switcher.scale = CGFloat(percent) / 100
                switcher.preview()
                let panel = switcher.testPanel.frame, tiles = switcher.testTiles, label = switcher.testNameLabel!.frame
                let bounds = NSRect(origin: .zero, size: panel.size), at = "\(visible.localizedName) \(count) 个 \(percent)%"
                widest = max(widest, panel.width / visible.visibleFrame.width)
                if !visible.visibleFrame.contains(panel) { problems.append("\(at) 超出屏幕") }
                if !tiles.allSatisfy({ bounds.contains($0.frame) }) { problems.append("\(at) 图标超出面板") }
                if zip(tiles, tiles.dropFirst()).contains(where: { $0.frame.maxX > $1.frame.minX }) { problems.append("\(at) 图标重叠") }
                if !bounds.contains(label) || label.maxY > tiles[0].frame.minY || label.minY < 4 { problems.append("\(at) 应用名位置不对 \(label)") }
                // 到达宽度上限后，继续拖动也不能变小。
                setback = max(setback, last - tiles[0].frame.width)
                if tiles[0].frame.width < last { problems.append("\(at) 调大反而变小") }
                last = tiles[0].frame.width
            }
            switcher.endPreview()
        }
    }
    check("\(NSScreen.screens.count) 块屏幕、1～40 个应用、60%～180%：都放得下，不重叠，越调越大", problems.isEmpty,
          "\(problems.count) 处，例如 \(problems.prefix(4))")
    note(String(format: "最宽时占屏幕的 %.0f%%；调大时图标最多变小 %.0f 点", widest * 100, setback))

    let many = makeSwitcher(20)
    many.scale = 1.8
    many.preview()
    check("20 个应用调到最大：提示屏幕已占满", many.fillsScreen)
    many.endPreview()

    // 预览只是展示
    six.scale = 1.2
    six.preview()
    check("预览：面板显示出来，但不算在切换", six.testPanel.isVisible && six.isPreviewing && !six.isActive)
    check("……不拦截按键", !send(Keys.right, six, []) && !send(Keys.q, six))
    six.testTiles[3].onHover?()
    six.testTiles[3].onClick?()
    check("预览图标不接受辅助功能按压", !six.testTiles[3].accessibilityPerformPress())
    check("……点图标不会跳转", jumps == 0 && six.isPreviewing)
    check("……这时按 ⌘Tab：照常开始切换", send(Keys.tab, six) && six.isActive && !six.isPreviewing && !six.testPanel.isVisible)
    six.preview()
    check("……切换当中不会再插进来预览", six.isActive && !six.isPreviewing)
    six.testReveal()
    check("……面板用的是新大小", six.testTiles.first?.frame.width == 138, "\(six.testTiles.first?.frame.width ?? 0)")
    let selected = six.testTiles[1]
    check("辅助功能能识别当前选中项和序号", selected.isAccessibilitySelected()
          && selected.accessibilityLabel() == WindowIndicator.visible.accessibilityLabel(for: icons[1].name, index: 1, count: 6))
    let initialSubviews = selected.subviews.count
    for _ in 0..<2 { selected.markHidden(name: icons[1].name, index: 1, count: 6) }
    check("普通图标隐藏后只添加一个角标，同步更新旁白",
          selected.subviews.count == initialSubviews + 1 && selected.indicator == .hidden
              && selected.accessibilityLabel() == WindowIndicator.hidden.accessibilityLabel(for: icons[1].name, index: 1, count: 6))
    _ = send(Keys.escape, six)
    six.preview()
    six.endPreview()
    check("收起预览：面板消失，图标都释放了", !six.testPanel.isVisible && six.testTiles.isEmpty)

    // 菜单在鼠标旁边弹出时可能正好在屏幕中间，面板要让开
    var covered: [String] = [], jumped: [String] = [], centered = 0, total = 0
    for visible in NSScreen.screens {
        let switcher = makeSwitcher(6, on: visible), area = visible.visibleFrame, menuSize = NSSize(width: 253, height: 217)
        for step in 0...20 {
            let y = area.minY + (area.height - menuSize.height) * CGFloat(step) / 20
            let menu = NSRect(origin: NSPoint(x: area.midX - 100, y: y), size: menuSize)
            var side: Bool?
            for percent in stride(from: 60, through: 180, by: 10) {
                switcher.scale = CGFloat(percent) / 100
                switcher.preview(avoiding: menu)
                let panel = switcher.testPanel.frame, at = "\(visible.localizedName) 菜单高度 \(step * 5)% 面板 \(percent)%"
                if panel.intersects(menu) || !area.contains(panel) { covered.append(at) }
                if let side, side != (panel.midY > menu.midY) { jumped.append(at) }
                side = panel.midY > menu.midY
                total += 1
                if abs(panel.midY - area.midY) <= 1 { centered += 1 }
            }
        }
        switcher.endPreview()
        switcher.preview()
        if abs(switcher.testPanel.frame.midY - area.midY) > 1 { jumped.append("\(visible.localizedName) 没有回到正中") }
        switcher.endPreview()
    }
    check("预览的面板不会被菜单挡住", covered.isEmpty, "\(covered.count) 处，例如 \(covered.prefix(3))")
    check("……拖动过程中不会跳到另一边，菜单不碍事时仍在正中", jumped.isEmpty && centered > 0 && centered < total, "\(jumped.prefix(3)) \(centered)/\(total)")

    let none = makeSwitcher(0)
    none.preview()
    check("一个窗口都没有时也有样子可看", none.testTiles.count == 1 && none.testPanel.isVisible)
    none.endPreview()

    six.scale = 1
    six.preview()
    var costs: [Double] = []
    for percent in stride(from: 60, through: 180, by: 1) {
        six.scale = CGFloat(percent) / 100
        costs.append(milliseconds { six.preview(); six.testPanel.displayIfNeeded() })
        spin(0.002)
    }
    six.endPreview()
    let sorted = costs.sorted(), median = sorted[sorted.count / 2]
    let budget = 1000.0 / 60
    check("拖动滑块时中位耗时低于一帧", median < budget, "中位 \(median) 毫秒")
    note(String(format: "滑块中位 %.1f 毫秒，P95 %.1f 毫秒，超过 16.67 毫秒 %d/%d 次",
                median, sorted[sorted.count * 95 / 100], costs.filter { $0 > budget }.count, costs.count))
    check("预览结束后保留面板供连续切换，空闲后释放", six.testHasPanel && waitUntil(14) { !six.testHasPanel })
    six.testPanel.alphaValue = 0
    six.testPanel.ignoresMouseEvents = true
    six.preview()
    check("空闲释放后重新建立面板和图标", six.testPanel.isVisible && six.testTiles.count == 6)
    six.endPreview()
}
