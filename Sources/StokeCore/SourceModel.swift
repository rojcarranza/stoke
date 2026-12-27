import SwiftParser
import SwiftSyntax

/// One Swift file split the way the edit check compares it: imports, top-level type and extension declarations with
/// their members, and everything else at the top level.
///
/// Text is compared as token texts joined by spaces, so whitespace and comments never count as an edit.
public struct SourceFile {
    public let imports: [Import]
    public let types: [TypeDeclaration]
    /// Top-level declarations and code that are neither imports nor types, in order.
    public let otherTopLevel: [TopLevelItem]
    let converter: SourceLocationConverter

    public init(text: String, fileName: String) {
        let tree = Parser.parse(source: text)
        converter = SourceLocationConverter(fileName: fileName, tree: tree)
        var imports: [Import] = []
        var types: [TypeDeclaration] = []
        var others: [TopLevelItem] = []
        var extensionCounts: [String: Int] = [:]
        for item in tree.statements {
            if let importDecl = item.item.as(ImportDeclSyntax.self) {
                imports.append(Import(importDecl))
            } else if let decl = item.item.as(DeclSyntax.self), var type = TypeDeclaration(decl) {
                if type.kind == .extension {
                    extensionCounts[type.name, default: 0] += 1
                    type.key += "#\(extensionCounts[type.name]!)"
                }
                types.append(type)
            } else {
                others.append(TopLevelItem(item.item))
            }
        }
        self.imports = imports
        self.types = types
        self.otherTopLevel = others
    }

    func line(of position: AbsolutePosition) -> (line: Int, column: Int) {
        let location = converter.location(for: position)
        return (location.line, location.column)
    }
}

/// An import, equal to another when the compiler reads the two the same.
public struct Import: Equatable {
    /// The line as written, for files that copy it. `tokens` cannot be copied: it reads `@ testable import App`.
    public let text: String
    /// How refusals name it: `SwiftUI`, `UIKit.UIView`.
    let name: String
    private let tokens: String

    init(_ decl: ImportDeclSyntax) {
        text = decl.trimmedDescription
        name = decl.path.trimmedDescription
        tokens = tokenText(decl)
    }

    public static func == (a: Import, b: Import) -> Bool { a.tokens == b.tokens }
}

/// A top-level item that is not an import or a type: a global, a top-level `#if`, or top-level code.
public struct TopLevelItem: Equatable {
    public let name: String
    public let tokens: String

    init(_ node: some SyntaxProtocol) {
        tokens = tokenText(node)
        if let function = node.as(FunctionDeclSyntax.self) {
            name = "func \(function.name.text)"
        } else if let variable = node.as(VariableDeclSyntax.self) {
            name =
                "\(variable.bindingSpecifier.text) \(variable.bindings.map { $0.pattern.trimmedDescription }.joined(separator: ", "))"
        } else if node.is(IfConfigDeclSyntax.self) {
            name = "#if block"
        } else {
            name = "top-level code"
        }
    }
}

/// A top-level struct, class, enum, actor, protocol or extension.
public struct TypeDeclaration {
    public enum Kind: String {
        case `struct`, `class`, `enum`, `actor`, `protocol`, `extension`
    }

    public let kind: Kind
    /// The type's name, or for an extension the extended type as written.
    public let name: String
    /// Stable across edits: kind and name, and for extensions their order among the file's extensions of that type.
    public var key: String
    /// Everything before the member block: attributes, modifiers, name, generic parameters, inheritance, where clause.
    public let header: String
    public let isGeneric: Bool
    /// The names in the inheritance clause, such as View or App.
    public let inherited: [String]
    public let members: [Member]

    init?(_ decl: DeclSyntax) {
        let memberBlock: MemberBlockSyntax
        let genericClause: GenericParameterClauseSyntax?
        let whereClause: GenericWhereClauseSyntax?
        let inheritance: InheritanceClauseSyntax?
        if let s = decl.as(StructDeclSyntax.self) {
            (kind, name, memberBlock) = (.struct, s.name.text, s.memberBlock)
            (genericClause, whereClause, inheritance) = (
                s.genericParameterClause, s.genericWhereClause, s.inheritanceClause
            )
        } else if let c = decl.as(ClassDeclSyntax.self) {
            (kind, name, memberBlock) = (.class, c.name.text, c.memberBlock)
            (genericClause, whereClause, inheritance) = (
                c.genericParameterClause, c.genericWhereClause, c.inheritanceClause
            )
        } else if let e = decl.as(EnumDeclSyntax.self) {
            (kind, name, memberBlock) = (.enum, e.name.text, e.memberBlock)
            (genericClause, whereClause, inheritance) = (
                e.genericParameterClause, e.genericWhereClause, e.inheritanceClause
            )
        } else if let a = decl.as(ActorDeclSyntax.self) {
            (kind, name, memberBlock) = (.actor, a.name.text, a.memberBlock)
            (genericClause, whereClause, inheritance) = (
                a.genericParameterClause, a.genericWhereClause, a.inheritanceClause
            )
        } else if let p = decl.as(ProtocolDeclSyntax.self) {
            (kind, name, memberBlock) = (.protocol, p.name.text, p.memberBlock)
            (genericClause, whereClause, inheritance) = (nil, p.genericWhereClause, p.inheritanceClause)
        } else if let x = decl.as(ExtensionDeclSyntax.self) {
            (kind, name, memberBlock) = (.extension, x.extendedType.trimmedDescription, x.memberBlock)
            (genericClause, whereClause, inheritance) = (nil, x.genericWhereClause, x.inheritanceClause)
        } else {
            return nil
        }
        key = "\(kind.rawValue) \(name)"
        header = tokenText(decl, excluding: memberBlock)
        isGeneric = genericClause != nil || whereClause != nil
        inherited = inheritance?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        var seen: [String: Int] = [:]
        members = memberBlock.members.map { item in
            var member = Member(item.decl)
            seen[member.key, default: 0] += 1
            if seen[member.key]! > 1 { member.key += "#\(seen[member.key]!)" }
            return member
        }
    }
}

