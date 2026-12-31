import AppKit
import Darwin
import Foundation

/// Ensures only one AlmaSnap menu-bar process runs. A second launch hands off to the
/// existing instance (reopen / URL) and exits. `--ocr-worker` subprocesses skip this guard.
public final class SingleInstanceGuard {
    public static let shared = SingleInstanceGuard()
    public static let reopenNotification = Notification.Name("com.almasnap.singleInstance.reopen")
    public static let bundleIdentifier = "com.almasnap.app"

    public let lockURL: URL
    public let reopenRequestURL: URL

    private var lockFD: Int32 = -1
    private var directoryFD: Int32 = -1
    private var directorySource: DispatchSourceFileSystemObject?
    private var distributedObserver: NSObjectProtocol?

    public init(lockURL: URL = SingleInstanceGuard.defaultLockURL) {
        self.lockURL = lockURL
        self.reopenRequestURL = lockURL.deletingLastPathComponent().appendingPathComponent("reopen.request")
    }

    public static var defaultLockURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent("AlmaSnap", isDirectory: true).appendingPathComponent("instance.lock")
    }

    deinit {
        stopWatching()
        release()
    }

    /// Returns `true` when this process owns the single-instance lock and should continue launching.
    @discardableResult
    public func claimOrHandoff(arguments: [String] = CommandLine.arguments) -> Bool {
        if tryClaim() {
            return true
        }
        handoffToExistingInstance(urls: Self.almasnapURLs(in: arguments))
        return false
    }

    @discardableResult
    public func tryClaim() -> Bool {
        if lockFD >= 0 { return true }
        let directory = lockURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        ftruncate(fd, 0)
        let pidLine = "\(ProcessInfo.processInfo.processIdentifier)\n"
        _ = pidLine.withCString { write(fd, $0, strlen($0)) }
        lockFD = fd
        return true
    }

    public func release() {
        guard lockFD >= 0 else { return }
        flock(lockFD, LOCK_UN)
        close(lockFD)
        lockFD = -1
    }

    public func handoffToExistingInstance(urls: [URL] = []) {
        let payload = urls.map(\.absoluteString).joined(separator: "\n")
        try? payload.write(to: reopenRequestURL, atomically: true, encoding: .utf8)
        DistributedNotificationCenter.default().postNotificationName(
            Self.reopenNotification,
            object: Bundle.main.bundleIdentifier ?? Self.bundleIdentifier,
            userInfo: ["urls": urls.map(\.absoluteString)],
            deliverImmediately: true
        )
        if let pid = readLockPID(), let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            app.activate(options: [.activateAllWindows])
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier)
                .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }?
                .activate(options: [.activateAllWindows])
        }
        Thread.sleep(forTimeInterval: 0.15)
    }

    public func startWatchingReopenRequests(handler: @escaping ([URL]) -> Void) {
        stopWatching()
        consumeReopenRequest(handler: handler)

        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.consumeReopenRequest(handler: handler)
        }

        let directory = lockURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        directoryFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.consumeReopenRequest(handler: handler)
        }
        source.setCancelHandler {
            close(fd)
        }
        directorySource = source
        source.resume()
    }

    public func stopWatching() {
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
            self.distributedObserver = nil
        }
        directorySource?.cancel()
        directorySource = nil
        directoryFD = -1
    }

    public func consumeReopenRequest(handler: ([URL]) -> Void) {
        guard FileManager.default.fileExists(atPath: reopenRequestURL.path) else { return }
        let raw = (try? String(contentsOf: reopenRequestURL, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: reopenRequestURL)
        let urls = raw
            .split(whereSeparator: \.isNewline)
            .compactMap { URL(string: String($0)) }
        handler(urls)
    }

    public func readLockPID() -> pid_t? {
        guard let raw = try? String(contentsOf: lockURL, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int32(trimmed), value > 0 else { return nil }
        return value
    }

    public static func almasnapURLs(in arguments: [String]) -> [URL] {
        arguments.compactMap { argument in
            guard let url = URL(string: argument), url.scheme?.lowercased() == "almasnap" else { return nil }
            return url
        }
    }
}
