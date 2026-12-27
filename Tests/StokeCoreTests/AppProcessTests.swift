import Foundation
import XCTest

@testable import StokeCore

final class AppProcessTests: XCTestCase {
    /// Bug: right after the app was killed, `wait` still exited 0. An ended process keeps its number until its parent
    /// collects it, which a busy simulator does late, and `kill(pid, 0)` succeeds until then.
    func testAnEndedAppItsParentHasNotCollectedDoesNotRun() throws {
        var pid: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/usr/bin/true"), nil]
        defer { free(arguments[0]) }
        XCTAssertEqual(posix_spawn(&pid, "/usr/bin/true", nil, nil, &arguments, nil), 0)
        defer { waitpid(pid, nil, 0) }
        var ended = siginfo_t()
        // WNOWAIT leaves the ended process uncollected.
        XCTAssertEqual(waitid(P_PID, id_t(pid), &ended, WEXITED | WNOWAIT), 0)
        XCTAssertFalse(appRuns(ready(pid: pid, at: Date().timeIntervalSince1970)))
    }

    /// The task's ask: `wait` answers 3 when the app that reported ready has ended, so a program that started later
    /// and took over its process number is not that app.
    func testALaterProgramWithTheAppsNumberIsNotTheApp() {
        XCTAssertTrue(appRuns(ready(pid: getpid(), at: Date().timeIntervalSince1970)))
        // The ready event of a real session, from before this process started.
        XCTAssertFalse(appRuns(ready(pid: getpid(), at: 1_796_982_146.240891)))
    }

    func ready(pid: pid_t, at time: Double) -> Event {
        var event = Event("ready", generation: 0, sourceId: "ef002ef135ce6bad")
        event.pid = Int(pid)
        event.t = time
        return event
    }
}
