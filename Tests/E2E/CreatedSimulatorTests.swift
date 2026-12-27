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
