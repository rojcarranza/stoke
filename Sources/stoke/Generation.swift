import Foundation
import StokeCore

/// Compiles one generation's replacement file and links it as a bundle the loader can open.
struct GenerationBuilder {
    let context: Context
    let state: SessionState

    enum Outcome {
        case linked(bundle: String)
        case compileError([String])
        case linkError(String)
    }

    /// What to compile beside the replacement, which leaves out the code that stays as built.
    struct AppCheck {
        let path: String
        /// The text of each file that is not as built, once the edit loads.
        let edited: [String: String]
        /// Whether to check every file, and not only the edited one.
        let everyFile: Bool
    }

    var compile: CompileCommand { state.compile }

    /// `swiftc` with the app module's own flags, so the replacement sees the same conditions, language mode and
    /// features as the code it replaces. Each generation is a module of its own name, so the symbols of two
    /// generations never collide.
    func compileArguments(source: String, object: String, moduleName: String) -> [String] {
        compile.arguments + [
            "-emit-object", "-parse-as-library", "-module-name", moduleName, "-I", compile.moduleFolder,
            "-module-cache-path", context.paths.moduleCache, source, "-o", object,
        ]
    }

    /// The commands that check the app with an edit, as the hot build compiled it, and keep nothing.
    ///
    /// `swiftc` compiles each file it is given, so for the edited file alone the others go to the compiler itself,
    /// which reads what they declare. Every file gets a type check only, since that alone runs on all cores: a full
    /// compile that writes nothing is a single process, four times slower on 200 files.
    func checkArguments(_ check: AppCheck, overlay: String) -> [[String]] {
        let files = compile.sources.filter { $0.hasSuffix(".swift") }
        let common =
            compile.arguments + [
                "-module-name", context.settings.module, "-module-cache-path", context.paths.moduleCache, "-vfsoverlay",
                overlay,
            ]
        let cores = String(ProcessInfo.processInfo.activeProcessorCount)
        let editedFile =
            ["-emit-sil", check.path, "-o", "/dev/null"]
            + files.filter { $0 != check.path }.flatMap { ["-Xfrontend", $0] }
        let everyFile = ["-typecheck", "-enable-batch-mode", "-j", cores] + files
        return (check.everyFile ? [everyFile, editedFile] : [editedFile]).map { common + $0 }
    }

    /// Begins those commands, each with its log. The overlay puts every text at the file's own path, so an error names
    /// that path, and a file on disk that the app does not run, such as one with an unfinished edit or one that is
    /// gone, changes nothing.
    private func start(_ check: AppCheck, base: String) throws -> [(process: Process, log: String)] {
        var roots: [[String: String]] = []
        for (index, source) in compile.sources.enumerated() where source.hasSuffix(".swift") {
            var contents = context.paths.builtCopy(of: source)
            if let text = check.edited[source] {
                contents = "\(base)-app-\(index).swift"
                try Data(text.utf8).write(to: URL(fileURLWithPath: contents))
            }
            roots.append(["type": "file", "name": source, "external-contents": contents])
        }
        let overlay: [String: Any] = ["version": 0, "use-external-names": false, "roots": roots]
        try JSONSerialization.data(withJSONObject: overlay).write(to: URL(fileURLWithPath: "\(base)-overlay.json"))
        return try checkArguments(check, overlay: "\(base)-overlay.json").enumerated().map { index, arguments in
            let log = "\(base)-app-\(index).log"
            return (try Shell.start(compile.swiftc, arguments, logPath: log), log)
        }
    }

    /// - Parameter check: needed when a file has an import that the build lacks. Such an import counts for the code of
    ///   every file, and the replacement is compiled without the other files' imports.
    func build(generation: Int, source: String, check: AppCheck?) throws -> Outcome {
        let folder = context.paths.generations
        let base = "\(folder)/gen-\(generation)"
        try Data(source.utf8).write(to: URL(fileURLWithPath: "\(base).swift"))
        let checks = try check.map { try start($0, base: base) } ?? []
        let moduleName = "Stoke_\(context.settings.module)_gen\(generation)"
        let compiled = try Shell.run(
            compile.swiftc, compileArguments(source: "\(base).swift", object: "\(base).o", moduleName: moduleName))
        checks.forEach { $0.process.waitUntilExit() }
        if let failed = checks.first(where: { $0.process.terminationStatus != 0 }) {
            return compileError(try String(contentsOfFile: failed.log, encoding: .utf8))
        }
        guard compiled.status == 0 else { return compileError(compiled.output) }
        let linked = try Shell.xcrun(linkArguments(object: "\(base).o", bundle: "\(base).bundle"))
        guard linked.status == 0 else {
            return .linkError(
                linked.output.split(separator: "\n").filter { !$0.contains("warning:") }.joined(separator: " "))
        }
        return .linked(bundle: "\(base).bundle")
    }

    private func compileError(_ output: String) -> Outcome {
        let errors = compilerErrors(in: output)
        return .compileError(errors.isEmpty ? [output] : errors)
    }

    /// `-bundle_loader` binds the bundle to the app's executable, whose symbols the hot build exports.
    /// `-undefined dynamic_lookup` leaves a symbol the executable lacks for dlopen to find, so a bundle that cannot
    /// load fails there, with the load error, instead of at link time with a link error that names nothing useful.
    func linkArguments(object: String, bundle: String) -> [String] {
        let toolchain = ((compile.swiftc as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        var arguments = [
            "clang", "-bundle", "-target", compile.target, "-isysroot", compile.sdk, "-bundle_loader",
            state.executablePath, "-undefined", "dynamic_lookup", "-Wl,-w",
            "-L", "\(toolchain)/lib/swift/iphonesimulator", "-L", "\(compile.sdk)/usr/lib/swift",
        ]
        for path in compile.frameworkPaths { arguments += ["-F", path] }
        return arguments + [object, "-o", bundle]
    }

    /// Compiles a file that imports what the app's sources import, so the first edit after `start` finds the module
    /// cache warm instead of building it.
    func warmUp() throws -> Process {
        var imports: Set<String> = []
        for source in compile.sources where source.hasSuffix(".swift") {
            guard let text = try? String(contentsOfFile: source, encoding: .utf8) else { continue }
            imports.formUnion(SourceFile(text: text, fileName: source).imports.map(\.text))
        }
        let first = compile.sources.first { $0.hasSuffix(".swift") } ?? ""
        var lines = [
            "@_private(sourceFile: \"\((first as NSString).lastPathComponent)\") import \(context.settings.module)"
        ]
        lines += imports.filter { $0 != "import \(context.settings.module)" }.sorted()
        let folder = context.paths.generations
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: "\(folder)/warm-up.swift"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: compile.swiftc)
        process.arguments = compileArguments(
            source: "\(folder)/warm-up.swift", object: "\(folder)/warm-up.o", moduleName: "Stoke_warm_up")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }
}
