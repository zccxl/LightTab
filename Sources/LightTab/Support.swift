import AppKit
#if DEBUG
import os

/// 开发构建中的系统调试日志。查看方式：
/// log stream --level debug --predicate 'subsystem == "com.zxl.LightTab"'
let logger = Logger(subsystem: "com.zxl.LightTab", category: "switcher")
#endif

enum Keys {
    static let tab = 48
    static let enter = 36
    static let escape = 53
    static let left = 123
    static let right = 124
    static let down = 125
    static let up = 126
    static let h = 4
    static let q = 12
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension NSApplication {
    /// 菜单或权限窗口用完后，把焦点还给用户原来的应用。不还的话 LightTab 会一直占着前台，用户接着打字没有反应
    func giveFocusBack() {
        guard isActive, !windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        hide(nil)
        unhideWithoutActivation()
    }
}

/// 读取本进程内存占用（与活动监视器“内存”列口径一致），只在菜单打开时查询
enum MemoryFootprint {
    static func currentMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024 * 1024)
    }
}
