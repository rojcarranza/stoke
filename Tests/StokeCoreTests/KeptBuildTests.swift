import Foundation
import XCTest

@testable import StokeCore

/// Bugs: a fresh rebuild that failed late left another build's Swift module for the next edits to compile against, and
/// a `start` that failed late left another build's app for `relaunch` to install. The rule is that of
/// `docs/proofs/KeptBuild.lean`: wherever stoke ends, either the build is whole and the session's, or the kept copy
/// exists and says it may not be. The tests stop the real code before every change it makes to the disk.
final class KeptBuildTests: XCTestCase {
    private struct Stopped: Error {}
    private struct BuildFailed: Error {}

    private let app = ["build/Module.swiftmodule": "app", "build/App.app/App": "app", "built/A.swift": "app"]
    private let rebuilt = ["build/Module.swiftmodule": "new", "build/App.app/App": "new", "built/A.swift": "new"]
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-kept-\(UUID().uuidString)")
        addTeardownBlock { [root] in try FileManager.default.removeItem(at: root) }
    }

    func testARebuildThatFailsLeavesTheAppsBuildWhereverStokeEnds() throws {
        let stops = try stopAtEveryStep { kept in
            try kept.keep()
            try writeHalfABuild()
            try kept.restore()
        } check: { kept, stopped in
            let files = try files()
            if !kept.exists { XCTAssertEqual(files, app, "stopped: \(stopped)") }
            if !stopped { XCTAssertFalse(kept.exists) }
        }
        XCTAssertEqual(stops, 9, "4 changes to keep two folders, 5 to put them back")
    }

    func testARestoreStoppedHalfwayCanRunAgain() throws {
        _ = try stopAtEveryStep { kept in
            try whole(kept).keep()
            try write(rebuilt)
            try kept.restore()
        } check: { kept, _ in
            try whole(kept).restore()
            XCTAssertEqual(try files(), app)
        }
    }

    func testARebuildThatWorksLeavesItsOwnBuildWhereverStokeEnds() throws {
        _ = try stopAtEveryStep { kept in
            try whole(kept).keep()
            try write(rebuilt)
            try kept.discard()
        } check: { kept, stopped in
            XCTAssertEqual(try files(), rebuilt)
            XCTAssertEqual(kept.exists, stopped)
        }
    }

    func testAStartThatFailsLeavesTheSessionsBuildWhereverStokeEnds() throws {
        _ = try stopAtEveryStep { kept in
            do {
                try kept.during {
                    XCTAssertTrue(whole(kept).exists, "a stop during the build must show")
                    try writeHalfABuild()
                    throw BuildFailed()
                }
                XCTFail("the build's error did not come through")
            } catch is BuildFailed {}
        } check: { kept, stopped in
            if !kept.exists { XCTAssertEqual(try files(), app, "stopped: \(stopped)") }
            if !stopped { XCTAssertFalse(kept.exists) }
        }
    }

    func testAStartThatWorksLeavesItsOwnBuildWhereverStokeEnds() throws {
        _ = try stopAtEveryStep { kept in
            try kept.during { try write(rebuilt) }
        } check: { kept, stopped in
            if !kept.exists { XCTAssertEqual(try files(), stopped ? app : rebuilt) }
            if !stopped { XCTAssertFalse(kept.exists) }
        }
    }

    /// The folder is not the session's build before such a start, so one that fails has nothing to put back.
    func testAFailedStartKeepsSayingThatTheBuildIsNotWhole() throws {
        let damages: [(String, (KeptBuild) throws -> Void)] = [
            ("a build stopped halfway", { try $0.keep() }),
            ("a deleted build folder", { try FileManager.default.removeItem(atPath: $0.originals[0]) }),
        ]
        for (name, damage) in damages {
            try? FileManager.default.removeItem(at: root)
            try write(app)
            try damage(keptBuild)
            for attempt in 1...2 {
                XCTAssertThrowsError(
                    try keptBuild.during {
                        try writeHalfABuild()
                        throw BuildFailed()
                    }
                ) { XCTAssertTrue($0 is BuildFailed, "\($0)") }
                XCTAssertTrue(keptBuild.exists, "\(name), failed start \(attempt)")
            }
            try keptBuild.during { try write(rebuilt) }
            XCTAssertFalse(keptBuild.exists, name)
        }
    }

    /// Runs `work` once per change to the disk, stopping before that change, and once to its end; returns the number
    /// of changes.
    private func stopAtEveryStep(
        _ work: (KeptBuild) throws -> Void, check: (KeptBuild, _ stopped: Bool) throws -> Void
    ) throws -> Int {
        for stop in 0... {
            try? FileManager.default.removeItem(at: root)
            try write(app)
            var steps = 0
            var kept = keptBuild
            kept.beforeStep = {
                if steps == stop { throw Stopped() }
                steps += 1
            }
            do {
                try work(kept)
            } catch  where steps == stop {
                // The stop itself, or the error that `during` made of it.
                try check(whole(kept), true)
                continue
            }
            try check(whole(kept), false)
            return steps
        }
        return 0
    }

    private var keptBuild: KeptBuild {
        KeptBuild(
            folder: root.appendingPathComponent("kept-build").path,
            originals: ["build", "built"].map { root.appendingPathComponent($0).path })
    }

    /// What a failed xcodebuild leaves: a new module, a file of its own, and the executable gone.
    private func writeHalfABuild() throws {
        try write(["build/Module.swiftmodule": "new", "build/Extra.o": "new", "built/A.swift": "new"])
        try? FileManager.default.removeItem(at: root.appendingPathComponent("build/App.app"))
    }

    /// The same copy, for a process that is not stopped.
    private func whole(_ kept: KeptBuild) -> KeptBuild {
        KeptBuild(folder: kept.folder, originals: kept.originals)
    }

    private func write(_ files: [String: String]) throws {
        for (name, text) in files {
            let file = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }

    /// Every file under `build` and `built`, with its text.
    private func files() throws -> [String: String] {
        var found: [String: String] = [:]
        for folder in ["build", "built"] {
            for name in FileManager.default.subpaths(atPath: root.appendingPathComponent(folder).path) ?? [] {
                let file = "\(folder)/\(name)"
                if let data = FileManager.default.contents(atPath: root.appendingPathComponent(file).path) {
                    found[file] = String(decoding: data, as: UTF8.self)
                }
            }
        }
        return found
    }
}
