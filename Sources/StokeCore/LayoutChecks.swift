import Foundation

/// A layout fault on one screen. `other` is the second control of an overlap.
public struct LayoutFinding: Equatable, Sendable {
    public enum Check: String, Sendable {
        case smallTapTarget = "small-tap-target"
        case unlabeledControl = "unlabeled-control"
        case overlappingControls = "overlapping-controls"
    }

    public var check: Check
    public var element: ScreenElement
    public var other: ScreenElement?

    /// One JSON object on one line, each element with its role, label, identifier and frame. A small tap target adds a
    /// `note`, since an accessibility frame under 44 pt does not prove the control takes taps over less.
    public var json: String {
        var object: [String: Any] = ["check": check.rawValue, "element": Self.describe(element)]
        if let other { object["other"] = Self.describe(other) }
        if check == .smallTapTarget { object["note"] = Self.smallTapTargetNote }
        let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private static let smallTapTargetNote =
        "The accessibility frame is under 44 pt. A SwiftUI control may take taps over a larger area, so confirm with "
        + "Apple's hit-region audit (performAccessibilityAudit(for: .hitRegion)) before changing code."

    private static func describe(_ element: ScreenElement) -> [String: Any] {
        func tenth(_ value: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.1f", value)) }
        return [
            "role": element.role, "label": element.label, "identifier": element.identifier,
            "frame": [
                "x": tenth(element.x), "y": tenth(element.y), "width": tenth(element.width),
                "height": tenth(element.height),
            ],
        ]
    }
}

public enum LayoutChecks {
    /// The roles a person taps or types into.
    static let controlRoles: Set<String> = [
        "button", "link", "switch", "textfield", "searchfield", "adjustable", "slider",
    ]
    static let minimumTarget = 44.0

    public static func findings(in elements: [ScreenElement]) -> [LayoutFinding] {
        let controls = elements.filter { controlRoles.contains($0.role) }
        var findings: [LayoutFinding] = []
        for (index, control) in controls.enumerated() {
            // The tolerance keeps a 44 point control that layout placed at a fraction of a pixel from counting.
            // A bar button's element is smaller than the 44 point glass the system draws and sizes for it.
            if !control.inBar && min(control.width, control.height) < minimumTarget - 0.05 {
                findings.append(LayoutFinding(check: .smallTapTarget, element: control))
            }
            if control.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                findings.append(LayoutFinding(check: .unlabeledControl, element: control))
            }
            for other in controls[(index + 1)...] where overlap(control, other) {
                findings.append(LayoutFinding(check: .overlappingControls, element: control, other: other))
            }
        }
        return findings
    }

    static func overlap(_ a: ScreenElement, _ b: ScreenElement) -> Bool {
        // The system lays a bar's items out, tab items overlapping each other among them, and content that scrolls
        // under a bar shares its pixels with those items by design.
        if a.inBar && (b.inBar || b.scrolls) { return false }
        if b.inBar && a.scrolls { return false }
        let width = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let height = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        // Neighbors that share an edge can differ by a rounding fraction.
        return width > 0.5 && height > 0.5
    }
}
