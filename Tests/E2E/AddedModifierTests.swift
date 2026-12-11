import Foundation
import XCTest

/// Bug: on iOS 27.0, a modifier added to or removed from a pushed screen's body ended the app about a second after
/// stoke loaded the edit (SwiftUI's DebugReplaceableViewChild.updateValue failed a cast), and `wait` waited out its
/// timeout. The class runs on an iOS 27.0 simulator, since iOS 27.2 keeps the app running; STOKE_E2E_IOS27_0_DEVICE
/// names one to reuse.
final class AddedModifierTests: SimulatorSessionCase {
    override class var appArguments: [String] { ["-screen", "pushed"] }
    override class var deviceVariable: String { "STOKE_E2E_IOS27_0_DEVICE" }
    override class var runtime: String? { "com.apple.CoreSimulator.SimRuntime.iOS-27-0" }

    static var detail: String { app.appendingPathComponent("StokeTestApp/PushedDetailScreen.swift").path }
    /// A point of the detail screen's yellow background, below its title and text.
    static let background = (x: 201, y: 500)
    /// SwiftUI's yellow, the system yellow in light mode.
    static let yellow = (255, 204, 0)

    func test1AddedModifierReloads() throws {
        let pid = try XCTUnwrap(readyPids().last)
        try edit(
            Self.detail, ".navigationTitle(\"Detail\")\n", ".navigationTitle(\"Detail\")\n            .opacity(0.5)\n")
        let answer = wait(Self.detail)
        XCTAssertEqual(answer.status, 0, answer.output)
        // Yellow at half opacity over the white window.
        assertColor(try screenshot(), x: Self.background.x, y: Self.background.y, (255, 230, 128), "the faded yellow")
        XCTAssertEqual(kill(pid_t(pid), 0), 0, "the app still runs")
    }

    func test2RemovedModifierReloads() throws {
        let pid = try XCTUnwrap(readyPids().last)
        try edit(Self.detail, "            .opacity(0.5)\n", "")
        let answer = wait(Self.detail)
        XCTAssertEqual(answer.status, 0, answer.output)
        assertColor(try screenshot(), x: Self.background.x, y: Self.background.y, Self.yellow, "the full yellow")
        XCTAssertEqual(kill(pid_t(pid), 0), 0, "the app still runs")
    }

    /// The task's ask: when the app ends while `wait` waits, wait exits 3 within about 2 s saying the app ended,
    /// instead of after its timeout.
    func test3AppThatEndsDuringWaitIsAnsweredAtOnce() throws {
        let pid = try XCTUnwrap(readyPids().last)
        // A stopped app cannot answer the edit, so the wait below is still waiting when the app ends.
        XCTAssertEqual(kill(pid_t(pid), SIGSTOP), 0)
        try edit(Self.detail, "Text(\"Detail\")", "Text(\"Detail again\")")
        let waiting = Process()
        waiting.executableURL = Self.stokeExecutable
        waiting.arguments = ["wait", Self.detail, "--timeout", "120"]
        waiting.currentDirectoryURL = Self.app
        let pipe = Pipe()
        waiting.standardOutput = pipe
        waiting.standardError = pipe
        try waiting.run()
        // Ten of wait's reads: one that took the stopped app for an ended one would have answered by now.
        Thread.sleep(forTimeInterval: 0.5)  // baseline:allow-test-sleep: no state marks a wait that has not answered
        XCTAssertTrue(waiting.isRunning, "wait answered before the app ended")
        let ended = Date()
        XCTAssertEqual(kill(pid_t(pid), SIGKILL), 0)
        waiting.waitUntilExit()
        let seconds = Date().timeIntervalSince(ended)
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(waiting.terminationStatus, 3, output)
        XCTAssertTrue(output.contains("stale: the app ended (pid \(pid))"), output)
        XCTAssertLessThan(seconds, 2, output)
    }
}
