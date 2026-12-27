import AppKit
import ApplicationServices

/// 一个真实应用窗口的极简快照（来自 CGWindowList，仅在呼出切换器时查询一次）
struct WindowRecord {
    let pid: pid_t
    /// 0 = 普通窗口；1…8 = 置顶窗口和模态面板
    let layer: Int
    let width: Double
    let height: Double
    /// 是否在当前 Space 当前屏幕上可见
    let onscreen: Bool
    /// CGWindowNumber，用于核对它是否真的显示在某个桌面上
    let number: Int
}

struct AppEntry {
    let app: NSRunningApplication
    let windowCount: Int
    var onscreenCount: Int
    /// 有多个可切换目标时，必须精确定位窗口。普通应用仍走原来的 Dock 跳转。
    var targetWindow: Int?
    /// Zero denotes a single full-screen window. Multiple windows are numbered from one.
    var fullScreenIndex: Int?
    var frontRank = Int.max

    var displayName: String {
        let name = app.localizedName ?? "?"
        guard let fullScreenIndex else { return name }
        let label = L10n.text("window.full")
        return fullScreenIndex == 0 ? "\(name) · \(label)" : "\(name) · \(label) \(fullScreenIndex)"
    }

    struct ID: Hashable {
        let pid: pid_t
        let fullScreenWindow: Int?
    }

    var id: ID {
        ID(pid: app.processIdentifier, fullScreenWindow: fullScreenIndex == nil ? nil : targetWindow)
    }
}

/// 普通窗口共享一个历史位置，每个全屏窗口独立参与最近使用排序。
final class MRU {
    private var recent: [AppEntry.ID] = []
    private var observers: [NSObjectProtocol] = []

    init() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        recent = apps.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            .map { AppEntry.ID(pid: $0.processIdentifier, fullScreenWindow: nil) }
        if let active = NSWorkspace.shared.frontmostApplication { touch(active.processIdentifier) }
        observe(NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.touch($0) }
        observe(NSWorkspace.didTerminateApplicationNotification) { [weak self] pid in
            self?.recent.removeAll { $0.pid == pid }
        }
    }

    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func observe(_ name: Notification.Name, _ body: @escaping (pid_t) -> Void) {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            body(app.processIdentifier)
        }
        observers.append(observer)
    }

    func touch(_ pid: pid_t) {
        touch(recent.first { $0.pid == pid } ?? AppEntry.ID(pid: pid, fullScreenWindow: nil))
    }

    func touch(_ id: AppEntry.ID) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    func sort(_ entries: inout [AppEntry]) {
        // 同一应用内切换全屏不会总有应用激活通知，用快照里最靠前的可见窗口校准。
        let ids = Set(entries.map(\.id))
        let front = recent.first?.pid
        recent.removeAll { $0.fullScreenWindow != nil && !ids.contains($0) }
        if let current = entries.filter({ $0.id.pid == front }).min(by: { $0.frontRank < $1.frontRank }) {
            touch(current.id)
        }
        let ranks = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, $0) })
        entries.sort { (ranks[$0.id] ?? Int.max) < (ranks[$1.id] ?? Int.max) }
    }
}

