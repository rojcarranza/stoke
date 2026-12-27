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

    /// The command that compiles every file of the app, as the hot build did, and keeps nothing.
    ///
    /// The compiler reads the files from the overlay, but `swiftc` itself stops at an input that is no longer on disk.
    /// Such a file is passed on to the compiler, which compiles it all the same.
    func wholeAppArguments(overlay: String) -> [String] {
        let files = compile.sources.filter { $0.hasSuffix(".swift") }
        return compile.arguments + [
            "-emit-sil", "-whole-module-optimization", "-module-name", context.settings.module, "-module-cache-path",
            context.paths.moduleCache, "-vfsoverlay", overlay, "-o", "/dev/null",
        ] + files.flatMap { FileManager.default.fileExists(atPath: $0) ? [$0] : ["-Xfrontend", $0] }
    }

    /// Begins to compile the app with `edited`, the text of each file that is not as built. The overlay puts every
    /// text at the file's own path, so an error names that path, and a file on disk that the app does not run, such as
    /// one with an unfinished edit, changes nothing.
    private func startWholeApp(edited: [String: String], base: String) throws -> Process {
        var roots: [[String: String]] = []
        for (index, source) in compile.sources.enumerated() where source.hasSuffix(".swift") {
            var contents = context.paths.builtCopy(of: source)
            if let text = edited[source] {
                contents = "\(base)-app-\(index).swift"
                try Data(text.utf8).write(to: URL(fileURLWithPath: contents))
            }
            roots.append(["type": "file", "name": source, "external-contents": contents])
        }
        let overlay: [String: Any] = ["version": 0, "use-external-names": false, "roots": roots]
        try JSONSerialization.data(withJSONObject: overlay).write(to: URL(fileURLWithPath: "\(base)-overlay.json"))
        return try Shell.start(
            compile.swiftc, wholeAppArguments(overlay: "\(base)-overlay.json"), logPath: "\(base)-app.log")
    }

    /// - Parameter wholeApp: the text of each file that is not as built, when one of them has an import that the build
    ///   lacks. Such an import counts for the code of every file, and the replacement is compiled without the others'
    ///   imports and without the code that stays as built. So then the whole app has to compile too.
    func build(generation: Int, source: String, wholeApp: [String: String]?) throws -> Outcome {
        let folder = context.paths.generations
        let base = "\(folder)/gen-\(generation)"
        try Data(source.utf8).write(to: URL(fileURLWithPath: "\(base).swift"))
        let whole = try wholeApp.map { try startWholeApp(edited: $0, base: base) }
        let moduleName = "Stoke_\(context.settings.module)_gen\(generation)"
        let compiled = try Shell.run(
            compile.swiftc, compileArguments(source: "\(base).swift", object: "\(base).o", moduleName: moduleName))
        if let whole {
            whole.waitUntilExit()
            if whole.terminationStatus != 0 {
                return compileError(try String(contentsOfFile: "\(base)-app.log", encoding: .utf8))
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
