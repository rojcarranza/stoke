import Foundation

/// The watcher holds an exclusive lock on `watcher.lock` for its whole life and writes its process id there. The
/// kernel drops the lock when the process ends, so a held lock means this session's watcher is alive.
///
/// That lock alone does not say whose number the file holds: between taking it and writing, a watcher leaves a past
/// watcher's number there, which may be another program's by now. A reader, which tests the lock by taking it, would
/// also refuse a watcher that starts at that moment. So a watcher's start and a reader's look each hold a second
/// lock, on `watcher.lock.guard`, from beginning to end. `docs/proofs/WatcherLock.lean` states both rules.
public enum WatcherLock {
    /// Takes the lock for the calling process until it exits. The descriptor closes on exec, so the compilers and
    /// builds the watcher starts never hold the lock after it ends.
    public static func acquire(_ path: String) throws {
        _ = try acquire(path, as: getpid(), beforeWriting: {})
    }

    /// The process id of the watcher that holds the lock, or nil when none does.
    public static func holder(_ path: String) -> pid_t? {
        holder(path, whileTesting: {})
    }

    /// `acquire`, for a watcher numbered `pid` that lives until the returned descriptor closes. `beforeWriting` runs
    /// while the file still holds the past watcher's number.
    static func acquire(_ path: String, as pid: pid_t, beforeWriting: () -> Void) throws -> Int32 {
        let guardLock = try takeGuard(path)
        defer { close(guardLock) }
        let lock = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard lock >= 0 else { throw StokeError("cannot open \(path)") }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            throw StokeError("another watcher already runs for this session")
        }
        beforeWriting()
        let text = Array("\(pid)\n".utf8)
        guard ftruncate(lock, 0) == 0, text.withUnsafeBytes({ write(lock, $0.baseAddress, $0.count) }) == text.count
        else {
            // Closed before the guard: a held lock with another number in the file is what readers must never see.
            close(lock)
            throw StokeError("cannot write \(path)")
        }
        return lock
    }

    /// `holder`; `whileTesting` runs while the reader holds the lock it found free.
    static func holder(_ path: String, whileTesting: () -> Void) -> pid_t? {
        guard let guardLock = try? takeGuard(path) else { return nil }
        defer { close(guardLock) }
        let lock = open(path, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else { return nil }
        // Runs before the guard closes, so no starting watcher meets the reader's own lock.
        defer { close(lock) }
        if flock(lock, LOCK_SH | LOCK_NB) == 0 {
            whileTesting()
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = pread(lock, &buffer, buffer.count, 0)
        let text = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self)
        return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Waits for the guard, which each side holds only for a few file calls, and returns its descriptor.
    private static func takeGuard(_ path: String) throws -> Int32 {
        let guardLock = open("\(path).guard", O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard guardLock >= 0 else { throw StokeError("cannot open \(path).guard") }
        while flock(guardLock, LOCK_EX) != 0 {
            guard errno == EINTR else {
                close(guardLock)
                throw StokeError("cannot lock \(path).guard")
            }
        }
        return guardLock
    }
}
