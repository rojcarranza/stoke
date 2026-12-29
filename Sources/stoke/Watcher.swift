import Foundation
import StokeCore

/// The background process `start` leaves running: it notices each saved file, checks the edit, compiles and links
/// a generation, and drops it for the loader. It writes `compiling`, `failed`, `rebuild` (a refused edit or a link
/// failure), `unchanged`, `left-behind`, `watching`, `building` and `rebuild-failed` events; the loader writes the
/// rest.
final class Watcher {
    let context: Context
    var state: SessionState
    var log: EventLog { context.log }
    /// The digest last handled per file, so a file is handled once per version.
    var handled: [String: String] = [:]
    var stats: [String: (Double, Int)] = [:]
    /// Members replaced since launch, per file. Each generation replaces them again with their current text, so an
    /// edit undone back to the built text replaces the earlier generation's version instead of keeping it.
    var replaced: [String: Set<ChangedMember>] = [:]
    /// The text of each file that was edited since launch, as last handed to the loader.
    var running: [String: String] = [:]
    /// The digest of each file whose last edit did not compile while a file of the app had an added import. The next
    /// edit of another file may change that.
    var blocked: [String: String] = [:]
    var types: TypeIndex
    /// The log's time and size when it was last searched for a rebuild that `wait` asked for.
    var searchedLog: (Double, Int)?

    init(context: Context, state: SessionState) {
        self.context = context
        self.state = state
        types = TypeIndex(files: [])
        types = buildIndex()
    }

    var sources: [String] { state.builtDigests.keys.sorted() }

    func buildIndex() -> TypeIndex {
        TypeIndex(
            files: sources.compactMap { source in
                (try? String(contentsOfFile: context.paths.builtCopy(of: source), encoding: .utf8)).map {
                    ((source as NSString).lastPathComponent, $0)
                }
            })
    }

    /// - Parameter fromDisk: after `relaunch`, the app runs the build and edits already on disk are not loaded: each
    ///   gets a `left-behind` event, for which `wait` exits 3. After `start`, every file that differs from the build is
    ///   loaded.
    func run(fromDisk: Bool) -> Never {
        // `start` and `relaunch` wait until the watcher they began watches, so one that has ended by now was stopped.
        // The next `start` may have looked for a watcher before this one held the lock, and may be building. While the
        // command that began this watcher still runs, no other has looked yet, and the next one finds the lock held.
        // An orphan belongs to launchd, which is process 1.
        guard getppid() != 1 else {
            say("the command that began this watcher was stopped, so it ends: run stoke start")
            exit(1)
        }
        for source in sources {
            handled[source] = fromDisk ? fileDigest(source) : state.builtDigests[source]
            // Noted by its text, since a file saved again without a change has a new time and nothing to take up.
            // Before `watching`, which `relaunch` waits for, so that the first `wait` after it finds the note.
            if let digest = handled[source], digest != state.builtDigests[source] {
                log.append(Event("left-behind", file: source, digest: digest))
            }
        }
        catchUp()
        while true {
            sleepSeconds(0.1)
            poll()
            rebuildWhenAsked()
        }
    }

    /// Handles every file that differs from what the app runs, then writes `watching`. Each file is read again, so a
    /// save made while the app was built or launched is loaded, never taken as already seen.
    func catchUp() {
        stats = [:]
        poll()
        log.append(Event("watching", generation: state.generation))
    }

