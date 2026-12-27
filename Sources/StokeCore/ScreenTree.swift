import Foundation

/// One accessibility element on the app's screen, as the loader reads it. The frame is in screen points.
public struct ScreenElement: Codable, Equatable, Sendable {
    public var role: String
    public var label: String
    public var identifier: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// Part of a navigation bar, tab bar or toolbar.
    public var inBar: Bool
    /// Inside a scroll view, so its content can pass under a bar.
    public var scrolls: Bool

    /// `role "label" #identifier x,y widthxheight`. The label is always quoted, so a missing one shows as `""`; an
    /// element with no identifier has no `#` part.
    public var line: String {
        var parts = [role, quoted(label)]
        if !identifier.isEmpty { parts.append("#\(identifier)") }
        parts.append("\(points(x)),\(points(y))")
        parts.append("\(points(width))x\(points(height))")
        return parts.joined(separator: " ")
    }

    private func quoted(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}

/// Top to bottom, then left to right, so a screen prints the same way however UIKit happens to order its views.
public func readingOrder(_ elements: [ScreenElement]) -> [ScreenElement] {
    elements.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
}

/// The numbers of the bundles among the files of the drop folder.
public func droppedGenerations(_ names: [String]) -> Set<Int> {
    Set(
        names.filter { $0.hasPrefix("gen-") && $0.hasSuffix(".bundle") }
            .compactMap { Int($0.dropFirst("gen-".count).dropLast(".bundle".count)) })
}

/// Whether the loader may have been loading an edit when it answered request `seq` for the screen: a dropped bundle had
/// no answer in the log yet. The app takes its screen down for a load, so what was read then is not what it shows.
public func wasLoading(whenAnswering seq: Int, dropped: Set<Int>, events: [Event]) -> Bool {
    let launched = events.lastIndex { $0.event == "ready" } ?? -1
    guard let answer = events.lastIndex(where: { $0.event == "tree" && $0.seq == seq }), answer > launched else {
        return true
    }
    let loaded = events[(launched + 1)..<answer].filter { $0.event == "reloaded" || $0.event == "rebuild" }
    return !dropped.isSubset(of: loaded.compactMap(\.generation))
}

/// Points to one decimal, with no `.0`: a frame 43.7 points high must not read as 44.
private func points(_ value: Double) -> String {
    let rounded = (value * 10).rounded() / 10
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
}
