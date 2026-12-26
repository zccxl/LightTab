import Foundation
import Darwin

/// CGS 私有接口：查询所有桌面上真正显示着的窗口。
///
/// 背景：CGWindowList 能列出每个桌面的窗口，但分不清“真窗口在别的桌面”与
/// “应用关到托盘后驻留的隐藏窗口”（QQ/微信），两者的 bounds/alpha/layer 完全相同。
/// CGSCopyWindowsWithOptionsAndTags 传 0x2 时只返回在该桌面上显示的窗口，对当前
/// 没显示的桌面同样有效。实测：别的桌面和全屏 Space 上的真窗口在集合里，
/// 托盘残留、最小化、⌘H 隐藏的窗口都不在。
/// 所以呼出时查一次就有准确答案，不需要靠切桌面/切应用的时机去学习和记录。
///
/// 全部走 dlsym，符号不存在时返回 nil 由调用方降级，绝不会崩。
enum SpaceProbe {
    private typealias MainConnectionFn = @convention(c) () -> UInt32
    private typealias ManagedDisplaySpacesFn = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private typealias CopyWindowsFn = @convention(c) (
        UInt32, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>
    ) -> Unmanaged<CFArray>?

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static let connection = symbol("CGSMainConnectionID", as: MainConnectionFn.self)?()
    private static let managedDisplaySpaces = symbol("CGSCopyManagedDisplaySpaces", as: ManagedDisplaySpacesFn.self)
    private static let copyWindows = symbol("CGSCopyWindowsWithOptionsAndTags", as: CopyWindowsFn.self)

    struct Snapshot {
        let visible: Set<Int>
        /// 按桌面顺序，分屏时每个分区有各自的窗口号。
        let fullScreenWindows: [Int]
        let onFullScreenSpaces: Set<Int>
    }

    static func visibleWindowsOnAllSpaces() -> Set<Int>? { snapshot()?.visible }

    static func snapshot() -> Snapshot? {
        guard let connection, let managedDisplaySpaces, let copyWindows,
              let displays = managedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let descriptions = displays.flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }
        let spaces = descriptions.compactMap { $0["ManagedSpaceID"] as? Int }
        guard !spaces.isEmpty else { return nil }

        func visibleWindows(in ids: [Int]) -> Set<Int>? {
            guard !ids.isEmpty else { return [] }
            var setTags: UInt64 = 0, clearTags: UInt64 = 0
            guard let numbers = copyWindows(connection, 0, ids as CFArray, 0x2, &setTags, &clearTags)?
                .takeRetainedValue() as? [Int] else { return nil }
            return Set(numbers)
        }
        guard let visible = visibleWindows(in: spaces) else { return nil }
        let fullSpaces = descriptions.filter { $0["type"] as? Int == 4 }
        var fullScreen: [Int] = []
        for space in fullSpaces {
            let manager = space["TileLayoutManager"] as? [String: Any]
            let tiles = manager?["TileSpaces"] as? [[String: Any]] ?? []
            var ids = tiles.compactMap { $0["TileWindowID"] as? Int ?? $0["fs_wid"] as? Int }
            if let primary = space["fs_wid"] as? Int { ids.append(primary) }
            for id in ids {
                if visible.contains(id), !fullScreen.contains(id) { fullScreen.append(id) }
            }
        }
        let fullIDs = fullSpaces.compactMap { $0["ManagedSpaceID"] as? Int }
        return Snapshot(visible: visible, fullScreenWindows: fullScreen,
                        onFullScreenSpaces: visibleWindows(in: fullIDs) ?? [])
    }
}
