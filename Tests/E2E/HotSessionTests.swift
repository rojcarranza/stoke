import Foundation
import XCTest

/// docs/PRD.md section 6.1 on a simulator: each test edits a copy of the test app, takes stoke's answer from
/// `stoke wait` and reads the screen back from `stoke shot`.
final class HotSessionTests: SimulatorSessionCase {
    nonisolated(unsafe) static var firstPid = 0

    static var contentView: String { app.appendingPathComponent("StokeTestApp/ContentView.swift").path }
    static var model: String { app.appendingPathComponent("StokeTestApp/CounterModel.swift").path }

    override class func setUp() {
        super.setUp()
        guard enabled else { return }
        firstPid = readEvents().last { $0["event"] as? String == "ready" }?["pid"] as? Int ?? 0
    }

    // MARK: a first start builds once

    /// Bug: a first `stoke start` on an app with an asset catalog built the app twice with nothing saved, because it
    /// took Xcode's generated asset symbols, which the build writes, for a save made during the build.
    func test0FirstStartBuildsOnce() throws {
        let statePath = Self.app.appendingPathComponent(".stoke/StokeTestApp/state.json").path
        let state = try XCTUnwrap(FileManager.default.contents(atPath: statePath))
        let built = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: state) as? [String: Any])?["builtDigests"] as? [String: Any])
        XCTAssertTrue(
            built.keys.contains { $0.hasSuffix("/DerivedSources/GeneratedAssetSymbols.swift") },
            "the build compiled Xcode's generated asset symbols: \(built.keys.sorted())")
        let builds = Self.startOutput.components(separatedBy: "building StokeTestApp for the hot session").count - 1
        XCTAssertEqual(builds, 1, Self.startOutput)
    }

    // MARK: PRD 6.1: value edit, added modifier, second edit

    func test1ValueEditReloadsWithoutRelaunch() throws {
        try edit(
            Self.contentView, ".fill(Color(red: 0.16, green: 0.42, blue: 0.86))",
            ".fill(Color(red: 0.90, green: 0.20, blue: 0.10))")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        let shot = try screenshot()
        assertColor(shot, x: 360, y: 100, (230, 51, 26), "the hero block shows the edited red")
        XCTAssertEqual(readyPids(), [Self.firstPid], "the app was not relaunched")
    }

    func test2AddedModifierLoadsOnTopOfFirstEdit() throws {
        try edit(
            Self.contentView, ".frame(height: 300)\n",
            ".frame(height: 300)\n                .overlay { Color.black.frame(width: 120, height: 120) }\n")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("generation 2"), answer.output)
        let shot = try screenshot()
        assertColor(shot, x: 201, y: 150, (0, 0, 0), "the added black overlay")
        assertColor(shot, x: 360, y: 100, (230, 51, 26), "the first edit's red stays")
        XCTAssertEqual(readyPids(), [Self.firstPid], "the app was not relaunched")
    }

    func test3PrivateFunctionEditReloads() throws {
        try edit(
            Self.contentView, ".fill(Color(red: 0.20, green: 0.66, blue: 0.40))",
            ".fill(Color(red: 0.55, green: 0.24, blue: 0.70))")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        assertColor(try screenshot(), x: 40, y: 370, (140, 61, 179), "the first tile shows the purple from tile(_:)")
    }

    func test4ModelComputedPropertyReloads() throws {
        try edit(Self.model, "Color(red: 0.95, green: 0.75, blue: 0.20)", "Color(red: 0.10, green: 0.10, blue: 0.10)")
        let answer = wait(Self.model)
        XCTAssertEqual(answer.status, 0, answer.output)
        assertColor(try screenshot(), x: 360, y: 320, (26, 26, 26), "the stripe from CounterModel.stripeColor")
    }

    // MARK: PRD 6.1: answers that are not a reload

    /// Bug: with only its imports changed, a file that no longer compiled was answered with exit 0, saying the app
    /// already runs it. No other test edits CatalogView.swift, so no earlier generation makes the watcher compile it.
    func test5ImportOnlyEditNeedsRebuild() throws {
        let catalog = Self.app.appendingPathComponent("StokeTestApp/CatalogView.swift").path
        let built = try String(contentsOfFile: catalog, encoding: .utf8)
        try edit(catalog, "import SwiftUI\n", "")
        let answer = wait(catalog)
        XCTAssertEqual(answer.status, 2, answer.output)
        XCTAssertTrue(answer.output.contains("SwiftUI: import removed"), answer.output)
        try built.write(toFile: catalog, atomically: true, encoding: .utf8)
    }

    func test5StoredPropertyEditNeedsRebuild() throws {
        try edit(Self.contentView, "@State private var taps = 0", "@State private var taps = 1")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 2, answer.output)
        XCTAssertTrue(answer.output.contains("ContentView.taps: stored property changed"), answer.output)
        try edit(Self.contentView, "@State private var taps = 1", "@State private var taps = 0")
    }

    func test6UnloadableEditKeepsLastGoodCode() throws {
        try edit(Self.contentView, ".fill(Color(red: 0.90, green: 0.20, blue: 0.10))", ".fill(unlinkedColor())")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 2, answer.output)
        XCTAssertTrue(answer.output.contains("stoke_test_app_unlinked_color"), answer.output)
        assertColor(try screenshot(), x: 360, y: 100, (230, 51, 26), "the last good red stays")
        try edit(Self.contentView, ".fill(unlinkedColor())", ".fill(Color(red: 0.90, green: 0.20, blue: 0.10))")
        XCTAssertEqual(wait(Self.contentView).status, 0)
    }

    func test7CompileErrorPointsAtTheEditedLine() throws {
        let text = try String(contentsOfFile: Self.contentView, encoding: .utf8)
        let line = try XCTUnwrap(text.components(separatedBy: "\n").firstIndex { $0.contains(".font(.headline)") }) + 1
        try edit(
            Self.contentView, ".font(.headline)\n            Button",
            ".font(.headline)\n                .padding(\"wide\")\n            Button")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 1, answer.output)
        XCTAssertTrue(answer.output.contains("\(Self.contentView):\(line + 1):"), answer.output)
        XCTAssertTrue(answer.output.contains(": error: "), answer.output)
        assertColor(try screenshot(), x: 40, y: 370, (140, 61, 179), "the last good code keeps running")
        try edit(Self.contentView, ".font(.headline)\n                .padding(\"wide\")\n", ".font(.headline)\n")
        XCTAssertEqual(wait(Self.contentView).status, 0)
    }

    // MARK: PRD 6.1: status pill and shot

    func test8ShotLeavesThePillOut() throws {
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-raw-\(UUID().uuidString).png")
            .path
        defer { try? FileManager.default.removeItem(atPath: raw) }
        XCTAssertEqual(Self.run("/usr/bin/xcrun", ["simctl", "io", Self.device, "screenshot", raw]).status, 0)
        let background = (255, 255, 255)
        // The pill's top edge is at 804 pt; at 807 pt the probe reads its colour above the white text, whatever the
        // pill says.
        XCTAssertFalse(close(try pixel(raw, x: 201, y: 807), background), "the raw screen shows the pill")
        assertColor(try screenshot(), x: 201, y: 807, background, "stoke shot leaves the pill out")
    }

    // MARK: PRD 6.1: fresh rebuild after 50 loads

    /// A person saves while the app is rebuilt and relaunched after the 50th load. The save lands after the build read
    /// the file and before the relaunched app reports ready, and it still loads.
    func test9FiftiethLoadRebuildsAndRelaunches() throws {
        let oldPid = try XCTUnwrap(readyPids().last)
        var generation = 0
        var count = 0
        while generation < 50 {
            count += 1
            guard count <= 50 else { return XCTFail("no 50th load after 50 edits") }
            try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload \(count)\")")
            let answer = wait(Self.contentView)
            XCTAssertEqual(answer.status, 0, answer.output)
            generation = try XCTUnwrap(loadedGeneration(answer.output), answer.output)
        }
        try waitUntilEnded(oldPid)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload again\")")
        let saved = try modificationTime(Self.contentView)
        let answer = wait(Self.contentView, timeout: 300)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("generation 1 "), answer.output)
        let events = Self.readEvents()
        let lastReady = try XCTUnwrap(events.lastIndex { $0["event"] as? String == "ready" })
        XCTAssertTrue(events[..<lastReady].contains { $0["event"] as? String == "building" }, "a fresh rebuild ran")
        XCTAssertEqual(events[..<lastReady].last { $0["event"] as? String == "reloaded" }?["generation"] as? Int, 50)
        XCTAssertLessThan(saved, try XCTUnwrap(events[lastReady]["t"] as? Double), "saved before the app was ready")
    }

    // MARK: a save while start launches the app

    /// A person saves while `stoke start` installs and launches the app. The save lands after the build read the file
    /// and before the watcher starts, and it still loads.
    func testYSaveWhileStartLaunchesTheAppLoads() throws {
        let oldPid = try XCTUnwrap(readyPids().last)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-start-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: output.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: output) }
        let start = Process()
        start.executableURL = Self.stokeExecutable
        start.arguments = ["start", "--device", Self.device]
        start.currentDirectoryURL = Self.app
        let handle = try FileHandle(forWritingTo: output)
        start.standardOutput = handle
        start.standardError = handle
        try start.run()
        // A step below that throws would otherwise leave start building and launching the app beside the next test
        // and the class tearDown.
        defer {
            if start.isRunning {
                start.terminate()
                start.waitUntilExit()
            }
        }
        try waitUntilEnded(oldPid)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload at start\")")
        let saved = try modificationTime(Self.contentView)
        start.waitUntilExit()
        try handle.close()
        XCTAssertEqual(start.terminationStatus, 0, (try? String(contentsOf: output, encoding: .utf8)) ?? "")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("generation 1 "), answer.output)
        let ready = try XCTUnwrap(Self.readEvents().last { $0["event"] as? String == "ready" })
        XCTAssertLessThan(saved, try XCTUnwrap(ready["t"] as? Double), "saved before the app was ready")
    }

    // MARK: PRD 6.1: stale answers

    func testZRelaunchedAppAnswersStale() throws {
        XCTAssertEqual(Self.stoke(["relaunch"]).status, 0)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload once more\")")
        XCTAssertEqual(wait(Self.contentView).status, 0, "an edit after the relaunch loads")
        XCTAssertEqual(Self.stoke(["relaunch"]).status, 0)
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 3, answer.output)
        XCTAssertTrue(answer.output.contains("hint: run stoke start"), answer.output)
    }

    /// Bug: after the app ended, `wait` answered unchanged with exit 0 for a file nobody edited since the hot build.
    func testZZEndedAppAnswersStaleForAnUneditedFile() throws {
        let unedited = Self.app.appendingPathComponent("StokeTestApp/PushedDetailScreen.swift").path
        let running = wait(unedited)
        XCTAssertEqual(running.status, 0, running.output)
        // Fails once another test edits this file: the watcher then answered for it, and this test needs a file it
        // never answered for.
        XCTAssertTrue(running.output.contains("has not changed since the hot build"), running.output)
        let pid = try XCTUnwrap(readyPids().last)
        XCTAssertEqual(kill(pid_t(pid), SIGKILL), 0)
        try waitUntilEnded(pid)
        let answer = wait(unedited)
        XCTAssertEqual(answer.status, 3, answer.output)
        XCTAssertTrue(answer.output.contains("stale: the app ended (pid \(pid))"), answer.output)
    }

    // MARK: Helpers

    func replaceLine(containing marker: String, with line: String) throws {
        let lines = try String(contentsOfFile: Self.contentView, encoding: .utf8).components(separatedBy: "\n")
        let index = try XCTUnwrap(lines.firstIndex { $0.contains(marker) })
        var edited = lines
        edited[index] = line
        try edited.joined(separator: "\n").write(toFile: Self.contentView, atomically: true, encoding: .utf8)
    }

    /// The generation in `wait`'s reloaded answer, or nil for any other answer.
    func loadedGeneration(_ output: String) -> Int? {
        guard let range = output.range(of: #"as generation (\d+) "#, options: .regularExpression) else { return nil }
        return Int(output[range].dropFirst("as generation ".count).dropLast())
    }

    /// Waits until the process has ended: a relaunch ends the running app before it starts the new one.
    func waitUntilEnded(_ pid: Int) throws {
        let ended = DispatchSemaphore(value: 0)
        let source = DispatchSource.makeProcessSource(identifier: pid_t(pid), eventMask: .exit, queue: .global())
        source.setEventHandler { ended.signal() }
        source.activate()
        defer { source.cancel() }
        // The source reports no exit that came before it was armed, so the process is checked only after arming.
        guard kill(pid_t(pid), 0) == 0 else { return }
        guard ended.wait(timeout: .now() + 300) == .success else {
            throw NSError(
                domain: "HotSessionTests", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "process \(pid) still runs after 300 s"])
        }
    }

    func modificationTime(_ path: String) throws -> Double {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        return try XCTUnwrap(attributes[.modificationDate] as? Date).timeIntervalSince1970
    }
}
