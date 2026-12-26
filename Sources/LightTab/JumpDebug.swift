#if DEBUG
import AppKit
import ApplicationServices

/// 调试：--jump <应用名> --mode <a~e> 对比不同激活策略的跨桌面跳转效果
/// a = activate() + 0.1s 后 AXRaise
/// b = activate(options:[.activateAllWindows]) + AXRaise（旧强制语义）
/// c = 先 AXRaise 再 activate()
/// d = 仅 AXRaise
/// e = 仅 activate()
enum JumpDebug {
    /// 结果写到当前用户私有的临时目录（通过 open 启动时看不到标准输出）
    private static let outputPath = NSTemporaryDirectory() + "lighttab_jump.txt"

    static func run(appName: String, mode: String) {
        var out: [String] = []
        defer {
            try? out.joined(separator: "\n").write(toFile: outputPath, atomically: true, encoding: .utf8)
        }
        if mode == "z" {
            out = DockActivator.dumpTree()
            return
        }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) else {
            out.append("应用未找到: \(appName)")
            return
        }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 0.8)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], let target = windows.first else {
            out.append("无 AX 窗口")
            return
        }

        func activate() {
            if #available(macOS 14.0, *) { _ = app.activate() }
            else { app.activate(options: [.activateAllWindows]) }
        }
        func activateForce() { app.activate(options: [.activateAllWindows]) }
        func raise() {
            var mini: CFTypeRef?
            if AXUIElementCopyAttributeValue(target, kAXMinimizedAttribute as CFString, &mini) == .success,
               (mini as? Bool) == true {
                AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            let err = AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            out.append("AXRaise err=\(err.rawValue)")
        }

        out.append("mode=\(mode) target=\(app.localizedName ?? "?")")
        switch mode {
        case "b":
            activateForce()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { raise() }
        case "c":
            raise()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { activate() }
        case "d":
            raise()
        case "e":
            activate()
        case "f": // activate + AXRaise 重试（验证 -25200 是否瞬态）
            activate()
            for delay in [0.2, 0.6, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { raise() }
            }
        case "i": // LaunchServices 激活（Dock 点图标同款）
            if let url = app.bundleURL {
                let conf = NSWorkspace.OpenConfiguration()
                conf.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: conf) { _, error in
                    DispatchQueue.main.async {
                        out.append("openApplication err=\(error?.localizedDescription ?? "无")")
                    }
                }
            } else { out.append("bundleURL 为空") }
        case "k": // AX 按下 Dock 图标（用户级激活，正式版所用）
            DockActivator.press(app) { ok in out.append("Dock AXPress=\(ok ? "成功" : "未找到图标")") }
        case "z": // 转储 Dock AX 树
            out.append(contentsOf: DockActivator.dumpTree())
        default:
            activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { raise() }
        }
        // +2.5s 后采集结果并落盘（不能在 defer 里写：run() 会立刻返回）
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            out.append("after: frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
            let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            for w in list {
                let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
                guard let a = NSRunningApplication(processIdentifier: pid), a == app else { continue }
                guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
                let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
                guard (b["Width"] as? NSNumber)?.doubleValue ?? 0 >= 150 else { continue }
                let onscreen = (w[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
                out.append("target window onscreen=\(onscreen)")
            }
            try? out.joined(separator: "\n").write(toFile: outputPath, atomically: true, encoding: .utf8)
            print(outputPath)
            exit(0)
        }
    }
}

/// --jump 调试模式的空壳 delegate（只为了让 NSApplication 跑起来）
final class JumpDelegate: NSObject, NSApplicationDelegate {}
#endif
