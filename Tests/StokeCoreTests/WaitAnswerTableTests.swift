import Foundation
import XCTest

@testable import StokeCore

/// Ties `WaitDecision.decide` to its written spec, proofs/Rules/Wait.lean, for which the rules of what `wait` answers
/// once the app has ended or a fresh rebuild has failed are proved: the code gives the spec's answer for every case
/// in the table that proofs/cases/wait-answers.lean prints from it. `WaitDecision.rebuildStep` and `openAsk` are tied
/// to it by the table of proofs/cases/rebuild-steps.lean.
final class WaitAnswerTableTests: XCTestCase {
    static let file = "/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift"
    static let thisBuild = "54fc6047b0d326b0"
    /// The digests of the test app's ContentView.swift as committed and with one edit, by the table's names.
    static let digests = [
        "built": "1b06e5ac3befcedc4aff85812f47a10f19ff8916c55cb8b8eaf3ba6bcc5d54b0",
        "edited": "19baeacfde1e0c41264ccf5652d2d12d0b8e1be49b69734f3a79287bf902f07c",
    ]

    func testTheCodeAnswersEveryCaseAsTheSpecDoes() throws {
        let lines = try Self.lines(of: "wait-answers.txt")
        var wrong: [String] = []
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            let found = try answers(Self.events(Array(words.dropFirst())))
            if found != words[0] { wrong.append("\(line)\n  the code answers \(found)") }
        }
        XCTAssertTrue(
            wrong.isEmpty, "\(wrong.count) of \(lines.count) lines differ:\n" + wrong.prefix(5).joined(separator: "\n"))
    }

    /// The user's ask, that `wait` rebuilds by itself, with the rules proved for it in the spec: `wait` holds only while
    /// a rebuild is under way or the watcher takes its ask up next, and gives up only once that rebuild is over.
    func testTheCodeRebuildsWhenTheSpecDoes() throws {
        let lines = try Self.lines(of: "rebuild-steps.txt")
        var wrong: [String] = []
        for line in lines {
            let words = line.split(separator: " ").map(String.init)
            let events = try Self.events(Array(words.dropFirst(2)))
            let ownAsks = [nil] + events.filter { $0.event == "rebuild-asked" }.map(Optional.some)
            var steps = ""
            for watcherRunning in [true, false] {
                for asked in ownAsks {
                    switch WaitDecision.rebuildStep(events: events, asked: asked, watcherRunning: watcherRunning) {
                    case .ask: steps += "A"
                    case .hold: steps += "."
                    case .answer: steps += "!"
                    }
                }
            }
            let found = "\(WaitDecision.openAsk(in: events) == nil ? "none" : "open") \(steps)"
            if found != words.prefix(2).joined(separator: " ") { wrong.append("\(line)\n  the code gives \(found)") }
        }
        XCTAssertTrue(
            wrong.isEmpty, "\(wrong.count) of \(lines.count) lines differ:\n" + wrong.prefix(5).joined(separator: "\n"))
    }

    static func lines(of table: String) throws -> [Substring] {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/proofs/\(table)")
        let lines = try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
        XCTAssertFalse(lines.isEmpty, "\(path.path) holds no case")
        return lines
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
            case "rebuild-asked":
                event = Event("rebuild-asked", reason: "ContentView.taps: stored property changed")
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