/// One declaration inside a type's member block.
public struct Member {
    public enum Kind: String {
        case function, computedProperty, storedProperty, initializer, deinitializer, subscriptDeclaration, enumCase
        case nestedType, typeAlias, conditionalBlock, other
    }

    public let kind: Kind
    /// Unique within its type: kind, name and argument labels, plus a count for repeated keys.
    public var key: String
    /// How messages name it: `tile(_:)`, `body`, `taps`.
    public let displayName: String
    /// Function and computed property: everything but the body. Other kinds: the whole declaration.
    public let header: String
    /// Function: the code block. Computed property: the accessor block. Empty for other kinds.
    public let body: String
    public let isGeneric: Bool
    public let attributes: [String]
    public let modifiers: [String]
    /// The identifier that names a function or computed property, which the replacement renames.
    let nameToken: TokenSyntax?
    let decl: DeclSyntax

    init(_ decl: DeclSyntax) {
        self.decl = decl
        var kind = Kind.other
        var name = "\(decl.kind)"
        var key = ""
        var header = tokenText(decl)
        var body = ""
        var isGeneric = false
        var nameToken: TokenSyntax?
        var attributes: AttributeListSyntax?
        var modifiers: DeclModifierListSyntax?

        if let f = decl.as(FunctionDeclSyntax.self) {
            kind = .function
            name = "\(f.name.text)(\(f.signature.parameterClause.parameters.map { "\($0.firstName.text):" }.joined()))"
            key = "func \(name)"
            if let block = f.body {
                header = tokenText(decl, excluding: block)
                body = tokenText(block)
            }
            isGeneric = f.genericParameterClause != nil || f.genericWhereClause != nil
            nameToken = f.name
            (attributes, modifiers) = (f.attributes, f.modifiers)
        } else if let v = decl.as(VariableDeclSyntax.self) {
            name = v.bindings.map { $0.pattern.trimmedDescription }.joined(separator: ", ")
            key = "var \(name)"
            if let binding = v.bindings.first, v.bindings.count == 1, v.bindingSpecifier.tokenKind == .keyword(.var),
                binding.initializer == nil, let accessors = binding.accessorBlock, isComputed(accessors),
                let identifier = binding.pattern.as(IdentifierPatternSyntax.self)
            {
                kind = .computedProperty
                header = tokenText(decl, excluding: accessors)
                body = tokenText(accessors)
                nameToken = identifier.identifier
            } else {
                kind = .storedProperty
            }
            (attributes, modifiers) = (v.attributes, v.modifiers)
        } else if let i = decl.as(InitializerDeclSyntax.self) {
            kind = .initializer
            name = "init(\(i.signature.parameterClause.parameters.map { "\($0.firstName.text):" }.joined()))"
            key = name
        } else if decl.is(DeinitializerDeclSyntax.self) {
            kind = .deinitializer
            name = "deinit"
            key = name
        } else if let s = decl.as(SubscriptDeclSyntax.self) {
            kind = .subscriptDeclaration
            name = "subscript(\(s.parameterClause.parameters.map { "\($0.firstName.text):" }.joined()))"
            key = name
        } else if let c = decl.as(EnumCaseDeclSyntax.self) {
            kind = .enumCase
            name = c.elements.map { $0.name.text }.joined(separator: ", ")
            key = "case \(name)"
        } else if let nested = TypeDeclaration(decl) {
            kind = .nestedType
            name = nested.name
            key = "\(nested.kind.rawValue) \(name)"
        } else if let t = decl.as(TypeAliasDeclSyntax.self) {
            kind = .typeAlias
            name = t.name.text
            key = "typealias \(name)"
        } else if decl.is(IfConfigDeclSyntax.self) {
            kind = .conditionalBlock
            name = "#if block"
            key = "#if"
        } else {
            key = name
        }
        self.kind = kind
        self.key = key
        self.displayName = name
        self.header = header
        self.body = body
        self.isGeneric = isGeneric
        self.nameToken = nameToken
        self.attributes =
            attributes?.compactMap { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription } ?? []
        self.modifiers = modifiers?.map { $0.name.text } ?? []
    }
}

/// A property with a getter (or get and set) computes its value; one with only willSet or didSet stores it.
private func isComputed(_ block: AccessorBlockSyntax) -> Bool {
    switch block.accessors {
    case .getter:
        return true
    case .accessors(let list):
        return list.contains { accessor in
            let kind = accessor.accessorSpecifier.tokenKind
            return kind != .keyword(.willSet) && kind != .keyword(.didSet)
        }
    }
}

/// Token texts joined by single spaces: the declaration as the compiler reads it, without comments or layout.
func tokenText(_ node: some SyntaxProtocol) -> String {
    node.tokens(viewMode: .sourceAccurate).map(\.text).joined(separator: " ")
}

/// The same, leaving out the tokens of one part, such as a function's body.
func tokenText(_ node: some SyntaxProtocol, excluding part: some SyntaxProtocol) -> String {
    let skipped = part.position..<part.endPosition
    return node.tokens(viewMode: .sourceAccurate)
        .filter { !skipped.contains($0.positionAfterSkippingLeadingTrivia) }
        .map(\.text)
        .joined(separator: " ")
}
