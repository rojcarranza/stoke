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

    /// `wait` answers 3 once the app that reported ready has ended, so a program that started later and took over its
    /// process number is not that app.
    func testALaterProgramWithTheAppsNumberIsNotTheApp() {
        XCTAssertTrue(appRuns(ready(pid: getpid(), at: Date().timeIntervalSince1970)))
        // The ready event of a real session, from before this process started.
        XCTAssertFalse(appRuns(ready(pid: getpid(), at: 1_796_982_146.240891)))
    }

    /// Bug: on a busy Mac `start` gave up with "the session's earlier app does not end" and had not signalled the app.
    /// Its 10 seconds ran out during the first look at every process, before it ended anything.
    func testAnAppIsEndedAlsoWhenTheLookForItTakesLongerThanTheLimit() throws {
        let app = try launch(session: "/work/a/session")
        defer { end(app) }
        let left = endApps(within: 0.2) {
            usleep(300_000)
            return apps(launchedFor: "/work/a/session")
        }
        XCTAssertNil(left)
        XCTAssertEqual(apps(launchedFor: "/work/a/session"), [])
    }

    /// `start` ends the apps of its own session only: another working copy's app goes on, also when the path of its
    /// session begins or ends with the path of this one.
    func testOnlyTheAppsOfTheSessionAreFound() throws {
        let launched = try ["/work/a/session", "/work/a/session", "/work/a/session-2", "/Volumes/b/work/a/session"]
            .map(launch(session:))
        defer { launched.forEach(end) }
        XCTAssertEqual(apps(launchedFor: "/work/a/session").sorted(), launched.prefix(2).sorted())
    }

    /// A program that waits, launched as simctl launches the app. The system hides the environment of its own programs,
    /// such as /bin/sleep, so this one is compiled.
    func launch(session: String) throws -> pid_t {
        let folder = FileManager.default.temporaryDirectory.appending(path: "stoke-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "app.c").path, app = folder.appending(path: "app").path
        try "#include <unistd.h>\nint main(void) { for (;;) pause(); }\n".write(
            toFile: source, atomically: true, encoding: .utf8)
        let compile = try Process.run(URL(filePath: "/usr/bin/xcrun"), arguments: ["clang", source, "-o", app])
        compile.waitUntilExit()
        XCTAssertEqual(compile.terminationStatus, 0)
        var pid: pid_t = 0
        var arguments = [strdup(app), nil], environment = [strdup("STOKE_SESSION=\(session)"), nil]
        defer { (arguments + environment).forEach { free($0) } }
        XCTAssertEqual(posix_spawn(&pid, app, nil, nil, &arguments, &environment), 0)
        return pid
    }

    func end(_ app: pid_t) {
        kill(app, SIGKILL)
        waitpid(app, nil, 0)
    }

    func ready(pid: pid_t, at time: Double) -> Event {
        var event = Event("ready", generation: 0, sourceId: "ef002ef135ce6bad")
        event.pid = Int(pid)
        event.t = time
        return event
    }
}
