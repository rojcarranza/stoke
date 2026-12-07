import Foundation
import SwiftSyntax

/// Writes the Swift file that one generation compiles: each changed member of the edited file, renamed and marked
/// `@_dynamicReplacement(for:)` so that loading the bundle swaps it in for the member the app runs.
///
/// The replacement must not keep the member's name: a same-named member compiles without an error but produces no
/// replacement, so the bundle loads and changes nothing. The writer renames to `__stoke_<name>`, and
/// `#sourceLocation` lines point every line of a member back to the edited file, so a compile error names the real
/// path, line and column. To keep columns exact, the text before the name moves up one line, next to the attribute,
/// and the rest of the name's line keeps its original column.
public enum ReplacementWriter {
    public struct Output: Equatable {
        public let source: String
        /// The types whose members the file replaces, for the `views` field of events.
        public let types: [String]
        /// The replacement names, which the compiled object must define.
        public let replacementNames: [String]
    }

    public static let namePrefix = "__stoke_"

    /// - Parameters:
    ///   - path: the edited file's absolute path, which compile errors name.
    ///   - module: the app module, imported with access to the file's private declarations.
    public static func write(edited: String, path: String, module: String, members: [ChangedMember]) -> Output {
        let fileName = (path as NSString).lastPathComponent
        let file = SourceFile(text: edited, fileName: fileName)
        let lines = edited.split(separator: "\n", omittingEmptySubsequences: false).map { Array($0.utf8) }
        var out = "@_private(sourceFile: \"\(swiftString(fileName))\") import \(module)\n"
        for line in file.imports where line != "import \(module)" {
            out += line + "\n"
        }
        var types: [String] = []
        var names: [String] = []
        let wanted = Set(members)
        for type in file.types {
            let chosen = type.members.filter { wanted.contains(ChangedMember(typeKey: type.key, memberKey: $0.key)) }
            if chosen.isEmpty { continue }
            types.append(type.name)
            out += "\nextension \(type.name) {\n"
            for member in chosen {
                out += emit(member, in: file, lines: lines, path: path)
                names.append(namePrefix + (member.nameToken?.text ?? ""))
            }
            out += "}\n"
        }
        return Output(source: out, types: types, replacementNames: names)
    }

    private static func emit(_ member: Member, in file: SourceFile, lines: [[UInt8]], path: String) -> String {
        guard let nameToken = member.nameToken else { return "" }
        let start = file.line(of: member.decl.positionAfterSkippingLeadingTrivia)
        let end = file.line(of: member.decl.endPositionBeforeTrailingTrivia)
        let name = file.line(of: nameToken.positionAfterSkippingLeadingTrivia)
        let nameEnd = name.column - 1 + nameToken.text.utf8.count
        let attribute = "@_dynamicReplacement(for: \(member.replacementTarget))"
        let newName = namePrefix + nameToken.text

        // The member's own text on each line: columns before its start on the first line and after its end on the
        // last line belong to neighbouring code, so they become spaces or are cut.
        func text(_ line: Int) -> [UInt8] {
            var bytes = lines[line - 1]
            if line == end.line { bytes = Array(bytes.prefix(end.column - 1)) }
            if line == start.line {
                bytes =
                    [UInt8](repeating: 32, count: min(start.column - 1, bytes.count))
                    + bytes.dropFirst(start.column - 1)
            }
            return bytes
        }
        func string(_ bytes: some Sequence<UInt8>) -> String { String(decoding: Array(bytes), as: UTF8.self) }
        func trimmedLeft(_ bytes: [UInt8]) -> String { string(bytes.drop { $0 == 32 || $0 == 9 }) }

        let nameLine = text(name.line)
        let beforeName = Array(nameLine.prefix(name.column - 1))
        let afterName = [UInt8](repeating: 32, count: nameEnd) + nameLine.dropFirst(nameEnd)
        var out = ""

        if start.line < 2 {
            // No line above to move text to: rename in place, so columns after the name shift on this one line.
            out += "#sourceLocation(file: \"\(swiftString(path))\", line: \(start.line))\n"
            out += attribute + " "
            for line in start.line...end.line {
                out +=
                    line == name.line
                    ? string(beforeName) + newName + string(nameLine.dropFirst(nameEnd)) : string(text(line))
                out += "\n"
            }
        } else if name.line == start.line {
            out += "#sourceLocation(file: \"\(swiftString(path))\", line: \(start.line - 1))\n"
            out += attribute + " " + trimmedLeft(beforeName) + newName + "\n"
            out += string(afterName) + "\n"
            if end.line > name.line {
                for line in (name.line + 1)...end.line { out += string(text(line)) + "\n" }
            }
        } else {
            out += "#sourceLocation(file: \"\(swiftString(path))\", line: \(start.line - 1))\n"
            out += attribute + "\n"
            let above = text(name.line - 1)
            // A comment at the end of the line above would swallow the moved text, so rename in place instead.
            let aboveHasComment = string(above).contains("//") || string(above).contains("/*")
            for line in start.line...end.line {
                if line == name.line - 1 && !aboveHasComment {
                    out += string(above) + " " + trimmedLeft(beforeName) + newName
                } else if line == name.line {
                    out +=
                        aboveHasComment
                        ? string(beforeName) + newName + string(nameLine.dropFirst(nameEnd)) : string(afterName)
                } else {
                    out += string(text(line))
                }
                out += "\n"
            }
        }
        out += "#sourceLocation()\n"
        return out
    }

    private static func swiftString(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
