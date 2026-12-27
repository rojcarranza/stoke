import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

/// Decides, before any compile, whether an edited file can be swapped into the running app.
///
/// It compares the file as the hot build compiled it with the file as edited, declaration by declaration. Only the
/// bodies of functions and computed properties of non-generic top-level types may change, with imports added for them;
/// everything else needs a rebuild. The check is conservative on purpose: a wrong allow is a reload that looks done and
/// is not, while a wrong refusal costs one rebuild.
///
/// The approach follows the replacement planner of HotReloadKit (MIT); no code was copied from it.
public enum EditCheck {
    public static func check(fileName: String, built: String?, edited: String, types: TypeIndex) -> EditCheckResult {
        guard let built else {
            return .refused(Refusal(declaration: fileName, reason: "not part of the hot build"))
        }
        let before = SourceFile(text: built, fileName: fileName)
        let after = SourceFile(text: edited, fileName: fileName)
        let beforeTree = TopLevel(built)
        let afterTree = TopLevel(edited)
        var compiled: [Range<AbsolutePosition>] = []
        let result = compare(
            before, beforeTree, after, afterTree, fileName: fileName, types: types, compiled: &compiled)
        // What the parser makes of a broken file says nothing about its declarations: without the closing brace of
        // one function, the next one reads as removed. So a syntax error comes before a refusal, which compiles
        // nothing.
        if case .refused = result { compiled = [] }
        let errors = syntaxErrors(in: after, afterTree.file, outside: compiled, notIn: beforeTree.file)
        return errors.isEmpty ? result : .doesNotParse(errors)
    }

    /// - Parameter compiled: takes the changed bodies, the part of the file that each compile of an allowed edit reads.
    private static func compare(
        _ before: SourceFile, _ beforeTree: TopLevel, _ after: SourceFile, _ afterTree: TopLevel, fileName: String,
        types: TypeIndex, compiled: inout [Range<AbsolutePosition>]
    ) -> EditCheckResult {
        let sameItems = zip(beforeTree.others, afterTree.others).map { sameCode($0, $1) }
        if before.otherTopLevel != after.otherTopLevel || sameItems.contains(false) {
            let changed = zip(zip(before.otherTopLevel, after.otherTopLevel), sameItems)
                .first { $0.0 != $0.1 || !$1 }?.0.1
            let name = changed?.name ?? after.otherTopLevel.last?.name ?? before.otherTopLevel.last?.name ?? fileName
            return .refused(Refusal(declaration: name, reason: "top-level code changed"))
        }

        // Two types of one name do not compile, but this check comes before the compiler, so they are told apart here.
        var beforeTypes = Dictionary(grouping: zip(before.types, beforeTree.types), by: \.0.key)
        let afterCounts = Dictionary(grouping: after.types, by: \.key).mapValues(\.count)
        if let removed = before.types.first(where: { afterCounts[$0.key, default: 0] < beforeTypes[$0.key]!.count }) {
            return .refused(Refusal(declaration: removed.name, reason: "\(removed.kind.rawValue) removed"))
        }

        var changes: [ChangedMember] = []
        for (type, node) in zip(after.types, afterTree.types) {
            guard let (old, oldNode) = beforeTypes[type.key]?.first else {
                return .refused(Refusal(declaration: type.name, reason: "new \(type.kind.rawValue)"))
            }
            beforeTypes[type.key]?.removeFirst()
            if !sameCode(oldNode, node, leavingOut: (Syntax(oldNode.memberBlock), Syntax(node.memberBlock))) {
                return .refused(Refusal(declaration: type.name, reason: "type declaration changed"))
            }
            switch compare(old, type) {
            case .refused(let refusal):
                return .refused(refusal)
            case .allowed(let members):
                if members.isEmpty { continue }
                if let refusal = replaceability(of: type, members: members, types: types) {
                    return .refused(refusal)
                }
                changes += members.map { ChangedMember(typeKey: type.key, memberKey: $0.key) }
                compiled += members.compactMap { $0.bodyNode.map { $0.position..<$0.endPosition } }
            }
        }
        if let refusal = importRefusal(from: before.imports, to: after.imports, bodyChanged: !changes.isEmpty) {
            return .refused(refusal)
        }
        return .allowed(changes)
    }

