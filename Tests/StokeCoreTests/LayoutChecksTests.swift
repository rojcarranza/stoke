import Foundation
import XCTest

@testable import StokeCore

/// docs/PRD.md section 6.2: each fault screen of the test app reports its fault and the clean screen reports nothing.
/// `Readings/` holds what the loader wrote for each screen of `TestApp/StokeTestApp/LayoutScreens.swift` on an iPhone
/// 18 Pro simulator on iOS 27.2.
final class LayoutChecksTests: XCTestCase {
    private func reading(_ name: String) throws -> [ScreenElement] {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Readings"))
        return readingOrder(try JSONDecoder().decode([ScreenElement].self, from: Data(contentsOf: url)))
    }

    private func report(_ name: String) throws -> [String] {
        LayoutChecks.findings(in: try reading(name)).map(\.json)
    }

    /// The system's own layout is on this screen: a bar button 36 points wide, tab items that overlap each other and a
    /// list row that passes under them.
    func testCleanScreenReportsNothing() throws {
        XCTAssertEqual(try report("clean"), [])
    }

    /// Issue 15: the line also says the 44 points were measured on the accessibility frame and how to confirm the fault.
    func testSmallTargetIsReportedWithItsFrame() throws {
        XCTAssertEqual(
            try report("small-target"),
            [
                #"{"check":"small-tap-target","element":{"frame":{"height":18,"width":18,"x":192,"y":471},"#
                    + #""identifier":"settings","label":"Settings","role":"button"},"#
                    + #""note":"The accessibility frame is under 44 pt. A SwiftUI control may take taps over a larger "#
                    + #"area, so confirm with Apple's hit-region audit (performAccessibilityAudit(for: .hitRegion)) "#
                    + #"before changing code."}"#
            ])
    }

    func testControlWithNoLabelIsReported() throws {
        XCTAssertEqual(
            try report("unlabeled"),
            [
                #"{"check":"unlabeled-control","element":{"frame":{"height":64,"width":64,"x":169,"y":448},"#
                    + #""identifier":"record","label":"","role":"button"}}"#
            ])
    }

    func testOverlappingControlsAreReportedTogether() throws {
        XCTAssertEqual(
            try report("overlap"),
            [
                #"{"check":"overlapping-controls","#
                    + #""element":{"frame":{"height":56,"width":140,"x":81,"y":452},"identifier":"","label":"Save","#
                    + #""role":"button"},"other":{"frame":{"height":56,"width":140,"x":181,"y":452},"identifier":"","#
                    + #""label":"Delete","role":"button"}}"#
            ])
    }

    /// docs/PRD.md section 6.2: `tree` prints one line per element with its role, label, identifier and frame.
    func testTreeLinesCarryRoleLabelIdentifierAndFrame() throws {
        XCTAssertEqual(
            try reading("unlabeled").map(\.line),
            [#"text "Unlabeled control" 85.3,390.2 231.3x33.7"#, #"button "" #record 169,448 64x64"#])
    }
}
