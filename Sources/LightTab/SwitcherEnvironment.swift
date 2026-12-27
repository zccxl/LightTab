import AppKit

/// 切换器需要向系统要的几样东西。正式运行用 `live`；
/// 回归测试（Tests/）换成假的，才能在不碰真实应用、不抢焦点的情况下检查切换逻辑
struct SwitcherEnvironment {
    /// 返回原始快照，由仍然有效的切换请求在主线程排序。
    var apps: (@escaping ([AppEntry]) -> Void) -> Void
    var windows: (NSRunningApplication, @escaping ([AppEntry]) -> Void) -> DispatchWorkItem? = AppEnumerator.requestWindows
    var frontmostPid: () -> pid_t?
    var isCommandHeld: () -> Bool
    var mouseLocation: () -> NSPoint
    /// 面板弹在哪块屏幕
    var screen: () -> NSScreen?
    /// 把应用切到前台
    var activate: (AppEntry, @escaping (Bool) -> Void) -> Void
    var cancelActivation: () -> Void = DockActivator.Request.cancel
    var voiceOverEnabled: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    var announce: (String) -> Void = { message in
        #if !TESTING
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        #endif
    }
    /// 不允许用 ⌘Q 退出的应用
    var neverQuit: Set<String>

    static var live: SwitcherEnvironment {
        SwitcherEnvironment(
            apps: AppEnumerator.request,
            frontmostPid: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            isCommandHeld: {
                // 前者包含手势工具等软件合成的 ⌘，后者是真实硬件
                CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
                    || CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
            },
            mouseLocation: { NSEvent.mouseLocation },
            screen: {
                let mouse = NSEvent.mouseLocation
                return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            },
            activate: DockActivator.activate,
            neverQuit: ["com.apple.finder"]) // 访达退出后桌面图标会全部消失
    }
}
