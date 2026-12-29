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

    /// Bug: a new simulator's own first-start work kept the Mac busy while the tests made their edits. One edit's
    /// compile then took longer than the 120 s that `stoke wait` waits, and the test failed with "nothing came back".
    func testCreatedSimulatorStartsWithoutUnneededServices() throws {
        try XCTSkipUnless(SimulatorSessionCase.enabled, "set STOKE_E2E=1 to run the end-to-end tests on a simulator")
        let id = try SimulatorSessionCase.createSimulator(runtime: nil)
        defer { SimulatorSessionCase.deleteSimulator(id) }
        // Boots the simulator and returns once it finished starting, when every service it has is in the list.
        let booted = simctl(["bootstatus", id, "-b"])
        XCTAssertEqual(booted.status, 0, booted.output)
        // Each line of the list ends with a service's name; a service that is switched off is not in it.
        let list = simctl(["spawn", id, "launchctl", "list"])
        let services = Set(
            list.output.split(separator: "\n").compactMap { $0.split(separator: "\t").last.map(String.init) })
        XCTAssertTrue(services.contains("com.apple.SpringBoard"), "not a list of services: \(list.output)")
        XCTAssertEqual(services.intersection(UnneededServices.labels).sorted(), [], "these are not switched off")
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