enum AppEnumerator {
    /// 一次 .optionAll 快照：包含所有桌面和全屏 Space 上的窗口，以及最小化、隐藏的窗口
    static func allWindows() -> [WindowRecord] {
        // 直接读取系统字典里的几个字段，避免把每个窗口及其 bounds 全量桥接成 Swift 字典。
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [NSDictionary] else { return [] }
        var out: [WindowRecord] = []
        out.reserveCapacity(list.count / 2)
        for w in list {
            // 先按层级跳过 Dock/菜单条/悬浮提示等，避免为垃圾窗口做字典解析
            guard let layer = (w[kCGWindowLayer] as? NSNumber)?.intValue, (0...8).contains(layer) else { continue }
            // 完全透明的窗口用户看不见，不算
            guard (w[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1 > 0 else { continue }
            let bounds = w[kCGWindowBounds] as? NSDictionary
            out.append(WindowRecord(
                pid: (w[kCGWindowOwnerPID] as? NSNumber)?.int32Value ?? 0,
                layer: layer,
                width: (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0,
                height: (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0,
                onscreen: (w[kCGWindowIsOnscreen] as? NSNumber)?.boolValue ?? false,
                number: (w[kCGWindowNumber] as? NSNumber)?.intValue ?? 0))
        }
        return out
    }

    /// 按尺寸判断一个窗口是否算数，滤掉不是用户认知里“窗口”的东西。
    /// - 当前 Space 可见的普通窗口：≥40x40 即算（小挂件也该算）
    /// - 其余必须 ≥150x150：离屏的有 Dock 代理窗口（64x64）、隐藏弹层、菜单条碎片（30~33 高）；
    ///   置顶的有桌面歌词、悬浮条
    static func qualifies(_ w: WindowRecord) -> Bool {
        if w.layer == 0, w.onscreen { return w.width >= 40 && w.height >= 40 }
        return w.width >= 150 && w.height >= 150
    }

    /// 普通切换把 AX 等待放到后台。快照生成期间的松键和取消由控制器处理。
    private static let queue = DispatchQueue(label: "com.zxl.LightTab.windows", qos: .userInteractive)

    static func request(_ mru: MRU, completion: @escaping ([AppEntry]) -> Void) {
        let pid = getpid()
        queue.async {
            let snapshot = appsWithWindows(mru: nil, excludePid: pid)
            DispatchQueue.main.async {
                var entries = snapshot.filter { !$0.app.isTerminated }
                mru.sort(&entries)
                completion(entries)
            }
        }
    }

    static func appsWithWindows(mru: MRU?, excludePid: pid_t) -> [AppEntry] {
        autoreleasepool {
            let all = allWindows().filter { $0.pid != excludePid && $0.width >= 40 && $0.height >= 40 }
            let snapshot = SpaceProbe.snapshot()
            let visible = validated(snapshot?.visible, against: all)
            let candidates = Dictionary(grouping: all, by: \.pid)
            let ranks = Dictionary(all.enumerated().map { ($1.number, $0) }, uniquingKeysWith: min)
            // 主循环更新后，遍历整个工作区比按候选 PID 查更慢。只在单独查询失败时构建索引。
            lazy var running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                                          uniquingKeysWith: { first, _ in first })
            var apps: [pid_t: NSRunningApplication] = [:]
            var regular: [pid_t: [WindowRecord]] = [:]
            var full: [pid_t: [WindowRecord]] = [:]
            var uncertain: [pid_t: [WindowRecord]] = [:]
            for (pid, windows) in candidates {
                guard let app = lookUp(pid) ?? running[pid], app.activationPolicy == .regular else { continue }
                apps[pid] = app
                let (rest, separate) = split(windows, snapshot: snapshot)
                if !separate.isEmpty { full[pid] = separate }
                // 小型的离屏窗口只有通过 AX 确认才算，避免 64 点的 Dock 代理和托盘残留。
                let shown = rest.filter { qualifies($0) && ($0.onscreen || (visible?.contains($0.number) ?? true)) }
                if !shown.isEmpty {
                    regular[pid] = shown
                } else {
                    let possible = rest.filter { qualifies($0) || $0.layer == 0 }
                    if !possible.isEmpty { uncertain[pid] = possible }
                }
            }
            let confirmed = StowedWindows.check(uncertain)
            for (pid, candidates) in uncertain {
                if let ids = confirmed[pid] {
                    regular[pid] = candidates.filter { ids.contains($0.number) }
                } else if full[pid] == nil {
                    // 首次查询就超时，保留尺寸合格的普通窗口，避免漏掉刚刚最小化的应用。
                    regular[pid] = candidates.filter { $0.layer == 0 && qualifies($0) }
                }
            }

            let paths = Dictionary(grouping: apps.values.compactMap(\.bundleURL), by: { $0 })
            var entries: [AppEntry] = []
            for (pid, app) in apps {
                let normal = regular[pid] ?? []
                let separated = full[pid] ?? []
                if let top = normal.first(where: \.onscreen) ?? normal.first {
                    let multi = app.bundleURL.map { (paths[$0]?.count ?? 0) > 1 } ?? false
                    entries.append(AppEntry(app: app, windowCount: normal.count,
                                            onscreenCount: normal.filter(\.onscreen).count,
                                            targetWindow: multi || !separated.isEmpty ? top.number : nil,
                                            frontRank: top.onscreen ? ranks[top.number] ?? Int.max : Int.max))
                }
                for (i, window) in separated.enumerated() {
                    entries.append(AppEntry(app: app, windowCount: 1, onscreenCount: window.onscreen ? 1 : 0,
                                            targetWindow: window.number, fullScreenIndex: separated.count == 1 ? 0 : i + 1,
                                            frontRank: window.onscreen ? ranks[window.number] ?? Int.max : Int.max))
                }
            }
            if let mru {
                mru.sort(&entries)
            } else {
                entries.sort { ($0.app.localizedName ?? "") < ($1.app.localizedName ?? "") }
            }
            return entries
        }
    }

    static func split(_ windows: [WindowRecord], snapshot: SpaceProbe.Snapshot?) -> ([WindowRecord], [WindowRecord]) {
        guard let snapshot else { return (windows, []) }
        let full = snapshot.fullScreenWindows.compactMap { id in windows.first { $0.number == id } }
        guard !full.isEmpty else { return (windows, []) }
        // Chrome 将全屏工具栏也登记为普通层窗口，不能用它代表另一个桌面的普通窗口。
        let regular = windows.filter {
            !snapshot.onFullScreenSpaces.contains($0.number) && !snapshot.fullScreenWindows.contains($0.number)
        }
        return (regular, full)
    }

    private static func lookUp(_ pid: pid_t) -> NSRunningApplication? {
        #if TESTING
        if lookUpFails { return nil }
        #endif
        return NSRunningApplication(processIdentifier: pid)
    }

    #if TESTING
    /// 模拟按进程号查不到任何应用
    static var lookUpFails = false
    #endif

    private static func validated(_ visible: Set<Int>?, against windows: [WindowRecord]) -> Set<Int>? {
        guard let visible else { return nil }
        let onscreen = windows.filter(\.onscreen)
        guard onscreen.isEmpty || onscreen.contains(where: { visible.contains($0.number) }) else { return nil }
        return visible
    }
}

#if DEBUG
enum AppListCLI {
    static func run() {
        if CommandLine.arguments.contains("--axdiag") {
            printAXWindows()
            return
        }
        let entries = AppEnumerator.appsWithWindows(mru: nil, excludePid: ProcessInfo.processInfo.processIdentifier)
        print("有窗口的应用（含其他桌面 / 全屏 Space / 最小化 / 隐藏的窗口）：\(entries.count) 个")
        for e in entries {
            let name = e.displayName
            let mark = e.onscreenCount == 0 ? "  [当前桌面看不到：在别的桌面、已最小化或已隐藏]" : ""
            print("  \(name)  pid=\(e.app.processIdentifier)  窗口数=\(e.windowCount)  当前桌面可见=\(e.onscreenCount)\(mark)")
        }
    }

    private static func printAXWindows() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let title = "\(app.localizedName ?? "?")  pid=\(app.processIdentifier)"
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                                kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else {
                print("\(title)  AX窗口: 无法读取")
                continue
            }
            print("\(title)  AX窗口 \(windows.count) 个")
            for (i, window) in windows.enumerated() {
                func read(_ name: String) -> CFTypeRef? {
                    var v: CFTypeRef?
                    return AXUIElementCopyAttributeValue(window, name as CFString, &v) == .success ? v : nil
                }
                var position = CGPoint.zero, size = CGSize.zero
                if let v = read(kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &position) }
                if let v = read(kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
                print("    [\(i)] @(\(Int(position.x)),\(Int(position.y))) \(Int(size.width))x\(Int(size.height))"
                    + " minimized=\(read(kAXMinimizedAttribute) as? Bool ?? false)"
                    + " title=\(read(kAXTitleAttribute) as? String ?? "-")")
            }
        }
    }
}
#endif
