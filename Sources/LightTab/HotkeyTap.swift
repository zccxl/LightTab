import AppKit
import CoreGraphics

protocol HotkeyTapHandling: AnyObject {
    func handle(event: CGEvent, type: CGEventType) -> Unmanaged<CGEvent>?
    /// 系统暂停过拦截，期间的按键（可能包括松开 ⌘）没有经过我们
    func tapWasInterrupted()
}

/// 系统级键盘事件 tap：拦截 ⌘Tab（并吞掉它，阻止系统切换器出现），
/// 面板显示期间接管按键。事件驱动，平时零开销。
final class HotkeyTap {
    static weak var shared: HotkeyTap?
    weak var handler: HotkeyTapHandling?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var installed: Bool { tap != nil }

    @discardableResult
    func install() -> Bool {
        if let t = tap {
            CGEvent.tapEnable(tap: t, enable: true)
            return true
        }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: Self.callback, userInfo: nil) else {
            return false
        }
        let s = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        source = s
        return true
    }

    func uninstall() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false) // 先停用，拆除过程中不再压住任何按键
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        CFMachPortInvalidate(t)
        tap = nil
        source = nil
    }

    /// 系统可能因超时禁用 tap，这里重新启用
    func ensureEnabled() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        guard let tap = HotkeyTap.shared, let handler = tap.handler else {
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tap.ensureEnabled()
            handler.tapWasInterrupted()
            return Unmanaged.passUnretained(event)
        }
        return handler.handle(event: event, type: type)
    }
}