    /// Every syntax error of the edited file, or none while a compile of `bodies` alone would report each.
    /// The hot build compiled the file as built, so what the parser calls an error there is none to the compiler.
    private static func syntaxErrors(
        in edited: SourceFile, _ tree: SourceFileSyntax, outside bodies: [Range<AbsolutePosition>],
        notIn built: SourceFileSyntax
    ) -> [SyntaxError] {
        let found = added(to: flaws(in: Syntax(built), outside: []), in: flaws(in: Syntax(tree), outside: bodies))
        if found.isEmpty { return [] }
        // The parser's library has words close to the compiler's. Should it ever have none, the file is broken still.
        let worded = added(to: diagnostics(of: built), in: diagnostics(of: tree))
        return (worded.isEmpty ? found : worded).map { flaw in
            let (line, column) = edited.line(of: flaw.position)
            return SyntaxError(line: line, column: column, message: flaw.text)
        }
    }

    private typealias Flaw = (position: AbsolutePosition, text: String)

    private static func added(to known: [Flaw], in flaws: [Flaw]) -> [Flaw] {
        var known = known.map(\.text)
        return flaws.filter { flaw in
            guard let index = known.firstIndex(of: flaw.text) else { return true }
            known.remove(at: index)
            return false
        }
    }

    private static func diagnostics(of tree: SourceFileSyntax) -> [Flaw] {
        ParseDiagnosticsGenerator.diagnostics(for: tree).filter { $0.diagMessage.severity == .error }
            .map { ($0.position, $0.message) }
    }

    private static func flaws(in node: Syntax, outside bodies: [Range<AbsolutePosition>]) -> [Flaw] {
        if node.is(CodeBlockSyntax.self) || node.is(AccessorBlockSyntax.self),
            bodies.contains(node.position..<node.endPosition)
        {
            return []
        }
        let start = node.positionAfterSkippingLeadingTrivia
        if node.is(UnexpectedNodesSyntax.self) { return [(start, "unexpected \(tokenText(node))")] }
        if let flaw = lineFlaw(of: node) { return [flaw] }
        guard let token = node.as(TokenSyntax.self) else {
            return node.children(viewMode: .all).flatMap { flaws(in: $0, outside: bodies) }
        }
        if token.presence == .missing { return [(start, "missing \(token.text.isEmpty ? "code" : token.text)")] }
        // The parser skips characters Swift does not know, and keeps them beside the token that follows or precedes.
        for piece in Array(token.leadingTrivia) + Array(token.trailingTrivia) {
            if case .unexpectedText(let text) = piece { return [(start, "unexpected \(text.debugDescription)")] }
        }
        guard let diagnostic = token.tokenDiagnostic, diagnostic.severity == .error else { return [] }
        return [(start, "\(diagnostic.kind)")]
    }

