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

    /// A file of the app with the text of the save that is being answered.
    struct EditedFile {
        let path: String
        let text: String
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

    /// The command that compiles one whole file of the app, as the hot build did, and keeps nothing.
    ///
    /// `swiftc` gets that file as its only input, so it compiles no other. It reads what the others declare, and takes
    /// them from the overlay, so an unfinished edit in one of them does not count against this file. They are passed
    /// on to the compiler itself, since `swiftc` stops at an input that is no longer on disk.
    func wholeFileArguments(path: String, overlay: String) -> [String] {
        let others = compile.sources.filter { $0.hasSuffix(".swift") && $0 != path }
        return compile.arguments + [
            "-emit-sil", "-module-name", context.settings.module, "-module-cache-path", context.paths.moduleCache,
            "-vfsoverlay", overlay, path, "-o", "/dev/null",
        ] + others.flatMap { ["-Xfrontend", $0] }
    }

    /// Begins to compile the whole edited file, with every other file as built. The overlay puts both texts at the
    /// files' own paths, so an error names the file that was edited, and a later save cannot change what is compiled.
    private func startWholeFile(_ file: EditedFile, base: String) throws -> Process {
        let text = "\(base)-whole.swift"
        try Data(file.text.utf8).write(to: URL(fileURLWithPath: text))
        let roots = compile.sources.filter { $0.hasSuffix(".swift") }.map { source in
            [
                "type": "file", "name": source,
                "external-contents": source == file.path ? text : context.paths.builtCopy(of: source),
            ]
        }
        let overlay: [String: Any] = ["version": 0, "use-external-names": false, "roots": roots]
        try JSONSerialization.data(withJSONObject: overlay).write(to: URL(fileURLWithPath: "\(base)-overlay.json"))
        return try Shell.start(
            compile.swiftc, wholeFileArguments(path: file.path, overlay: "\(base)-overlay.json"),
            logPath: "\(base)-whole.log")
    }

    /// - Parameter wholeFile: the edited file, when its imports are not those of the build. An import can break code
    ///   that the edit left alone, which is not in the replacement, so then the whole file has to compile too.
    func build(generation: Int, source: String, wholeFile: EditedFile?) throws -> Outcome {
        let folder = context.paths.generations
        let base = "\(folder)/gen-\(generation)"
        try Data(source.utf8).write(to: URL(fileURLWithPath: "\(base).swift"))
        let whole = try wholeFile.map { try startWholeFile($0, base: base) }
        let moduleName = "Stoke_\(context.settings.module)_gen\(generation)"
        let compiled = try Shell.run(
            compile.swiftc, compileArguments(source: "\(base).swift", object: "\(base).o", moduleName: moduleName))
        if let whole {
            whole.waitUntilExit()
            if whole.terminationStatus != 0 {
                return compileError(try String(contentsOfFile: "\(base)-whole.log", encoding: .utf8))
            }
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
