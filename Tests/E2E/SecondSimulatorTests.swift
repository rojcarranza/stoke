import XCTest

/// A `start` on another simulator, in the working copy of the class's session. proofs/cases/simulators.py replays more
/// orders of it without a simulator; here the apps are a simulator's own processes.
final class SecondSimulatorTests: SimulatorSessionCase {
    /// Bug: the app on the first simulator went on loading the edits, which were compiled for the new app, and `wait`
    /// exited 0 when only that app had loaded one.
    func testOnlyTheAppOnTheLastSimulatorLoadsAnEdit() throws {
        let second = try Self.createSimulator(runtime: nil)
        defer { Self.deleteSimulator(second) }
        let started = Self.stoke(["start", "--device", second])
        XCTAssertEqual(started.status, 0, started.output)
        let app = pid_t(try XCTUnwrap(readyPids().last))

        kill(app, SIGSTOP)
        defer { kill(app, SIGCONT) }
        let contentView = Self.app.appendingPathComponent("StokeTestApp/ContentView.swift").path
        try edit(
            contentView, ".fill(Color(red: 0.16, green: 0.42, blue: 0.86))",
            ".fill(Color(red: 0.90, green: 0.20, blue: 0.10))")
        let bundle = Self.app.appendingPathComponent(".stoke/StokeTestApp/session/drop/gen-1.bundle").path
        let compiled = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: bundle) }, object: nil)
        wait(for: [compiled], timeout: 120)
        let paused = wait(contentView, timeout: 5)
        XCTAssertEqual(paused.status, 3, paused.output)

        kill(app, SIGCONT)
        let answer = wait(contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        assertColor(try screenshot(), x: 360, y: 100, (230, 51, 26), "the second simulator shows the edited red")
        XCTAssertEqual(
            Self.readEvents().filter { $0["event"] as? String == "reloaded" }.count, 1, "one app loaded the edit")
    }
}
