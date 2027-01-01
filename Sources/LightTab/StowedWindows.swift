import AppKit
import ApplicationServices

/// 只核验各桌面上都看不到的候选窗口。窗口号变动后，旧请求的答案不能覆盖新请求。
final class StowedWindows {
    static let shared = StowedWindows(read: windowNumbers)

    struct Answer {
        var numbers: Set<Int> = []
        var minimized: Set<Int> = []

        var allMinimized: Bool { !numbers.isEmpty && minimized == numbers }
    }

    private final class Query {
        let numbers: Set<Int>
        let hidden: Bool
        let group = DispatchGroup()
        var answer: Answer?
        var running = false
        var retryAfter = DispatchTime(uptimeNanoseconds: 0)
        var expires = DispatchTime(uptimeNanoseconds: 0)

        init(numbers: Set<Int>, hidden: Bool) {
            self.numbers = numbers
            self.hidden = hidden
        }
    }

    private let lock = NSLock()
    private var queries: [pid_t: Query] = [:]
    private let read: (pid_t, Set<Int>) -> Answer?
    private let now: () -> DispatchTime

    init(now: @escaping () -> DispatchTime = { .now() },
         read: @escaping (pid_t, Set<Int>) -> Answer?) {
        self.now = now
        self.read = read
    }

    /// 有效期内复用答案并在后台复核。首次查询和过期查询共用 40 毫秒的截止时间。
    func check(_ candidates: [pid_t: [WindowRecord]], hidden: Set<pid_t> = []) -> [pid_t: Answer] {
        if candidates.isEmpty {
            lock.withLock { queries.removeAll() }
            return [:]
        }
        let start = DispatchTime.now()
        var cold: [DispatchGroup] = []
        var selected: [pid_t: Query] = [:]
        lock.withLock {
            queries = queries.filter { candidates[$0.key] != nil }
            let time = now()
            for (pid, windows) in candidates {
                let numbers = Set(windows.map(\.number))
                let isHidden = hidden.contains(pid)
                let query: Query
                if let old = queries[pid], old.numbers == numbers, old.hidden == isHidden {
                    query = old
                } else {
                    query = Query(numbers: numbers, hidden: isHidden)
                    queries[pid] = query
                }
                selected[pid] = query
                guard !query.running, time >= query.retryAfter else { continue }
                query.running = true
                if query.answer == nil || time >= query.expires {
                    cold.append(query.group)
                }
                DispatchQueue.global(qos: .userInteractive).async(group: query.group) { [self] in
                    let answer = read(pid, numbers)
                    lock.withLock {
                        query.running = false
                        let finished = now()
                        if let answer {
                            query.answer = answer
                            // 同号窗口也会关闭或重新打开。空结果更早复查，短时间内异步刷新。
                            query.retryAfter = finished + .milliseconds(answer.numbers.isEmpty ? 35 : 100)
                            query.expires = finished + .seconds(2)
                        } else {
                            query.retryAfter = finished + .milliseconds(500)
                        }
                    }
                }
            }
        }
        for group in cold { _ = group.wait(timeout: start + .milliseconds(40)) }
        return lock.withLock {
            var results: [pid_t: Answer] = [:]
            let time = now()
            for (pid, query) in selected where queries[pid] === query && time < query.expires {
                results[pid] = query.answer
            }
            return results
        }
    }

    static func windowNumbers(pid: pid_t, candidates: Set<Int>) -> Answer? {
        windowNumbers(pid: pid, candidates: candidates) { true }
    }

    static func windowNumbers(pid: pid_t, candidates: Set<Int>, shouldContinue: () -> Bool) -> Answer? {
        let attributes = [kAXRoleAttribute, kAXMinimizedAttribute] as CFArray
        return windowNumbers(
            candidates: candidates,
            shouldContinue: shouldContinue,
            fetchWindows: {
                var value: CFTypeRef?
                let element = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(element, 0.15)
                let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
                guard status == .success else { return nil }
                return value as? [AXUIElement]
            },
            windowID: { (window: AXUIElement) in
                AXUIElementSetMessagingTimeout(window, 0.15)
                return WindowAccess.number(of: window)
            },
            readAttributes: { window in
                var values: CFArray?
                let result = AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values)
                let fields = values as? [Any]
                return (result, fields?.first as? String, fields?[safe: 1] as? Bool == true)
            },
            readRole: { window in
                var single: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &single) == .success else {
                    return nil
                }
                return single as? String
            }
        )
    }

    static func windowNumbers<Element>(
        candidates: Set<Int>,
        shouldContinue: () -> Bool,
        fetchWindows: () -> [Element]?,
        windowID: (Element) -> Int?,
        readAttributes: (Element) -> (result: AXError, role: String?, minimized: Bool),
        readRole: (Element) -> String?
    ) -> Answer? {
        guard shouldContinue() else { return nil }
        if candidates.isEmpty { return Answer() }
        guard let windows = fetchWindows(), shouldContinue() else { return nil }
        var answer = Answer()
        for window in windows {
            guard shouldContinue() else { return nil }
            let id = windowID(window)
            if let id, !candidates.contains(id) { continue }
            guard shouldContinue() else { return nil }
            let batch = readAttributes(window)
            var role = batch.role
            if batch.result != .success || role == nil {
                guard batch.result != .cannotComplete, shouldContinue() else { return nil }
                guard let single = readRole(window) else { return nil }
                role = single
            }
            guard role == kAXWindowRole else { continue }
            guard let id else { return nil }
            answer.numbers.insert(id)
            if batch.result == .success, batch.minimized { answer.minimized.insert(id) }
            if answer.numbers.count == candidates.count { break }
        }
        return shouldContinue() ? answer : nil
    }
}
