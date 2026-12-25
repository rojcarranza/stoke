import Foundation
import XCTest

/// The rules .githooks/pre-push holds a push to:
/// 1. A commit that origin's default branch does not hold reaches a branch of origin, other than a tmp/ one, only if
///    scripts/check.sh passed on a working copy holding exactly that commit.
/// 2. A push to a remote other than origin, or of anything but a deletion to a ref not named <type>/<topic>, is refused.
/// 3. Deletions, tmp/ branches and commits already on origin's default branch run no checks.
///
/// Bounded check: every combination of the remotes, refs, commits, working copies and check results below runs the
/// real hook in a scratch repository, whose scripts/check.sh only notes that it ran and answers as told.
final class PrePushHookTests: XCTestCase {
    enum Commit: CaseIterable { case deletion, onDefaultBranch, checkedOut, notCheckedOut }
    enum WorkingCopy: CaseIterable { case clean, untrackedFile, editedFile }

    typealias Ref = (name: String, named: Bool, temporary: Bool)

    func testEveryPushIsCheckedRefusedOrLetThroughAsTheRulesSay() throws {
        let repository = try ScratchRepository()
        defer { repository.remove() }
        let refs: [Ref] = [
            ("refs/heads/feat/a-topic", true, false), ("refs/heads/inf/a-topic-1a2b", true, false),
            ("refs/heads/tmp/check-something", true, true), ("refs/heads/main", false, false),
            ("refs/heads/topic", false, false), ("refs/heads/tmp/Capital", false, false),
            ("refs/tags/v0.2.1", false, false),
        ]
        var built: [(remote: String, ref: Ref, commit: Commit, checksPass: Bool)] = []
        for remote in ["origin", "backup"] {
            for ref in refs {
                for commit in Commit.allCases {
                    for checksPass in [true, false] { built.append((remote, ref, commit, checksPass)) }
                }
            }
        }
        let cases = built
        for copy in WorkingCopy.allCases {
            try repository.leave(copy)
            // The pushes only read the repository, so those of one working copy run side by side.
            DispatchQueue.concurrentPerform(iterations: cases.count) { index in
                let (remote, ref, commit, checksPass) = cases[index]
                let runs = remote == "origin" && ref.named && !ref.temporary && commit == .checkedOut && copy == .clean
                let needsChecks = ref.named && !ref.temporary && (commit == .checkedOut || commit == .notCheckedOut)
                let accepted =
                    remote == "origin"
                    && (commit == .deletion || (ref.named && (!needsChecks || (runs && checksPass))))
                do {
                    let push = try repository.push(
                        remote: remote, lines: [repository.line(commit, to: ref.name)], checksPass: checksPass)
                    let name = "\(remote) \(ref.name) \(commit) \(copy) checksPass=\(checksPass): \(push.output)"
                    XCTAssertEqual(push.status == 0, accepted, name)
                    XCTAssertEqual(push.checkRuns, runs ? 1 : 0, name)
                } catch {
                    XCTFail("\(error)")
                }
            }
        }
    }

    /// Rules 1 and 2 across one push of several refs: one ref the hook refuses refuses the whole push, and the checks
    /// run once however many refs need them.
    func testAPushOfTwoRefsIsAcceptedOnlyWhenBothAre() throws {
        let repository = try ScratchRepository()
        defer { repository.remove() }
        let lines: [(line: String, needsChecks: Bool, refused: Bool)] = [
            (repository.line(.checkedOut, to: "refs/heads/feat/a-topic"), true, false),
            (repository.line(.checkedOut, to: "refs/heads/fix/a-topic"), true, false),
            (repository.line(.onDefaultBranch, to: "refs/heads/docs/a-topic"), false, false),
            (repository.line(.deletion, to: "refs/heads/topic"), false, false),
            (repository.line(.checkedOut, to: "refs/heads/topic"), false, true),
            (repository.line(.notCheckedOut, to: "refs/heads/feat/another"), true, true),
        ]
        let cases = lines.flatMap { first in
            lines.flatMap { second in [true, false].map { (first: first, second: second, checksPass: $0) } }
        }
        DispatchQueue.concurrentPerform(iterations: cases.count) { index in
            let (first, second, checksPass) = cases[index]
            let needsChecks = first.needsChecks || second.needsChecks
            let refused = first.refused || second.refused
            do {
                let push = try repository.push(
                    remote: "origin", lines: [first.line, second.line], checksPass: checksPass)
                let name = "\(first.line) + \(second.line) checksPass=\(checksPass): \(push.output)"
                XCTAssertEqual(push.status == 0, !refused && (!needsChecks || checksPass), name)
                XCTAssertEqual(push.checkRuns, needsChecks && !refused ? 1 : 0, name)
            } catch {
                XCTFail("\(error)")
            }
        }
    }
}

