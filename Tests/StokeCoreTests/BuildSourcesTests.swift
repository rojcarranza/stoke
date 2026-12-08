import Foundation
import StokeCore
import XCTest

final class BuildSourcesTests: XCTestCase {
    /// Bug: a first `stoke start` on an app with an asset catalog built the app twice with nothing saved, because the
    /// build writes Xcode's generated asset symbols, a compiled source, into its own build folder, and stoke took that
    /// file for a save made during the build. A person's save during the build must still count.
    func testOnlyASaveOutsideTheBuildFolderCountsAsAChange() throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("Stoke Fixture \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: project) }
        let started = 1_796_000_000.0
        // The paths an Xcode 27 hot build of the test app compiled, in the fixture folder.
        let build = "\(project.path)/.stoke/StokeTestApp/build"
        let generated =
            "\(build)/Build/Intermediates.noindex/StokeTestApp.build/Debug-iphonesimulator/StokeTestApp.build/"
            + "DerivedSources/GeneratedAssetSymbols.swift"
        let saved = "\(project.path)/StokeTestApp/ContentView.swift"
        let untouched = "\(project.path)/StokeTestApp/CounterModel.swift"
        try write(generated, modified: started + 2)
        try write(saved, modified: started + 5)
        try write(untouched, modified: started - 600)

        let changed = sourcesChanged([saved, untouched, generated], since: started, outside: build)

        XCTAssertEqual(changed, [saved])
    }

    func write(_ path: String, modified: Double) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("struct Fixture {}\n".utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: path)
    }
}
