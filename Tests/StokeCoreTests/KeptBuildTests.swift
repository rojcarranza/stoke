import Foundation
import XCTest

@testable import StokeCore

/// Bug: a fresh rebuild that failed late left another build's Swift module for the next edits to compile against. The
/// rule is that of `docs/proofs/KeptBuild.lean`: wherever stoke ends, either the build is whole and the session's, or
/// the kept copy exists and says it may not be. Each test stops the real code before every change it makes to the disk.
final class KeptBuildTests: XCTestCase {
    private struct Stopped: Error {}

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
            // What a failed xcodebuild leaves: a new module, a file of its own, and the executable gone.
            try write(["build/Module.swiftmodule": "new", "build/Extra.o": "new", "built/A.swift": "new"])
            try FileManager.default.removeItem(at: root.appendingPathComponent("build/App.app"))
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

    /// Runs `work` once per change to the disk, stopping before that change, and once to its end; returns the number
    /// of changes.
    private func stopAtEveryStep(
        _ work: (KeptBuild) throws -> Void, check: (KeptBuild, _ stopped: Bool) throws -> Void
    ) throws -> Int {
        for stop in 0... {
            try? FileManager.default.removeItem(at: root)
            try write(app)
            var steps = 0
            var kept = KeptBuild(
                folder: root.appendingPathComponent("kept-build").path,
                originals: ["build", "built"].map { root.appendingPathComponent($0).path })
            kept.beforeStep = {
                if steps == stop { throw Stopped() }
                steps += 1
            }
            do {
                try work(kept)
                try check(whole(kept), false)
                return steps
            } catch is Stopped {
                try check(whole(kept), true)
            }
        }
        return 0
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
