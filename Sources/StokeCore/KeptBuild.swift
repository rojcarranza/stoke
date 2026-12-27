import Foundation

/// A copy of what edits are compiled and linked against, kept while a build writes to the originals.
///
/// Xcode replaces the app's Swift module and executable before a build's last steps, so a build that fails late leaves
/// files of an app that no session describes. Putting the copy back makes them the session's again.
///
/// The copy also says that the originals cannot be trusted: it exists from before the build's first write until the
/// originals are one whole build again, whichever step stoke ends at. `docs/proofs/KeptBuild.lean` states the rule.
public struct KeptBuild {
    /// Where the copy is kept, on the originals' volume.
    let folder: String
    /// The files and folders to keep, each with a name of its own.
    let originals: [String]
    /// Runs before each change to the disk, so a test can stop at every one.
    var beforeStep: () throws -> Void = {}

    public init(folder: String, originals: [String]) {
        self.folder = folder
        self.originals = originals
    }

    /// Whether a build is under way or was stopped halfway, so the originals may be part of another build.
    public var exists: Bool { FileManager.default.fileExists(atPath: folder) }

    /// Runs `start`'s build, whose work ends with saving the session's state. When it fails, the originals are the last
    /// build's again, or the copy stays and says that they are not.
    public func during<Result>(_ build: () throws -> Result) throws -> Result {
        // An earlier build stopped halfway, or someone deleted the build folder: a copy taken now would not be the
        // session's build, and putting it back would pass it off as one.
        let whole = !exists && originals.allSatisfy { FileManager.default.fileExists(atPath: $0) }
        if !exists { try keep() }
        let result: Result
        do {
            result = try build()
        } catch {
            guard whole else { throw error }
            do {
                try restore()
            } catch let restoreError {
                throw StokeError("\(error)\nthe last build was not put back: \(restoreError)")
            }
            throw error
        }
        try discard()
        return result
    }

    /// Copies the originals. On APFS the copy shares their storage, so it costs neither their size nor their time.
    public func keep() throws {
        let partial = "\(folder).partial"
        try remove(partial)
        try step { try $0.createDirectory(atPath: partial, withIntermediateDirectories: true) }
        for original in originals where FileManager.default.fileExists(atPath: original) {
            try step { try $0.copyItem(atPath: original, toPath: copy(of: original, in: partial)) }
        }
        // Renamed into place whole: while the copy is incomplete, nothing has touched the originals.
        try step { try $0.moveItem(atPath: partial, toPath: folder) }
    }

    /// Puts the copy back in the originals' place. The folder goes last, so a restore stopped halfway still shows.
    public func restore() throws {
        for original in originals {
            // A copy already moved back is not missing: a restore stopped halfway can run again.
            let copy = copy(of: original, in: folder)
            guard FileManager.default.fileExists(atPath: copy) else { continue }
            try remove(original)
            try step { try $0.moveItem(atPath: copy, toPath: original) }
        }
        try discard()
    }

    /// Drops the copy, once the originals are a whole build that the session's state describes.
    public func discard() throws {
        try remove(folder)
    }

    private func copy(of original: String, in folder: String) -> String {
        "\(folder)/\((original as NSString).lastPathComponent)"
    }

    private func remove(_ path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        try step { try $0.removeItem(atPath: path) }
    }

    private func step(_ change: (FileManager) throws -> Void) throws {
        try beforeStep()
        try change(.default)
    }
}
