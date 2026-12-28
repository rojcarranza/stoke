import Foundation
import StokeCore

/// The release this binary is; `scripts/release.sh` refuses a tag that differs.
let stokeVersion = "0.2.1"

let usage = """
    usage: stoke <command> [--settings <file>]

      start [--device <udid>] [-- <app arguments>]
                          hot build, install, launch with the loader, watch; returns once the app is ready
      relaunch            launch the same build again: no loaded edits, generation 0
      wait <file.swift> [--check] [--no-rebuild] [--timeout <seconds>]
                          wait for the answer to the file's current version:
                          0 reloaded or rebuilt, 1 compile error, 2 rebuild needed, 3 stale, app ended or no answer
                          in time; an edit that cannot be reloaded, or a new file, rebuilds and relaunches the app;
                          with --check, a 0 also prints one JSON line per layout fault on the screen;
                          with --no-rebuild, such an edit or file answers 2 at once
      wait --event <name> [--timeout <seconds>]
                          wait for the next event of that name in events.jsonl
      tree                print the screen's accessibility elements, one line each
      shot [<file.png>]   save a screenshot without the status pill; prints its path
      stop                stop the watcher and the app
      totals              add up this working copy's starts and wait answers, kept across sessions:
                          starts and their seconds, reloads and their median, exit 1, 2 and 3 counts
      --version           print the version

    Settings come from --settings, STOKE_SETTINGS, or the nearest .stoke.json above the working folder.
    The simulator is --device, STOKE_DEVICE, or the one booted iPhone simulator.
    """

struct Arguments {
    var command = ""
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []
    var appArguments: [String] = []

    init(_ words: [String]) throws {
        var index = 0
        let valued: Set<String> = ["--settings", "--device", "--timeout", "--event"]
        while index < words.count {
            let word = words[index]
            if word == "--" {
                appArguments = Array(words[(index + 1)...])
                break
            }
            if valued.contains(word) {
                guard index + 1 < words.count else { throw StokeError("\(word) needs a value") }
                options[word] = words[index + 1]
                index += 2
                continue
            }
            if word.hasPrefix("--") {
                flags.insert(word)
            } else if command.isEmpty {
                command = word
            } else {
                positional.append(word)
            }
            index += 1
        }
    }

    var timeout: Double { options["--timeout"].flatMap(Double.init) ?? 120 }
}

func runCommand(_ arguments: Arguments) throws -> Int32 {
    if arguments.flags.contains("--version") {
        print(stokeVersion)
        return 0
    }
    switch arguments.command {
    case "", "help":
        print(usage)
        return arguments.command.isEmpty ? 1 : 0
    case "start":
        let context = try Context(settingsOption: arguments.options["--settings"])
        return try Commands.start(
            context, device: arguments.options["--device"], appArguments: arguments.appArguments)
    case "relaunch":
        return try Commands.relaunch(try Context(settingsOption: arguments.options["--settings"]))
    case "wait":
        let context = try Context(settingsOption: arguments.options["--settings"])
        if let name = arguments.options["--event"] {
            return Commands.waitForEvent(context, name: name, timeout: arguments.timeout)
        }
        guard let file = arguments.positional.first else { throw StokeError("wait needs a file or --event <name>") }
        return try Commands.wait(
            context, file: file, timeout: arguments.timeout, check: arguments.flags.contains("--check"),
            rebuild: !arguments.flags.contains("--no-rebuild"))
    case "tree":
        return try Commands.tree(try Context(settingsOption: arguments.options["--settings"]))
    case "shot":
        return try Commands.shot(
            try Context(settingsOption: arguments.options["--settings"]), output: arguments.positional.first)
    case "stop":
        return try Commands.stop(try Context(settingsOption: arguments.options["--settings"]))
    case "totals":
        return Commands.totals(try Context(settingsOption: arguments.options["--settings"]))
    case "watch-session":
        let context = try Context(settingsOption: arguments.options["--settings"])
        try WatcherLock.acquire(context.paths.watcherLock)
        Watcher(context: context, state: try SessionState.load(context.paths))
            .run(fromDisk: arguments.flags.contains("--from-disk"))
    default:
        throw StokeError("unknown command \(arguments.command)\n\(usage)")
    }
}

// Standard output carries answers line by line to whoever waits on them.
setvbuf(stdout, nil, _IOLBF, 0)
do {
    let arguments = try Arguments(Array(CommandLine.arguments.dropFirst()))
    exit(try runCommand(arguments))
} catch {
    FileHandle.standardError.write(Data("stoke: \(error)\n".utf8))
    // `wait` keeps its documented codes: a session it cannot read is an answer it cannot give in time.
    exit(CommandLine.arguments.dropFirst().first == "wait" ? 3 : 1)
}
