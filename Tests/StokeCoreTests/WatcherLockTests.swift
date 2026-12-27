import Foundation
import XCTest

@testable import StokeCore

/// Two bugs of `stoke start`, `relaunch` and `stop`: they could signal the process number a past watcher left in
/// `watcher.lock`, which may be another program's by now, and a command looking for the watcher could refuse one that
/// was starting. Each test stops one side halfway and runs the other. A closed descriptor stands for a watcher that
/// ended: the kernel drops a lock the same way in both.
final class WatcherLockTests: XCTestCase {
    private let past: pid_t = 100_001
    private let starting: pid_t = 100_002
    private var path = ""

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        path = folder.appendingPathComponent("watcher.lock").path
        close(try WatcherLock.acquire(path, as: past, beforeWriting: {}))
    }

    func testALookDuringAWatchersStartNamesThatWatcherNotAPastOne() throws {
        let path = path
        var look: Concurrent<pid_t?>?
        let lock = try WatcherLock.acquire(path, as: starting) {
            look = Concurrent { WatcherLock.holder(path) }
            look?.giveTimeToFinish()
        }
        defer { close(lock) }
        XCTAssertEqual(try XCTUnwrap(look).result(), starting)
    }

    func testAWatcherStartingDuringALookIsNotRefused() throws {
        let (path, starting) = (path, starting)
        var start: Concurrent<Result<Int32, Error>>?
        let found = WatcherLock.holder(path) {
            start = Concurrent { Result { try WatcherLock.acquire(path, as: starting, beforeWriting: {}) } }
            start?.giveTimeToFinish()
        }
        XCTAssertNil(found, "no watcher ran when the look began")
        close(try XCTUnwrap(start).result().get())
    }

    func testASecondWatcherIsRefusedAndTheFirstStaysFound() throws {
        let lock = try WatcherLock.acquire(path, as: starting, beforeWriting: {})
        XCTAssertThrowsError(try WatcherLock.acquire(path, as: past, beforeWriting: {}))
        XCTAssertEqual(WatcherLock.holder(path), starting)
        close(lock)
        XCTAssertNil(WatcherLock.holder(path), "its number stays in the file, and names nobody")
    }
}

/// Work on a thread of its own, which may have to wait for the thread that started it.
private final class Concurrent<Value>: @unchecked Sendable {
    private let finished = DispatchSemaphore(value: 0)
    private var value: Value?

    init(_ work: @escaping @Sendable () -> Value) {
        Thread.detachNewThread {
            self.value = work()
            self.finished.signal()
        }
    }

    /// Long enough for the work to end when nothing makes it wait; work that does wait goes on afterwards.
    func giveTimeToFinish() {
        if finished.wait(timeout: .now() + 0.3) == .success { finished.signal() }
    }

    func result() throws -> Value {
        guard finished.wait(timeout: .now() + 10) == .success else { throw StokeError("no answer within 10 s") }
        return try XCTUnwrap(value)
    }
}
