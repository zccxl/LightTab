import Foundation

/// All state transitions run on the main thread. The fetch itself is asynchronous.
@MainActor
final class UpdateController {
    enum Presentation: Equatable {
        case checking, current
        case ahead(String)
        case available(UpdateRelease)
        case failed(offline: Bool)
    }

    private enum Key {
        static let automatic = "LightTab.updates.automatic"
        static let attempted = "LightTab.updates.lastAttempt"
        static let skipped = "LightTab.updates.skipped"
        static let cached = "LightTab.updates.available"
        static let remind = "LightTab.updates.remindAfter"
    }

    private static let day: TimeInterval = 24 * 60 * 60
    private let defaults: UserDefaults
    private let fetch: () async throws -> UpdateRelease
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var manual = false
    private var cached: UpdateRelease?
    let installed: String

    var onChange: (() -> Void)?
    var present: ((Presentation) -> Void)?

    init(defaults: UserDefaults = .standard,
         installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.7.0",
         fetch: @escaping () async throws -> UpdateRelease = UpdateRelease.fetch) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
    }

    var checking: Bool { task != nil }

    var automatic: Bool {
        get { defaults.bool(forKey: Key.automatic) }
        set {
            defaults.set(newValue, forKey: Key.automatic)
            if !newValue && !manual { stop() }
            schedule()
        }
    }

    var available: UpdateRelease? {
        guard let cached, defaults.string(forKey: Key.skipped) != cached.version else { return nil }
        if let until = defaults.object(forKey: Key.remind) as? Date, until > Date() { return nil }
        return cached
    }

    func start() {
        if let data = defaults.data(forKey: Key.cached),
           let release = try? JSONDecoder().decode(UpdateRelease.self, from: data),
           (try? release.compare(to: installed)) == .orderedDescending {
            cached = release
        } else {
            defaults.removeObject(forKey: Key.cached)
            defaults.removeObject(forKey: Key.remind)
            cached = nil
        }
        schedule()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        task?.cancel()
        task = nil
        manual = false
    }

    func checkNow() {
        manual = true
        present?(.checking)
        if !checking { begin() }
    }

    func cancelManualCheck() {
        guard manual else { return }
        stop()
        schedule()
    }

    func skip(_ release: UpdateRelease) {
        defaults.set(release.version, forKey: Key.skipped)
        if cached?.version == release.version { save(nil) }
        schedule()
    }

    func remindLater(_ release: UpdateRelease) {
        guard cached?.version == release.version else { return }
        defaults.removeObject(forKey: Key.skipped)
        defaults.set(Date().addingTimeInterval(Self.day), forKey: Key.remind)
        schedule()
    }

    private func save(_ release: UpdateRelease?) {
        if release == nil || cached?.version != release?.version {
            defaults.removeObject(forKey: Key.remind)
        }
        cached = release
        if let release, let data = try? JSONEncoder().encode(release) {
            defaults.set(data, forKey: Key.cached)
        } else {
            defaults.removeObject(forKey: Key.cached)
        }
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        let now = Date()
        var next: Date?
        if let until = defaults.object(forKey: Key.remind) as? Date {
            if until > now && until.timeIntervalSince(now) <= Self.day {
                next = until
            } else {
                defaults.removeObject(forKey: Key.remind)
            }
        }
        if automatic && !checking {
            let last = defaults.object(forKey: Key.attempted) as? Date
            let due = last?.addingTimeInterval(Self.day) ?? now
            if due <= now || due.timeIntervalSince(now) > Self.day {
                begin()
                return
            }
            next = min(next ?? due, due)
        }
        if let next {
            timer = Timer.scheduledTimer(withTimeInterval: next.timeIntervalSince(now), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }
            timer?.tolerance = 60
        }
        onChange?()
    }

    private func begin() {
        timer?.invalidate()
        timer = nil
        // A failed or cancelled attempt still consumes the automatic check slot.
        defaults.set(Date(), forKey: Key.attempted)
        task = Task { [weak self, fetch] in
            let result: Result<UpdateRelease, Error>
            do {
                result = .success(try await fetch())
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finish(result)
        }
        onChange?()
    }

    private func finish(_ result: Result<UpdateRelease, Error>) {
        let showResult = manual
        manual = false
        task = nil
        let state: Presentation
        do {
            let release = try result.get()
            let comparison = try release.compare(to: installed)
            if comparison == .orderedDescending {
                save(release)
                state = .available(release)
            } else {
                save(nil)
                state = comparison == .orderedSame ? .current : .ahead(release.version)
            }
        } catch {
            let offline = (error as? URLError)?.code == .notConnectedToInternet
            state = .failed(offline: offline)
        }
        schedule()
        if showResult { present?(state) }
    }
}
