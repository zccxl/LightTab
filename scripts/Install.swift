import AppKit
import Darwin

// Invoked by install.sh. Stage on the destination volume so upgrades can swap
// both bundles atomically and keep the previous one until the new app launches.
let appID = "com.zxl.LightTab"
let files = FileManager.default

struct InstallError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func validateBundle(_ url: URL) throws {
    let attributes = try files.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeDirectory,
          Bundle(url: url)?.bundleIdentifier == appID else {
        throw InstallError("Unexpected bundle at \(url.path).")
    }
}

func verify(_ url: URL) throws {
    try validateBundle(url)
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    check.arguments = ["--verify", "--strict", "-R=identifier \"\(appID)\"", url.path]
    try check.run()
    check.waitUntilExit()
    guard check.terminationStatus == 0 else { throw InstallError("Invalid signature on the staged app.") }
}

func replace(_ source: URL, _ target: URL, swapping: Bool) throws {
    let flags = UInt32(swapping ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(source.path, target.path, flags) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

@MainActor
func launch(_ target: URL) async throws {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    let app = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
    try await Task.sleep(nanoseconds: 700_000_000)
    guard app.bundleURL?.resolvingSymlinksInPath() == target, !app.isTerminated else {
        throw InstallError("The installed app did not stay open.")
    }
}

@MainActor
func install(source: URL, directory: URL) async throws {
    let lock = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard lock >= 0 else { throw InstallError("Cannot open \(directory.path).") }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw InstallError("Another install is in progress.") }

    let target = directory.appendingPathComponent("LightTab.app", isDirectory: true)
    let upgrading = files.fileExists(atPath: target.path)
    if upgrading { try validateBundle(target) }
    let work = directory.appendingPathComponent(".LightTab-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var keepBackup = false
    defer { if !keepBackup { try? files.removeItem(at: work) } }
    let staged = work.appendingPathComponent("LightTab.app", isDirectory: true)
    try files.copyItem(at: source, to: staged)
    try verify(staged)

    let running = NSRunningApplication.runningApplications(withBundleIdentifier: appID).filter { !$0.isTerminated }
    guard running.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath() == target }) else {
        throw InstallError("Quit the copy of LightTab running from a different location first.")
    }
    for app in running { app.terminate() }
    for _ in 0..<50 {
        if running.allSatisfy(\.isTerminated) { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    guard running.allSatisfy(\.isTerminated) else { throw InstallError("Quit LightTab and try again.") }

    var installed = false
    do {
        try replace(staged, target, swapping: upgrading)
        installed = true
        try await launch(target)
    } catch {
        if installed {
            do {
                try replace(target, staged, swapping: upgrading)
            } catch {
                keepBackup = true
                throw InstallError("Rollback failed. Check \(target.path) and \(staged.path) before retrying. \(error.localizedDescription)")
            }
        }
        if !running.isEmpty { try await launch(target) }
        throw error
    }
    print("Installed and launched \(target.path)")
}

guard CommandLine.arguments.count == 3 else {
    fputs("Run ./scripts/install.sh from the project directory.\n", stderr)
    exit(64)
}
do {
    let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true).resolvingSymlinksInPath()
    try await install(source: source, directory: directory)
} catch {
    fputs("LightTab installation failed. \(error.localizedDescription)\n", stderr)
    exit(1)
}
