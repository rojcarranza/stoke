import Foundation

/// `.stoke.json` in the app repository. The CLI reads the app's facts; `stoke` and `checksum` are for the app's
/// launcher script, which fetches that exact release and refuses a binary with another SHA-256.
public struct Settings: Codable, Equatable, Sendable {
    public var stoke: String?
    public var checksum: String?
    public var scheme: String
    public var bundleId: String
    public var module: String
    public var compileCondition: String
    public var redrawNotification: String
    /// The Xcode project or workspace, relative to the settings file. Without either, xcodebuild finds the one in the
    /// settings file's folder.
    public var project: String?
    public var workspace: String?
    public var configuration: String?

    public static let fileName = ".stoke.json"

    public static func load(path: String) throws -> Settings {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw StokeError("cannot read \(path)")
        }
        let settings: Settings
        do {
            settings = try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            throw StokeError("\(path) is not valid settings: \(error)")
        }
        // Without a name the loader cannot ask the app to take its screen down, and would load each edit with it up.
        guard !settings.redrawNotification.isEmpty else {
            throw StokeError("\(path) names no redrawNotification: give the name that the app's hook observes")
        }
        return settings
    }

    /// The settings file named by `--settings` or STOKE_SETTINGS, else the nearest `.stoke.json` above the folder.
    public static func locate(explicit: String?, from folder: String) throws -> String {
        if let explicit = explicit ?? ProcessInfo.processInfo.environment["STOKE_SETTINGS"] {
            let url = URL(fileURLWithPath: explicit, relativeTo: URL(fileURLWithPath: folder, isDirectory: true))
            return url.standardizedFileURL.resolvingSymlinksInPath().path
        }
        var url = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        while true {
            let candidate = url.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate.path }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path {
                throw StokeError("no \(fileName) in \(folder) or above: add one, or pass --settings <file>")
            }
            url = parent
        }
    }
}

public struct StokeError: Error, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}
