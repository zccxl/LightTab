import AppKit

/// 使用与系统同形的快照，测试空间顺序、分屏关系及异常数据，不切换用户的桌面。
func testWindowPositions() {
    check("空间窗口号去重，空列表仍是有效结果",
          SpaceProbe.windowNumbers(in: [10, 11, 10] as CFArray) == [10, 11]
              && SpaceProbe.windowNumbers(in: [] as CFArray) == [])
    check("空间成员含非整数或无效字段时放弃整次结果",
          SpaceProbe.windowNumbers(in: [10, 11.5] as CFArray) == nil
              && SpaceProbe.windowNumbers(in: [10, NSNull()] as CFArray) == nil
              && SpaceProbe.windowNumbers(in: [NSNumber(value: UInt64.max)] as CFArray) == nil)
    let screen = "AAAAAAAA-1111-2222-3333-000000000001"
    let second = "BBBBBBBB-1111-2222-3333-000000000002"
    let app = SampleApp(("Browser", NSImage()), pid: 91)
    typealias Record = [String: Any]
    func space(_ id: Int, _ windows: [Int] = []) -> Record {
        var row: Record = ["ManagedSpaceID": id, "type": windows.isEmpty ? 0 : 4]
        if let first = windows.first {
            row["fs_wid"] = first
            row["TileLayoutManager"] = ["TileSpaces": windows.map { ["TileWindowID": $0] }]
        }
        return row
    }
    func display(_ name: String, _ current: Int, _ spaces: [Record]) -> Record {
        ["Display Identifier": name, "Current Space": ["ManagedSpaceID": current], "Spaces": spaces]
    }
    let a = space(98, [10]), b = space(5), c = space(21), d = space(3, [11, 12])
    let primary = display(screen, 5, [a, b, c, d])
    let external = display(second, 68, [space(68, [20]), space(99, [21])])
    let all: Set<Int> = [10, 11, 12, 20, 21]
    func snapshot(_ displays: [Record]) -> SpaceProbe.Snapshot {
        SpaceProbe.assemble(displays: displays, visible: all, members: all)
    }
    func item(_ number: Int, _ snapshot: SpaceProbe.Snapshot, visible: Bool = false) -> AppEntry {
        AppEntry(app: app, windowCount: 1, onscreenCount: visible ? 1 : 0,
                 targetWindow: number, fullScreenIndex: 1, position: snapshot.positions[number])
    }
    let single = snapshot([primary])
    let two = snapshot([external, primary])
    check("按实际空间排列计算左右距离，与空间 ID 大小无关",
          item(10, single).indicator(on: screen) == .spaces(-1)
              && item(11, single).indicator(on: screen) == .spaces(2))
    check("分屏只占一个空间，两侧窗口各保留一次且方向相同",
          single.fullScreenWindows == [10, 11, 12] && item(12, single).indicator(on: screen) == .spaces(2))
    check("跨屏显示屏幕标记，外屏上的空间数量不影响本屏距离",
          item(20, two, visible: true).indicator(on: screen) == .otherDisplay
              && item(21, two).indicator(on: screen) == .otherDisplay
              && item(11, two).indicator(on: screen) == .spaces(2))
    check("以面板所在屏幕为参照，当前可见的同屏窗口无标记",
          item(21, two).indicator(on: second) == .spaces(1)
              && item(20, two, visible: true).indicator(on: second) == .visible
              && item(11, two).indicator(on: second) == .otherDisplay)
    let reordered = snapshot([display(screen, 5, [d, b, a, c])])
    check("空间重排只影响新快照", item(10, reordered).indicator(on: screen) == .spaces(1)
          && item(10, single).indicator(on: screen) == .spaces(-1))
    let main = snapshot([display("Main", 5, [b, a])])
    check("单屏 Main 别名与未知显示器分开处理",
          item(10, main).indicator(on: "MAIN") == .spaces(1) && item(10, main).indicator(on: second) == .unknown)
    let bad = [
        snapshot([display(screen, 999, [a, b])]),
        snapshot([display(screen, 5, [b, a, a])]),
        snapshot([display(screen, 5, [b, ["type": 0], a])]),
        snapshot([display(screen, 5, [b, ["ManagedSpaceID": 42, "type": 2], a])]),
        snapshot([primary, display(second, 45, [space(45, [10])])]),
        snapshot([primary, display(screen, 45, [space(45)])]),
        snapshot([display("", 5, [b, a])]),
        snapshot([["Spaces": [b, a]]]),
        SpaceProbe.assemble(displays: [primary], visible: all, members: nil),
        SpaceProbe.assemble(displays: [primary], visible: all, members: [11]),
    ]
    check("缺失、冲突或重复的数据保留原全屏目标和橙点",
          bad.allSatisfy { $0.fullScreenWindows.contains(10) && item(10, $0).indicator(on: screen) == .unknown })
    check("可见性与空间信息矛盾时不猜方向",
          item(10, two, visible: true).indicator(on: screen) == .visible
              && item(20, two).indicator(on: second) == .unknown)
    var hidden = item(11, two)
    hidden.isHidden = true
    let minimized = AppEntry(app: app, windowCount: 1, onscreenCount: 0, isMinimized: true)
    check("隐藏优先于方位，最小化与未知状态分开显示",
          hidden.indicator(on: screen) == .hidden && minimized.indicator(on: screen) == .minimized
              && item(10, single).indicator(on: nil) == .unknown)
    check("普通窗口组只有全部确认最小化才显示短横",
          StowedWindows.Answer(numbers: [1, 2], minimized: [1, 2]).allMinimized
              && !StowedWindows.Answer(numbers: [1, 2], minimized: [1]).allMinimized
              && !StowedWindows.Answer().allMinimized)
    check("独占空间时只显示距离，分屏或无法定位时保留编号",
          item(10, single).panelName(for: .spaces(-1)) == "Browser · " + L10n.text("window.full")
              && item(11, single).panelName(for: .spaces(2)).hasSuffix(" 1")
              && item(10, single).panelName(for: .unknown).hasSuffix(" 1"))
    let original = Language.selection
    defer { Language.selection = original }
    Language.selection = .chinese
    check("中文标记说明和无障碍序号", WindowIndicator.spaces(2).label(for: "全屏") == "全屏 · 右侧第 2 个空间"
          && WindowIndicator.hidden.accessibilityLabel(for: "Browser", index: 1, count: 5) == "Browser，已隐藏，第 2 项，共 5 项")
    Language.selection = .english
    check("英文方向单复数和无障碍序号", WindowIndicator.spaces(-1).detail == "1 Space left"
          && WindowIndicator.spaces(2).detail == "2 Spaces right"
          && WindowIndicator.otherDisplay.accessibilityLabel(for: "Browser", index: 1, count: 5) == "Browser, Other display, 2 of 5")
}
