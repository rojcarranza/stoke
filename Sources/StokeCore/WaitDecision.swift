import CryptoKit
import Foundation

/// What `wait` answers for one file, from the events since the app last reported ready.
public enum WaitAnswer: Equatable, Sendable {
    /// Exit 0: the loader loaded a bundle with this version of the file, the screen redrew and the app still runs.
    case reloaded(Event)
    /// Exit 0: the app already runs this version of the file, so there was nothing to load.
    case unchanged(String)
    /// Exit 1: this version does not compile.
    case compileError(Event)
    /// Exit 2: the edit check refused this version, or its bundle failed to load.
    case rebuild(Event)
    /// Exit 3: the app has ended, or runs something other than this session's build and the file on disk.
    case stale(String)
    /// No answer yet.
    case pending
}

/// What became of a file version that has no answer when `wait` reaches its timeout.
public enum Unanswered: Equatable, Sendable {
    /// The watcher still compiles it, since this `compiling` event.
    case compiling(Event)
    /// This `compiling` event's bundle is in `drop/`, and the app has not loaded it.
    case notLoaded(Event)
    /// The watcher still compiles an earlier save, of this file or of another one, since this `compiling` event.
    case waits(Event)
}

public enum WaitDecision {
    /// - Parameters:
    ///   - file: the file's absolute path, as events name it.
    ///   - digest: SHA-256 of the file as it is on disk now.
    ///   - builtDigest: SHA-256 of the file as the session's build compiled it.
    ///   - sourceId: the source id of the session's build.
    ///   - watcherRunning: whether the watcher that loads edits is alive.
    ///   - appRunning: whether the app that last reported ready still runs.
    public static func decide(
        events: [Event], file: String, digest: String, builtDigest: String?, sourceId: String, watcherRunning: Bool,
        appRunning: Bool
    ) -> WaitAnswer {
        guard let readyIndex = events.lastIndex(where: { $0.event == "ready" }) else {
            return rebuildUnderWay(events, watcherRunning: watcherRunning)
                ? .pending : .stale("the app never reported ready")
        }
        let ready = events[readyIndex]
        let since = events[(readyIndex + 1)...]
        // A fresh rebuild after the reload limit: the new build answers once it is ready.
        let building = rebuildUnderWay(since, watcherRunning: watcherRunning)
        let pid = ready.pid.map(String.init) ?? "unknown"
        let ended = "the app ended (pid \(pid)), so nothing runs \(file)"
        if ready.sourceId != sourceId && !building {
            return .stale(
                appRunning
                    ? "the app runs an older build (source id \(ready.sourceId ?? "none")) than this session built "
                        + "(\(sourceId))" : ended)
        }
        /// Exit 0 says the app runs this version now, so it holds only while that app runs. A fresh rebuild ends the
        /// app on purpose, and the new one answers once it is ready.
        func whileAppRuns(_ answer: WaitAnswer) -> WaitAnswer {
            if appRunning { return answer }
            return building ? .pending : .stale(ended)
        }
        // The watcher starts on one version of a file at a time, in the order they were saved, so the app ends up
        // running the version the watcher started on last. An earlier answer for the same text no longer holds once
        // a later version replaced it, as when a file goes back to text an earlier generation loaded.
        let fileEvents = Array(since.filter { $0.file == file })
        var leftBehind = false
        if let index = fileEvents.lastIndex(where: startsVersion), fileEvents[index].digest == digest {
            let started = fileEvents[index]
            switch started.event {
            case "left-behind": leftBehind = true
            case "unchanged": return whileAppRuns(.unchanged("the app already runs this version of \(file)"))
            case "rebuild": return .rebuild(started)
            default:
                let outcome = fileEvents[(index + 1)...].first { $0.generation == started.generation }
                switch outcome?.event {
                case "reloaded": return whileAppRuns(.reloaded(outcome!))
                case "failed": return .compileError(outcome!)
                case "rebuild": return .rebuild(outcome!)
                default: break
                }
            }
        }
        if building { return .pending }
        // A version left behind changed nothing: the app still runs the file as built.
        if digest == builtDigest && !fileEvents.contains(where: { $0.event != "left-behind" }) {
            return whileAppRuns(.unchanged("\(file) has not changed since the hot build"))
        }
        // An app that ended answers nothing more, so waiting out the timeout would only hide that it ended.
        if !appRunning {
            return .stale("the app ended (pid \(pid)) before it answered for \(file)")
        }
        if !watcherRunning {
            return .stale("the watcher is not running, so no edit loads; the app runs older code than \(file)")
        }
        return leftBehind
            ? .stale("\(file) changed before the app launched, so the app runs an older version of it") : .pending
    }

