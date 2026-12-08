import Foundation

/// One line of `events.jsonl`. The loader writes `ready`, `reloaded`, `rebuild` (a failed load), `pill-hidden` and
/// `tree`; the CLI writes `building`, `watching`, `compiling`, `failed`, `rebuild` (a refused edit or a failed link),
/// `unchanged` and `stopped`.
///
/// `t` is seconds since 1970, from the Mac's clock on both sides, so it compares with file modification times.
public struct Event: Codable, Equatable, Sendable {
    public var event: String
    public var t: Double
    public var file: String?
    /// SHA-256 of the file's content that this event is about, so `wait` matches the version on disk.
    public var digest: String?
    public var generation: Int?
    public var ms: Double?
    public var reason: String?
    public var views: [String]?
    public var errors: [String]?
    public var sourceId: String?
    public var pid: Int?
    public var seq: Int?

    public init(
        _ event: String, file: String? = nil, digest: String? = nil, generation: Int? = nil, ms: Double? = nil,
        reason: String? = nil, views: [String]? = nil, errors: [String]? = nil, sourceId: String? = nil
    ) {
        self.event = event
        self.t = Date().timeIntervalSince1970
        self.file = file
        self.digest = digest
        self.generation = generation
        self.ms = ms
        self.reason = reason
        self.views = views
        self.errors = errors
        self.sourceId = sourceId
    }
}

public struct EventLog: Sendable {
    public let path: String

    public init(path: String) {
        self.path = path
    }

    /// One write() with O_APPEND per line, so lines from the CLI and the loader never interleave.
    public func append(_ event: Event) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var line = try? encoder.encode(event) else { return }
        line.append(0x0A)
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    public func read() -> [Event] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Event.self, from: Data($0)) }
    }
}
