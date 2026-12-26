import AppKit
import ApplicationServices

// 给本进程所有 AX 调用设默认超时。系统默认约 6 秒，对方应用卡死时等得太久
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

#if DEBUG
if CommandLine.arguments.contains("--list") || CommandLine.arguments.contains("--axdiag") {
    // 调试模式：--list 打印“有窗口的应用”检测结果；--axdiag 打印各应用 AX 窗口明细
    AppListCLI.run()
    exit(0)
}

if let index = CommandLine.arguments.firstIndex(of: "--jump"),
   index + 1 < CommandLine.arguments.count {
    // 调试模式：--jump <应用名> [--mode a~e] 测试跨桌面跳转策略
    let appName = CommandLine.arguments[index + 1]
    let modeIndex = CommandLine.arguments.firstIndex(of: "--mode")
    let mode = (modeIndex != nil && modeIndex! + 1 < CommandLine.arguments.count)
        ? CommandLine.arguments[modeIndex! + 1] : "a"
    let delegate = JumpDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        JumpDebug.run(appName: appName, mode: mode)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { exit(0) }
    NSApplication.shared.run()
}
#endif

let appDelegate = MainActor.assumeIsolated { AppDelegate() }
NSApplication.shared.delegate = appDelegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
