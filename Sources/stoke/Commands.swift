import Foundation
import StokeCore

enum Commands {
    /// `start`: hot build, install, launch with the loader, start the watcher; returns once the app is ready and the
    /// watcher watches.
    static func start(_ context: Context, device requested: String?, appArguments: [String]) throws -> Int32 {
        let started = now()
        let cold = !FileManager.default.fileExists(atPath: context.paths.derivedData)
        stopWatcher(context)
        // Each start begins a new log, so it stays as long as one session; `wait` reads only after the last ready.
        try? FileManager.default.removeItem(atPath: context.paths.events)
        let device = try chooseDevice(requested)
        // `relaunch` installs from the folder this build writes to, so a build that fails must not leave its files there.
        let (state, warmUp) = try context.paths.keptBuild.during {
            let state = try HotBuild.build(context, device: device, appArguments: appArguments)
            let warmUp = try GenerationBuilder(context: context, state: state).warmUp()
            try state.save(context.paths)
            return (state, warmUp)
        }
        try endApps(context)
        let ready = try HotBuild.launch(context, state: state)
        warmUp.waitUntilExit()
        try startWatcher(context, fromDisk: false)
        appendJSONLine(HistoryEntry.start(seconds: now() - started, cold: cold), to: context.paths.history)
        print("ready: \(context.settings.bundleId) pid \(ready.pid ?? 0) on \(device), source id \(state.sourceId)")
        print("session: \(context.paths.session)")
        return 0
    }

    /// `relaunch`: the same build, launched again: no bundle is loaded, and the generation starts at 0.
    static func relaunch(_ context: Context) throws -> Int32 {
        // Before the watcher is stopped, so a rebuild under way goes on, and after, as one can begin in between.
        try refuseHalfRebuilt(context)
        stopWatcher(context)
        try refuseHalfRebuilt(context)
        var state = try SessionState.load(context.paths)
        state.generation = 0
        // The session can be an older stoke's, whose loader may load an edit while the app's screen is still up.
        state.loaderPath = try HotBuild.compileLoader(context, sdk: state.compile.sdk)
        try state.save(context.paths)
        try endApps(context)
        let ready = try HotBuild.launch(context, state: state)
        try startWatcher(context, fromDisk: true)
        print("ready: \(context.settings.bundleId) pid \(ready.pid ?? 0), generation 0")
        return 0
    }

    /// The build folder may hold parts of two builds then, so an app installed from it could differ from the session.
    static func refuseHalfRebuilt(_ context: Context) throws {
        guard context.paths.keptBuild.exists else { return }
        throw StokeError(
            WatcherLock.holder(context.paths.watcherLock) == nil
                ? "the last build did not finish: run stoke start"
                : "a fresh rebuild is under way, which relaunches the app itself")
    }

    static func startWatcher(_ context: Context, fromDisk: Bool) throws {
        let before = context.log.read().count
        var arguments = ["watch-session"]
        if fromDisk { arguments.append("--from-disk") }
        arguments += ["--settings", context.settingsPath]
        try Shell.spawnDetached(currentExecutable(), arguments, logPath: context.paths.watcherLog)
        guard context.waitForEvent("watching", after: before, timeout: 120) != nil else {
            throw StokeError("the watcher did not start; see \(context.paths.watcherLog)")
        }
    }

    static func stopWatcher(_ context: Context) {
        guard let pid = WatcherLock.holder(context.paths.watcherLock) else { return }
        kill(pid, SIGTERM)
        for _ in 0..<50 where WatcherLock.holder(context.paths.watcherLock) != nil { sleepSeconds(0.1) }
    }

    /// Ends the session's earlier app before a launch. simctl ends only the one on the simulator it launches on, and an
    /// app on another simulator would go on loading the edits, which are compiled for the new app, and answering `wait`.
    static func endApps(_ context: Context) throws {
        guard let pid = StokeCore.endApps(within: 10, { apps(launchedFor: context.paths.session) }) else { return }
        throw StokeError("the session's earlier app does not end (pid \(pid))")
    }

