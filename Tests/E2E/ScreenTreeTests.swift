import Foundation
import XCTest

/// docs/PRD.md section 6.2 on a simulator: `stoke tree` reads the running app's screen, and `stoke wait --check`
/// reports the layout faults of the screen a reload shows. Each fault test swaps the app's screen for one of
/// `LayoutScreens.swift` with a live edit.
final class ScreenTreeTests: SimulatorSessionCase {
    override class var appArguments: [String] { ["-screen", "layout"] }

    static var rootView: String { app.appendingPathComponent("StokeTestApp/StokeTestApp.swift").path }

    func test1TreeListsTheScreenWithoutThePill() throws {
        let tree = Self.stoke(["tree"])
        XCTAssertEqual(tree.status, 0, tree.output)
        let lines = tree.output.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains(#"button "Add order" 346,66 36x36"#), tree.output)
        XCTAssertTrue(lines.contains(#"switch "Notifications" 16,168 370x52"#), tree.output)
        XCTAssertTrue(lines.contains(#"button "Order 1" 16,220 370x52"#), tree.output)
        XCTAssertFalse(tree.output.contains("stoke "), tree.output)
    }

    func test2SmallTapTargetIsReportedAfterAReload() throws {
        let findings = try findings(after: "CleanScreen", shows: "SmallTargetScreen")
        XCTAssertEqual(findings.map(\.check), ["small-tap-target"])
        XCTAssertEqual(findings.first?.labels, ["Settings"])
    }

    func test3ControlWithNoLabelIsReportedAfterAReload() throws {
        let findings = try findings(after: "SmallTargetScreen", shows: "UnlabeledScreen")
        XCTAssertEqual(findings.map(\.check), ["unlabeled-control"])
        XCTAssertEqual(findings.first?.labels, [""])
    }

    func test4OverlappingControlsAreReportedAfterAReload() throws {
        let findings = try findings(after: "UnlabeledScreen", shows: "OverlapScreen")
        XCTAssertEqual(findings.map(\.check), ["overlapping-controls"])
        XCTAssertEqual(findings.first?.labels, ["Save", "Delete"])
    }

    func test5CleanScreenReportsNothingAfterAReload() throws {
        XCTAssertEqual(try findings(after: "OverlapScreen", shows: "CleanScreen").map(\.check), [])
    }

    /// The read comes straight after `start`, while the simulator still loads its accessibility bundles: a stepper has
    /// no elements until they are in.
    func test6FirstTreeAfterStartHoldsWhatTheSheetShows() throws {
        let started = Self.stoke(["start", "--device", Self.device, "--", "-screen", "sheet"])
        XCTAssertEqual(started.status, 0, started.output)
        let tree = Self.stoke(["tree"])
        XCTAssertEqual(tree.status, 0, tree.output)
        XCTAssertTrue(tree.output.contains(#"button "Quantity, Increment""#), tree.output)
        XCTAssertFalse(tree.output.contains("Under the sheet"), tree.output)
    }

    /// No findings must never read as a clean screen when the screen could not be read.
    func test7ChecksThatCannotRunSaySo() throws {
        let pid = pid_t(try XCTUnwrap(readyPids().last))
        // A stopped app still runs, so `wait` exits 0, but it cannot answer a request for its screen.
        XCTAssertEqual(kill(pid, SIGSTOP), 0)
        defer { kill(pid, SIGCONT) }
        let answer = Self.stoke(["wait", "--check", Self.rootView])
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("layout checks did not run"), answer.output)
    }

    /// Replaces the screen of the `layout` case, waits for the reload with `--check`, and returns what it reported.
    private func findings(after old: String, shows new: String) throws -> [(check: String, labels: [String])] {
        try edit(Self.rootView, "case \"layout\":\n            \(old)()", "case \"layout\":\n            \(new)()")
        let answer = Self.stoke(["wait", "--check", Self.rootView])
        XCTAssertEqual(answer.status, 0, answer.output)
        var lines = answer.output.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.first?.hasPrefix("reloaded: ") == true, answer.output)
        lines.removeFirst()
        return try lines.map { line in
            let object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], answer.output)
            let elements = ["element", "other"].compactMap { object[$0] as? [String: Any] }
            return (object["check"] as? String ?? "", elements.compactMap { $0["label"] as? String })
        }
    }
}
