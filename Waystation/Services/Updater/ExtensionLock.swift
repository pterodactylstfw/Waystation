import Foundation

/// Held while installed extensions are changed, so the open app and a background run never change them at once.
/// Uses `flock`: macOS drops the lock when a process exits or crashes. Not reentrant, so take it only in the outermost step.
nonisolated final class ExtensionLock: Sendable {
    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    /// Waits until no one else, in this process or another, holds the lock for `directory`.
    static func acquire(
        in directory: URL, onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ExtensionLock {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("extensions.lock").path
        // O_CLOEXEC: a tool started meanwhile must not inherit the lock and keep it after we are done.
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw WaystationError.registryError(reason: "Could not open \(path): \(String(cString: strerror(errno)))")
        }
        let lock = ExtensionLock(descriptor: descriptor)
        var announced = false
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else {
                throw WaystationError.registryError(reason: "Could not lock \(path): \(String(cString: strerror(errno)))")
            }
            if !announced { onOutputLine?("Waiting for another Waystation task to finish...") }
            announced = true
            try await Task.sleep(for: .milliseconds(500))
        }
        return lock
    }

    /// Call it from a `defer`: Swift may free an unused object before the end of its scope.
    func release() { flock(descriptor, LOCK_UN) }

    deinit { close(descriptor) }
}