    /// The two rules of the compiler about lines that its parser in Swift does not check, in the compiler's words.
    private static func lineFlaw(of node: Syntax) -> Flaw? {
        let name =
            node.as(MacroExpansionDeclSyntax.self)?.macroName ?? node.as(MacroExpansionExprSyntax.self)?.macroName
        let misplaced: TokenSyntax?
        let text: String
        if let name, ["warning", "error"].contains(name.text) {
            misplaced = node.nextToken(viewMode: .sourceAccurate)
            text = "extra tokens following #\(name.text) directive"
        } else if let postfix = node.as(PostfixIfConfigExprSyntax.self), postfix.base != nil {
            misplaced = postfix.config.firstToken(viewMode: .sourceAccurate)
            text = "consecutive statements on a line must be separated by a newline"
        } else {
            return nil
        }
        guard let misplaced, misplaced.tokenKind != .endOfFile,
            let previous = misplaced.previousToken(viewMode: .sourceAccurate)
        else { return nil }
        let between = previous.trailingTrivia.description + misplaced.leadingTrivia.description
        if between.utf8.contains(where: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }) { return nil }
        return (misplaced.positionAfterSkippingLeadingTrivia, text)
    }

    /// A generation compiles only the changed members, with the edited file's imports. A member that stays as built is
    /// not compiled again, so nothing would notice that it needs an import that is gone. With no changed member nothing
    /// is compiled at all, so not even an added import is known to compile.
    private static func importRefusal(from old: [Import], to new: [Import], bodyChanged: Bool) -> Refusal? {
        if let gone = old.first(where: { !new.contains($0) }) {
            let what = new.contains { $0.name == gone.name } ? "changed" : "removed"
            return Refusal(declaration: gone.name, reason: "import \(what)")
        }
        if bodyChanged || old == new { return nil }
        if let added = new.first(where: { !old.contains($0) }) {
            return Refusal(declaration: added.name, reason: "import added with no changed body")
        }
        return Refusal(declaration: new[0].name, reason: "import repeated or moved")
    }

    private enum Comparison {
        case allowed([Member])
        case refused(Refusal)
    }

    private static func compare(_ old: TypeDeclaration, _ new: TypeDeclaration) -> Comparison {
        if old.header != new.header {
            return .refused(Refusal(declaration: new.name, reason: "type declaration changed"))
        }
        // Stored properties set the memory layout and the memberwise initializer, so even their order counts.
        let oldStored = old.members.filter { $0.kind == .storedProperty }
        let newStored = new.members.filter { $0.kind == .storedProperty }
        let sameStored =
            oldStored.count == newStored.count && zip(oldStored, newStored).allSatisfy { sameCode($0.decl, $1.decl) }
        if !sameStored {
            let oldNames = Set(oldStored.map(\.displayName))
            let newNames = Set(newStored.map(\.displayName))
            if let added = newStored.first(where: { !oldNames.contains($0.displayName) }) {
                return .refused(storedRefusal(new, added, "added"))
            }
            if let removed = oldStored.first(where: { !newNames.contains($0.displayName) }) {
                return .refused(storedRefusal(new, removed, "removed"))
            }
            let changed = zip(oldStored, newStored).first { !sameCode($0.decl, $1.decl) }?.1 ?? newStored[0]
            return .refused(storedRefusal(new, changed, "changed"))
        }

        let oldMembers = Dictionary(old.members.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let newKeys = Set(new.members.map(\.key))
        if let removed = old.members.first(where: { !newKeys.contains($0.key) }) {
            return .refused(
                Refusal(declaration: "\(new.name).\(removed.displayName)", reason: "\(removed.kind.noun) removed"))
        }
        var changed: [Member] = []
        for member in new.members where member.kind != .storedProperty {
            let declaration = "\(new.name).\(member.displayName)"
            guard let previous = oldMembers[member.key] else {
                return .refused(Refusal(declaration: declaration, reason: "\(member.kind.noun) added"))
            }
            if sameCode(previous.decl, member.decl) { continue }
            switch member.kind {
            case .function, .computedProperty:
                let bodies = previous.bodyNode.flatMap { old in member.bodyNode.map { (old, $0) } }
                if !sameCode(previous.decl, member.decl, leavingOut: bodies)
                    || previous.accessorSignatures != member.accessorSignatures
                {
                    return .refused(Refusal(declaration: declaration, reason: "signature changed"))
                }
                changed.append(member)
            case .enumCase:
                return .refused(Refusal(declaration: declaration, reason: "enum case changed"))
            case .nestedType:
                return .refused(Refusal(declaration: declaration, reason: "nested type changed"))
            case .initializer, .deinitializer:
                return .refused(Refusal(declaration: declaration, reason: "initializer changed"))
            case .subscriptDeclaration:
                return .refused(Refusal(declaration: declaration, reason: "subscript changed"))
            case .typeAlias:
                return .refused(Refusal(declaration: declaration, reason: "type alias changed"))
            case .conditionalBlock:
                return .refused(Refusal(declaration: declaration, reason: "conditional compilation block changed"))
            case .storedProperty, .other:
                return .refused(Refusal(declaration: declaration, reason: "declaration changed"))
            }
        }
        if old.members.filter(\.orderCounts).map(\.key) != new.members.filter(\.orderCounts).map(\.key) {
            return .refused(
                Refusal(
                    declaration: new.name, reason: "order of stored properties, enum cases or #if blocks changed"))
        }
        return .allowed(changed)
    }

    private static func storedRefusal(_ type: TypeDeclaration, _ member: Member, _ what: String) -> Refusal {
        Refusal(declaration: "\(type.name).\(member.displayName)", reason: "stored property \(what)")
    }

    /// Whether the members whose bodies changed can be replaced at all, by where they live and how they are declared.
    private static func replaceability(of type: TypeDeclaration, members: [Member], types: TypeIndex) -> Refusal? {
        let name = type.name
        if type.kind == .protocol {
            return Refusal(declaration: name, reason: "protocol requirement or default changed")
        }
        if type.isGeneric {
            return Refusal(declaration: name, reason: "generic type")
        }
        var conformances = type.inherited
        if type.kind == .extension {
            guard let info = types.types[name] else {
                return Refusal(declaration: name, reason: "extension of a type the hot build does not declare")
            }
            if info.isGeneric { return Refusal(declaration: name, reason: "generic type") }
            if info.isProtocol { return Refusal(declaration: name, reason: "protocol extension") }
            conformances += info.inherited
        }
        // An App or Scene body runs once at launch, so a replaced one would load and never show.
        if let once = conformances.first(where: { $0 == "App" || $0 == "Scene" }) {
            return Refusal(declaration: name, reason: "\(once) bodies run once at launch")
        }
        for member in members {
            let declaration = "\(name).\(member.displayName)"
            if member.isGeneric || member.hasSomeParameter {
                return Refusal(declaration: declaration, reason: "generic function")
            }
            if member.modifiers.contains("override") {
                return Refusal(declaration: declaration, reason: "override")
            }
            if let attribute = member.attributes.first(where: { !replaceableAttributes.contains($0) }) {
                return Refusal(declaration: declaration, reason: "attribute @\(attribute) on a changed declaration")
            }
        }
        return nil
    }

    /// Attributes that keep a declaration replaceable. Any other attribute may be a macro, a wrapper or an Objective-C
    /// entry point that a replaced body would not reach, so its declaration is refused.
    static let replaceableAttributes: Set<String> = [
        "ViewBuilder", "SceneBuilder", "CommandsBuilder", "ToolbarContentBuilder", "TableColumnBuilder",
        "TableRowBuilder", "ChartContentBuilder", "MainActor", "discardableResult", "available", "Sendable",
        "preconcurrency",
    ]
}

