import AppKit
import ApplicationServices

// 回归测试入口，由 scripts/test.sh 编译和调用。每组一个独立进程，可以同时跑：
//   lighttab-tests <组名>
// 退出码：0 通过，1 有失败，77 条件不满足、没有测

setvbuf(stdout, nil, _IONBF, 0)
if CommandLine.arguments.dropFirst().first == "logic" {
    testWindowRules()
    MainActor.assumeIsolated { testUpdates() }
    finish()
}
NSApplication.shared.setActivationPolicy(.accessory)
AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5) // 与正式版的 main.swift 一致

let groups: [String: () -> Void] = [
    "switching": testSwitching, "actions": testActions, "detection": testDetection, "size": testSize,
    "memory": testMemory, "hang": testHang, "jump": testJump, "spaces": testSpaces, "live": testLive,
    "app": { MainActor.assumeIsolated { testApp() } },
    "shots": { MainActor.assumeIsolated { takeScreenshots() } },
]
guard let name = CommandLine.arguments.dropFirst().first, let run = groups[name] else {
    print("用法：lighttab-tests <logic|\(groups.keys.sorted().joined(separator: "|"))>")
    exit(64)
}
guard Permissions.axOK else {
    let pane = Permissions.scopedAccess ? "系统与App保护覆盖" : "辅助功能"
    skip("运行测试的终端缺少权限，请先检查「系统设置 → 隐私与安全性 → \(pane)」")
}
run()
finish()
