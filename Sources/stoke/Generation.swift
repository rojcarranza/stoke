import Foundation
import StokeCore

/// Compiles one generation's replacement file and links it as a bundle the loader can open.
struct GenerationBuilder {
    let context: Context
    let state: SessionState

    enum Outcome {
        case linked(bundle: String)
        case compileError(errors: [String], output: String)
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

    func build(generation: Int, source: String) throws -> Outcome {
        let folder = context.paths.generations
        let base = "\(folder)/gen-\(generation)"
        try Data(source.utf8).write(to: URL(fileURLWithPath: "\(base).swift"))
        let moduleName = "Stoke_\(context.settings.module)_gen\(generation)"
        let compiled = try Shell.run(
            compile.swiftc, compileArguments(source: "\(base).swift", object: "\(base).o", moduleName: moduleName))
        guard compiled.status == 0 else {
            let errors = compilerErrors(in: compiled.output)
            return .compileError(errors: errors.isEmpty ? [compiled.output] : errors, output: compiled.output)
        }
        let linked = try Shell.xcrun(linkArguments(object: "\(base).o", bundle: "\(base).bundle"))
        guard linked.status == 0 else {
            return .linkError(
                linked.output.split(separator: "\n").filter { !$0.contains("warning:") }.joined(separator: " "))
        }
        return .linked(bundle: "\(base).bundle")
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
            imports.formUnion(SourceFile(text: text, fileName: source).imports)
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
