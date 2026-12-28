import Foundation
import XCTest

/// The user's ask: when an edit cannot be loaded, `stoke wait` rebuilds the app, relaunches it on the same launch
/// arguments and answers once the new screen is up, saying that it rebuilt, how long it took and why. The session shows
/// the catalog screen, which only its launch arguments open, and its header takes the color each test looks for.
final class RebuildTests: SimulatorSessionCase {
    override class var appArguments: [String] { ["-screen", "catalog"] }

    static var catalog: String { app.appendingPathComponent("StokeTestApp/CatalogView.swift").path }
    static var contentView: String { app.appendingPathComponent("StokeTestApp/ContentView.swift").path }
    static let builtFill = ".fill(Color(red: 0.55, green: 0.24, blue: 0.70))"

    func test1StoredPropertyIsOnScreenAfterOneWait() throws {
        assertColor(try screenshot(), x: 360, y: 150, (140, 61, 179), "the header as built")
        let old = try XCTUnwrap(readyPids().last)
        try edit(
            Self.catalog, "    @State private var showsOnlyFavorites = false\n",
            "    @State private var showsOnlyFavorites = false\n"
                + "    private let accent = Color(red: 0.90, green: 0.20, blue: 0.10)\n")
        try edit(Self.catalog, Self.builtFill, ".fill(accent)")

        let quick = wait(Self.catalog, rebuild: false)
        XCTAssertEqual(quick.status, 2, quick.output)
        XCTAssertEqual(readyPids().last, old, "--no-rebuild left the app alone")

        let answer = wait(Self.catalog)
        XCTAssertEqual(answer.status, 0, answer.output)
        assertColor(try screenshot(), x: 360, y: 150, (230, 51, 26), "the header in the added property's red")
        XCTAssertNotNil(
            answer.output.range(
                of: #"rebuilt: .*CatalogView\.swift after a rebuild and relaunch of \d+\.\d s; reason: .*accent: "#
                    + "stored property added",
                options: .regularExpression), answer.output)
        let new = try XCTUnwrap(readyPids().last)
        XCTAssertNotEqual(new, old, "the app was relaunched")
        let command = Self.run("/bin/ps", ["-o", "args=", "-p", "\(new)"]).output
        XCTAssertTrue(command.contains("-screen catalog"), "the same launch arguments: \(command)")
    }

    func test2NewFileJoinsTheAppAndLaterEditsUseIt() throws {
        let shade = Self.app.appendingPathComponent("StokeTestApp/HeaderShade.swift").path
        let text = """
            import SwiftUI

            enum HeaderShade {
                static let color = Color(red: 0.10, green: 0.50, blue: 0.50)
            }

            """
        try text.write(toFile: shade, atomically: true, encoding: .utf8)
        let added = wait(shade)
        XCTAssertEqual(added.status, 0, added.output)
        XCTAssertTrue(added.output.contains("HeaderShade.swift is not part of the hot build"), added.output)
        try edit(Self.catalog, ".fill(accent)", ".fill(HeaderShade.color)")
        let answer = wait(Self.catalog)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("reloaded: "), answer.output)
        assertColor(try screenshot(), x: 360, y: 150, (26, 128, 128), "the header in the new file's teal")
    }

    /// Exit 1 keeps its meaning: the code does not compile, here in a file that `wait` was not asked about.
    func test3AnErrorInAnotherFileIsNamedAndTheNextWaitTriesAgain() throws {
        let old = try XCTUnwrap(readyPids().last)
        try edit(Self.contentView, "Text(counter.summary)", "Text(counter.summary + 1)")
        try edit(
            Self.catalog, "    private let accent = ", "    private let spacing = 24.0\n    private let accent = ")
        let failed = wait(Self.catalog)
        XCTAssertEqual(failed.status, 1, failed.output)
        XCTAssertNotNil(
            failed.output.range(of: #"ContentView\.swift:\d+:\d+: error: "#, options: .regularExpression),
            failed.output)
        XCTAssertEqual(readyPids().last, old, "the app was left running")
        assertColor(try screenshot(), x: 360, y: 150, (26, 128, 128), "the last good header stays")

        try edit(Self.contentView, "Text(counter.summary + 1)", "Text(counter.summary)")
        let answer = wait(Self.catalog)
        XCTAssertEqual(answer.status, 0, answer.output)
        XCTAssertTrue(answer.output.contains("rebuilt: "), answer.output)
        XCTAssertNotEqual(readyPids().last, old, "the app was relaunched")
    }
}
