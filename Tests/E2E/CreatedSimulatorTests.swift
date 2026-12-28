import XCTest

/// The simulator a class of end-to-end tests creates when no variable names one. It is checked apart from those
/// classes, since a run that names a simulator never creates one.
final class CreatedSimulatorTests: XCTestCase {
    /// Bug: simctl's note about the runtime it picked was read as part of the simulator's id, so every class failed in
    /// setup and left its simulator behind.
    func testSimulatorOnTheNewestRuntimeIsCreatedAndDeleted() throws {
        try XCTSkipUnless(SimulatorSessionCase.enabled, "set STOKE_E2E=1 to run the end-to-end tests on a simulator")
        let before = try simulators()
        let id = try SimulatorSessionCase.createSimulator(runtime: nil)
        let created = try simulators().subtracting(before)
        SimulatorSessionCase.deleteSimulator(id)
        XCTAssertTrue(created.contains(id), "\(id) is not one of the new simulators \(created)")
        XCTAssertFalse(try simulators().contains(id), "\(id) was not deleted")
    }

    /// Bug: a new simulator rendered all its wallpapers and widgets once while the 50-edit test ran. One edit's compile
    /// then took longer than the 120 s that `stoke wait` waits, and the test failed with "nothing came back".
    func testCreatedSimulatorRendersNoWallpapersOrWidgets() throws {
        try XCTSkipUnless(SimulatorSessionCase.enabled, "set STOKE_E2E=1 to run the end-to-end tests on a simulator")
        let id = try SimulatorSessionCase.createSimulator(runtime: nil)
        defer { SimulatorSessionCase.deleteSimulator(id) }
        let booted = simctl(["boot", id])
        XCTAssertEqual(booted.status, 0, booted.output)
        // Each line of the list ends with a service's name.
        let list = simctl(["spawn", id, "launchctl", "list"])
        let services = list.output.split(separator: "\n").compactMap { $0.split(separator: "\t").last }
        XCTAssertTrue(services.contains("com.apple.SpringBoard"), "not a list of services: \(list.output)")
        XCTAssertFalse(services.contains("com.apple.PosterBoard"), "the simulator renders wallpapers")
        XCTAssertFalse(services.contains("com.apple.chronod"), "the simulator renders widgets")
    }

    private func simctl(_ arguments: [String]) -> (status: Int32, output: String) {
        SimulatorSessionCase.run(
            "/usr/bin/xcrun", ["simctl"] + arguments, in: FileManager.default.temporaryDirectory)
    }

    private func simulators() throws -> Set<String> {
        let list = SimulatorSessionCase.run(
            "/usr/bin/xcrun", ["simctl", "list", "devices", "--json"], in: FileManager.default.temporaryDirectory,
            errors: Pipe())
        XCTAssertEqual(list.status, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(list.output.utf8)) as? [String: Any])
        let devices = try XCTUnwrap(json["devices"] as? [String: [[String: Any]]])
        return Set(devices.values.joined().compactMap { $0["udid"] as? String })
    }
}
