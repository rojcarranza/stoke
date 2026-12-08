import CoreGraphics
import Foundation
import ImageIO
import XCTest

/// docs/PRD.md section 6.1 on a simulator: the real CLI, hot build, loader and test app. Each test edits a copy of
/// the test app, takes stoke's answer from `stoke wait` and reads the screen back from `stoke shot`.
///
/// The tests share one session and run in name order, as a developer's edits would follow each other. They use the
/// simulator named by STOKE_E2E_DEVICE, or create an iPhone 18 Pro simulator and delete it afterwards.
///
/// They run only with STOKE_E2E=1: they take minutes and need a simulator, so a plain `swift test` skips them.
final class HotSessionTests: XCTestCase {
    static let enabled = ProcessInfo.processInfo.environment["STOKE_E2E"] == "1"
    nonisolated(unsafe) static var app = URL(fileURLWithPath: "/")
    nonisolated(unsafe) static var device = ""
    nonisolated(unsafe) static var createdDevice = false
    nonisolated(unsafe) static var setupError: String?
    nonisolated(unsafe) static var firstPid = 0

    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var contentView: String { app.appendingPathComponent("StokeTestApp/ContentView.swift").path }
    static var model: String { app.appendingPathComponent("StokeTestApp/CounterModel.swift").path }
    static var events: String { app.appendingPathComponent(".stoke/StokeTestApp/session/events.jsonl").path }

    override class func setUp() {
        super.setUp()
        guard enabled else { return }
        do {
            app = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-e2e-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: repository.appendingPathComponent("TestApp"), to: app)
            if let named = ProcessInfo.processInfo.environment["STOKE_E2E_DEVICE"] {
                device = named
            } else {
                device = run("/usr/bin/xcrun", ["simctl", "create", "stoke-e2e", "iPhone 18 Pro"]).output
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                createdDevice = true
            }
            let started = stoke(["start", "--device", device])
            guard started.status == 0 else {
                setupError = "stoke start failed: \(started.output)"
                return
            }
            firstPid = readEvents().last { $0["event"] as? String == "ready" }?["pid"] as? Int ?? 0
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
            throw NSError(domain: "HotSessionTests", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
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

    // MARK: PRD 6.1: fresh rebuild after 50 loads, and stale answers

    func test9FiftiethLoadRebuildsAndRelaunches() throws {
        var count = 0
        while readyPids().count == 1 {
            count += 1
            XCTAssertLessThanOrEqual(count, 50, "no rebuild by the 50th load")
            if count > 50 { return }
            try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload \(count)\")")
            let answer = wait(Self.contentView, timeout: 300)
            XCTAssertEqual(answer.status, 0, answer.output)
        }
        let events = Self.readEvents()
        let lastReady = try XCTUnwrap(events.lastIndex { $0["event"] as? String == "ready" })
        XCTAssertTrue(events[..<lastReady].contains { $0["event"] as? String == "building" }, "a fresh rebuild ran")
        XCTAssertEqual(events[..<lastReady].last { $0["event"] as? String == "reloaded" }?["generation"] as? Int, 50)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload again\")")
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("generation 1 "), answer.output)
    }

    func testZRelaunchedAppAnswersStale() throws {
        XCTAssertEqual(Self.stoke(["relaunch"]).status, 0)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload once more\")")
        XCTAssertEqual(wait(Self.contentView).status, 0, "an edit after the relaunch loads")
        XCTAssertEqual(Self.stoke(["relaunch"]).status, 0)
        let answer = wait(Self.contentView)
        XCTAssertEqual(answer.status, 3, answer.output)
        XCTAssertTrue(answer.output.contains("hint: run stoke start"), answer.output)
    }

    // MARK: Helpers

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

    @discardableResult
    static func stoke(_ arguments: [String]) -> (status: Int32, output: String) {
        let products = Bundle(for: HotSessionTests.self).bundleURL.deletingLastPathComponent()
        return run(products.appendingPathComponent("stoke").path, arguments)
    }

    func wait(_ file: String, timeout: Int = 120) -> (status: Int32, output: String) {
        Self.stoke(["wait", file, "--timeout", "\(timeout)"])
    }

    func edit(_ file: String, _ old: String, _ new: String) throws {
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains(old), "\(file) does not contain \(old)")
        try text.replacingOccurrences(of: old, with: new).write(toFile: file, atomically: true, encoding: .utf8)
    }

    func replaceLine(containing marker: String, with line: String) throws {
        let lines = try String(contentsOfFile: Self.contentView, encoding: .utf8).components(separatedBy: "\n")
        let index = try XCTUnwrap(lines.firstIndex { $0.contains(marker) })
        var edited = lines
        edited[index] = line
        try edited.joined(separator: "\n").write(toFile: Self.contentView, atomically: true, encoding: .utf8)
    }

    static func readEvents() -> [[String: Any]] {
        let text = (try? String(contentsOfFile: events, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    func readyPids() -> [Int] {
        var pids: [Int] = []
        for event in Self.readEvents() where event["event"] as? String == "ready" {
            if let pid = event["pid"] as? Int, pids.last != pid { pids.append(pid) }
        }
        return pids
    }

    func screenshot() throws -> String {
        let shot = Self.stoke(["shot"])
        XCTAssertEqual(shot.status, 0, shot.output)
        return try XCTUnwrap(shot.output.split(separator: "\n").last.map(String.init))
    }

    /// The color at a point of an iPhone 18 Pro screenshot, which is 402 points wide at 3 pixels per point.
    func pixel(_ png: String, x: Int, y: Int) throws -> (Int, Int, Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: png) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1206, "an iPhone 18 Pro screenshot")
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(
            image, in: CGRect(x: -x * 3, y: -(image.height - y * 3 - 1), width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    func close(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
        abs(a.0 - b.0) <= 10 && abs(a.1 - b.1) <= 10 && abs(a.2 - b.2) <= 10
    }

    func assertColor(_ png: String, x: Int, y: Int, _ expected: (Int, Int, Int), _ what: String) {
        guard let found = try? pixel(png, x: x, y: y) else { return XCTFail("cannot read \(png)") }
        XCTAssertTrue(close(found, expected), "\(what): expected \(expected) at \(x),\(y), found \(found) in \(png)")
    }
}
