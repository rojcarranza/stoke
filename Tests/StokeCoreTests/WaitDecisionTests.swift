import Foundation
import XCTest

@testable import StokeCore

final class WaitDecisionTests: XCTestCase {
    static let file = "/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift"
    static let versionA = "19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c"

    /// Bug: after a file went from version A to version B and back to A, `wait` answered with the generation that
    /// loaded A the first time, while the app still ran B.
    func testAFileBackAtAnEarlierVersionWaitsForItsNewGeneration() throws {
        // The events a test app session wrote for those three saves, with the project folder renamed, as they stood
        // when A was saved again and before the watcher noticed.
        var events = try Self.events(
            #"""
            {"event":"ready","generation":0,"pid":11500,"sourceId":"54fc6047b0d326b0","t":1796677151.9087579}
            {"event":"watching","generation":0,"t":1796677152.029973}
            {"digest":"19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":3,"t":1796677192.272645}
            {"digest":"19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c","event":"reloaded","file":"\/Users\/dev\/StokeTestApp\/StokeTestApp\/ContentView.swift","generation":3,"ms":2.3,"t":1796677193.186491,"views":["ContentView"]}
            {"digest":"98643a2134d854e98ad36d5e8b042d9439012343ac6ccd0a5c9cb98aaf3cd690","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":4,"t":1796677266.917449}
            {"digest":"98643a2134d854e98ad36d5e8b042d9439012343ac6ccd0a5c9cb98aaf3cd690","event":"reloaded","file":"\/Users\/dev\/StokeTestApp\/StokeTestApp\/ContentView.swift","generation":4,"ms":4.5,"t":1796677269.1554019,"views":["ContentView"]}
            """#)

        XCTAssertEqual(decide(events), .pending)

        events += try Self.events(
            #"""
            {"digest":"19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":5,"t":1796677269.278041}
            {"digest":"19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c","event":"reloaded","file":"\/Users\/dev\/StokeTestApp\/StokeTestApp\/ContentView.swift","generation":5,"ms":8.7,"t":1796677270.653882,"views":["ContentView"]}
            """#)

        guard case .reloaded(let event) = decide(events) else {
            return XCTFail("expected a reload, got \(decide(events))")
        }
        XCTAssertEqual(event.generation, 5)
    }

    func decide(_ events: [Event]) -> WaitAnswer {
        WaitDecision.decide(
            events: events, file: Self.file, digest: Self.versionA,
            // The test app's ContentView.swift as committed.
            builtDigest: "1b06e5ac3befcedc4aff85812f47a10f19ff8916c55cb8b8eaf3ba6bcc5d54b0",
            sourceId: "54fc6047b0d326b0",
            modified: 1_796_677_269.2, watcherRunning: true)
    }

    static func events(_ lines: String) throws -> [Event] {
        try lines.split(separator: "\n").map { try JSONDecoder().decode(Event.self, from: Data($0.utf8)) }
    }
}
