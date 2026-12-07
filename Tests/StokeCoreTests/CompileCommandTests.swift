import Foundation
import XCTest

@testable import StokeCore

final class CompileCommandTests: XCTestCase {
    /// Bug: a project in a folder with a space in its name, such as `Application Support`, got no sources, because
    /// the driver's file list escapes each space and stoke read the backslash as part of the path.
    func testSourcesInAFolderWithASpaceAreReadAsPaths() throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("Stoke Fixture \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: project) }
        let objects = project.appendingPathComponent(
            ".stoke/StokeTestApp/build/Build/Intermediates.noindex/StokeTestApp.build/Debug-iphonesimulator/"
                + "StokeTestApp.build/Objects-normal/arm64",
            isDirectory: true)
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        let escaped = project.path.replacingOccurrences(of: " ", with: "\\ ")
        // The file list and driver line as an Xcode 27 build of the test app wrote them, in the fixture folder.
        let fileList = ["CatalogView", "ContentView", "CounterModel"]
            .map { "\(escaped)/StokeTestApp/\($0).swift\n" }.joined()
        try fileList.write(
            to: objects.appendingPathComponent("StokeTestApp.SwiftFileList"), atomically: true, encoding: .utf8)
        let build = "\(escaped)/.stoke/StokeTestApp/build"
        let module =
            "\(build)/Build/Intermediates.noindex/StokeTestApp.build/Debug-iphonesimulator/"
            + "StokeTestApp.build/Objects-normal/arm64"
        let xcode = "/Applications/Xcode.app/Contents/Developer"
        let line =
            "    builtin-SwiftDriver -- \(xcode)/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
            + " -module-name StokeTestApp -Onone @\(module)/StokeTestApp.SwiftFileList -DDEBUG -DSTOKE_TEST_APP_HOT"
            + " -Xfrontend -enable-implicit-dynamic -Xfrontend -enable-private-imports -default-isolation\\=MainActor"
            + " -sdk \(xcode)/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator27.2.sdk"
            + " -target arm64-apple-ios27.0-simulator -g -module-cache-path \(build)/ModuleCache.noindex"
            + " -swift-version 6 -F \(build)/Build/Products/Debug-iphonesimulator -c -j12 -enable-batch-mode"
            + " -incremental -emit-module -emit-module-path \(module)/StokeTestApp.swiftmodule"
            + " -working-directory \(escaped) -experimental-emit-module-separately -disable-cmo"

        let command = try XCTUnwrap(CompileCommand.find(module: "StokeTestApp", in: "Build description\n\(line)\n"))

        XCTAssertEqual(
            command.sources,
            [
                "\(project.path)/StokeTestApp/CatalogView.swift",
                "\(project.path)/StokeTestApp/ContentView.swift",
                "\(project.path)/StokeTestApp/CounterModel.swift",
            ])
        XCTAssertEqual(command.moduleFolder, objects.path)
    }
}