/// A repository with the real hook, a commit on origin's default branch, a checked-out commit past it and a commit
/// on a second branch.
private struct ScratchRepository {
    let folder: URL
    private var repository: URL { folder.appendingPathComponent("repository") }
    private var commits: [PrePushHookTests.Commit: String] = [:]

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-hook-\(UUID().uuidString)")
        let files = FileManager.default
        try files.createDirectory(at: repository.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try files.createDirectory(at: repository.appendingPathComponent(".githooks"), withIntermediateDirectories: true)
        let hook = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".githooks/pre-push")
        try files.copyItem(at: hook, to: repository.appendingPathComponent(".githooks/pre-push"))
        let check = repository.appendingPathComponent("scripts/check.sh")
        // GIT_DIR left set would send the git calls of the real checks to the pushing repository.
        try Data("#!/bin/sh\necho run >> \"$RUNS\"\n[ -z \"${GIT_DIR:-}\" ] && [ \"$CHECKS\" = pass ]\n".utf8)
            .write(to: check)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: check.path)
        try git("init", "-q", "-b", "main")
        try git("add", ".")
        try git("commit", "-q", "-m", "first")
        commits[.onDefaultBranch] = try git("rev-parse", "HEAD")
        try git("update-ref", "refs/remotes/origin/main", "HEAD")
        try git("switch", "-q", "-c", "other")
        try git("commit", "-q", "--allow-empty", "-m", "other")
        commits[.notCheckedOut] = try git("rev-parse", "HEAD")
        try git("switch", "-q", "-c", "work", "main")
        try git("commit", "-q", "--allow-empty", "-m", "work")
        commits[.checkedOut] = try git("rev-parse", "HEAD")
        commits[.deletion] = String(repeating: "0", count: 40)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// One line as git writes it on a pre-push hook's stdin.
    func line(_ commit: PrePushHookTests.Commit, to ref: String) -> String {
        "refs/heads/local \(commits[commit]!) \(ref) \(String(repeating: "0", count: 40))"
    }

    func leave(_ copy: PrePushHookTests.WorkingCopy) throws {
        try git("checkout", "-q", "--", ".")
        try git("clean", "-qfd")
        switch copy {
        case .clean: break
        case .untrackedFile: try Data().write(to: repository.appendingPathComponent("untracked"))
        case .editedFile:
            let handle = try FileHandle(forWritingTo: repository.appendingPathComponent("scripts/check.sh"))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("# edited\n".utf8))
            try handle.close()
        }
    }

    func push(remote: String, lines: [String], checksPass: Bool) throws -> (
        status: Int32, checkRuns: Int, output: String
    ) {
        let runs = folder.appendingPathComponent("runs-\(UUID().uuidString)")
        let result = try run(
            "/bin/sh", [".githooks/pre-push", remote, "../\(remote).git"], input: lines.map { $0 + "\n" }.joined(),
            environment: ["GIT_DIR": ".git", "RUNS": runs.path, "CHECKS": checksPass ? "pass" : "fail"])
        let ran = (try? String(contentsOf: runs, encoding: .utf8)) ?? ""
        return (result.status, ran.split(separator: "\n").count, result.output)
    }

    @discardableResult
    private func git(_ arguments: String...) throws -> String {
        let result = try run(
            "/usr/bin/git",
            ["-c", "user.name=a", "-c", "user.email=a@example.com"] + arguments, environment: [:])
        XCTAssertEqual(result.status, 0, result.output)
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func run(_ program: String, _ arguments: [String], input: String = "", environment: [String: String]) throws
        -> (status: Int32, output: String)
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.currentDirectoryURL = repository
        // A test run from a git hook would otherwise carry that repository's GIT_ variables into this one, and the
        // person's own settings, such as a global hooks path or ignore file, must not reach the scratch repository.
        let isolated = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "XDG_CONFIG_HOME": folder.path]
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            .merging(isolated) { _, new in new }.merging(environment) { _, new in new }
        let stdin = Pipe()
        let output = Pipe()
        process.standardInput = stdin
        process.standardOutput = output
        process.standardError = output
        // Written before the program starts: a hook that refuses without reading would break the pipe under a later
        // write, and the signal would end the test run. The few hundred bytes fit the pipe's buffer.
        try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