/// A file's top-level declarations, in the order that `SourceFile` lists their contents.
private struct TopLevel {
    let file: SourceFileSyntax
    var types: [any DeclGroupSyntax] = []
    var others: [Syntax] = []

    init(_ text: String) {
        file = Parser.parse(source: text)
        for item in file.statements.map({ Syntax($0.item) }) where !item.is(ImportDeclSyntax.self) {
            if let type = item.asProtocol((any DeclGroupSyntax).self) {
                types.append(type)
            } else {
                others.append(item)
            }
        }
    }
}

/// Whether the compiler reads the same code in both, comments and layout aside. The tokens' texts do not tell: they
/// are the same for `a - b`, and for `a` followed by `-b` on the next line.
private func sameCode(
    _ a: some SyntaxProtocol, _ b: some SyntaxProtocol, leavingOut parts: (Syntax, Syntax)? = nil
) -> Bool {
    if let parts, a.id == parts.0.id, b.id == parts.1.id { return true }
    if let first = a.as(TokenSyntax.self), let second = b.as(TokenSyntax.self) {
        return first.tokenKind == second.tokenKind
    }
    guard a.kind == b.kind else { return false }
    let (left, right) = (a.children(viewMode: .sourceAccurate), b.children(viewMode: .sourceAccurate))
    return left.count == right.count && zip(left, right).allSatisfy { sameCode($0, $1, leavingOut: parts) }
}

