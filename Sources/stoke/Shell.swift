import Foundation
import StokeCore

struct CommandResult {
    let status: Int32
    let output: String
}

enum Shell {
    /// Runs a program to its end and returns its exit status with standard output and standard error together.
    /// With `logPath`, the output goes to that file instead, which keeps a long build's output out of memory.
    @discardableResult
    static func run(
        _ program: String, _ arguments: [String], environment: [String: String]? = nil, logPath: String? = nil
    ) throws -> CommandResult {
        if let logPath {
            let process = try start(program, arguments, environment: environment, logPath: logPath)
            process.waitUntilExit()
            return CommandResult(status: process.terminationStatus, output: "")
        }
        let process = prepared(program, arguments, environment)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Read before waiting: a child that fills the pipe would otherwise block forever.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Starts a program and returns while it runs. Its output goes to the file at `logPath`, because a pipe that nobody
    /// reads yet would stop the program once it is full.
    static func start(
        _ program: String, _ arguments: [String], environment: [String: String]? = nil, logPath: String
    ) throws -> Process {
        FileManager.default.createFile(atPath: logPath, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: logPath) else {
            throw StokeError("cannot write \(logPath)")
        }
        defer { try? handle.close() }
        let process = prepared(program, arguments, environment)
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        return process
    }

    private static func prepared(
        _ program: String, _ arguments: [String], _ environment: [String: String]?
    ) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        process.standardInput = FileHandle.nullDevice
        return process
    }

    static func xcrun(_ arguments: [String], environment: [String: String]? = nil) throws -> CommandResult {
        try run("/usr/bin/xcrun", arguments, environment: environment)
    }

    /// Starts a program that outlives this one, in a session of its own so a Ctrl-C in the caller's terminal does
    /// not reach it, with its output appended to `logPath`.
    static func spawnDetached(_ program: String, _ arguments: [String], logPath: String) throws {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, 1, logPath, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        posix_spawn_file_actions_adddup2(&fileActions, 1, 2)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        let argv = ([program] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, program, &fileActions, &attributes, argv, environ)
        guard status == 0 else { throw StokeError("cannot start \(program): \(String(cString: strerror(status)))") }
    }
}

/// The path of this executable, which `start` runs again as the watcher.
func currentExecutable() -> String {
    var size = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
    let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
}

func sleepSeconds(_ seconds: Double) {
    usleep(useconds_t(seconds * 1_000_000))
}

func now() -> Double {
    Date().timeIntervalSince1970
}

func fileDigest(_ path: String) -> String? {
    FileManager.default.contents(atPath: path).map(sha256Hex)
}

func writeAtomically(_ data: Data, to path: String) throws {
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
}
