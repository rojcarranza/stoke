import Foundation
import XCTest

@testable import StokeCore

/// Ties `WaitDecision.decide` to its written spec, proofs/Rules/Wait.lean, for which the rules of what `wait` answers
/// once the app has ended or a fresh rebuild has failed are proved: the code gives the spec's answer for every case
/// in the table that proofs/cases/wait-answers.lean prints from it.
final class WaitAnswerTableTests: XCTestCase {
    static let file = "/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift"
    static let thisBuild = "54fc6047b0d326b0"
    /// The digests of the test app's ContentView.swift as committed and with one edit, by the table's names.
    static let digests = [
        "built": "1b06e5ac3befcedc4aff85812f47a10f19ff8916c55cb8b8eaf3ba6bcc5d54b0",
        "edited": "19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c",
    ]

    func testTheCodeAnswersEveryCaseAsTheSpecDoes() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/proofs/wait-answers.txt")
        let lines = try String(contentsOf: table, encoding: .utf8).split(separator: "\n")
        XCTAssertFalse(lines.isEmpty, "\(table.path) holds no case")
        var wrong: [String] = []
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            let found = try answers(Self.events(Array(words.dropFirst())))
            if found != words[0] { wrong.append("\(line)\n  the code answers \(found)") }
        }
        XCTAssertTrue(
            wrong.isEmpty, "\(wrong.count) of \(lines.count) lines differ:\n" + wrong.prefix(5).joined(separator: "\n"))
    }

    /// The code's answers for one log, in the order of the table's columns.
    func answers(_ events: [Event]) -> String {
        var letters = ""
        for onDisk in ["built", "edited"] {
            for appRunning in [true, false] {
                for watcherRunning in [true, false] {
                    for changedBeforeWatching in [true, false] {
                        let answer = WaitDecision.decide(
                            events: events, file: Self.file, digest: Self.digests[onDisk]!,
                            builtDigest: Self.digests["built"], sourceId: Self.thisBuild,
                            modified: changedBeforeWatching ? events.first?.t ?? 0 : .infinity,
                            watcherRunning: watcherRunning, appRunning: appRunning)
                        letters += Self.letter(answer)
                    }
                }
            }
        }
        return letters
    }

    static func letter(_ answer: WaitAnswer) -> String {
        switch answer {
        case .reloaded: "R"
        case .unchanged: "U"
        case .compileError: "1"
        case .rebuild: "2"
        case .stale: "3"
        case .pending: "."
        }
    }

    /// The events a line of the table names, written as the watcher and the loader write them.
    static func events(_ words: [String]) throws -> [Event] {
        var compiled: [Int: String] = [:]
        return try words.enumerated().map { index, word in
            let parts = word.split(separator: "-").map(String.init)
            let generation = Int(parts.last!)
            var event: Event
            switch word {
            case "ready", "ready-other-build":
                compiled = [:]
                event = Event("ready", generation: 0, sourceId: word == "ready" ? thisBuild : "ef002ef135ce6bad")
                event.pid = 11500
            case "building": event = Event("building", reason: "50 loads reached the reload limit of 50")
            case "rebuild-failed": event = Event("rebuild-failed", reason: "the hot build failed")
            case "watching": event = Event("watching", generation: 0)
            case "unchanged-built", "unchanged-edited":
                event = Event("unchanged", file: file, digest: digests[parts[1]])
            case "refused-built", "refused-edited":
                event = Event(
                    "rebuild", file: file, digest: digests[parts[1]],
                    reason: "ContentView.taps: stored property changed")
            default:
                let generation = try XCTUnwrap(generation, "unknown event \(word)")
                let name = try XCTUnwrap(
                    ["compiling": "compiling", "reloaded": "reloaded", "failed": "failed", "load": "rebuild"][parts[0]],
                    "unknown event \(word)")
                if name == "compiling" { compiled[generation] = digests[parts[1]] }
                event = Event(
                    name, file: file, digest: try XCTUnwrap(compiled[generation], word), generation: generation)
            }
            event.t = 1_796_677_151 + Double(index)
            return event
        }
    }
}