    /// The device named by `--device` or STOKE_DEVICE, else the one booted iPhone simulator.
    static func chooseDevice(_ requested: String?) throws -> String {
        if let device = requested ?? ProcessInfo.processInfo.environment["STOKE_DEVICE"] { return device }
        let result = try Shell.xcrun(["simctl", "list", "devices", "booted", "--json"])
        let json = try JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any]
        let runtimes = json?["devices"] as? [String: [[String: Any]]] ?? [:]
        let booted = runtimes.values.flatMap { $0 }.filter { ($0["name"] as? String)?.hasPrefix("iPhone") == true }
        guard booted.count == 1, let udid = booted[0]["udid"] as? String else {
            throw StokeError(
                "\(booted.count) iPhone simulators are booted; name one with --device <udid> or STOKE_DEVICE")
        }
        return udid
    }

    /// `wait <file>`: blocks until the version of the file on disk has an answer, then exits with its code. An edit
    /// that the edit check refused, or a Swift file outside the hot build, gets its answer from a fresh rebuild, which
    /// `wait` asks the watcher for. With `rebuild` false it answers 2 at once instead.
    static func wait(_ context: Context, file: String, timeout: Double, check: Bool, rebuild: Bool) throws -> Int32 {
        let path = URL(
            fileURLWithPath: file, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        )
        .standardizedFileURL.resolvingSymlinksInPath().path
        let deadline = now() + timeout
        let startAgain = "run stoke start to rebuild and launch the app with the files on disk"
        var failedRebuild: String?
        var pending: PendingRebuild?
        func answered(
            _ exit: Int32, _ answer: String, hint: String? = nil, entry: HistoryEntry? = nil
        ) -> Int32 {
            print(answer)
            if let failedRebuild { print("fresh rebuild failed: \(failedRebuild)") }
            if let hint = hint ?? failedRebuild.map({ _ in "fix what stopped it, then run stoke start" }) {
                print("hint: \(hint)")
            }
            appendJSONLine(entry ?? .wait(exit: exit), to: context.paths.history)
            if check && exit == 0 { printLayoutFindings(context) }
            return exit
        }
        /// Gives the exit code, or nil to look again.
        func refused(_ refusal: Refusal, why: String, events: [Event], watcherRunning: Bool) -> Int32? {
            guard rebuild else {
                return answered(2, "rebuild needed: \(why)", hint: "run stoke start to rebuild with this change")
            }
            let asked = pending?.refusal == refusal ? pending?.asked : nil
            switch WaitDecision.rebuildStep(events: events, asked: asked, watcherRunning: watcherRunning) {
            case .answer:
                guard watcherRunning, asked != nil else {
                    return answered(2, "rebuild needed: \(why)", hint: "run stoke start to rebuild with this change")
                }
                guard let reason = failedRebuild else {
                    return answered(
                        2, "rebuild needed: \(why), also after a rebuild",
                        hint: "add the file to the app's target, then run stoke wait again")
                }
                let hint = "fix what stopped it, then run stoke wait again"
                let errors = events.last { $0.event == "rebuild-failed" }?.errors ?? []
                guard !errors.isEmpty else { return answered(2, "rebuild needed: \(why)", hint: hint) }
                // The reason goes on with the same errors, which are the answer here.
                failedRebuild = reason.split(separator: "\n").first { !errors.contains(String($0)) }.map(String.init)
                return answered(1, errors.joined(separator: "\n"), hint: hint)
            case .ask:
                let ask = Event("rebuild-asked", reason: why)
                context.log.append(ask)
                if pending?.refusal != refusal { print("rebuild needed: \(why); rebuilding") }
                pending = PendingRebuild(refusal: refusal, why: why, since: pending?.since ?? now(), asked: ask)
            case .hold:
                if pending?.refusal != refusal {
                    print("rebuild needed: \(why); a rebuild is under way")
                    pending = PendingRebuild(refusal: refusal, why: why, since: pending?.since ?? now(), asked: nil)
                }
            }
            return nil
        }
        /// The rebuild that this `wait` waited for, once it brought up the app that runs now.
        func finished(_ events: [Event]) -> (seconds: Double, at: Double, line: String)? {
            guard let pending, let done = WaitDecision.finishedRebuild(events: events, since: pending.since) else {
                return nil
            }
            return (
                done.seconds, done.at,
                "rebuilt: the app runs \(path) after a rebuild and relaunch of "
                    + "\(String(format: "%.1f", done.seconds)) s; reason: \(pending.why)"
            )
        }
        /// Gives exit 3 once the timeout has passed, and otherwise pauses before the next look. `digest` is nil for a
        /// file outside the hot build, which the watcher never compiles.
        func outOfTime(_ events: [Event], digest: String?) -> Int32? {
            if now() > deadline {
                let (answer, hint) = noAnswer(
                    context, events: events, file: path, digest: digest, timeout: timeout,
                    rebuildAwaited: pending != nil)
                return answered(3, answer, hint: hint)
            }
            sleepSeconds(0.05)
            return nil
        }
        while true {
            let state = try SessionState.load(context.paths)
            // Asked before the log is read: a watcher that has ended wrote all its events by then, such as why the
            // fresh rebuild failed.
            let watcherRunning = WatcherLock.holder(context.paths.watcherLock) != nil
            let events = context.log.read()
            // A rebuild that finished between the two reads makes the log newer than the build it is compared with.
            guard try SessionState.load(context.paths).sourceId == state.sourceId else { continue }
            // Set before the first answer below, since every answer names a failed rebuild.
            failedRebuild = WaitDecision.failedRebuild(events: events, watcherRunning: watcherRunning)
            guard state.builtDigests[path] != nil else {
                let why = "\(path) is not part of the hot build"
                guard rebuild, path.hasSuffix(".swift"), let digest = fileDigest(path) else {
                    // Any other file never joins the hot build, and a missing one would rebuild for a mistyped name.
                    return answered(2, "rebuild needed: \(why)")
                }
                if let exit = refused(
                    .outside(digest: digest), why: why, events: events, watcherRunning: watcherRunning)
                {
                    return exit
                }
                if let exit = outOfTime(events, digest: nil) { return exit }
                continue
            }
            guard let data = FileManager.default.contents(atPath: path) else {
                return answered(3, "stale: cannot read \(path)", hint: startAgain)
            }
            let ready = events.last { $0.event == "ready" }
            let modified = modificationTime(path)
            let digest = sha256Hex(data)
            let answer = WaitDecision.decide(
                events: events, file: path, digest: digest, builtDigest: state.builtDigests[path],
                sourceId: state.sourceId, watcherRunning: watcherRunning, appRunning: ready.map(appRuns) ?? true)
            switch answer {
            case .reloaded(let event):
                let views = (event.views ?? []).joined(separator: ", ")
                return answered(
                    0,
                    "reloaded: \(path) as generation \(event.generation ?? 0) (\(views)), loaded in \(event.ms ?? 0) ms",
                    entry: .reload(event, saved: modified))
            case .unchanged(let why):
                if let rebuilt = finished(events) {
                    return answered(0, rebuilt.line, entry: .rebuilt(seconds: rebuilt.seconds, at: rebuilt.at))
                }
                return answered(0, "unchanged: \(why)")
            case .compileError(let event):
                return answered(1, (event.errors ?? []).joined(separator: "\n"))
            case .rebuild(let event):
                let why = event.reason ?? "unknown reason"
                // A bundle that did not link or load answers 2 and leaves the last good code running (rule R4).
                guard event.generation == nil else {
                    return answered(
                        2, "rebuild needed: \(why)", hint: "run stoke start to rebuild with this change")
                }
                if let exit = refused(.edit(event), why: why, events: events, watcherRunning: watcherRunning) {
                    return exit
                }
            case .stale(let why):
                return answered(3, "stale: \(why)", hint: startAgain)
            case .pending: break
            }
            if let exit = outOfTime(events, digest: digest) { return exit }
        }
    }

    /// What `wait` met that only a rebuild brings into the app: a refused edit by its event, or a version of a file
    /// outside the hot build.
    enum Refusal: Equatable {
        case edit(Event)
        case outside(digest: String)
    }

    /// `since` is when `wait` first met a refusal; `asked` is its own line in the log, or nil while it waits for a
    /// rebuild that was already under way.
    struct PendingRebuild {
        let refusal: Refusal
        let why: String
        let since: Double
        let asked: Event?
    }

    /// What `wait` prints at its timeout. An edit that is on its way must not read as one that stoke missed.
    static func noAnswer(
        _ context: Context, events: [Event], file: String, digest: String?, timeout: Double, rebuildAwaited: Bool
    ) -> (answer: String, hint: String) {
        let goOn =
            rebuildAwaited
            ? "the rebuild goes on without this command: run stoke wait again"
            : "read \(context.paths.events) and \(context.paths.watcherLog), or run stoke start"
        let dropped = try? FileManager.default.contentsOfDirectory(atPath: context.paths.drop)
        let unanswered = dropped.flatMap {
            WaitDecision.unanswered(events: events, file: file, digest: digest, dropped: droppedGenerations($0))
        }
        // The clock may have been set back since the compile began.
        func ago(_ event: Event) -> String { "\(max(0, Int(now() - event.t))) s ago and goes on" }
        let noNewSave = "run stoke wait again; the file needs no new save"
        switch unanswered {
        case .compiling(let event):
            return ("no answer: \(file) is still compiling: its compile began \(ago(event))", noNewSave)
        case .waits(let event):
            let earlier = event.file == file ? "its earlier save" : event.file ?? "another file"
            return ("no answer: \(file) waits for the compile of \(earlier), which began \(ago(event))", noNewSave)
        case .notLoaded(let event):
            return (
                "no answer: \(file) compiled as generation \(event.generation ?? 0), and the app has not loaded it yet",
                goOn
            )
        case nil:
            return ("no answer: nothing came back for \(file) within \(Int(timeout)) s", goOn)
        }
    }

    /// `totals`: adds up this working copy's history of starts and wait answers.
    static func totals(_ context: Context) -> Int32 {
        let entries = readJSONLines(HistoryEntry.self, from: context.paths.history)
        for line in HistoryTotals(entries).lines { print(line) }
        let since = entries.first.map {
            " since " + ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0.t))
        }
        print("history: \(context.paths.history)\(since ?? ", empty")")
        return 0
    }

    /// `wait --event <name>`: blocks until the next event of that name.
    static func waitForEvent(_ context: Context, name: String, timeout: Double) -> Int32 {
        guard let event = context.waitForEvent(name, after: context.log.read().count, timeout: timeout) else {
            print("no answer: no \(name) event within \(Int(timeout)) s")
            return 3
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: (try? encoder.encode(event)) ?? Data(), as: UTF8.self))
        return 0
    }

    /// `tree`: prints the accessibility elements on the app's screen, one line each.
    static func tree(_ context: Context) throws -> Int32 {
        for element in try screenElements(context) { print(element.line) }
        return 0
    }

    /// Asks the loader for the elements on the screen now and reads its answer.
    static func screenElements(_ context: Context) throws -> [ScreenElement] {
        _ = try SessionState.load(context.paths)
        // The first read after a launch waits for the simulator's accessibility bundles, which a busy computer loads
        // slowly.
        let deadline = now() + 30
        while true {
            let before = context.log.read().count
            let request = try Control.update(context.paths) { $0.treeSeq += 1 }
            guard
                let answer = context.waitForEvent(
                    "tree", after: before, timeout: deadline - now(), matches: { $0.seq == request.treeSeq })
            else {
                throw StokeError("the loader did not answer; is the app running and on screen? Run stoke start")
            }
            if let reason = answer.reason { throw StokeError("cannot read the screen: \(reason)") }
            guard let data = FileManager.default.contents(atPath: context.paths.tree) else {
                throw StokeError("cannot read \(context.paths.tree)")
            }
            // Asked after the file is read: another command's reading, taken during a later load, may have replaced it.
            let dropped = droppedGenerations(try FileManager.default.contentsOfDirectory(atPath: context.paths.drop))
            if !wasLoading(whenAnswering: request.treeSeq, dropped: dropped, events: context.log.read()) {
                return readingOrder(try JSONDecoder().decode([ScreenElement].self, from: data))
            }
        }
    }

    /// `wait --check`, after an exit 0: one JSON line per layout fault on the screen the app now shows.
    static func printLayoutFindings(_ context: Context) {
        do {
            for finding in LayoutChecks.findings(in: try screenElements(context)) { print(finding.json) }
        } catch {
            // The reload stands, so the exit code does too; no findings must never read as a clean screen.
            print("layout checks did not run: \(error)")
        }
    }

    /// `shot [file]`: hides the pill, saves a screenshot, shows the pill again.
    static func shot(_ context: Context, output: String?) throws -> Int32 {
        let state = try SessionState.load(context.paths)
        let before = context.log.read().count
        let hidden = try Control.update(context.paths) { control in
            control.pill = "hidden"
            control.pillSeq += 1
        }
        defer {
            _ = try? Control.update(context.paths) { control in
                control.pill = "shown"
                control.pillSeq += 1
            }
        }
        let gone = context.waitForEvent("pill-hidden", after: before, timeout: 10) { $0.seq == hidden.pillSeq }
        guard gone != nil else {
            throw StokeError("the loader did not hide the pill; is the app running? Run stoke start")
        }
        let path = output ?? "\(context.paths.shots)/shot-\(Int(now() * 1000)).png"
        let result = try Shell.xcrun(["simctl", "io", state.device, "screenshot", path])
        guard result.status == 0 else { throw StokeError("simctl screenshot failed:\n\(result.output)") }
        print(path)
        return 0
    }

    /// `stop`: ends the watcher and the app.
    static func stop(_ context: Context) throws -> Int32 {
        stopWatcher(context)
        if let state = try? SessionState.load(context.paths) {
            _ = try? Shell.xcrun(["simctl", "terminate", state.device, context.settings.bundleId])
        }
        context.log.append(Event("stopped"))
        print("stopped")
        return 0
    }
}
