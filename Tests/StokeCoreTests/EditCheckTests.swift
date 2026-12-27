import Foundation
import XCTest

@testable import StokeCore

/// One test per row of docs/PRD.md section 4 that the edit check answers. Fixtures are the test app's own files, as
/// the hot build compiles them, edited the way a developer would.
final class EditCheckTests: XCTestCase {
    static let appFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TestApp/StokeTestApp")

    static func appFile(_ name: String) throws -> String {
        try String(contentsOf: appFolder.appendingPathComponent(name), encoding: .utf8)
    }

    static func appTypes() throws -> TypeIndex {
        let names = try FileManager.default.contentsOfDirectory(atPath: appFolder.path).filter {
            $0.hasSuffix(".swift")
        }
        return TypeIndex(files: try names.map { ($0, try appFile($0)) })
    }

    /// Checks `ContentView.swift` with `old` replaced by `new`, failing if `old` is not in the file.
    func checkContentView(replacing old: String, with new: String) throws -> EditCheckResult {
        let built = try Self.appFile("ContentView.swift")
        XCTAssertTrue(built.contains(old), "the fixture no longer contains: \(old)")
        let edited = built.replacingOccurrences(of: old, with: new)
        return EditCheck.check(fileName: "ContentView.swift", built: built, edited: edited, types: try Self.appTypes())
    }

    func refusal(_ declaration: String, _ reason: String) -> EditCheckResult {
        .refused(Refusal(declaration: declaration, reason: reason))
    }

    let body = ChangedMember(typeKey: "struct ContentView", memberKey: "var body")

    // MARK: Reloads live

    func testValueEditInBodyIsAllowed() throws {
        let result = try checkContentView(
            replacing: ".fill(Color(red: 0.16, green: 0.42, blue: 0.86))",
            with: ".fill(Color(red: 0.90, green: 0.20, blue: 0.10))")
        XCTAssertEqual(result, .allowed([body]))
    }

    func testTextEditInBodyIsAllowed() throws {
        let result = try checkContentView(replacing: "Text(\"Hot reload\")", with: "Text(\"Hot reload, edited\")")
        XCTAssertEqual(result, .allowed([body]))
    }

    func testAddedModifierIsAllowed() throws {
        let result = try checkContentView(
            replacing: ".frame(height: 300)", with: ".frame(height: 300)\n                .opacity(0.5)")
        XCTAssertEqual(result, .allowed([body]))
    }

    func testRemovedModifierIsAllowed() throws {
        let result = try checkContentView(replacing: ".padding(.top, 8)\n", with: "")
        XCTAssertEqual(result, .allowed([body]))
    }

    func testPrivateFunctionBodyIsAllowed() throws {
        let result = try checkContentView(
            replacing: ".fill(Color(red: 0.20, green: 0.66, blue: 0.40))",
            with: ".fill(Color(red: 0.40, green: 0.20, blue: 0.66))")
        XCTAssertEqual(result, .allowed([ChangedMember(typeKey: "struct ContentView", memberKey: "func tile(_:)")]))
    }

