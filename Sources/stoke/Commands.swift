import Foundation
import StokeCore

enum Commands {
    /// `start`: hot build, install, launch with the loader, start the watcher; returns once the app is ready and the
    /// watcher watches.
    static func start(_ context: Context, device requested: String?, appArguments: [String]) throws -> Int32 {
        stopWatcher(context)
        let device = try chooseDevice(requested)
        var state = try HotBuild.build(context, device: device, appArguments: appArguments)
        let warmUp = try GenerationBuilder(context: context, state: state).warmUp()
        try state.save(context.paths)
        let ready = try HotBuild.launch(context, state: state)
        warmUp.waitUntilExit()
        try startWatcher(context, state: &state, fromDisk: false)
        print("ready: \(context.settings.bundleId) pid \(ready.pid ?? 0) on \(device), source id \(state.sourceId)")
        print("session: \(context.paths.session)")
        return 0
    }

    /// `relaunch`: the same build, launched again: no bundle is loaded, and the generation starts at 0.
    static func relaunch(_ context: Context) throws -> Int32 {
        var state = try SessionState.load(context.paths)
        stopWatcher(context)
        state.generation = 0
        try state.save(context.paths)
        let ready = try HotBuild.launch(context, state: state)
        try startWatcher(context, state: &state, fromDisk: true)
        print("ready: \(context.settings.bundleId) pid \(ready.pid ?? 0), generation 0")
        return 0
    }

    static func startWatcher(_ context: Context, state: inout SessionState, fromDisk: Bool) throws {
        let before = context.log.read().count
        var arguments = ["watch-session"]
        if fromDisk { arguments.append("--from-disk") }
        arguments += ["--settings", context.settingsPath]
        let pid = try Shell.spawnDetached(currentExecutable(), arguments, logPath: context.paths.watcherLog)
        state.watcherPid = pid
        try state.save(context.paths)
        guard context.waitForEvent("watching", after: before, timeout: 120) != nil else {
            throw StokeError("the watcher did not start; see \(context.paths.watcherLog)")
        }
    }

    static func stopWatcher(_ context: Context) {
        guard var state = try? SessionState.load(context.paths), let pid = state.watcherPid else { return }
        if Shell.isRunning(pid) {
            kill(pid, SIGTERM)
            for _ in 0..<50 where Shell.isRunning(pid) { sleepSeconds(0.1) }
        }
        state.watcherPid = nil
        try? state.save(context.paths)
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

    /// `wait <file>`: blocks until the version of the file on disk has an answer, then exits with its code.
    static func wait(_ context: Context, file: String, timeout: Double) throws -> Int32 {
        let path = URL(
            fileURLWithPath: file, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        )
        .standardizedFileURL.resolvingSymlinksInPath().path
        let deadline = now() + timeout
        while true {
            let state = try SessionState.load(context.paths)
            guard state.builtDigests[path] != nil else {
                print("rebuild needed: \(path) is not part of the hot build")
                return 2
            }
            guard let data = FileManager.default.contents(atPath: path) else {
                throw StokeError("cannot read \(path)")
            }
            let answer = WaitDecision.decide(
                events: context.log.read(), file: path, digest: sha256Hex(data), builtDigest: state.builtDigests[path],
                sourceId: state.sourceId, modified: HotBuild.modificationTime(path),
                watcherRunning: state.watcherPid.map(Shell.isRunning) ?? false)
            switch answer {
            case .reloaded(let event):
                let views = (event.views ?? []).joined(separator: ", ")
                print(
                    "reloaded: \(path) as generation \(event.generation ?? 0) (\(views)), loaded in \(event.ms ?? 0) ms"
                )
                return 0
            case .unchanged(let why):
                print("unchanged: \(why)")
                return 0
            case .compileError(let event):
                print((event.errors ?? []).joined(separator: "\n"))
                return 1
            case .rebuild(let event):
                print("rebuild needed: \(event.reason ?? "unknown reason")")
                print("hint: run stoke start to rebuild with this change")
                return 2
            case .stale(let why):
                print("stale: \(why)")
                print("hint: run stoke start to rebuild and launch the app with the files on disk")
                return 3
            case .pending:
                if now() > deadline {
                    print("no answer: nothing came back for \(path) within \(Int(timeout)) s")
                    print("hint: read \(context.paths.events) and \(context.paths.watcherLog), or run stoke start")
                    return 3
                }
                sleepSeconds(0.05)
            }
        }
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
