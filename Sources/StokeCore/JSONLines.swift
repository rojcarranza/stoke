import Foundation

/// Appends one JSON line with one write() on a file opened with O_APPEND, so lines from several processes, such as
/// the CLI and the loader, never interleave.
public func appendJSONLine<Value: Encodable>(_ value: Value, to path: String) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard var line = try? encoder.encode(value) else { return }
    line.append(0x0A)
    let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard fd >= 0 else { return }
    line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    close(fd)
}

/// Every line of the file that decodes, in order; a line cut off by a write in progress is skipped.
public func readJSONLines<Value: Decodable>(_ type: Value.Type, from path: String) -> [Value] {
    guard let data = FileManager.default.contents(atPath: path) else { return [] }
    let decoder = JSONDecoder()
    return data.split(separator: 0x0A).compactMap { try? decoder.decode(Value.self, from: Data($0)) }
}