    func testComputedPropertyOfModelOutsideViewsIsAllowed() throws {
        let built = try Self.appFile("CounterModel.swift")
        let edited = built.replacingOccurrences(of: "\"\\(count) taps so far\"", with: "\"\\(count) taps\"")
        XCTAssertNotEqual(built, edited)
        let result = EditCheck.check(
            fileName: "CounterModel.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, .allowed([ChangedMember(typeKey: "class CounterModel", memberKey: "var summary")]))
    }

    func testImportAddedWithTheBodyThatUsesItIsAllowed() throws {
        let built = try Self.appFile("ContentView.swift")
        let edited =
            built
            .replacingOccurrences(of: "import SwiftUI\n", with: "import Charts\nimport SwiftUI\n")
            .replacingOccurrences(
                of: "Text(counter.summary)",
                with: "Chart { BarMark(x: .value(\"Tap\", 1), y: .value(\"Taps\", taps)) }")
        let result = EditCheck.check(
            fileName: "ContentView.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, .allowed([body]))
    }

    /// docs/ARCHITECTURE.md section 6: comments and layout never count as an edit, on an import line either.
    func testCommentAndLayoutOnImportLinesAreNoEdit() throws {
        let result = try checkContentView(
            replacing: "import SwiftUI\n", with: "// Apple's\nimport   /* the UI */ SwiftUI  // views\n\n")
        XCTAssertEqual(result, .allowed([]))
    }

    // MARK: Rebuild needed

    /// Bug: the check did not compare imports, so an edit that changed only imports was allowed with no changed member,
    /// and `wait` answered that the app already runs a file that may not compile.
    func testImportOnlyEditIsRefusedNamingTheImport() throws {
        XCTAssertEqual(
            try checkContentView(replacing: "import SwiftUI\n", with: ""), refusal("SwiftUI", "import removed"))
        XCTAssertEqual(
            try checkContentView(replacing: "import SwiftUI\n", with: "import NoSuchModule\nimport SwiftUI\n"),
            refusal("NoSuchModule", "import added with no changed body"))
        XCTAssertEqual(
            try checkContentView(replacing: "import SwiftUI\n", with: "@preconcurrency import SwiftUI\n"),
            refusal("SwiftUI", "import changed"))
        XCTAssertEqual(
            try checkContentView(replacing: "import SwiftUI\n", with: "import SwiftUI\nimport SwiftUI\n"),
            refusal("SwiftUI", "import repeated or moved"))
    }

    /// Bug: after a live edit to `summary`, removing the import that `stripeColor` needs compiled `summary` alone and
    /// answered reloaded.
    func testImportRemovedBesideAChangedBodyIsRefused() throws {
        let built = try Self.appFile("CounterModel.swift")
        let edited =
            built
            .replacingOccurrences(of: "\"\\(count) taps so far\"", with: "\"\\(count) taps\"")
            .replacingOccurrences(of: "import SwiftUI\n", with: "")
        let result = EditCheck.check(
            fileName: "CounterModel.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, refusal("SwiftUI", "import removed"))
    }

    /// docs/PRD.md section 4, for every built and edited list of up to two imports drawn from three: an unchanged body
    /// is already running only under the built list, and a changed body reloads only when every built import is kept.
    func testEveryImportListUpToTwo() {
        let lines = ["import SwiftUI", "import Charts", "@preconcurrency import Charts"]
        let lists = [[]] + lines.map { [$0] } + lines.flatMap { first in lines.map { [first, $0] } }
        let screen = "\nstruct Screen: View {\n    var body: some View { Text(\"Taps\") }\n}\n"
        let editedScreen = screen.replacingOccurrences(of: "Taps", with: "Total taps")
        let body = ChangedMember(typeKey: "struct Screen", memberKey: "var body")
        for before in lists {
            let built = before.joined(separator: "\n") + screen
            let types = TypeIndex(files: [("Screen.swift", built)])
            for after in lists {
                /// The members an edit reloads, or nil when the check refuses it.
                func reloads(_ rest: String) -> [ChangedMember]? {
                    let edited = after.joined(separator: "\n") + rest
                    let result = EditCheck.check(fileName: "Screen.swift", built: built, edited: edited, types: types)
                    guard case .allowed(let members) = result else { return nil }
                    return members
                }
                XCTAssertEqual(reloads(screen), before == after ? [] : nil, "\(before) to \(after), same body")
                let kept = before.allSatisfy(after.contains)
                XCTAssertEqual(reloads(editedScreen), kept ? [body] : nil, "\(before) to \(after), changed body")
            }
        }
    }

    func testStoredPropertyChangeIsRefusedNamingIt() throws {
        let result = try checkContentView(
            replacing: "@State private var taps = 0", with: "@State private var taps = 1")
        XCTAssertEqual(result, refusal("ContentView.taps", "stored property changed"))
    }

    func testStoredPropertyAddedIsRefusedNamingIt() throws {
        let result = try checkContentView(
            replacing: "@State private var taps = 0",
            with: "@State private var taps = 0\n    @State private var shown = false")
        XCTAssertEqual(result, refusal("ContentView.shown", "stored property added"))
    }

    func testStoredPropertyRemovedIsRefusedNamingIt() throws {
        let result = try checkContentView(replacing: "    @State private var taps = 0\n", with: "")
        XCTAssertEqual(result, refusal("ContentView.taps", "stored property removed"))
    }

    func testMemberAddedIsRefused() throws {
        let result = try checkContentView(
            replacing: "    private func tile(",
            with: "    private var title: String { \"Tiles\" }\n\n    private func tile(")
        XCTAssertEqual(result, refusal("ContentView.title", "member added"))
    }

    func testMemberRemovedIsRefused() throws {
        let built = try Self.appFile("ContentView.swift")
        let start = try XCTUnwrap(built.range(of: "\n    private func tile("))
        let end = try XCTUnwrap(built.range(of: "\n}\n", options: .backwards))
        var edited = built
        edited.replaceSubrange(start.lowerBound..<end.lowerBound, with: "")
        let result = EditCheck.check(
            fileName: "ContentView.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, refusal("ContentView.tile(_:)", "member removed"))
    }

    func testSignatureChangeIsRefused() throws {
        let result = try checkContentView(
            replacing: "private func tile(_ index: Int) -> some View {",
            with: "private func tile(_ index: Int) -> AnyView {")
        XCTAssertEqual(result, refusal("ContentView.tile(_:)", "signature changed"))
    }

    func testNewTypeIsRefused() throws {
        let built = try Self.appFile("ContentView.swift")
        let edited = built + "\nstruct Legend: View {\n    var body: some View { Text(\"Legend\") }\n}\n"
        let result = EditCheck.check(
            fileName: "ContentView.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, refusal("Legend", "new struct"))
    }

    func testNestedTypeIsRefused() throws {
        let result = try checkContentView(
            replacing: "    @State private var taps = 0\n",
            with: "    @State private var taps = 0\n\n    enum Style { case plain, bold }\n")
        XCTAssertEqual(result, refusal("ContentView.Style", "nested type added"))
    }

    func testEnumCaseIsRefused() throws {
        let built = """
            import SwiftUI

            enum Screen: String {
                case main
                case catalog

                var title: String { rawValue.capitalized }
            }
            """
        let edited = built.replacingOccurrences(of: "    case catalog\n", with: "    case catalog\n    case settings\n")
        let types = TypeIndex(files: [("Screen.swift", built)])
        let result = EditCheck.check(fileName: "Screen.swift", built: built, edited: edited, types: types)
        XCTAssertEqual(result, refusal("Screen.settings", "enum case added"))
    }

    func testGenericTypeIsRefused() throws {
        let built = """
            import SwiftUI

            struct Badge<Label: View>: View {
                let label: Label

                var body: some View {
                    label.padding(4).background(.yellow, in: Capsule())
                }
            }
            """
        let edited = built.replacingOccurrences(of: ".padding(4)", with: ".padding(8)")
        let types = TypeIndex(files: [("Badge.swift", built)])
        let result = EditCheck.check(fileName: "Badge.swift", built: built, edited: edited, types: types)
        XCTAssertEqual(result, refusal("Badge", "generic type"))
    }

    func testGenericFunctionIsRefused() throws {
        let built = """
            import SwiftUI

            struct Card: View {
                var body: some View {
                    framed(Text("Card"))
                }

                private func framed<Content: View>(_ content: Content) -> some View {
                    content.padding(12).border(.gray)
                }
            }
            """
        let edited = built.replacingOccurrences(of: ".padding(12)", with: ".padding(16)")
        let types = TypeIndex(files: [("Card.swift", built)])
        let result = EditCheck.check(fileName: "Card.swift", built: built, edited: edited, types: types)
        XCTAssertEqual(result, refusal("Card.framed(_:)", "generic function"))
    }

    func testTopLevelCodeIsRefused() throws {
        let built = try Self.appFile("ContentView.swift")
        let edited = built + "\nfunc tileCount() -> Int {\n    4\n}\n"
        let result = EditCheck.check(
            fileName: "ContentView.swift", built: built, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, refusal("func tileCount", "top-level code changed"))
    }

    func testFileNotInHotBuildIsRefused() throws {
        let edited = "import SwiftUI\n\nstruct Legend: View {\n    var body: some View { Text(\"Legend\") }\n}\n"
        let result = EditCheck.check(fileName: "Legend.swift", built: nil, edited: edited, types: try Self.appTypes())
        XCTAssertEqual(result, refusal("Legend.swift", "not part of the hot build"))
    }

    // MARK: Edits the check once answered wrongly

    /// Checks a file of its own, the only one of its hot build, with `old` replaced by `new`.
    func check(_ built: String, replacing old: String, with new: String) -> EditCheckResult {
        XCTAssertTrue(built.contains(old), "the fixture does not contain: \(old)")
        return EditCheck.check(
            fileName: "Card.swift", built: built, edited: built.replacingOccurrences(of: old, with: new),
            types: TypeIndex(files: [("Card.swift", built)]))
    }

    /// Bug: a file that does not compile because of text outside every body was answered as already running, or its
    /// changed body was loaded. R1 in docs/ARCHITECTURE.md section 11.1: exit 0 means the app runs this file.
    func testSyntaxErrorOutsideTheChangedBodiesIsRefused() throws {
        let built = try Self.appFile("CounterModel.swift")
        let end = try XCTUnwrap(built.range(of: "}", options: .backwards))
        let edits = [
            "no last brace": built.replacingCharacters(in: end, with: ""),
            "an open comment": built + "/* the rest\n",
            "a control character": built + "\u{1}\n",
            "conflict markers": "<<<<<<< HEAD\n=======\n>>>>>>> main\n" + built,
        ]
        for (name, edited) in edits {
            for text in [edited, edited.replacingOccurrences(of: "taps so far", with: "taps")] {
                let result = EditCheck.check(
                    fileName: "CounterModel.swift", built: built, edited: text, types: try Self.appTypes())
                guard case .refused(let refusal) = result else {
                    XCTFail("\(name): \(result)")
                    continue
                }
                XCTAssertTrue(refusal.reason.hasPrefix("syntax error outside"), "\(name): \(refusal)")
            }
        }
    }

    /// docs/PRD.md section 4: code that does not compile answers 1, with the compiler's own words. So a syntax error
    /// inside a changed body still goes to the compiler.
    func testSyntaxErrorInAChangedBodyGoesToTheCompiler() throws {
        let result = try checkContentView(replacing: "Text(\"Hot reload\")", with: "Text(\"Hot reload\" +)")
        XCTAssertEqual(result, .allowed([body]))
    }

    /// Bug: the check compared the tokens' texts, which are the same for `a - b` and for `a`, then `-b`, so an edit of
    /// layout that changes what the code does was answered as already running.
    func testLayoutThatChangesTheCodeIsAnEdit() {
        let built = """
            struct Card {
                var total = 3
                let step = 1

                func left() -> Int {
                    var left = total - step
                    left += 1
                    return left
                }
            }

            let spare = 4
            let least = spare - 1
            """
        XCTAssertEqual(
            check(built, replacing: "total - step", with: "total\n        -step"),
            .allowed([ChangedMember(typeKey: "struct Card", memberKey: "func left()")]))
        XCTAssertEqual(
            check(built, replacing: "spare - 1", with: "spare\n-1"), refusal("let least", "top-level code changed"))
        XCTAssertEqual(
            check(
                built.replacingOccurrences(of: "let step = 1", with: "let step = Int.max - 1"),
                replacing: "Int.max - 1", with: "Int.max\n    -1"),
            refusal("Card.step", "stored property changed"))
        XCTAssertEqual(check(built, replacing: "total - step", with: "total\n            - step"), .allowed([]))
    }

    /// Bug: `some` in a parameter makes a function generic without naming a type parameter, and its body was loaded.
    func testFunctionGenericOverASomeParameterIsRefused() {
        for parameter in ["_ label: some View", "_ labels: [some View]"] {
            let built = """
                struct Card: View {
                    var body: some View { Text("Card") }

                    func framed(\(parameter)) -> some View { Text("Label").padding(12) }
                }
                """
            XCTAssertEqual(
                check(built, replacing: "padding(12)", with: "padding(16)"),
                refusal("Card.framed(_:)", "generic function"))
        }
    }

    /// Bug: a second type with a name the file already had was not seen as a new one.
    func testSecondTypeOfTheSameNameIsRefused() {
        let built = "struct Card {\n    var title: String { \"Card\" }\n}\n"
        let second = "struct Card {\n    var title: String { \"Second\" }\n}\n"
        XCTAssertEqual(check(built, replacing: built, with: built + second), refusal("Card", "new struct"))
    }

    /// Bug: enum cases in another order, or a stored property moved past an `#if` block that may hold one, were
    /// answered as already running.
    func testMembersWhoseOrderCountsAreRefusedWhenMoved() {
        let cases = "enum Card: Int {\n    case plain\n    case bold\n}\n"
        let moved = "order of stored properties, enum cases or #if blocks changed"
        XCTAssertEqual(
            check(cases, replacing: "    case plain\n    case bold\n", with: "    case bold\n    case plain\n"),
            refusal("Card", moved))
        let block = "    #if DEBUG\n    var taps = 0\n    #endif\n"
        let stored = "    var title = 1\n"
        XCTAssertEqual(
            check("struct Card {\n\(block)\(stored)}\n", replacing: block + stored, with: stored + block),
            refusal("Card", moved))
    }

    /// Bug: a property's accessors were taken for its body, so one that lost its setter, or whose getter began to
    /// throw, was loaded although its signature had changed.
    func testAccessorsArePartOfThePropertysSignature() {
        let get = "{ get { taps } }"
        let set = "{ get { taps } set { taps = newValue } }"
        let throwing = "{ get throws { taps } }"
        func card(_ accessors: String) -> String {
            "struct Card {\n    var taps = 0\n    var total: Int \(accessors)\n}\n"
        }
        for (before, after) in [(get, set), (set, get), (get, throwing), ("{ taps }", set), (throwing, "{ taps }")] {
            XCTAssertEqual(
                check(card(before), replacing: before, with: after), refusal("Card.total", "signature changed"),
                "\(before) to \(after)")
        }
        XCTAssertEqual(
            check(card(get), replacing: get, with: "{ taps + 1 }"),
            .allowed([ChangedMember(typeKey: "struct Card", memberKey: "var total")]))
    }
}
