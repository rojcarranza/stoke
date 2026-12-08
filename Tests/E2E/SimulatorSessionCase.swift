import Foundation
import XCTest

/// One hot session for a class of end-to-end tests: the real CLI, hot build and loader on a copy of the test app. The
/// tests of a class share the session and run in name order, as a developer's edits would follow each other. They use
/// the simulator named by STOKE_E2E_DEVICE, or create an iPhone 18 Pro simulator and delete it afterwards.
///
/// They run only with STOKE_E2E=1: they take minutes and need a simulator, so a plain `swift test` skips them.
class SimulatorSessionCase: XCTestCase {
    static let enabled = ProcessInfo.processInfo.environment["STOKE_E2E"] == "1"
    nonisolated(unsafe) static var app = URL(fileURLWithPath: "/")
    nonisolated(unsafe) static var device = ""
    nonisolated(unsafe) static var createdDevice = false
    nonisolated(unsafe) static var setupError: String?
    /// What the class's own `stoke start` printed.
    nonisolated(unsafe) static var startOutput = ""

    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var events: String { app.appendingPathComponent(".stoke/StokeTestApp/session/events.jsonl").path }

    /// The launch arguments the class's session starts the app with.
    class var appArguments: [String] { [] }

    override class func setUp() {
        super.setUp()
        guard enabled else { return }
        setupError = nil
        createdDevice = false
        do {
            app = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-e2e-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: repository.appendingPathComponent("TestApp"), to: app)
            // A session left by a run by hand would make the first start a warm one.
            try? FileManager.default.removeItem(at: app.appendingPathComponent(".stoke"))
            if let named = ProcessInfo.processInfo.environment["STOKE_E2E_DEVICE"] {
                device = named
            } else {
                device = run("/usr/bin/xcrun", ["simctl", "create", "stoke-e2e", "iPhone 18 Pro"]).output
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                createdDevice = true
            }
            let started = stoke(["start", "--device", device, "--"] + appArguments)
            startOutput = started.output
            if started.status != 0 { setupError = "stoke start failed: \(started.output)" }
        } catch {
            setupError = "\(error)"
        }
    }

    override class func tearDown() {
        guard enabled else { return super.tearDown() }
        stoke(["stop"])
        if createdDevice {
            run("/usr/bin/xcrun", ["simctl", "shutdown", device])
            run("/usr/bin/xcrun", ["simctl", "delete", device])
        }
        try? FileManager.default.removeItem(at: app)
        super.tearDown()
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(Self.enabled, "set STOKE_E2E=1 to run the end-to-end tests on a simulator")
        if let error = Self.setupError {
            throw NSError(domain: "SimulatorSessionCase", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
    }

    @discardableResult
    static func run(_ program: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.currentDirectoryURL = app
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static var stokeExecutable: URL {
        Bundle(for: SimulatorSessionCase.self).bundleURL.deletingLastPathComponent().appendingPathComponent("stoke")
    }

    @discardableResult
    static func stoke(_ arguments: [String]) -> (status: Int32, output: String) {
        run(stokeExecutable.path, arguments)
    }

    func wait(_ file: String, timeout: Int = 120) -> (status: Int32, output: String) {
        Self.stoke(["wait", file, "--timeout", "\(timeout)"])
    }

    func edit(_ file: String, _ old: String, _ new: String) throws {
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains(old), "\(file) does not contain \(old)")
        try text.replacingOccurrences(of: old, with: new).write(toFile: file, atomically: true, encoding: .utf8)
    }

    static func readEvents() -> [[String: Any]] {
        let text = (try? String(contentsOfFile: events, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }
}
