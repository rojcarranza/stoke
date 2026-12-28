import Foundation
import XCTest

/// docs/PRD.md section 6.1 on a simulator: each test edits a copy of the test app, takes stoke's answer from
/// `stoke wait` and reads the screen back from `stoke shot`.
final class HotSessionTests: SimulatorSessionCase {
    nonisolated(unsafe) static var firstPid = 0

    static var contentView: String { app.appendingPathComponent("StokeTestApp/ContentView.swift").path }
    static var project: String { app.appendingPathComponent("StokeTestApp.xcodeproj/project.pbxproj").path }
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
        let answer = wait(catalog, rebuild: false)
        XCTAssertEqual(answer.status, 2, answer.output)
        XCTAssertTrue(answer.output.contains("SwiftUI: import removed"), answer.output)
        try built.write(toFile: catalog, atomically: true, encoding: .utf8)
    }

    func test5StoredPropertyEditNeedsRebuild() throws {
        try edit(Self.contentView, "@State private var taps = 0", "@State private var taps = 1")
        let answer = wait(Self.contentView, rebuild: false)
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

    /// Bug: an import added beside a changed body was answered with exit 0 when it broke code that the edit did not
    /// touch, since only the changed body was compiled. RealityKit has a `Scene` too, so the one in this file's `App`
    /// became ambiguous. No other test edits StokeTestApp.swift.
    func test7AddedImportMustFitTheWholeFile() throws {
        let file = Self.app.appendingPathComponent("StokeTestApp/StokeTestApp.swift").path
        let built = try String(contentsOfFile: file, encoding: .utf8)
        func save(importing module: String, showing view: String) throws {
            try built.replacingOccurrences(of: "import SwiftUI\n", with: "import \(module)\nimport SwiftUI\n")
                .replacingOccurrences(
                    of: "            ContentView(counter: counter)\n",
                    with: """
                                    ContentView(counter: counter)
                                        .overlay(alignment: .bottomLeading) { \(view) }

                        """
                )
                .write(toFile: file, atomically: true, encoding: .utf8)
        }
        try save(importing: "RealityKit", showing: "Color.black.frame(width: 60, height: 60)")
        // The first compile with RealityKit builds its module, which can take minutes on a busy Mac.
        let broken = wait(file, timeout: 600)
        XCTAssertEqual(broken.status, 1, broken.output)
        XCTAssertTrue(broken.output.contains("\(file):8:20: error: 'Scene' is ambiguous"), broken.output)
        assertColor(try screenshot(), x: 30, y: 810, (255, 255, 255), "the last good code keeps running")

        // The body needs its import, and nothing else in the file minds it.
        try save(
            importing: "Charts",
            showing: "Chart {}.frame(width: 60, height: 60).background(Color(red: 0.10, green: 0.30, blue: 0.90))")
        let loaded = wait(file, timeout: 600)
        XCTAssertEqual(loaded.status, 0, loaded.output)
        XCTAssertTrue(loaded.output.contains("reloaded"), loaded.output)
        assertColor(try screenshot(), x: 30, y: 810, (26, 77, 230), "the chart's background")
        try built.write(toFile: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(wait(file).status, 0)
    }

    /// Bug: a missing last brace, which no compile of the changed bodies reads, was answered with exit 2 and no line.
    func test7MissingLastBracePointsAtItsLine() throws {
        let text = try String(contentsOfFile: Self.model, encoding: .utf8)
        let brace = try XCTUnwrap(text.range(of: "}", options: .backwards))
        try text.replacingCharacters(in: brace, with: "").write(
            toFile: Self.model, atomically: true, encoding: .utf8)
        let answer = wait(Self.model)
        XCTAssertEqual(answer.status, 1, answer.output)
        XCTAssertTrue(answer.output.contains("\(Self.model):20:6: error: expected '}' to end class"), answer.output)
        assertColor(try screenshot(), x: 360, y: 320, (26, 26, 26), "the last good stripe color stays")
        try text.write(toFile: Self.model, atomically: true, encoding: .utf8)
        XCTAssertEqual(wait(Self.model).status, 0)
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

    // MARK: a fresh rebuild that fails

    /// Bug: when another file on disk did not compile at the 50th load, the fresh rebuild failed and `wait` for a file
    /// with no answer of its own waited out its timeout, exited 3 and did not say why.
    func testZAFailedRebuildIsAnsweredAtOnce() throws {
        let unedited = Self.app.appendingPathComponent("StokeTestApp/PushedDetailScreen.swift").path
        try makeTheNextLoadThe50th()
        let builds = eventCount("building")
        let pid = try XCTUnwrap(readyPids().last)
        try edit(Self.model, #""\(count) taps so far""#, "count")
        XCTAssertEqual(wait(Self.model).status, 1)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload the 50th\")")
        XCTAssertEqual(wait(Self.contentView).status, 0)
        try waitForEvent("building", after: builds)
        let answer = wait(unedited)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("fresh rebuild failed: the hot build failed"), answer.output)
        XCTAssertTrue(answer.output.contains("CounterModel.swift:"), answer.output)
        XCTAssertEqual(readyPids().last, pid, "the app was not relaunched")

        // The next load tries again, and now every file compiles.
        try edit(Self.model, "        count\n", "        \"\\(count) taps\"\n")
        XCTAssertEqual(wait(Self.model).status, 0)
        try waitUntilEnded(pid)
        let rebuilt = wait(unedited)
        XCTAssertEqual(rebuilt.status, 0, rebuilt.output)
        XCTAssertFalse(rebuilt.output.contains("fresh rebuild failed"), rebuilt.output)
        XCTAssertNotEqual(readyPids().last, pid, "the app was rebuilt and relaunched")
    }

    /// Bug: a fresh rebuild that failed after the link, here in a script the project runs last, had replaced the app's
    /// Swift module and executable, so the next edit was compiled for a stored property the running app does not have
    /// and `wait` still answered 0. After one that failed at the link, which takes the executable away, every edit was
    /// refused. The size of `StripeStyle`, which the compiler writes into the edit that shows it, tells which build an
    /// edit was compiled against. A compile error alone broke nothing here; the test keeps that so.
    func testZBEditAfterAFailedRebuildUsesTheRunningAppsBuild() throws {
        let style = Self.app.appendingPathComponent("StokeTestApp/StripeStyle.swift").path
        func showSize(_ title: String) throws -> Int {
            try replaceLine(
                containing: "Text(\"Hot reload",
                with: "                    Text(\"Hot reload \(title) \\(MemoryLayout<StripeStyle>.size)\")")
            let answer = wait(Self.contentView)
            XCTAssertEqual(answer.status, 0, answer.output)
            return try styleSize(after: "Hot reload \(title)")
        }
        try makeTheNextLoadThe50th()
        let failures = eventCount("rebuild-failed")
        let pid = try XCTUnwrap(readyPids().last)
        let property = "    var added = 0.0\n"
        try edit(style, "struct StripeStyle {\n", "struct StripeStyle {\n" + property)
        XCTAssertEqual(wait(style, rebuild: false).status, 2)

        // Every file compiles, the app links, and the project's last script fails, as a lint check would.
        let project = try String(contentsOfFile: Self.project, encoding: .utf8)
        try addFailingLastScript()
        let size = try showSize("one")
        try waitForEvent("rebuild-failed", after: failures, timeout: 120)
        XCTAssertEqual(try showSize("two"), size, "compiled for the running app after a failed script")
        try waitForEvent("rebuild-failed", after: failures + 1, timeout: 120)

        // Every file compiles and the app does not link.
        try edit(Self.model, #""\(count) taps"#, #""\(unlinkedColor()) \(count) taps"#)
        XCTAssertEqual(wait(Self.model).status, 2)
        try waitForEvent("rebuild-failed", after: failures + 2, timeout: 120)
        XCTAssertEqual(try showSize("three"), size, "compiled for the running app after a failed link")
        try waitForEvent("rebuild-failed", after: failures + 3, timeout: 120)

        try edit(Self.model, #""\(unlinkedColor()) \(count) taps"#, #"1 + "\(count) taps"#)
        XCTAssertEqual(wait(Self.model).status, 1)
        XCTAssertEqual(try showSize("four"), size)
        try waitForEvent("rebuild-failed", after: failures + 4, timeout: 120)
        XCTAssertEqual(try showSize("five"), size, "compiled for the running app after a compile error")
        try waitForEvent("rebuild-failed", after: failures + 5, timeout: 120)
        XCTAssertEqual(readyPids().last, pid, "the app was not relaunched")

        // Once the app builds, the next load rebuilds it with the added property, from the build put back.
        try project.write(toFile: Self.project, atomically: true, encoding: .utf8)
        let launches = eventCount("ready")
        try edit(Self.model, #"1 + "\(count) taps"#, #""\(count) taps"#)
        XCTAssertEqual(wait(Self.model).status, 0)
        try waitForEvent("ready", after: launches, timeout: 300)
        XCTAssertEqual(wait(Self.contentView).status, 0)
        XCTAssertEqual(try styleSize(after: "Hot reload five"), size + 8, "the rebuilt app has the added property")

        try edit(style, property, "")
        XCTAssertEqual(Self.stoke(["start", "--device", Self.device]).status, 0)
    }

    /// The same bug through `relaunch`, which installed whatever a rebuild stopped halfway had left.
    func testZCRelaunchRefusesAHalfRebuiltApp() throws {
        let kept = Self.app.appendingPathComponent(".stoke/StokeTestApp/kept-build").path
        try makeTheNextLoadThe50th()
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload half\")")
        XCTAssertEqual(wait(Self.contentView).status, 0)
        let deadline = Date() + 60
        while !FileManager.default.fileExists(atPath: kept) {
            guard Date() < deadline else { return XCTFail("no rebuild began after 60 s") }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let during = Self.stoke(["relaunch"])
        XCTAssertEqual(during.status, 1, during.output)
        XCTAssertTrue(during.output.contains("a fresh rebuild is under way"), during.output)

        XCTAssertEqual(Self.stoke(["stop"]).status, 0)
        let after = Self.stoke(["relaunch"])
        XCTAssertEqual(after.status, 1, after.output)
        XCTAssertTrue(after.output.contains("the last build did not finish: run stoke start"), after.output)

        // `stop` ends the watcher and not the xcodebuild it ran, and two builds cannot share a build folder.
        try waitForXcodebuild(running: false)
        let started = Self.stoke(["start", "--device", Self.device])
        XCTAssertEqual(started.status, 0, started.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept))
    }

    /// Bug: `wait` for a file that is not part of the hot build, here one added with a compile error, exited 2 without
    /// saying that the fresh rebuild had failed on it. The earlier tests asked only for answers 0 and 3, so this one
    /// asks for each kind of answer while one failure stands, all but the one at the timeout.
    func testZDFailedRebuildIsNamedUnderEveryAnswer() throws {
        let sources = Self.app.appendingPathComponent("StokeTestApp")
        let added = sources.appendingPathComponent("Legend.swift").path
        let style = sources.appendingPathComponent("StripeStyle.swift").path
        let unedited = sources.appendingPathComponent("PushedDetailScreen.swift").path
        func assertAnswer(
            _ file: String, _ exit: Int32, _ expected: String, hint: String, line: UInt = #line
        ) {
            let answer = wait(file, rebuild: false)
            XCTAssertEqual(answer.status, exit, answer.output, line: line)
            for text in [expected, "fresh rebuild failed: the hot build failed", "Legend.swift:1:24: error: ", hint] {
                XCTAssertTrue(answer.output.contains(text), "no \"\(text)\" in: \(answer.output)", line: line)
            }
        }

        try "let legendWidth: Int = \"wide\"\n".write(toFile: added, atomically: true, encoding: .utf8)
        let before = wait(added, rebuild: false)
        XCTAssertEqual(before.status, 2, before.output)
        XCTAssertTrue(before.output.contains("Legend.swift is not part of the hot build"), before.output)
        XCTAssertFalse(before.output.contains("fresh rebuild failed"), before.output)

        try makeTheNextLoadThe50th()
        let failures = eventCount("rebuild-failed")
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload a legend\")")
        XCTAssertEqual(wait(Self.contentView).status, 0)
        try waitForEvent("rebuild-failed", after: failures, timeout: 120)
        let fixIt = "hint: fix what stopped it, then run stoke start"
        assertAnswer(added, 2, "Legend.swift is not part of the hot build", hint: fixIt)
        assertAnswer(Self.contentView, 0, "reloaded: ", hint: fixIt)
        assertAnswer(unedited, 0, "unchanged: ", hint: fixIt)
        // Neither edit loads, so neither starts another rebuild.
        let property = "    var added = 0.0\n"
        try edit(style, "struct StripeStyle {\n", "struct StripeStyle {\n" + property)
        assertAnswer(style, 2, "stored property added", hint: "hint: run stoke start to rebuild with this change")
        try edit(Self.model, "count += 1\n", "count += \"1\"\n")
        assertAnswer(Self.model, 1, "CounterModel.swift:", hint: fixIt)
        let pid = try XCTUnwrap(readyPids().last)
        XCTAssertEqual(kill(pid_t(pid), SIGKILL), 0)
        try waitUntilEnded(pid)
        assertAnswer(unedited, 3, "stale: the app ended", hint: "hint: run stoke start to rebuild and launch the app")
        assertAnswer(added, 2, "Legend.swift is not part of the hot build", hint: fixIt)

        // What the hint says to do: the added file is then part of the build, and the failure is no longer named.
        try edit(added, "\"wide\"", "320")
        try edit(style, property, "")
        try edit(Self.model, "count += \"1\"\n", "count += 1\n")
        let started = Self.stoke(["start", "--device", Self.device])
        XCTAssertEqual(started.status, 0, started.output)
        let after = wait(added)
        XCTAssertEqual(after.status, 0, after.output)
        XCTAssertFalse(after.output.contains("fresh rebuild failed"), after.output)
    }

    /// Bug: a `start` whose build failed after the link left the new app in the build folder, not yet signed, and
    /// `relaunch` installed it over the working one: the app no longer launched. After a build that failed at the link
    /// there was no executable to install. The title and the size of `StripeStyle` tell which build runs and which one an
    /// edit is compiled against.
    func testZDRelaunchAfterAFailedStartRunsTheSessionsBuild() throws {
        let style = Self.app.appendingPathComponent("StokeTestApp/StripeStyle.swift").path
        let project = try String(contentsOfFile: Self.project, encoding: .utf8)
        func title(_ words: String) throws {
            try replaceLine(
                containing: "Text(\"Hot reload",
                with: "                    Text(\"Hot reload \(words) \\(MemoryLayout<StripeStyle>.size)\")")
        }
        func assertRelaunchRunsTheOldBuild(after failure: String, size: Int) throws {
            let failed = Self.stoke(["start", "--device", Self.device])
            XCTAssertEqual(failed.status, 1, failed.output)
            XCTAssertTrue(failed.output.contains("the hot build failed"), failed.output)
            let relaunched = Self.stoke(["relaunch"])
            XCTAssertEqual(relaunched.status, 0, "after \(failure): \(relaunched.output)")
            let tree = Self.stoke(["tree"]).output
            XCTAssertTrue(tree.contains("Hot reload session \(size)"), "after \(failure): \(tree)")
            try title("edited after \(failure)")
            let answer = wait(Self.contentView)
            XCTAssertEqual(answer.status, 0, answer.output)
            XCTAssertEqual(try styleSize(after: "Hot reload edited after \(failure)"), size)
        }
        try title("session")
        XCTAssertEqual(Self.stoke(["start", "--device", Self.device]).status, 0)
        let size = try styleSize(after: "Hot reload session")

        let property = "    var added = 0.0\n"
        try edit(style, "struct StripeStyle {\n", "struct StripeStyle {\n" + property)
        try title("unbuilt")
        try addFailingLastScript()
        try assertRelaunchRunsTheOldBuild(after: "a failed script", size: size)
        try edit(Self.model, #""\(count) taps"#, #""\(unlinkedColor()) \(count) taps"#)
        try assertRelaunchRunsTheOldBuild(after: "a failed link", size: size)

        try project.write(toFile: Self.project, atomically: true, encoding: .utf8)
        try edit(Self.model, #""\(unlinkedColor()) \(count) taps"#, #""\(count) taps"#)
        try edit(style, property, "")
        XCTAssertEqual(Self.stoke(["start", "--device", Self.device]).status, 0)
    }

    /// The same bug when `start` is stopped during its build: nothing puts the session's build back then.
    func testZERelaunchRefusesAfterAStoppedStart() throws {
        let start = Process()
        start.executableURL = Self.stokeExecutable
        start.arguments = ["start", "--device", Self.device]
        start.currentDirectoryURL = Self.app
        start.standardOutput = FileHandle.nullDevice
        start.standardError = FileHandle.nullDevice
        try start.run()
        try waitForXcodebuild(running: true)
        kill(start.processIdentifier, SIGKILL)
        start.waitUntilExit()
        let stopped = Self.stoke(["relaunch"])
        XCTAssertEqual(stopped.status, 1, stopped.output)
        XCTAssertTrue(stopped.output.contains("the last build did not finish: run stoke start"), stopped.output)
        try waitForXcodebuild(running: false)

        // A failed build does not make the folder whole either.
        try edit(Self.model, #""\(count) taps"#, #"1 + "\(count) taps"#)
        XCTAssertEqual(Self.stoke(["start", "--device", Self.device]).status, 1)
        let failed = Self.stoke(["relaunch"])
        XCTAssertEqual(failed.status, 1, failed.output)
        XCTAssertTrue(failed.output.contains("the last build did not finish: run stoke start"), failed.output)

        try edit(Self.model, #"1 + "\(count) taps"#, #""\(count) taps"#)
        XCTAssertEqual(Self.stoke(["start", "--device", Self.device]).status, 0)
        let relaunched = Self.stoke(["relaunch"])
        XCTAssertEqual(relaunched.status, 0, relaunched.output)
    }

    /// `wait` waited out its timeout too when the files on disk build into an app that crashes at launch: the old app has ended by then, so
    /// nothing runs, and a later edit cannot load either.
    func testZBuildThatCrashesAtLaunchIsAnsweredAtOnce() throws {
        let main = Self.app.appendingPathComponent("StokeTestApp/StokeTestApp.swift").path
        try makeTheNextLoadThe50th()
        let builds = eventCount("building")
        let start = "struct StokeTestApp: App {\n"
        let crash = "    init() { fatalError() }\n"
        try edit(main, start, start + crash)
        XCTAssertEqual(wait(main, rebuild: false).status, 2)
        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload a crash\")")
        XCTAssertEqual(wait(Self.contentView).status, 0)
        try waitForEvent("building", after: builds)
        let answer = wait(Self.model)
        XCTAssertEqual(answer.status, 3, answer.output)
        XCTAssertTrue(answer.output.contains("fresh rebuild failed: the app ended at launch"), answer.output)

        try replaceLine(containing: "Text(\"Hot reload", with: "                    Text(\"Hot reload no app\")")
        let later = wait(Self.contentView)
        XCTAssertEqual(later.status, 3, later.output)
        XCTAssertTrue(later.output.contains("fresh rebuild failed: the app ended at launch"), later.output)

        try edit(main, start + crash, start)
        let started = Self.stoke(["start", "--device", Self.device])
        XCTAssertEqual(started.status, 0, started.output)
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

    /// Starts the watcher again with 49 loads counted, so a test of the fresh rebuild needs no 49 edits of its own; the
    /// watcher takes its count from state.json. test9FiftiethLoadRebuildsAndRelaunches makes all 50.
    func makeTheNextLoadThe50th() throws {
        let watcher = ["-f", "watch-session.*\(Self.app.lastPathComponent)"]
        XCTAssertEqual(Self.run("/usr/bin/pkill", watcher).status, 0, "no watcher ran")
        let deadline = Date() + 10
        while Self.run("/usr/bin/pgrep", watcher).status == 0 {
            guard Date() < deadline else { return XCTFail("the watcher still runs after 10 s") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let path = Self.app.appendingPathComponent(".stoke/StokeTestApp/state.json")
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        state["generation"] = 49
        try JSONSerialization.data(withJSONObject: state).write(to: path)
        let started = eventCount("watching")
        let again = Process()
        again.executableURL = Self.stokeExecutable
        again.arguments = [
            "watch-session", "--from-disk", "--settings", Self.app.appendingPathComponent(".stoke.json").path,
        ]
        // It outlives the test process if a test stops short, and would keep the test's output open.
        again.standardOutput = FileHandle.nullDevice
        again.standardError = FileHandle.nullDevice
        try again.run()
        try waitForEvent("watching", after: started)
    }

    /// Makes the project run a script after the link that fails, as a lint check would.
    func addFailingLastScript() throws {
        let phases = "/* Begin PBXSourcesBuildPhase section */\n"
        let script = """
            5D0A000000000000000000F1 /* Lint */ = {isa = PBXShellScriptBuildPhase; alwaysOutOfDate = 1; \
            buildActionMask = 2147483647; files = (); inputPaths = (); outputPaths = (); \
            runOnlyForDeploymentPostprocessing = 0; shellPath = /bin/sh; shellScript = "exit 1"; };

            """
        let last = "5D0A00000000000000000009 /* Resources */,\n"
        try edit(Self.project, phases, phases + script)
        try edit(Self.project, last, last + "5D0A000000000000000000F1 /* Lint */,\n")
    }

    /// Waits until an xcodebuild of this test's copy of the app runs, or until none does.
    func waitForXcodebuild(running: Bool) throws {
        let deadline = Date() + 180
        while (Self.run("/usr/bin/pgrep", ["-f", "xcodebuild.*\(Self.app.lastPathComponent)"]).status == 0) != running {
            guard Date() < deadline else {
                throw NSError(
                    domain: "HotSessionTests", code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "xcodebuild running is not \(running) after 180 s"])
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    func eventCount(_ name: String) -> Int {
        Self.readEvents().filter { $0["event"] as? String == name }.count
    }

    /// Waits until the log holds more than `count` events of this name.
    func waitForEvent(_ name: String, after count: Int, timeout: Double = 30) throws {
        let deadline = Date() + timeout
        while eventCount(name) <= count {
            guard Date() < deadline else {
                throw NSError(
                    domain: "HotSessionTests", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "no \(name) event after \(timeout) s"])
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    /// The size of `StripeStyle` that the main screen's title shows after `title`.
    func styleSize(after title: String) throws -> Int {
        let tree = Self.stoke(["tree"])
        let found = try XCTUnwrap(tree.output.range(of: "\(title) \\d+", options: .regularExpression), tree.output)
        return try XCTUnwrap(Int(tree.output[found].dropFirst(title.count + 1)))
    }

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
