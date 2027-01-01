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
        let onFullScreenSpaces: Set<Int>?
        var positions: [Int: Position] = [:]
    }

    /// 同一份快照里的显示器和空间顺序。两个分屏窗口共享同一个偏移。
    struct Position: Equatable {
        let display: String
        let offset: Int
        let displays: Set<String>
        var split = false
    }

    static func visibleWindowsOnAllSpaces() -> Set<Int>? { snapshot()?.visible }

    static func windowNumbers(in list: CFArray) -> Set<Int>? {
        let count = CFArrayGetCount(list)
        var numbers = Set<Int>(minimumCapacity: count)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, index),
                  let value = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? NSNumber,
                  let number = Int(exactly: value) else { return nil }
            numbers.insert(number)
        }
        return numbers
    }

    static func snapshot() -> Snapshot? {
        guard let connection, let managedDisplaySpaces, let copyWindows,
              let displays = managedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        var spaces: [Int] = []
        var fullIDs: [Int] = []
        var hasFullScreenSpace = false
        for display in displays {
            guard let descriptions = display["Spaces"] as? [[String: Any]] else { continue }
            for space in descriptions {
                let fullScreen = space["type"] as? Int == 4
                if fullScreen { hasFullScreenSpace = true }
                guard let id = space["ManagedSpaceID"] as? Int else { continue }
                spaces.append(id)
                if fullScreen { fullIDs.append(id) }
            }
        }
        guard !spaces.isEmpty else { return nil }

        func visibleWindows(in ids: [Int]) -> Set<Int>? {
            guard !ids.isEmpty else { return [] }
            var setTags: UInt64 = 0, clearTags: UInt64 = 0
            guard let numbers = copyWindows(connection, 0, ids as CFArray, 0x2, &setTags, &clearTags)?
                .takeRetainedValue() else { return nil }
            return windowNumbers(in: numbers)
        }
        guard let visible = visibleWindows(in: spaces) else { return nil }
        guard hasFullScreenSpace else {
            return Snapshot(visible: visible, fullScreenWindows: [], onFullScreenSpaces: [])
        }
        return assemble(displays: displays, visible: visible, members: visibleWindows(in: fullIDs))
    }

    /// 保持原有全屏识别独立于方位。布局缺字段时仍能切换，只省略不可靠的提示。
    static func assemble(displays: [[String: Any]], visible: Set<Int>, members: Set<Int>?) -> Snapshot {
        let names = displays.compactMap { ($0["Display Identifier"] as? String)?.uppercased() }
        let identifiers = Set(names)
        var valid = identifiers.count == displays.count && identifiers.allSatisfy {
            UUID(uuidString: $0) != nil || ($0 == "MAIN" && displays.count == 1)
        }
        var seenSpaces = Set<Int>()
        var windows: [Int] = []
        var duplicates = Set<Int>()
        var positions: [Int: Position] = [:]
        for display in displays {
            guard let spaces = display["Spaces"] as? [[String: Any]] else {
                valid = false
                continue
            }
            let name = (display["Display Identifier"] as? String)?.uppercased()
            let current = (display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
            let ids = spaces.compactMap { $0["ManagedSpaceID"] as? Int }
            let origin = current.flatMap { ids.firstIndex(of: $0) }
            if origin == nil || ids.count != spaces.count { valid = false }
            for id in ids {
                if id <= 0 || !seenSpaces.insert(id).inserted { valid = false }
            }
            for (index, space) in spaces.enumerated() {
                guard let type = space["type"] as? Int, type == 0 || type == 4 else {
                    valid = false
                    continue
                }
                guard type == 4 else { continue }
                let manager = space["TileLayoutManager"] as? [String: Any]
                let tiles = manager?["TileSpaces"] as? [[String: Any]] ?? []
                var numbers = tiles.compactMap { $0["TileWindowID"] as? Int ?? $0["fs_wid"] as? Int }
                if let primary = space["fs_wid"] as? Int { numbers.append(primary) }
                var inSpace = Set<Int>()
                for number in numbers where visible.contains(number) && inSpace.insert(number).inserted {
                    if windows.contains(number) {
                        duplicates.insert(number)
                        continue
                    }
                    windows.append(number)
                    if let name, let origin, members?.contains(number) == true {
                        positions[number] = Position(display: name, offset: index - origin, displays: identifiers,
                                                     split: tiles.count > 1)
                    }
                }
            }
        }
        var snapshot = Snapshot(visible: visible, fullScreenWindows: windows, onFullScreenSpaces: members)
        if valid {
            for number in duplicates { positions.removeValue(forKey: number) }
            snapshot.positions = positions
        }
        return snapshot
    }
}