extension Member {
    /// What a replacement may change: a function's code block or a computed property's accessors.
    fileprivate var bodyNode: Syntax? {
        switch kind {
        case .function: decl.as(FunctionDeclSyntax.self)?.body.map { Syntax($0) }
        case .computedProperty: decl.as(VariableDeclSyntax.self)?.bindings.first?.accessorBlock.map { Syntax($0) }
        default: nil
        }
    }

    /// What a computed property's accessors promise their callers: which there are, and whether they throw or wait.
    fileprivate var accessorSignatures: [String] {
        guard kind == .computedProperty, let block = bodyNode?.as(AccessorBlockSyntax.self) else { return [] }
        guard case .accessors(let accessors) = block.accessors else { return ["get"] }
        return accessors.map { accessor in
            var promise = accessor
            promise.parameters = nil
            promise.body = nil
            return tokenText(promise)
        }.sorted()
    }

    /// `func framed(_ label: some View)` is generic, though it names no type parameter.
    fileprivate var hasSomeParameter: Bool {
        guard let parameters = decl.as(FunctionDeclSyntax.self)?.signature.parameterClause else { return false }
        return parameters.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.some) }
    }

    /// Stored properties set the memory layout and enum cases their raw values, and an `#if` block or a macro may
    /// hold either.
    fileprivate var orderCounts: Bool {
        kind == .storedProperty || kind == .enumCase || kind == .conditionalBlock || kind == .other
    }
}

extension Member.Kind {
    /// How refusals name a member of this kind.
    var noun: String {
        switch self {
        case .enumCase: "enum case"
        case .nestedType: "nested type"
        default: "member"
        }
    }
}

public enum EditCheckResult: Equatable {
    /// The edit can be loaded: these members changed. An empty list means only comments or layout changed.
    case allowed([ChangedMember])
    case refused(Refusal)
    /// The file has syntax errors, never none, that no compile of its changed bodies would report.
    case doesNotParse([SyntaxError])
}

/// Where Swift's parser finds the edited file broken, counted as the compiler does: from 1, and columns in UTF-8 bytes.
public struct SyntaxError: Equatable, Sendable {
    public let line: Int
    public let column: Int
    public let message: String

    /// The error as swiftc prints it.
    public func line(in path: String) -> String { "\(path):\(line):\(column): error: \(message)" }
}

public struct ChangedMember: Hashable, Codable, Sendable {
    public let typeKey: String
    public let memberKey: String

    public init(typeKey: String, memberKey: String) {
        self.typeKey = typeKey
        self.memberKey = memberKey
    }
}

/// Why an edit needs a rebuild, naming the declaration (or the file) it is about.
public struct Refusal: Equatable, Sendable, CustomStringConvertible {
    public let declaration: String
    public let reason: String

    public var description: String { "\(declaration): \(reason)" }
}

/// The types the hot build declares at the top level, read from every file it compiled. An extension's members can
/// be replaced only when the extended type is one of them and is not generic.
public struct TypeIndex: Sendable {
    public struct Info: Sendable {
        public let isGeneric: Bool
        public let isProtocol: Bool
        public let inherited: [String]
    }

    public let types: [String: Info]

    public init(files: [(name: String, text: String)]) {
        var types: [String: Info] = [:]
        var repeated: Set<String> = []
        for file in files {
            for type in SourceFile(text: file.text, fileName: file.name).types where type.kind != .extension {
                if types[type.name] != nil { repeated.insert(type.name) }
                types[type.name] = Info(
                    isGeneric: type.isGeneric, isProtocol: type.kind == .protocol, inherited: type.inherited)
            }
        }
        // Two private types of one name in different files: an extension cannot say which one it means.
        for name in repeated { types[name] = nil }
        self.types = types
    }
}