    func stat(_ path: String) -> (Double, Int) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let time = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return (time, (attributes?[.size] as? Int) ?? -1)
    }

    func poll() {
        for source in sources {
            let current = stat(source)
            if let last = stats[source], last == current, handled[source] != nil { continue }
            stats[source] = current
            guard let data = FileManager.default.contents(atPath: source) else { continue }
            let digest = sha256Hex(data)
            if handled[source] == digest { continue }
            handled[source] = digest
            do {
                try handle(source, text: String(decoding: data, as: UTF8.self), digest: digest)
            } catch {
                log.append(Event("rebuild", file: source, digest: digest, reason: "stoke failed: \(error)"))
            }
        }
    }

    func handle(_ path: String, text: String, digest: String) throws {
        blocked[path] = nil
        let name = (path as NSString).lastPathComponent
        let built = builtText(of: path)
        let changed: [ChangedMember]
        switch EditCheck.check(fileName: name, built: built, edited: text, types: types) {
        case .refused(let refusal):
            log.append(Event("rebuild", file: path, digest: digest, reason: refusal.description))
            showPill("rebuild", message: refusal.description)
            return
        case .doesNotParse(let errors):
            // `wait` reads `failed` as the outcome of the `compiling` with its generation, so this writes both.
            let generation = state.generation + 1
            log.append(Event("compiling", file: path, digest: digest, generation: generation))
            fail(path, digest: digest, generation: generation, errors: errors.map { $0.line(in: path) })
            return
        case .allowed(let members):
            changed = members
        }
        let members = Set(changed).union(replaced[path] ?? [])
        if members.isEmpty {
            log.append(Event("unchanged", file: path, digest: digest))
            // An earlier version of this file may have set the pill to an error the app no longer has.
            showPill("current", message: nil)
            return
        }
        let generation = state.generation + 1
        log.append(Event("compiling", file: path, digest: digest, generation: generation))
        let output = ReplacementWriter.write(
            edited: text, path: path, module: context.settings.module,
            members: Array(members).sorted { "\($0)" < "\($1)" })
        let builder = GenerationBuilder(context: context, state: state)
        let edited = running.merging([path: text]) { _, new in new }
        let importAdded = edited.contains { file, text in imports(in: text) != builtText(of: file).map(imports) }
        // An import counts for every file, so a change of imports can break any of them. A changed body can only break
        // its own file.
        let importsChange = imports(in: text) != (running[path] ?? built).map(imports)
        let check = GenerationBuilder.AppCheck(path: path, edited: edited, everyFile: importsChange)
        switch try builder.build(generation: generation, source: output.source, check: importAdded ? check : nil) {
        case .compileError(let errors):
            fail(path, digest: digest, generation: generation, errors: errors)
            if importAdded { blocked[path] = digest }
        case .linkError(let message):
            log.append(
                Event("rebuild", file: path, digest: digest, generation: generation, reason: "link failed: \(message)"))
            showPill("rebuild", message: "link failed")
        case .linked(let bundle):
            // Before the drop: once `wait` has the answer for this file, it must not find an old error for the others.
            for (file, digest) in blocked {
                log.append(Event("compiling", file: file, digest: digest, generation: generation + 1))
                handled[file] = nil
            }
            try drop(bundle: bundle, generation: generation, file: path, digest: digest, views: output.types)
            replaced[path] = members
            running[path] = text
            state.generation = generation
            do {
                try state.save(context.paths)
            } catch {
                // The bundle is with the loader, so this is no answer about the edit. The count goes on in `state`, and
                // `start` and `relaunch` begin the one on disk at 0.
                say("state.json does not count generation \(generation): \(error)")
            }
            if generation >= context.reloadLimit {
                let ready = log.read().lastIndex { $0.event == "ready" } ?? 0
                // Let the loader answer this generation first, so `wait` for it gets its own answer.
                _ = context.waitForEvent("reloaded", after: ready, timeout: 10) { ($0.generation ?? 0) >= generation }
                freshRebuild("\(generation) loads reached the reload limit of \(context.reloadLimit)")
            }
        }
    }

    func fail(_ path: String, digest: String, generation: Int, errors: [String]) {
        log.append(Event("failed", file: path, digest: digest, generation: generation, errors: errors))
        showPill("compile-error", message: errors.first)
    }

    /// Runs after the event that answers the edit, so a pill that cannot be written changes no answer.
    func showPill(_ state: String, message: String?) {
        do {
            try Control.showState(context.paths, state, message: message)
        } catch {
            say("the pill does not show \(state): \(error)")
        }
    }

    func builtText(of path: String) -> String? {
        try? String(contentsOfFile: context.paths.builtCopy(of: path), encoding: .utf8)
    }

    func imports(in text: String) -> [Import] { SourceFile(text: text, fileName: "").imports }

    /// The sidecar goes first and the bundle is renamed into place whole, so the loader never sees half a file.
    func drop(bundle: String, generation: Int, file: String, digest: String, views: [String]) throws {
        let drop = context.paths.drop
        let info: [String: Any] = ["file": file, "digest": digest, "views": views]
        try writeAtomically(
            try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]),
            to: "\(drop)/gen-\(generation).json")
        let partial = "\(drop)/gen-\(generation).partial"
        try? FileManager.default.removeItem(atPath: partial)
        try FileManager.default.copyItem(atPath: bundle, toPath: partial)
        try FileManager.default.moveItem(atPath: partial, toPath: "\(drop)/gen-\(generation).bundle")
    }

    /// `wait` asks for a fresh rebuild when an edit cannot be loaded. It runs here, not in `wait`, so a `wait` that is
    /// stopped or runs out of time leaves no half-finished build, and several of them share one rebuild.
    func rebuildWhenAsked() {
        let current = stat(context.paths.events)
        if let searchedLog, searchedLog == current { return }
        searchedLog = current
        guard let ask = WaitDecision.openAsk(in: log.read()) else { return }
        freshRebuild(ask.reason ?? "stoke wait asked for it")
    }

    /// Rebuilds the app from the files on disk and relaunches it: after the reload limit, since Swift cannot unload
    /// code, and when `wait` asked for it.
    func freshRebuild(_ reason: String) {
        log.append(Event("building", reason: reason))
        let kept = context.paths.keptBuild
        let fresh: SessionState
        do {
            try kept.keep()
        } catch {
            log.append(Event("rebuild-failed", reason: "cannot keep a copy of the app's build: \(error)"))
            return
        }
        do {
            fresh = try HotBuild.build(context, device: state.device, appArguments: state.appArguments)
            // Before the copy goes: until state.json describes the new build, the copy says that the two may differ.
            try fresh.save(context.paths)
        } catch {
            do {
                try kept.restore()
            } catch let restoreError {
                // No edit can be compiled for the running app any more, so this watcher ends, as below.
                log.append(
                    Event("rebuild-failed", reason: "\(error)\nthe app's build was not put back: \(restoreError)"))
                say("the app's build was not put back, so this watcher ends: \(restoreError)")
                exit(1)
            }
            // The app still runs the build in `state`, so edits go on loading, and each load tries the rebuild again.
            log.append(Event("rebuild-failed", reason: "\(error)", errors: compileErrors(in: "\(error)")))
            return
        }
        do {
            try kept.discard()
            _ = try HotBuild.launch(context, state: fresh)
        } catch {
            // The new build took the old one's place on disk and no app runs it, so no edit can load until the next
            // start or relaunch. Once this watcher has ended, `wait` answers that instead of waiting for a load.
            log.append(Event("rebuild-failed", reason: "\(error)"))
            say("the fresh rebuild failed, so this watcher ends: \(error)")
            exit(1)
        }
        state = fresh
        replaced = [:]
        running = [:]
        blocked = [:]
        types = buildIndex()
        for source in sources {
            handled[source] = state.builtDigests[source]
        }
        catchUp()
    }
}
