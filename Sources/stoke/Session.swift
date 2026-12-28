import Foundation
import StokeCore

/// The folders and files of one app's hot session, kept beside its settings file in `.stoke/<scheme>/`.
///
/// `session/` is the folder the loader reads in the simulator, which shares the Mac's file system; the rest is the
/// CLI's own.
struct SessionPaths {
    let root: String

    init(settingsPath: String, settings: Settings) {
        let folder = (settingsPath as NSString).deletingLastPathComponent
        root = "\(folder)/.stoke/\(settings.scheme)"
    }

    var session: String { "\(root)/session" }
    var drop: String { "\(session)/drop" }
    var events: String { "\(session)/events.jsonl" }
    var control: String { "\(session)/control.json" }
    var tree: String { "\(session)/tree.json" }
    var controlLock: String { "\(session)/control.lock" }
    var state: String { "\(root)/state.json" }
    var derivedData: String { "\(root)/build" }
    var buildLog: String { "\(root)/build.log" }
    var compileCommand: String { "\(root)/compile.json" }
    /// Each compiled source as the hot build compiled it, which the edit check compares edits with.
    var built: String { "\(root)/built" }
    /// What edits compile and link against, and are compared with, copied while a build writes to it.
    var keptBuild: KeptBuild {
        KeptBuild(folder: "\(root)/kept-build", originals: [derivedData, built, compileCommand])
    }
    var generations: String { "\(root)/gen" }
    var moduleCache: String { "\(root)/module-cache" }
    var loader: String { "\(root)/loader" }
    var watcherLog: String { "\(root)/watcher.log" }
    var watcherLock: String { "\(root)/watcher.lock" }
    var shots: String { "\(root)/shots" }
    /// Each start and wait answer of this working copy, kept across sessions for `stoke totals`.
    var history: String { "\(root)/history.jsonl" }

    func builtCopy(of source: String) -> String {
        "\(built)/\(sha256Hex(Data(source.utf8)).prefix(16))-\((source as NSString).lastPathComponent)"
    }

    func create() throws {
        for folder in [session, drop, built, generations, moduleCache, loader, shots] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
    }
}

/// What the CLI's commands share about the running session, in `state.json`.
struct SessionState: Codable {
    var settingsPath: String
    var device: String
    var appArguments: [String]
    /// The build the app runs: its source id and each compiled file's digest as built.
    var sourceId: String
    var builtDigests: [String: String]
    var compile: CompileCommand
    var appPath: String
    var executablePath: String
    var loaderPath: String
    /// The newest generation dropped since the app launched.
    var generation: Int

    static func load(_ paths: SessionPaths) throws -> SessionState {
        guard let data = FileManager.default.contents(atPath: paths.state) else {
            throw StokeError("no hot session here: run stoke start")
        }
        return try JSONDecoder().decode(SessionState.self, from: data)
    }

    func save(_ paths: SessionPaths) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try writeAtomically(try encoder.encode(self), to: paths.state)
    }
}

/// `control.json`: what the loader cannot know by itself. `state` is the pill's state for a compile error or a
/// refused edit; `pill` hides the pill for `shot`. Each part carries a sequence number, so the loader applies a
/// change once, and `pill-hidden` names the request it answers.
struct Control: Codable {
    var state = "idle"
    var stateSeq = 0
    var message: String?
    var pill = "shown"
    var pillSeq = 0
    /// Counts requests for the screen's elements; the `tree` event names the request it answers.
    var treeSeq = 0

    /// Reads, changes and writes the file under a lock, because the watcher and `shot` both change it.
    @discardableResult
    static func update(_ paths: SessionPaths, _ change: (inout Control) -> Void) throws -> Control {
        let lock = open(paths.controlLock, O_RDWR | O_CREAT, 0o644)
        guard lock >= 0 else { throw StokeError("cannot open \(paths.controlLock)") }
        defer { close(lock) }
        flock(lock, LOCK_EX)
        defer { flock(lock, LOCK_UN) }
        var control =
            FileManager.default.contents(atPath: paths.control)
            .flatMap { try? JSONDecoder().decode(Control.self, from: $0) } ?? Control()
        change(&control)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try writeAtomically(try encoder.encode(control), to: paths.control)
        return control
    }

    /// Runs before each launch. A pill that keeps an old state is no reason to launch no app.
    static func reset(_ paths: SessionPaths) {
        do {
            try update(paths) { $0 = Control() }
        } catch {
            say("the pill keeps its old state: \(error)")
        }
    }

    static func showState(_ paths: SessionPaths, _ state: String, message: String?) throws {
        try update(paths) { control in
            control.state = state
            control.stateSeq += 1
            control.message = message
        }
    }
}

/// Where the session is and what it is for: the settings file found from the working folder, and its folders.
struct Context {
    let settingsPath: String
    let settings: Settings
    let paths: SessionPaths

    init(settingsOption: String?) throws {
        settingsPath = try Settings.locate(explicit: settingsOption, from: FileManager.default.currentDirectoryPath)
        settings = try Settings.load(path: settingsPath)
        paths = SessionPaths(settingsPath: settingsPath, settings: settings)
    }

    var log: EventLog { EventLog(path: paths.events) }
    var settingsFolder: String { (settingsPath as NSString).deletingLastPathComponent }
    /// Loads before a fresh rebuild and relaunch: Swift cannot unload code, so each generation's bundle stays in memory.
    var reloadLimit: Int { 50 }

    /// Waits for the first event named `name` after line `after` that `matches` accepts, for as long as its writer
    /// runs.
    func waitForEvent(
        _ name: String, after: Int, timeout: Double, matches: (Event) -> Bool = { _ in true },
        writerRuns: () -> Bool = { true }
    ) -> Event? {
        let deadline = now() + timeout
        while now() < deadline {
            // Asked before the log is read, so an event written just before the writer ended is still found.
            let more = writerRuns()
            let events = log.read()
            if events.count > after, let found = events[after...].first(where: { $0.event == name && matches($0) }) {
                return found
            }
            if !more { return nil }
            sleepSeconds(0.05)
        }
        return nil
    }
}
