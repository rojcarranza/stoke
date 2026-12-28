import CoreGraphics
import Foundation
import ImageIO
import XCTest

/// One hot session for a class of end-to-end tests: the real CLI, hot build and loader on a copy of the test app. The
/// tests of a class share the session and run in name order, as a developer's edits would follow each other. They use
/// the simulator named by the class's `deviceVariable`, STOKE_E2E_DEVICE unless a class names another, or create an
/// iPhone 18 Pro simulator on the class's `runtime` and delete it afterwards.
///
/// They run only with STOKE_E2E=1: they take minutes and need a simulator, so a plain `swift test` skips them.
class SimulatorSessionCase: XCTestCase {
    static let enabled = ProcessInfo.processInfo.environment["STOKE_E2E"] == "1"
    nonisolated(unsafe) static var app = URL(fileURLWithPath: "/")
    nonisolated(unsafe) static var device = ""
    nonisolated(unsafe) static var createdDevice = false
    nonisolated(unsafe) static var setupError: String?
    /// What the class's own `stoke start` printed.
    nonisolated(unsafe) static var startOutput = ""

    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var events: String { app.appendingPathComponent(".stoke/StokeTestApp/session/events.jsonl").path }

    /// The launch arguments the class's session starts the app with.
    class var appArguments: [String] { [] }
    /// The environment variable that names a simulator to use instead of creating one.
    class var deviceVariable: String { "STOKE_E2E_DEVICE" }
    /// The simulator runtime identifier a created simulator runs, or nil for the newest one installed.
    class var runtime: String? { nil }

