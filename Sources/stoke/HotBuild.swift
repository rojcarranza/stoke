import Foundation
import StokeCore

/// Builds the app once with replacement turned on, installs it and launches it with the loader.
///
/// The project file is never edited: every hot setting goes on the xcodebuild command line, each one adding to the
/// app's own value through `$(inherited)`.
enum HotBuild {
    static func settings(_ context: Context) -> [String] {
        [
            // Xcode's debug-dylib layout moves app code out of the executable that bundles bind to.
            "ENABLE_DEBUG_DYLIB=NO",
            // Lets a replaced `some View` body return a different concrete type, which an added modifier does.
            "SWIFT_ENABLE_OPAQUE_TYPE_ERASURE=YES",
            // Off, so the module's compile command, which each generation reuses, carries no cache flags.
            "COMPILATION_CACHE_ENABLE_CACHING=NO",
            // One architecture, the simulator's: a project set to build every architecture in Debug would print a
            // compile command per architecture, and bundles built from the wrong one would fail to load.
            "ONLY_ACTIVE_ARCH=YES",
            "OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -enable-implicit-dynamic -Xfrontend -enable-private-imports",
            "OTHER_LDFLAGS=$(inherited) -Xlinker -export_dynamic",
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) \(context.settings.compileCondition)",
        ]
    }

    static func xcodebuildArguments(_ context: Context, device: String) -> [String] {
        let settings = context.settings
        var arguments = ["build"]
        if let workspace = settings.workspace {
            arguments += ["-workspace", "\(context.settingsFolder)/\(workspace)"]
        } else if let project = settings.project {
            arguments += ["-project", "\(context.settingsFolder)/\(project)"]
        }
        arguments += [
            "-scheme", settings.scheme, "-configuration", settings.configuration ?? "Debug",
            "-destination", "platform=iOS Simulator,id=\(device)", "-derivedDataPath", context.paths.derivedData,
        ]
        return arguments + Self.settings(context)
    }

    /// Builds, then records what was built: the compile command, each source as compiled, and the source id that the
    /// app reports in its `ready` event.
    static func build(_ context: Context, device: String, appArguments: [String]) throws -> SessionState {
        let paths = context.paths
        try paths.create()
        var attempt = 0
        while true {
            attempt += 1
            let started = now()
            say("building \(context.settings.scheme) for the hot session")
            let result = try Shell.run(
                "/usr/bin/xcodebuild", xcodebuildArguments(context, device: device), logPath: paths.buildLog)
            guard result.status == 0 else {
                let log = (try? String(contentsOfFile: paths.buildLog, encoding: .utf8)) ?? ""
                let errors = compilerErrors(in: log)
                throw StokeError(
                    "the hot build failed; the log is \(paths.buildLog)\n" + errors.prefix(20).joined(separator: "\n"))
            }
            guard let compile = try compileCommand(context) else {
                // The module was up to date and no earlier command was kept: build it again from scratch once.
                guard attempt == 1 else { throw StokeError("the hot build did not compile \(context.settings.module)") }
                try? FileManager.default.removeItem(atPath: "\(paths.derivedData)/Build/Intermediates.noindex")
                continue
            }
            // A file saved while the build ran may have been compiled in either version, so its copy would not be
            // what the app runs. Build again until no source changed after the build started. Each file is read
            // before that check, so a save between the check and the copy cannot pass for the text the build compiled.
            var compiled: [String: Data] = [:]
            for source in compile.sources where source.hasSuffix(".swift") {
                compiled[source] = FileManager.default.contents(atPath: source)
            }
            let changed = sourcesChanged(compile.sources, since: started, outside: paths.derivedData)
            if !changed.isEmpty {
                guard attempt < 4 else { throw StokeError("sources keep changing during the hot build: \(changed)") }
                say("\(changed.count) file(s) changed during the build; building again")
                continue
            }
            return try record(
                context, compile: compile, compiled: compiled, device: device, appArguments: appArguments)
        }
    }

    /// The module's compile command from this build's log, or the one kept from the last build that compiled it.
    private static func compileCommand(_ context: Context) throws -> CompileCommand? {
        let paths = context.paths
        let log = (try? String(contentsOfFile: paths.buildLog, encoding: .utf8)) ?? ""
        if let found = try CompileCommand.find(module: context.settings.module, in: log) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try writeAtomically(
                try encoder.encode(KeptCompile(stoke: stokeVersion, command: found)), to: paths.compileCommand)
            return found
        }
        guard let data = FileManager.default.contents(atPath: paths.compileCommand),
            let kept = try? JSONDecoder().decode(KeptCompile.self, from: data), kept.stoke == stokeVersion
        else { return nil }
        return kept.command
    }

    /// A kept command names the stoke version that read it, because another version may read the driver line
    /// differently; a command kept by another version is not used.
    private struct KeptCompile: Codable {
        var stoke: String
        var command: CompileCommand
    }

    /// - Parameter compiled: each Swift source's text as the build compiled it.
    private static func record(
        _ context: Context, compile: CompileCommand, compiled: [String: Data], device: String, appArguments: [String]
    ) throws -> SessionState {
        let paths = context.paths
        let products =
            "\(paths.derivedData)/Build/Products/\(context.settings.configuration ?? "Debug")-iphonesimulator"
        let (appPath, executable) = try findApp(in: products, bundleId: context.settings.bundleId)

        try? FileManager.default.removeItem(atPath: paths.built)
        try FileManager.default.createDirectory(atPath: paths.built, withIntermediateDirectories: true)
        var digests: [String: String] = [:]
        for (source, data) in compiled {
            try data.write(to: URL(fileURLWithPath: paths.builtCopy(of: source)))
            digests[source] = sha256Hex(data)
        }
        let id = sourceID(digests: digests)
        // The loader reads this file from the installed app and reports it, so `wait` can tell an older build.
        try Data((id + "\n").utf8).write(to: URL(fileURLWithPath: "\(appPath)/stoke-source-id"))
        return SessionState(
            settingsPath: context.settingsPath, device: device, appArguments: appArguments, sourceId: id,
            builtDigests: digests, compile: compile, appPath: appPath, executablePath: "\(appPath)/\(executable)",
            loaderPath: try compileLoader(context, sdk: compile.sdk), generation: 0)
    }

    private static func findApp(in products: String, bundleId: String) throws -> (String, String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: products)) ?? []
        for name in names where name.hasSuffix(".app") {
            let app = "\(products)/\(name)"
            guard let info = NSDictionary(contentsOfFile: "\(app)/Info.plist"),
                info["CFBundleIdentifier"] as? String == bundleId,
                let executable = info["CFBundleExecutable"] as? String
            else { continue }
            return (app, executable)
        }
        throw StokeError("the hot build made no app with bundle id \(bundleId) in \(products)")
    }

    /// Compiles the loader for the simulator from the source inside this binary, once per loader version and SDK.
    static func compileLoader(_ context: Context, sdk: String) throws -> String {
        let sources = [
            ("StokeLoader.m", Data(PackageResources.StokeLoader_m)),
            ("StokeTree.m", Data(PackageResources.StokeTree_m)),
        ]
        let key = sha256Hex(sources.reduce(Data(sdk.utf8)) { $0 + $1.1 }).prefix(16)
        let output = "\(context.paths.loader)/StokeLoader-\(key).dylib"
        if FileManager.default.fileExists(atPath: output) { return output }
        var paths: [String] = []
        for (name, source) in sources {
            paths.append("\(context.paths.loader)/\(name)")
            try source.write(to: URL(fileURLWithPath: paths[paths.count - 1]))
        }
        let result = try Shell.xcrun(
            [
                "clang", "-dynamiclib", "-target", "arm64-apple-ios17.0-simulator", "-isysroot", sdk, "-fobjc-arc",
                "-Wall", "-framework", "Foundation", "-framework", "UIKit", "-framework", "QuartzCore", "-framework",
                "CoreGraphics", "-o", output,
            ] + paths)
        guard result.status == 0 else { throw StokeError("the loader did not compile:\n\(result.output)") }
        return output
    }

    /// Installs the hot build and launches it with the loader inserted, then waits for the loader's `ready`.
    static func launch(_ context: Context, state: SessionState) throws -> Event {
        let paths = context.paths
        _ = try Shell.xcrun(["simctl", "bootstatus", state.device, "-b"])
        // A relaunched loader must never load a bundle linked against an earlier executable.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: paths.drop)) ?? [] {
            try FileManager.default.removeItem(atPath: "\(paths.drop)/\(name)")
        }
        try Control.reset(paths)
        let install = try Shell.xcrun(["simctl", "install", state.device, state.appPath])
        guard install.status == 0 else { throw StokeError("simctl install failed:\n\(install.output)") }
        let before = context.log.read().count
        let launched = try Shell.xcrun(
            ["simctl", "launch", "--terminate-running-process", state.device, context.settings.bundleId]
                + state.appArguments,
            environment: [
                "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES": state.loaderPath,
                "SIMCTL_CHILD_STOKE_SESSION": paths.session,
                "SIMCTL_CHILD_STOKE_REDRAW_NOTIFICATION": context.settings.redrawNotification,
            ])
        guard launched.status == 0 else { throw StokeError("simctl launch failed:\n\(launched.output)") }
        let launchedAt = now()
        // simctl prints `<bundle id>: <pid>`.
        let label = "\(context.settings.bundleId): "
        let pid = launched.output.split(separator: "\n").last { $0.hasPrefix(label) }
            .flatMap { Int($0.dropFirst(label.count)) }
        func runs() -> Bool { pid.map { appRuns(pid: $0, startedBy: launchedAt) } ?? true }
        guard
            let ready = context.waitForEvent(
                "ready", after: before, timeout: 60, matches: { $0.sourceId == state.sourceId }, writerRuns: runs)
        else {
            guard runs() else {
                throw StokeError("the app ended at launch (pid \(pid ?? 0)), before the loader reported ready")
            }
            throw StokeError(
                "the app launched but the loader never reported ready; is the app's scene active? See \(paths.events)")
        }
        return ready
    }
}

/// Progress lines go to standard error, so standard output holds only each command's answer.
func say(_ line: String) {
    FileHandle.standardError.write(Data("stoke: \(line)\n".utf8))
}
