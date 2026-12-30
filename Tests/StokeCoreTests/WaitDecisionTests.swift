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
            watcherRunning: true, appRunning: true)
    }

    /// The events a test app session wrote up to the moment the app ended, as an added modifier ended it on iOS 27.0
    /// with the one-step loader: the watcher started compiling generation 1 and the loader never answered.
    static let endedSession = """
        {"event":"ready","generation":0,"pid":77096,"sourceId":"ef002ef135ce6bad","t":1796982146.240891}
        {"event":"watching","generation":0,"t":1796982146.406715}
        {"digest":"2a25a6a41f9e2e51ad97ad17a21a97f2e360405e68a4826201aa42a8055481f4","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/PushedDetailScreen.swift","generation":1,"t":1796982146.520983}
        """

    /// The task's ask: when the app ends during `wait`, wait exits 3 at once, saying the app ended, instead of
    /// waiting out its timeout.
    func testAnAppThatEndedAnswersStaleSayingSo() throws {
        let answer = decideEnded(try Self.events(Self.endedSession))
        XCTAssertEqual(
            answer,
            .stale(
                "the app ended (pid 77096) before it answered for "
                    + "/Users/dev/StokeTestApp/StokeTestApp/PushedDetailScreen.swift"))
    }

    /// A fresh rebuild after the reload limit ends the old app on purpose, and the new one answers once it is ready.
    func testAnAppEndedByAFreshRebuildStillWaits() throws {
        let rebuilding =
            Self.endedSession + "\n"
            + #"{"event":"building","reason":"50 loads reached the reload limit of 50","t":1796982147.1}"#
        XCTAssertEqual(decideEnded(try Self.events(rebuilding)), .pending)
    }

    /// The events a test app session wrote when the 50th load came while another file on disk did not compile.
    static let failedRebuildSession = #"""
        {"event":"ready","generation":0,"pid":11914,"sourceId":"3815985c4886412c","t":1798366013.0100181}
        {"event":"watching","generation":49,"t":1798366014.290956}
        {"digest":"fc5de4dcdedb9a254364186258f098872e9f9cc1d03adab01a60f1b33c789a31","event":"rebuild","file":"/Users/dev/StokeTestApp/StokeTestApp/CatalogView.swift","reason":"CatalogView.broken: stored property added","t":1798366014.665406}
        {"digest":"0363a94ce39d2fcc31dc15fd5b9485cbeb3ee2627431249c3b2f2550503ab955","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":50,"t":1798366014.8311172}
        {"digest":"0363a94ce39d2fcc31dc15fd5b9485cbeb3ee2627431249c3b2f2550503ab955","event":"reloaded","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":50,"ms":7.1,"t":1798366016.6305561,"views":["ContentView"]}
        {"event":"building","reason":"50 loads reached the reload limit of 50","t":1798366016.635499}
        """#
    static let failedBuild =
        #"{"event":"rebuild-failed","reason":"the hot build failed; the log is /Users/dev/StokeTestApp/.stoke/StokeTestApp/build.log\n/Users/dev/StokeTestApp/StokeTestApp/CatalogView.swift:6:23: error: cannot convert value of type 'String' to specified type 'Int'","t":1798366022.538612}"#
    static let failedLaunch =
        #"{"event":"rebuild-failed","reason":"the app ended at launch (pid 13241), before the loader reported ready","t":1798366039.246893}"#

    /// Bug: once the fresh rebuild had failed, `wait` still waited for the new app and never said why none came. The
    /// old app runs on, so its answers hold again.
    func testAFailedFreshRebuildIsNamedAndTheRunningAppAnswers() throws {
        let building = try Self.events(Self.failedRebuildSession)
        XCTAssertEqual(decideRebuilt(building, "CounterModel.swift"), .pending)
        XCTAssertNil(WaitDecision.failedRebuild(events: building, watcherRunning: true))

        let failed = building + (try Self.events(Self.failedBuild))
        XCTAssertEqual(
            decideRebuilt(failed, "CounterModel.swift"),
            .unchanged("/Users/dev/StokeTestApp/StokeTestApp/CounterModel.swift has not changed since the hot build"))
        XCTAssertEqual(decideRebuilt(failed, "ContentView.swift"), .reloaded(building[4]))
        XCTAssertEqual(
            WaitDecision.failedRebuild(events: failed, watcherRunning: true),
            "the hot build failed; the log is /Users/dev/StokeTestApp/.stoke/StokeTestApp/build.log\n"
                + "/Users/dev/StokeTestApp/StokeTestApp/CatalogView.swift:6:23: error: "
                + "cannot convert value of type 'String' to specified type 'Int'")
    }

    /// The same bug when the new build came up in no app: `launch` had ended the old one.
    func testAFreshRebuildThatEndedAtLaunchIsStaleSayingTheAppEnded() throws {
        let failed = try Self.events(Self.failedRebuildSession + "\n" + Self.failedLaunch)
        XCTAssertEqual(
            decideRebuilt(
                failed, "CounterModel.swift", sourceId: "fe96b1a401f9b29b", watcherRunning: false, appRunning: false),
            .stale(
                "the app ended (pid 11914), so nothing runs /Users/dev/StokeTestApp/StokeTestApp/CounterModel.swift"))
        XCTAssertEqual(
            WaitDecision.failedRebuild(events: failed, watcherRunning: false),
            "the app ended at launch (pid 13241), before the loader reported ready")
    }

    /// The same bug when the watcher, which runs the rebuild, stopped during it and so wrote no failure.
    func testAFreshRebuildWhoseWatcherStoppedIsNamed() throws {
        let building = try Self.events(Self.failedRebuildSession)
        XCTAssertEqual(
            decideRebuilt(building, "ContentView.swift", watcherRunning: false), .reloaded(building[4]))
        XCTAssertEqual(
            WaitDecision.failedRebuild(events: building, watcherRunning: false),
            "the watcher stopped before the rebuild finished")
    }

    func decideRebuilt(
        _ events: [Event], _ name: String, sourceId: String = "3815985c4886412c", watcherRunning: Bool = true,
        appRunning: Bool = true
    ) -> WaitAnswer {
        // CounterModel.swift as committed, and ContentView.swift as the 50th load left it.
        let digests = [
            "CounterModel.swift": "77164ed23755156181df57e0219f2c477bd6b1d761a6354bb6194f6aea7060ce",
            "ContentView.swift": "0363a94ce39d2fcc31dc15fd5b9485cbeb3ee2627431249c3b2f2550503ab955",
        ]
        return WaitDecision.decide(
            events: events, file: "/Users/dev/StokeTestApp/StokeTestApp/\(name)", digest: digests[name]!,
            builtDigest: digests["CounterModel.swift"], sourceId: sourceId, watcherRunning: watcherRunning,
            appRunning: appRunning)
    }

    /// Bug: `wait` answered unchanged with exit 0 for a file nobody edited since the hot build, though the app had
    /// ended and nothing ran.
    func testAnUneditedFileAfterTheAppEndedIsStale() throws {
        let events = try Self.events(Self.endedSession)
        XCTAssertEqual(
            decideUnedited(events, appRunning: false),
            .stale("the app ended (pid 77096), so nothing runs /Users/dev/StokeTestApp/StokeTestApp/ContentView.swift"))
        XCTAssertEqual(
            decideUnedited(events, appRunning: true),
            .unchanged("/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift has not changed since the hot build"))
    }

    /// The same bug for a file whose edit the app had answered before it ended: a comment-only edit answered
    /// unchanged and a loaded one reloaded, both with exit 0, from the events a test app session wrote up to then.
    func testAnAnsweredFileAfterTheAppEndedIsStale() throws {
        let app = "/Users/dev/StokeTestApp/StokeTestApp"
        let events = try Self.events(
            #"""
            {"event":"ready","generation":0,"pid":68919,"sourceId":"739e9ec9511fe6eb","t":1798359728.1474459}
            {"event":"watching","generation":0,"t":1798359730.114746}
            {"digest":"1547620d5c92787c22613959869839f745191ab23a6caf045573b2198a024a63","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":1,"t":1798359730.947425}
            {"digest":"51170d8dae9f54f31ed108d47f5c3b85198a6e21bdd1f66c79ab2c9af6a2617d","event":"unchanged","file":"/Users/dev/StokeTestApp/StokeTestApp/CounterModel.swift","t":1798359737.058248}
            {"digest":"1547620d5c92787c22613959869839f745191ab23a6caf045573b2198a024a63","event":"reloaded","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":1,"ms":7,"t":1798359737.1489389,"views":["ContentView"]}
            """#)
        for (file, digest) in [
            ("\(app)/CounterModel.swift", "51170d8dae9f54f31ed108d47f5c3b85198a6e21bdd1f66c79ab2c9af6a2617d"),
            ("\(app)/ContentView.swift", "1547620d5c92787c22613959869839f745191ab23a6caf045573b2198a024a63"),
        ] {
            let answer = WaitDecision.decide(
                events: events, file: file, digest: digest, builtDigest: nil, sourceId: "739e9ec9511fe6eb",
                watcherRunning: true, appRunning: false)
            XCTAssertEqual(answer, .stale("the app ended (pid 68919), so nothing runs \(file)"))
        }
    }

    /// Bug: `wait` said that nothing came back for an edit whose compile took 114 s on a busy Mac, and for one saved
    /// during that compile, so both read as edits that stoke missed. These are the last events the test app's session
    /// wrote before the app loaded the first.
    func testAnEditOnItsWayIsNamedAtTheTimeout() throws {
        let events = try Self.events(
            #"""
            {"event":"ready","generation":0,"pid":6413,"sourceId":"471246cbade615f0","t":1798426433.52333}
            {"event":"watching","generation":0,"t":1798426446.0538259}
            {"digest":"1e032ff91535147da17bcf72af2bafbe4a72d5ea00b1d89962c06722e5e03382","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":23,"t":1798426520.957382}
            {"digest":"1e032ff91535147da17bcf72af2bafbe4a72d5ea00b1d89962c06722e5e03382","event":"reloaded","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":23,"ms":21.7,"t":1798426525.7514679,"views":["ContentView"]}
            {"digest":"898789b285d9e4b4f571847b7465cb57f9b708847fdd49397da1ba3b01b222b3","event":"compiling","file":"/Users/dev/StokeTestApp/StokeTestApp/ContentView.swift","generation":24,"t":1798426526.40359}
            """#)
        func unanswered(
            _ digest: String?, in file: String = Self.file, dropped: ClosedRange<Int>
        ) -> Unanswered? {
            WaitDecision.unanswered(events: events, file: file, digest: digest, dropped: Set(dropped))
        }
        let edit = "898789b285d9e4b4f571847b7465cb57f9b708847fdd49397da1ba3b01b222b3"
        XCTAssertEqual(unanswered(edit, dropped: 1...23), .compiling(events[4]))
        XCTAssertEqual(unanswered(edit, dropped: 1...24), .notLoaded(events[4]))
        // The file saved again, another file, and one outside the hot build, whose rebuild waits for that compile too.
        let app = "/Users/dev/StokeTestApp/StokeTestApp"
        XCTAssertEqual(unanswered(Self.versionA, dropped: 1...23), .waits(events[4]))
        XCTAssertEqual(unanswered(Self.versionA, in: "\(app)/CounterModel.swift", dropped: 1...23), .waits(events[4]))
        XCTAssertEqual(unanswered(nil, in: "\(app)/Added.swift", dropped: 1...23), .waits(events[4]))
        // Once that compile has ended, the watcher takes the save up, and nothing in the log tells of it yet.
        XCTAssertNil(unanswered(Self.versionA, dropped: 1...24))
    }

    func decideUnedited(_ events: [Event], appRunning: Bool) -> WaitAnswer {
        // The test app's ContentView.swift as committed.
        let digest = "1b06e5ac3befcedc4aff85812f47a10f19ff8916c55cb8b8eaf3ba6bcc5d54b0"
        return WaitDecision.decide(
            events: events, file: Self.file, digest: digest, builtDigest: digest, sourceId: "ef002ef135ce6bad",
            watcherRunning: true, appRunning: appRunning)
    }

    func decideEnded(_ events: [Event]) -> WaitAnswer {
        WaitDecision.decide(
            events: events, file: "/Users/dev/StokeTestApp/StokeTestApp/PushedDetailScreen.swift",
            digest: "2a25a6a41f9e2e51ad97ad17a21a97f2e360405e68a4826201aa42a8055481f4",
            // The test app's PushedDetailScreen.swift as committed.
            builtDigest: "c6bbc190fa091b8e40ca42fb1ed38333b1496a4fae7d4c6983085c56c493706f",
            sourceId: "ef002ef135ce6bad",
            watcherRunning: true, appRunning: false)
    }

    /// What a test app session wrote for two waits that asked for a rebuild, with the project folder renamed: a stored
    /// property's worked, and a new file's failed on another file.
    static let askedSession = """
        {"event":"ready","generation":0,"pid":19528,"sourceId":"f11c7b4acabd7915","t":1798488642.2119319}
        {"event":"watching","generation":0,"t":1798488647.546643}
        {"digest":"f5dfba0b25828dd7ee571d96436e67acf78b9e940efac86922146871bdc9e5da","event":"rebuild","file":"/Users/dev/StokeTestApp/StokeTestApp/CatalogView.swift","reason":"CatalogView.accent: stored property added","t":1798488655.7278008}
        {"event":"rebuild-asked","reason":"CatalogView.accent: stored property added","t":1798488655.734869}
        {"event":"building","reason":"CatalogView.accent: stored property added","t":1798488655.837693}
        {"event":"ready","generation":0,"pid":20391,"sourceId":"b218e81773e4e54b","t":1798488665.5686901}
        {"event":"watching","generation":0,"t":1798488665.760476}
        {"event":"rebuild-asked","reason":"/Users/dev/StokeTestApp/StokeTestApp/HeaderShade.swift is not part of the hot build","t":1798488676.431799}
        {"event":"building","reason":"/Users/dev/StokeTestApp/StokeTestApp/HeaderShade.swift is not part of the hot build","t":1798488676.881133}
        {"event":"rebuild-failed","reason":"the hot build failed; the log is /Users/dev/StokeTestApp/.stoke/StokeTestApp/build.log","t":1798488680.4}
        """

    /// The user's ask: the answer says how long the rebuild took. A wait that began after it must not claim it.
    func testARebuildIsReportedWithItsSecondsToTheWaitThatWaitedForIt() throws {
        let events = try Self.events(Self.askedSession)
        let done = try XCTUnwrap(WaitDecision.finishedRebuild(events: events, since: 1_798_488_655.73))
        XCTAssertEqual(done.seconds, 9.731, accuracy: 0.001)
        XCTAssertEqual(done.at, 1_798_488_665.5686901)
        XCTAssertNil(WaitDecision.finishedRebuild(events: events, since: 1_798_488_676.43))
        // `start` brings up an app with no `building` in its log.
        XCTAssertNil(WaitDecision.finishedRebuild(events: Array(events[..<2]), since: 1_798_488_640))
    }

    /// The user's ask: exit 1 keeps its meaning, so a build that fails outside the code of a file is no compile error.
    /// The lines are xcodebuild's for the test app with a type error, a missing symbol and a failing last script.
    func testOnlyErrorsWithAPlaceInAFileAreCompileErrors() {
        let error =
            "/Users/dev/Stoke Test App/ContentView.swift:29:36: error: cannot convert value of type 'Int' to expected "
            + "argument type 'String'"
        let output = """
            the hot build failed; the log is /Users/dev/StokeTestApp/.stoke/StokeTestApp/build.log
            \(error)
            error: linker command failed with exit code 1 (use -v to see invocation)
            error: Command PhaseScriptExecution failed with a nonzero exit code (in target 'StokeTestApp' from project 'StokeTestApp')
            """
        XCTAssertEqual(compileErrors(in: output), [error])
    }

    static func events(_ lines: String) throws -> [Event] {
        try lines.split(separator: "\n").map { try JSONDecoder().decode(Event.self, from: Data($0.utf8)) }
    }
}