    override class func setUp() {
        super.setUp()
        guard enabled else { return }
        setupError = nil
        createdDevice = false
        do {
            app = FileManager.default.temporaryDirectory.appendingPathComponent("stoke-e2e-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: repository.appendingPathComponent("TestApp"), to: app)
            // A session left by a run by hand would make the first start a warm one.
            try? FileManager.default.removeItem(at: app.appendingPathComponent(".stoke"))
            if let named = ProcessInfo.processInfo.environment[deviceVariable] {
                device = named
            } else {
                device = try createSimulator(runtime: runtime)
                createdDevice = true
            }
            let started = stoke(["start", "--device", device, "--"] + appArguments)
            startOutput = started.output
            if started.status != 0 { setupError = "stoke start failed: \(started.output)" }
        } catch {
            setupError = "\(error)"
        }
    }

    /// The services of a simulator that render its wallpapers and its widgets, which no test looks at.
    ///
    /// Some minutes after its first boot a new simulator renders all of them once. On a hosted Mac with 3 CPUs the
    /// load average then passed 500 and one edit's compile took over 160 s instead of 2 s, so `stoke wait` ran out.
    static let previewServices = ["com.apple.PosterBoard", "com.apple.chronod"]

    /// Creates an iPhone 18 Pro simulator on a runtime, the newest one installed when nil, switches its
    /// `previewServices` off and returns its id. It is shut down, so `stoke start` boots it as it would any other.
    static func createSimulator(runtime: String?) throws -> String {
        // With no runtime named, simctl prints a note on standard error about the one it picks; the id is alone on
        // standard output.
        let errors = Pipe()
        let created = run(
            "/usr/bin/xcrun", ["simctl", "create", "stoke-e2e", "iPhone 18 Pro"] + (runtime.map { [$0] } ?? []),
            in: FileManager.default.temporaryDirectory, errors: errors)
        guard created.status == 0 else {
            let reason = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw SimulatorNotCreated(
                description: "cannot create an iPhone 18 Pro simulator on \(runtime ?? "the newest runtime"): "
                    + "\(reason)\ninstall the runtime in Xcode's Components settings, or name a simulator with "
                    + deviceVariable)
        }
        let id = created.output.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only a booted simulator takes the change, and the change holds from its next boot on.
        let disable = previewServices.map { ["spawn", id, "launchctl", "disable", "system/\($0)"] }
        for step in [["boot", id]] + disable + [["shutdown", id]] {
            let done = run("/usr/bin/xcrun", ["simctl"] + step, in: FileManager.default.temporaryDirectory)
            guard done.status == 0 else {
                deleteSimulator(id)
                throw SimulatorNotCreated(description: "simctl \(step.joined(separator: " ")) failed: \(done.output)")
            }
        }
        return id
    }

    static func deleteSimulator(_ id: String) {
        run("/usr/bin/xcrun", ["simctl", "shutdown", id], in: FileManager.default.temporaryDirectory)
        run("/usr/bin/xcrun", ["simctl", "delete", id], in: FileManager.default.temporaryDirectory)
    }

    override class func tearDown() {
        guard enabled else { return super.tearDown() }
        stoke(["stop"])
        if createdDevice {
            deleteSimulator(device)
        }
        try? FileManager.default.removeItem(at: app)
        super.tearDown()
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(Self.enabled, "set STOKE_E2E=1 to run the end-to-end tests on a simulator")
        if let error = Self.setupError {
            throw NSError(domain: "SimulatorSessionCase", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
    }

    /// Runs a program in the class's copy of the test app, or in `folder`. Its output includes what it prints on
    /// standard error, unless `errors` takes that.
    @discardableResult
    static func run(
        _ program: String, _ arguments: [String], in folder: URL? = nil, errors: Pipe? = nil
    ) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.currentDirectoryURL = folder ?? app
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errors ?? pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static var stokeExecutable: URL {
        Bundle(for: SimulatorSessionCase.self).bundleURL.deletingLastPathComponent().appendingPathComponent("stoke")
    }

    @discardableResult
    static func stoke(_ arguments: [String]) -> (status: Int32, output: String) {
        run(stokeExecutable.path, arguments)
    }

    /// With `rebuild` false, an edit that only a rebuild brings into the app answers 2 at once and the app stays as it is.
    func wait(_ file: String, timeout: Int = 120, rebuild: Bool = true) -> (status: Int32, output: String) {
        Self.stoke(["wait", file, "--timeout", "\(timeout)"] + (rebuild ? [] : ["--no-rebuild"]))
    }

    func edit(_ file: String, _ old: String, _ new: String) throws {
        let text = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertTrue(text.contains(old), "\(file) does not contain \(old)")
        try text.replacingOccurrences(of: old, with: new).write(toFile: file, atomically: true, encoding: .utf8)
    }

    static func readEvents() -> [[String: Any]] {
        let text = (try? String(contentsOfFile: events, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    func readyPids() -> [Int] {
        var pids: [Int] = []
        for event in Self.readEvents() where event["event"] as? String == "ready" {
            if let pid = event["pid"] as? Int, pids.last != pid { pids.append(pid) }
        }
        return pids
    }

    func screenshot() throws -> String {
        let shot = Self.stoke(["shot"])
        XCTAssertEqual(shot.status, 0, shot.output)
        return try XCTUnwrap(shot.output.split(separator: "\n").last.map(String.init))
    }

    /// The color at a point of an iPhone 18 Pro screenshot, which is 402 points wide at 3 pixels per point.
    func pixel(_ png: String, x: Int, y: Int) throws -> (Int, Int, Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: png) as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1206, "an iPhone 18 Pro screenshot")
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(
            image, in: CGRect(x: -x * 3, y: -(image.height - y * 3 - 1), width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    func close(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
        abs(a.0 - b.0) <= 10 && abs(a.1 - b.1) <= 10 && abs(a.2 - b.2) <= 10
    }

    func assertColor(_ png: String, x: Int, y: Int, _ expected: (Int, Int, Int), _ what: String) {
        guard let found = try? pixel(png, x: x, y: y) else { return XCTFail("cannot read \(png)") }
        XCTAssertTrue(close(found, expected), "\(what): expected \(expected) at \(x),\(y), found \(found) in \(png)")
    }
}

struct SimulatorNotCreated: Error, CustomStringConvertible {
    let description: String
}
