import Foundation

/// The compiled sources whose modification time is `started` or later, in seconds since 1970: the build may have
/// compiled either version of such a file.
///
/// Sources inside `buildFolder` are left out. The build writes them itself, such as Xcode's generated asset symbols,
/// and writes each before it compiles it, so their text after the build is what it compiled; no person saves them.
public func sourcesChanged(_ sources: [String], since started: Double, outside buildFolder: String) -> [String] {
    // Both sides resolve links the same way, so a link in either path, such as /var to /private/var, cannot hide a
    // file inside the build folder.
    let folder = URL(fileURLWithPath: buildFolder, isDirectory: true).resolvingSymlinksInPath().path + "/"
    return sources.filter { source in
        !URL(fileURLWithPath: source).resolvingSymlinksInPath().path.hasPrefix(folder)
            && modificationTime(source) >= started
    }
}

/// The file's modification time in seconds since 1970, or 0 when it cannot be read.
public func modificationTime(_ path: String) -> Double {
    let attributes = try? FileManager.default.attributesOfItem(atPath: path)
    return (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
}
