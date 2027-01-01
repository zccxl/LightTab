import ApplicationServices
import Foundation

/// 窗口号是 WindowServer 快照与辅助功能窗口之间的关联键。两个私有符号都允许缺失。
enum WindowAccess {
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> AXError
    private typealias FromToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let library = UnsafeMutableRawPointer(bitPattern: -2)
    private static let getWindow = dlsym(library, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: GetWindow.self) }
    private static let fromToken = dlsym(library, "_AXUIElementCreateWithRemoteToken").map { unsafeBitCast($0, to: FromToken.self) }

    static func number(of window: AXUIElement) -> Int? {
        var id: UInt32 = 0
        guard getWindow?(window, &id) == .success, id != 0 else { return nil }
        return Int(id)
    }

    static func focusedNumber(pid: pid_t) -> Int? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.012)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return number(of: value as! AXUIElement)
    }

    /// 只在确认跳转时调用。AppKit 的 AXWindows 有时只包含当前桌面的窗口。
    static func window(pid: pid_t, number wanted: Int, current: () -> Bool = { true }) -> AXUIElement? {
        guard current(), getWindow != nil else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard status != .cannotComplete, current() else { return nil }
        if let windows = value as? [AXUIElement] {
            for window in windows {
                guard current() else { return nil }
                if number(of: window) == wanted { return window }
            }
        }
        guard let fromToken else { return nil }
        // 远端 AX 对象令牌由进程号、保留位、“coco”和 64 位对象序号构成。
        // 只查目标进程，并同时核对窗口号和角色，不能把窗口内的控件当成窗口。
        var token: [UInt32] = [UInt32(bitPattern: pid), 0, 0x636f636f, 0, 0]
        let deadline = DispatchTime.now() + .milliseconds(100)
        for index: UInt32 in 0..<4096 {
            if DispatchTime.now() >= deadline || !current() { break }
            token[3] = index
            let data = token.withUnsafeBytes { Data($0) }
            guard let candidate = fromToken(data as CFData)?.takeRetainedValue(),
                  number(of: candidate) == wanted else { continue }
            guard current() else { return nil }
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(candidate, kAXRoleAttribute as CFString, &role)
            if role as? String == kAXWindowRole { return candidate }
        }
        return nil
    }

    static func raise(_ window: AXUIElement, while current: () -> Bool) -> Bool {
        guard current() else { return false }
        AXUIElementSetMessagingTimeout(window, 0.25)
        var minimized: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
        if minimized as? Bool == true, current() {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        guard current() else { return false }
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        guard current() else { return false }
        let main = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        guard current() else { return false }
        if raised == .success && main == .success { return true }
        // 有的应用能置前但不支持写 AXMain，操作超时也可能已生效。
        var focused: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, kAXFocusedAttribute as CFString, &focused) == .success
            && focused as? Bool == true
    }
}
