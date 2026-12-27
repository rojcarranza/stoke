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

        if before.otherTopLevel != after.otherTopLevel {
            let changed = zip(before.otherTopLevel, after.otherTopLevel).first { $0 != $1 }?.1
            let name = changed?.name ?? after.otherTopLevel.last?.name ?? before.otherTopLevel.last?.name ?? fileName
            return .refused(Refusal(declaration: name, reason: "top-level code changed"))
        }

        let beforeTypes = Dictionary(before.types.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let afterKeys = Set(after.types.map(\.key))
        if let removed = before.types.first(where: { !afterKeys.contains($0.key) }) {
            return .refused(Refusal(declaration: removed.name, reason: "\(removed.kind.rawValue) removed"))
        }

        var changes: [ChangedMember] = []
        for type in after.types {
            guard let old = beforeTypes[type.key] else {
                return .refused(Refusal(declaration: type.name, reason: "new \(type.kind.rawValue)"))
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
            }
        }
        if let refusal = importRefusal(from: before.imports, to: after.imports, bodyChanged: !changes.isEmpty) {
            return .refused(refusal)
        }
        return .allowed(changes)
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
        if oldStored.map(\.header) != newStored.map(\.header) {
            let oldNames = Set(oldStored.map(\.displayName))
            let newNames = Set(newStored.map(\.displayName))
            if let added = newStored.first(where: { !oldNames.contains($0.displayName) }) {
                return .refused(storedRefusal(new, added, "added"))
            }
            if let removed = oldStored.first(where: { !newNames.contains($0.displayName) }) {
                return .refused(storedRefusal(new, removed, "removed"))
            }
            let changed = zip(oldStored, newStored).first { $0.header != $1.header }?.1 ?? newStored[0]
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
            if previous.header == member.header && previous.body == member.body { continue }
            switch member.kind {
            case .function, .computedProperty:
                if previous.header != member.header {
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
            if member.isGeneric {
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
