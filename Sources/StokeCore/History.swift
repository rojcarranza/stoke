import Foundation

/// One line of `history.jsonl`, which a working copy keeps across sessions: a `start` that got the app ready, or an
/// answer `wait` gave for a file. `stoke totals` adds them up.
public struct HistoryEntry: Codable, Equatable, Sendable {
    /// "start" or "wait".
    public var kind: String
    /// When it ended, in seconds since 1970.
    public var t: Double
    /// A start: from the command to the app's ready. A wait that answered a reload: from the file's save to the
    /// reload.
    public var seconds: Double?
    /// A start: whether the hot build began with no build folder, so it compiled the whole app.
    public var cold: Bool?
    /// A wait: its exit code.
    public var exit: Int32?
    /// A wait that answered a reload: the reload's time, so two waits for one reload count it once.
    public var reloadedAt: Double?
    /// A wait that a fresh rebuild answered: when the new app was ready, so two waits for one rebuild count it once.
    /// `seconds` is then from the build's start to that moment.
    public var rebuiltAt: Double?

    public init(
        kind: String, t: Double = Date().timeIntervalSince1970, seconds: Double? = nil, cold: Bool? = nil,
        exit: Int32? = nil, reloadedAt: Double? = nil, rebuiltAt: Double? = nil
    ) {
        self.kind = kind
        self.t = t
        self.seconds = seconds
        self.cold = cold
        self.exit = exit
        self.reloadedAt = reloadedAt
        self.rebuiltAt = rebuiltAt
    }

    public static func start(seconds: Double, cold: Bool) -> HistoryEntry {
        HistoryEntry(kind: "start", seconds: seconds, cold: cold)
    }

    public static func wait(exit: Int32) -> HistoryEntry {
        HistoryEntry(kind: "wait", exit: exit)
    }

    /// A wait that answered the loader's `reloaded` event for a file saved at `saved`.
    public static func reload(_ event: Event, saved: Double) -> HistoryEntry {
        HistoryEntry(kind: "wait", seconds: event.t - saved, exit: 0, reloadedAt: event.t)
    }

    /// A wait that a fresh rebuild of `seconds` answered, whose app was ready at `at`.
    public static func rebuilt(seconds: Double, at: Double) -> HistoryEntry {
        HistoryEntry(kind: "wait", seconds: seconds, exit: 0, rebuiltAt: at)
    }
}

/// What a report on hot reload's use needs: the starts and their seconds, the reloads and their median time from save
/// to reload, and how many waits ended in each failing code.
public struct HistoryTotals: Equatable, Sendable {
    public var starts: [HistoryEntry]
    /// One per reload, however many waits answered it.
    public var reloadSeconds: [Double]
    /// One per fresh rebuild that a wait answered with, however many waits did.
    public var rebuildSeconds: [Double]
    public var exits: [Int32: Int]

    public init(_ entries: [HistoryEntry]) {
        starts = entries.filter { $0.kind == "start" && $0.seconds != nil }
        var seen: Set<Double> = []
        var seenRebuilds: Set<Double> = []
        reloadSeconds = []
        rebuildSeconds = []
        exits = [:]
        for entry in entries where entry.kind == "wait" {
            guard let exit = entry.exit else { continue }
            exits[exit, default: 0] += 1
            if let at = entry.reloadedAt, let seconds = entry.seconds, seen.insert(at).inserted {
                reloadSeconds.append(seconds)
            }
            if let at = entry.rebuiltAt, let seconds = entry.seconds, seenRebuilds.insert(at).inserted {
                rebuildSeconds.append(seconds)
            }
        }
    }

    public var medianReload: Double? {
        let sorted = reloadSeconds.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    public var lines: [String] {
        let seconds = starts.compactMap(\.seconds)
        var lines = ["starts: \(starts.count), \(format(seconds.reduce(0, +))) in all"]
        if !starts.isEmpty {
            lines.append(
                "  "
                    + starts.map { "\($0.cold == true ? "cold" : "warm") \(format($0.seconds ?? 0))" }
                    .joined(separator: ", "))
        }
        lines.append(
            "reloads: \(reloadSeconds.count)"
                + (medianReload.map { ", median \(format($0)) from save to reload" } ?? ""))
        if !rebuildSeconds.isEmpty {
            lines.append("rebuilds by wait: \(rebuildSeconds.count), \(format(rebuildSeconds.reduce(0, +))) in all")
        }
        lines.append("exit 1, compile error: \(exits[1] ?? 0)")
        lines.append("exit 2, rebuild needed: \(exits[2] ?? 0)")
        lines.append("exit 3, stale or no answer: \(exits[3] ?? 0)")
        return lines
    }

    private func format(_ seconds: Double) -> String {
        String(format: "%.1f s", seconds)
    }
}