    /// What the log and `drop/` tell of a version while `wait` has no answer for it, or nil when the watcher compiles
    /// nothing and this version has no bundle.
    ///
    /// - Parameters:
    ///   - digest: SHA-256 of the file as it is on disk now, or nil for a file outside the hot build, which the watcher
    ///     never compiles.
    ///   - dropped: the generations whose bundle is in `drop/`, read after `events`: the watcher writes no event when a
    ///     compile ends in a bundle.
    public static func unanswered(events: [Event], file: String, digest: String?, dropped: Set<Int>) -> Unanswered? {
        let since = events[((events.lastIndex { $0.event == "ready" } ?? -1) + 1)...]
        if let index = since.lastIndex(where: { $0.file == file && startsVersion($0) }) {
            let started = since[index]
            // Another file may have taken this generation: before the watcher drops a bundle, it writes `compiling` for
            // each file that it is about to try again.
            if started.event == "compiling", started.digest == digest, let generation = started.generation,
                dropped.contains(generation),
                !since[(index + 1)...].contains(where: {
                    $0.generation == generation && ($0.file == file || startsVersion($0))
                })
            {
                return .notLoaded(started)
            }
        }
        // The watcher does one thing at a time, so what it began last is what it does, until that has ended.
        guard let index = since.lastIndex(where: { startsVersion($0) || isAboutRebuild($0) }) else { return nil }
        let begun = since[index]
        guard begun.event == "compiling", let generation = begun.generation, !dropped.contains(generation),
            !since[(index + 1)...].contains(where: { $0.generation == generation && $0.file == begun.file })
        else { return nil }
        return begun.file == file && begun.digest == digest ? .compiling(begun) : .waits(begun)
    }

    /// Why the last fresh rebuild that failed since the app last reported ready gave no new app, or nil when none did.
    /// The next load tries it again, and while that rebuild is under way it has not failed.
    public static func failedRebuild(events: [Event], watcherRunning: Bool) -> String? {
        let since = events[((events.lastIndex { $0.event == "ready" } ?? -1) + 1)...]
        let rebuilds = since.filter(isAboutRebuild)
        let over = rebuildUnderWay(since, watcherRunning: watcherRunning) ? rebuilds.dropLast() : rebuilds[...]
        guard let last = over.last else { return nil }
        return last.event == "rebuild-failed"
            ? last.reason ?? "unknown reason" : "the watcher stopped before the rebuild finished"
    }

    /// What `wait` does next about an edit that only a rebuild brings into the app. `proofs/Rules/Wait.lean` holds the
    /// spec, and proves that `wait` holds only while a rebuild is under way or the watcher has yet to take one up.
    public enum RebuildStep: Equatable, Sendable {
        case ask, hold, answer
    }

    /// - Parameter asked: the line `wait` wrote to ask for a rebuild with this very edit, or nil when it wrote none.
    public static func rebuildStep(events: [Event], asked: Event?, watcherRunning: Bool) -> RebuildStep {
        guard watcherRunning else { return .answer }
        let since = events[((events.lastIndex { $0.event == "ready" } ?? -1) + 1)...]
        if rebuildUnderWay(since, watcherRunning: watcherRunning) { return .hold }
        guard let asked, let index = events.lastIndex(of: asked) else { return .ask }
        let after = events[(index + 1)...]
        if after.contains(where: { $0.event == "building" }) { return .answer }
        // `relaunch` came in between, and its watcher takes up no older line.
        return after.contains { $0.event == "ready" } ? .ask : .hold
    }

    /// The newest line that asks for a rebuild, unless a rebuild or a launch came after it.
    public static func openAsk(in events: [Event]) -> Event? {
        let last = events.last { ["rebuild-asked", "building", "ready"].contains($0.event) }
        return last?.event == "rebuild-asked" ? last : nil
    }

    /// The fresh rebuild that brought up the app which last reported ready, when it did so after `since`: its seconds
    /// from the build's start to `ready`, and when that was.
    public static func finishedRebuild(events: [Event], since: Double) -> (seconds: Double, at: Double)? {
        guard let index = events.lastIndex(where: { $0.event == "ready" }), events[index].t >= since,
            let last = events[..<index].last(where: { isAboutRebuild($0) || $0.event == "ready" }),
            last.event == "building"
        else { return nil }
        return (events[index].t - last.t, events[index].t)
    }

    /// The watcher runs the fresh rebuild and writes `rebuild-failed` when it fails, so a rebuild is over once the
    /// watcher wrote that or stopped. One that worked ends in a new `ready`.
    static func rebuildUnderWay(_ events: some BidirectionalCollection<Event>, watcherRunning: Bool) -> Bool {
        watcherRunning && events.last(where: isAboutRebuild)?.event == "building"
    }

    static func isAboutRebuild(_ event: Event) -> Bool {
        event.event == "building" || event.event == "rebuild-failed"
    }

    /// The watcher writes one of these when it starts on a version of a file, or leaves it behind after `relaunch`. A
    /// refused edit's `rebuild` has no generation; a `rebuild` with one answers a compiled generation, from the linker
    /// or the loader.
    static func startsVersion(_ event: Event) -> Bool {
        event.event == "compiling" || event.event == "unchanged" || event.event == "left-behind"
            || (event.event == "rebuild" && event.generation == nil)
    }
}

public func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Names the source a build compiled: one digest over every compiled file's path and content digest.
public func sourceID(digests: [String: String]) -> String {
    let lines = digests.keys.sorted().map { "\($0)\t\(digests[$0]!)\n" }.joined()
    return String(sha256Hex(Data(lines.utf8)).prefix(16))
}

/// The error lines of compiler output, each `path:line:column: error: message`.
public func compilerErrors(in output: String) -> [String] {
    output.split(separator: "\n").map(String.init).filter { $0.contains(": error: ") || $0.hasPrefix("error: ") }
}

/// The error lines that name a place in a source file, which a linker's or a build script's do not.
public func compileErrors(in output: String) -> [String] {
    compilerErrors(in: output).filter { $0.firstMatch(of: #/^/.+?:\d+:\d+: (fatal )?error: /#) != nil }
}
