import Foundation

/// How the hot build compiled the app module, taken from the `builtin-SwiftDriver -- swiftc ...` line that xcodebuild
/// prints for it. Each generation compiles with the same flags, so its code sees the same conditions, language mode,
/// features and search paths as the app it replaces.
///
/// The settings xcodebuild reports (`-showBuildSettings`) do not give the final command: Xcode adds flags of its own,
/// such as the default actor isolation and the upcoming features an Xcode setting turns on.
public struct CompileCommand: Codable, Equatable, Sendable {
    public var swiftc: String
    /// The driver's flags without its inputs, outputs and build orchestration.
    public var arguments: [String]
    public var target: String
    public var sdk: String
    /// The Swift files the module compiled, as absolute paths.
    public var sources: [String]
    /// The folder holding the app's .swiftmodule, which the replacement imports.
    public var moduleFolder: String
    public var frameworkPaths: [String]

    /// Reads the build output for the driver line of `module`. Nil when the build did not compile it.
    public static func find(module: String, in buildOutput: String) throws -> CompileCommand? {
        for line in buildOutput.split(separator: "\n") {
            guard let range = line.range(of: "builtin-SwiftDriver -- ") else { continue }
            let words = shellWords(String(line[range.upperBound...]))
            guard let index = words.firstIndex(of: "-module-name"), index + 1 < words.count, words[index + 1] == module
            else { continue }
            return try CompileCommand(words: words)
        }
        return nil
    }

    init(words: [String]) throws {
        guard let swiftc = words.first else { throw StokeError("empty compile command") }
        self.swiftc = swiftc
        var kept: [String] = []
        var target: String?
        var sdk: String?
        var fileList: String?
        var modulePath: String?
        var workingDirectory: String?
        var frameworkPaths: [String] = []
        var index = 1
        while index < words.count {
            let word = words[index]
            let value = index + 1 < words.count ? words[index + 1] : nil
            if let skip = Self.dropped[word] {
                if word == "-emit-module-path" { modulePath = value }
                // A dropped flag passed through to the frontend takes its pass-through flag with it.
                if kept.last == "-Xfrontend" { kept.removeLast() }
                index += 1 + skip
                continue
            }
            if word.hasPrefix("-j"), Int(word.dropFirst(2)) != nil {
                index += 1
                continue
            }
            if word.hasPrefix("@") {
                fileList = String(word.dropFirst())
                index += 1
                continue
            }
            if word == "-cas-path" || word.hasPrefix("-cache-") {
                throw StokeError("the hot build used the compilation cache, which stoke turns off: \(word)")
            }
            switch word {
            case "-target": target = value
            case "-sdk": sdk = value
            case "-working-directory": workingDirectory = value
            case "-F": if let value { frameworkPaths.append(value) }
            default: break
            }
            kept.append(word)
            index += 1
        }
        guard let target, let sdk, let fileList, let modulePath else {
            throw StokeError("the compile command lacks -target, -sdk, a file list or -emit-module-path")
        }
        let base = URL(fileURLWithPath: workingDirectory ?? FileManager.default.currentDirectoryPath, isDirectory: true)
        func absolute(_ path: String) -> String {
            URL(fileURLWithPath: path, relativeTo: base).standardizedFileURL.path
        }
        guard let list = try? String(contentsOfFile: absolute(fileList), encoding: .utf8) else {
            throw StokeError("cannot read the compiled file list \(fileList)")
        }
        self.arguments = kept
        self.target = target
        self.sdk = sdk
        // The driver writes each path shell-escaped, as `Application\ Support`.
        self.sources = list.split(separator: "\n").map { absolute(shellWords(String($0)).joined(separator: " ")) }
        self.moduleFolder = (absolute(modulePath) as NSString).deletingLastPathComponent
        self.frameworkPaths = frameworkPaths.map(absolute)
    }

    /// Flags about what the driver builds and where, never about how code compiles, with the number of values each
    /// takes. Every other flag is kept, so an app's own flags reach the replacement unchanged.
    static let dropped: [String: Int] = [
        "-module-name": 1, "-c": 0, "-j": 0, "-enable-batch-mode": 0, "-incremental": 0, "-output-file-map": 1,
        "-save-temps": 0, "-explicit-module-build": 0, "-module-cache-path": 1, "-clang-scanner-module-cache-path": 1,
        "-sdk-module-cache-path": 1, "-emit-dependencies": 0, "-emit-module": 0, "-emit-module-path": 1,
        "-serialize-diagnostics": 0, "-dependency-scan-serialize-diagnostics-path": 1,
        "-validate-clang-modules-once": 0,
        "-clang-build-session-file": 1, "-emit-const-values": 0, "-const-gather-protocols-list": 1,
        "-emit-objc-header": 0, "-emit-objc-header-path": 1, "-experimental-emit-module-separately": 0,
        "-disable-cmo": 0, "-emit-localized-strings": 0, "-emit-localized-strings-path": 1, "-index-store-path": 1,
        "-emit-module-interface": 0, "-emit-module-interface-path": 1, "-emit-private-module-interface-path": 1,
        "-emit-abi-descriptor-path": 1, "-emit-api-descriptor-path": 1, "-emit-tbd": 0, "-emit-tbd-path": 1,
        "-whole-module-optimization": 0, "-wmo": 0, "-no-whole-module-optimization": 0, "-num-threads": 1,
        "-warnings-as-errors": 0, "-parseable-output": 0, "-use-frontend-parseable-output": 0,
        "-emit-symbol-graph": 0, "-emit-symbol-graph-dir": 1, "-pch-output-dir": 1,
    ]
}

/// Splits a command line as a shell would: spaces separate words, a backslash keeps the next character, and single
/// or double quotes keep what they enclose.
public func shellWords(_ line: String) -> [String] {
    var words: [String] = []
    var current = ""
    var inWord = false
    var quote: Character?
    var escaped = false
    for character in line {
        if escaped {
            current.append(character)
            escaped = false
            inWord = true
        } else if character == "\\" && quote != "'" {
            escaped = true
            inWord = true
        } else if let open = quote {
            if character == open { quote = nil } else { current.append(character) }
        } else if character == "\"" || character == "'" {
            quote = character
            inWord = true
        } else if character == " " || character == "\t" {
            if inWord { words.append(current) }
            current = ""
            inWord = false
        } else {
            current.append(character)
            inWord = true
        }
    }
    if inWord { words.append(current) }
    return words
}
