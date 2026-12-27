"""Runs `start`, `relaunch`, `wait`, the watcher and the fresh rebuild of the shipped stoke on a small Mac program, without
a simulator.

stoke, swiftc and the linker are the real ones. Three things are stand-ins, since they need a simulator:
  xcodebuild  compiles the files on disk with swiftc and writes them where Xcode does, or stops as a case asks
  simctl      starts the program on this Mac
  the loader  is part of the program. The function that opens a bundle and words its event is stoke's own, cut from
              Sources/stoke/Loader/StokeLoader.m. The rest of that file draws on the simulator's screen
The program says what it runs, on request and after each load, so a replay reads the code from the app itself.
"""

import hashlib
import json
import os
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import time

from developer import runs
from session import save

STOKE = os.environ["STOKE"]
NAME = "Replay"
# What xcodebuild does: the first five are builds that fail, the next three end stoke itself while the build runs, and the
# last three work.
BUILDS = [
    "compile",  # a file does not compile, so nothing is written
    "link",  # the new Swift module is there and the executable is gone
    "script",  # the whole build is there, and a script that runs after the link fails
    "unrecorded",  # xcodebuild works, and stoke fails after it replaced the compile command and the copies as built
    "unrestored",  # as link, and the files of the last build cannot be put back
    "killed-early", "killed-half", "killed-late",  # before, halfway and after what the build writes
    "met",  # the whole build is there, and xcodebuild goes on until the case removes the file `met`
    "freed",  # the disk takes writes again, which `refuse` ended
    "works",
]

APP = """import Foundation

let session = ProcessInfo.processInfo.environment["STOKE_SESSION"]!

func write(_ event: [String: Any]) {
    var line = try! JSONSerialization.data(withJSONObject: event.merging(["t": Date().timeIntervalSince1970]) { $1 })
    line.append(10)
    let log = open(session + "/events.jsonl", O_WRONLY | O_APPEND | O_CREAT, 0o644)
    _ = line.withUnsafeBytes { Foundation.write(log, $0.baseAddress, $0.count) }
    close(log)
}

/// The code that runs now.
func runs() -> [String: Any] {
    ["card": Card().title, "badge": Badge().title, "build": MemoryLayout<Style>.size / 8]
}

func load(_ generation: Int) {
    let loader = NSClassFromString("ReplayLoader") as AnyObject
    let answer = loader.perform(
        NSSelectorFromString("load:from:"), with: NSNumber(value: generation),
        with: "\\(session)/drop/gen-\\(generation).bundle")
    write((answer!.takeUnretainedValue() as! [String: Any]).merging(["runs": runs()]) { $1 })
}

@main struct Replay {
    static func main() {
        let id = try! String(contentsOf: Bundle.main.bundleURL.appendingPathComponent("stoke-source-id"), encoding: .utf8)
        write(["event": "ready", "sourceId": id.trimmingCharacters(in: .newlines), "pid": Int(getpid())])
        var newest = 0
        var asked = ""
        while let names = try? FileManager.default.contentsOfDirectory(atPath: session + "/drop") {
            let waiting = names.filter { $0.hasSuffix(".bundle") }.compactMap { Int($0.dropFirst(4).dropLast(7)) }
            for generation in waiting.sorted() where generation > newest {
                load(generation)
                newest = generation
            }
            if let ask = try? String(contentsOfFile: session + "/ask", encoding: .utf8), ask != asked {
                asked = ask
                let more: [String: Any] = ["ask": ask, "pid": Int(getpid()), "loads": newest]
                let json = try! JSONSerialization.data(withJSONObject: runs().merging(more) { $1 })
                try! json.write(to: URL(fileURLWithPath: session + "/shown"), options: .atomic)
            }
            usleep(10_000)
        }
    }
}
"""

LOADER = """#import <Foundation/Foundation.h>
#import <dlfcn.h>
static double StokeNow(void) { return NSDate.date.timeIntervalSince1970; }
static NSInteger goodGeneration;
%s
@interface ReplayLoader : NSObject
@end
@implementation ReplayLoader
+ (NSDictionary *)load:(NSNumber *)generation from:(NSString *)path {
    return StokeLoadGeneration(generation.integerValue, path);
}
@end
"""

# What an edit is compiled against shows in the edit itself: the build numbered n has a Style of n values, and the
# compiler works out its size from the Swift module it reads.
EDITED_FOR = "\\(MemoryLayout<Style>.size / 8)"


def style(number):
    return "struct Style {\n" + "".join(f"    var value{i} = 0.0\n" for i in range(number)) + "}\n"


def shows(name, text):
    return f"struct {name} {{\n    var title: String {{\n        \"{text}\"\n    }}\n}}\n"


FILES = {
    "App.swift": APP, "Card.swift": shows("Card", "as built"), "Badge.swift": shows("Badge", "as built"),
    "Style.swift": style(1),
    # It compiles, and no app has the symbol, so a bundle that calls it links and does not load.
    "Missing.swift": '@_silgen_name("replay_missing") func missing() -> String\n',
}


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()


def tool(path, body):
    """A program that runs `body` with this file's names, under the Python that runs this one."""
    with open(path, "w") as file:
        file.write(
            f"#!/bin/sh\nexec {shlex.quote(sys.executable)} -B -c {shlex.quote(body)} \"$@\"\n")
    os.chmod(path, 0o755)


class Xcode:
    """The Xcode of this Mac, link by link, with the two stand-ins in their place. Many apps share one. `modules` maps
    the name of each Swift module that the apps can import, beside the system's, to its text."""

    def __init__(self, folder, fast_compile=False, modules={}):
        self.folder = folder
        real = os.path.realpath(run("xcode-select", "-p"))
        self.swiftc = run("xcrun", "--find", "swiftc")
        self.sdk = run("xcrun", "--sdk", "macosx", "--show-sdk-path")
        self.developer = f"{folder}/Xcode.app/Contents/Developer"
        os.makedirs(f"{self.developer}/usr/bin")
        os.makedirs(f"{folder}/built")
        with open("Sources/stoke/Loader/StokeLoader.m") as file:
            loader = file.read()
        begin = loader.index("static NSMutableDictionary *StokeLoadGeneration(")
        with open(f"{folder}/loader.m", "w") as file:
            file.write(LOADER % loader[begin:loader.index("\n}\n", begin) + 3])
        self.target = f"{os.uname().machine}-apple-macosx14.0"
        run("xcrun", "clang", "-c", "-fobjc-arc", "-target", self.target, "-isysroot", self.sdk, f"{folder}/loader.m",
            "-o", f"{folder}/loader.o")
        for part, skipped in [("..", "Developer"), (".", "usr"), ("usr", "bin")]:
            for name in os.listdir(f"{real}/{part}"):
                if name != skipped:
                    os.symlink(os.path.normpath(f"{real}/{part}/{name}"), f"{self.developer}/{part}/{name}")
        os.makedirs(f"{folder}/modules")
        for name, text in modules.items():
            with open(f"{folder}/modules/{name}.swift", "w") as file:
                file.write(text)
            run(self.swiftc, "-target", self.target, "-sdk", self.sdk, "-parse-as-library", "-module-name", name,
                "-emit-module", "-emit-module-path", f"{folder}/modules/{name}.swiftmodule",
                f"{folder}/modules/{name}.swift")
        here = os.path.dirname(os.path.abspath(__file__))
        begin = f"import os, sys; os.environ.setdefault('STOKE', ''); sys.path.insert(0, {here!r}); import hotapp; "
        for name in ["xcodebuild", "simctl"]:
            tool(f"{self.developer}/usr/bin/{name}", f"{begin}hotapp.{name}({folder!r}, {real!r}, sys.argv[1:])")
        with open(f"{folder}/xcode.json", "w") as file:
            json.dump({
                "swiftc": self.swiftc, "edits": self.fast_swiftc() if fast_compile else self.swiftc,
                "flags": ["-target", self.target, "-sdk", self.sdk, "-I", f"{folder}/modules"],
            }, file)

    def fast_swiftc(self):
        """A compiler for edits whose text does not matter: it answers each one with the same object file."""
        with open(f"{self.folder}/edit.swift", "w") as file:
            file.write("public func edited() {}\n")
        run(self.swiftc, "-sdk", self.sdk, "-target", self.target, "-parse-as-library", "-module-name", "Edited",
            "-emit-object", f"{self.folder}/edit.swift", "-o", f"{self.folder}/edit.o")
        path = f"{self.folder}/swiftc"
        with open(path, "w") as file:
            # The object file is stoke's last argument.
            file.write(f"#!/bin/sh\nfor last; do :; done\nexec cp {shlex.quote(self.folder)}/edit.o \"$last\"\n")
        os.chmod(path, 0o755)
        return path


class HotApp:
    """An app in a folder of its own. The folder's path is also the name of the simulator it runs on, and a folder in it is a
    second simulator."""

    def __init__(self, folder, xcode, files={}):
        self.folder, self.xcode = folder, xcode
        self.root = f"{folder}/.stoke/{NAME}"
        self.session = f"{self.root}/session"
        self.elsewhere = f"{folder}/elsewhere"
        self.asked = 0
        os.makedirs(f"{self.root}/loader")
        os.makedirs(self.elsewhere)
        for name, text in {**FILES, **files}.items():
            self.write(name, text)
        names = ["scheme", "bundleId", "module", "compileCondition", "redrawNotification"]
        self.write(".stoke.json", json.dumps({name: NAME for name in names}))
        # The loader for the simulator, which `start` compiles once: the app here has its own.
        loader = hashlib.sha256(xcode.sdk.encode())
        for name in ["StokeLoader.m", "StokeTree.m"]:
            with open(f"Sources/stoke/Loader/{name}", "rb") as file:
                loader.update(file.read())
        self.write(f".stoke/{NAME}/loader/StokeLoader-{loader.hexdigest()[:16]}.dylib", "")

    def path(self, name):
        return f"{self.folder}/{name}"

    def write(self, name, text):
        save(self.path(name), text)

    def stoke(self, *words):
        """Runs a command of stoke: its exit code and what it prints."""
        done = subprocess.run(
            [STOKE, *words, "--settings", self.path(".stoke.json")], stdin=subprocess.DEVNULL, capture_output=True,
            text=True, env={**os.environ, "DEVELOPER_DIR": self.xcode.developer})
        return done.returncode, done.stdout + done.stderr

    def start(self, elsewhere=False):
        return self.stoke("start", "--device", self.elsewhere if elsewhere else self.folder)

    def start_unwatched(self):
        """`stoke start`, killed after it began its watcher and before that watcher holds the lock."""
        self.next_launch("unwatched")
        start = subprocess.Popen(
            [STOKE, "start", "--device", self.folder, "--settings", self.path(".stoke.json")], stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            env={**os.environ, "DEVELOPER_DIR": self.xcode.developer})

        def watcher_reads():
            # Refused until the watcher has the pipe open for reading.
            try:
                self.late = os.open(self.path(".stoke.json"), os.O_WRONLY | os.O_NONBLOCK)
            except OSError:
                return False
            return True

        self.until("the app", lambda: os.path.exists(self.path("settings")))
        self.until("the watcher to read its settings", watcher_reads)
        self.late_watcher = int(run("pgrep", "-P", str(start.pid)))
        start.kill()
        start.wait()
        os.rename(self.path("settings"), self.path(".stoke.json"))

    def late_watcher_begins(self):
        """The watcher of `start_unwatched` gets its settings. Returns once it watches or has ended."""
        watching = self.count("watching")
        with open(self.path(".stoke.json"), "rb") as settings:
            os.write(self.late, settings.read())
        os.close(self.late)
        self.until("the late watcher to watch or end", lambda: not runs(self.late_watcher) or (
            self.count("watching") > watching))

    def next_build(self, ends):
        """What xcodebuild does the next time stoke runs it. The build after that works."""
        assert ends in BUILDS, ends
        self.write("next-build", ends)

    def next_launch(self, ends, elsewhere=False):
        """`uninstalled`: simctl does not install the app. `refused`: it does not start it. `crashes`: the app ends as it
        starts. `unwatched`: the app starts, and the watcher that stoke begins next waits for its settings."""
        assert ends in ["uninstalled", "refused", "crashes", "unwatched"], ends
        self.write("elsewhere/next-launch" if elsewhere else "next-launch", ends)

    def events(self):
        try:
            with open(f"{self.session}/events.jsonl") as log:
                return [json.loads(line) for line in log if line.endswith("\n")]
        except FileNotFoundError:
            return []

    def count(self, event):
        return sum(e["event"] == event for e in self.events())

    def number(self, name):
        """The process in a file: the watcher's or the app's, or None once it ended."""
        try:
            with open(name) as file:
                pid = int(file.read())
            os.kill(pid, 0)
            return pid
        except (FileNotFoundError, ProcessLookupError, ValueError):
            return None

    def app_on(self, simulator):
        return self.number(f"{simulator}/app.pid")

    @property
    def apps(self):
        """Every app that runs. stoke leaves one at most."""
        return [app for app in [self.app_on(self.folder), self.app_on(self.elsewhere)] if app]

    @property
    def app(self):
        return next(iter(self.apps), None)

    @property
    def watcher(self):
        return self.number(f"{self.root}/watcher.lock")

    def shown(self):
        """What the app runs now, in its own words."""
        self.asked += 1
        self.write(f".stoke/{NAME}/session/ask", str(self.asked))

        def answer():
            try:
                with open(f"{self.session}/shown") as file:
                    return json.load(file)
            except FileNotFoundError:
                return {}

        self.until("the app to say what it runs", lambda: answer().get("ask") == str(self.asked))
        return answer()

    def until(self, what, happened, seconds=120):
        deadline = time.time() + seconds
        while not happened():
            if time.time() > deadline:
                raise SystemExit(f"{self.folder}: waited {seconds} s for {what}; the log is {self.events()}")
            time.sleep(0.02)

    def close(self):
        for pid in filter(None, [self.watcher, *self.apps]):
            os.kill(pid, signal.SIGKILL)
        self.unlock()

    def refuse(self, name):
        """The disk refuses every write to this file of the session, until `unlock` or the build `freed`."""
        os.chflags(f"{self.root}/{name}", stat.UF_IMMUTABLE)

    def unlock(self):
        unlock(self.root)


def unlock(root):
    """Undoes what `refuse` and the build `unrestored` did."""
    built = os.listdir(f"{root}/built") if os.path.isdir(f"{root}/built") else []
    for name in ["state.json", "session/control.json", *(f"built/{name}" for name in built)]:
        if os.path.exists(f"{root}/{name}"):
            os.chflags(f"{root}/{name}", 0)


def asked_for(folder, name, only=""):
    """The word a case left for a stand-in, which holds for one run. With `only`, any other word stays."""
    try:
        with open(f"{folder}/{name}") as file:
            word = file.read()
        if only and word != only:
            return ""
        os.remove(f"{folder}/{name}")
        return word
    except FileNotFoundError:
        return ""


def swift_files(folder):
    return sorted(f"{folder}/{name}" for name in os.listdir(folder) if name.endswith(".swift"))


def compiled(shared, folder, xcode):
    """The app and the Swift module of the files on disk, compiled once for each text they have."""
    texts = hashlib.sha256()
    for path in swift_files(folder):
        with open(path, "rb") as file:
            texts.update(os.path.basename(path).encode() + b"\0" + file.read() + b"\0")
    build = f"{shared}/built/{texts.hexdigest()[:16]}"
    if not os.path.isdir(build):
        partial = f"{build}.{os.getpid()}"
        os.makedirs(f"{partial}/{NAME}.app")
        run(xcode["swiftc"], *xcode["flags"], "-parse-as-library", "-module-name", NAME, "-Xfrontend",
            "-enable-implicit-dynamic", "-Xfrontend", "-enable-private-imports", "-Xlinker", "-export_dynamic",
            "-emit-module", "-emit-module-path", f"{partial}/{NAME}.swiftmodule", "-emit-executable",
            *swift_files(folder), f"{shared}/loader.o", "-o", f"{partial}/{NAME}.app/{NAME}")
        with open(f"{partial}/{NAME}.app/Info.plist", "w") as file:
            file.write(f'<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>{NAME}</string>'
                       f"<key>CFBundleExecutable</key><string>{NAME}</string></dict></plist>\n")
        try:
            os.rename(partial, build)
        except OSError:  # another case compiled the same files meanwhile
            shutil.rmtree(partial)
    return build


def xcodebuild(shared, real, words):
    if words[-2:] == ["-find", "simctl"]:
        return print(f"{shared}/Xcode.app/Contents/Developer/usr/bin/simctl")
    if words[:1] != ["build"]:  # xcrun asks for tools and SDKs
        os.environ["DEVELOPER_DIR"] = real
        os.execv(f"{real}/usr/bin/xcodebuild", ["xcodebuild", *words])
    products = words[words.index("-derivedDataPath") + 1]
    root = os.path.dirname(products)
    folder = os.path.dirname(os.path.dirname(root))
    with open(f"{shared}/xcode.json") as file:
        xcode = json.load(file)
    ends = asked_for(folder, "next-build") or "works"
    module = f"{products}/Build/Intermediates.noindex/{NAME}.swiftmodule"
    app = f"{products}/Build/Products/Debug-iphonesimulator/{NAME}.app"
    sources = f"{products}/{NAME}.SwiftFileList"

    def stop_stoke():
        os.kill(os.getppid(), signal.SIGKILL)
        sys.exit(1)

    if ends == "compile":
        print(f"{folder}/Badge.swift:3:9: error: this build does not compile")
        sys.exit(65)
    if ends == "killed-early":
        stop_stoke()
    if ends == "freed":
        unlock(root)
    build = compiled(shared, folder, xcode)
    for path in [module, app]:
        os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(sources, "w") as file:
        file.writelines(f"{path}\n".replace(" ", "\\ ") for path in swift_files(folder))
    shutil.copy(f"{build}/{NAME}.swiftmodule", module)
    shutil.rmtree(app, ignore_errors=True)
    if ends == "killed-half":
        stop_stoke()
    if ends in ["link", "unrestored"]:
        if ends == "unrestored":
            for name in os.listdir(f"{root}/built"):
                os.chflags(f"{root}/built/{name}", stat.UF_IMMUTABLE)
        print("error: the app does not link")
        sys.exit(65)
    shutil.copytree(f"{build}/{NAME}.app", app)
    if ends == "unrecorded":
        os.mkdir(f"{app}/stoke-source-id")  # where stoke writes a file, once it has recorded the rest
    if ends == "killed-late":
        stop_stoke()
    if ends == "met":
        with open(f"{folder}/met", "w"):
            pass
        while os.path.exists(f"{folder}/met"):
            time.sleep(0.02)
    if ends == "script":
        print("error: the last script failed")
        sys.exit(65)
    command = [xcode["edits"], "-module-name", NAME, *xcode["flags"], f"@{sources}", "-emit-module-path", module]
    print("    builtin-SwiftDriver -- " + " ".join(shlex.quote(word) for word in command))


def simctl(shared, real, words):
    if words[0] == "install":
        folder, app = words[1:3]
        if asked_for(folder, "next-launch", only="uninstalled"):
            print("the simulator does not install the app")
            sys.exit(1)
        shutil.rmtree(f"{folder}/installed", ignore_errors=True)
        shutil.copytree(app, f"{folder}/installed/{NAME}.app")
    if words[0] == "launch":
        folder = words[2]
        ends = asked_for(folder, "next-launch")
        if ends == "refused":
            print("the simulator does not start the app")
            sys.exit(1)
        stop(folder)
        environment = {**os.environ, "STOKE_SESSION": os.environ["SIMCTL_CHILD_STOKE_SESSION"]}
        program = ["/usr/bin/true"] if ends == "crashes" else [f"{folder}/installed/{NAME}.app/{NAME}"]
        app = subprocess.Popen(
            program, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            start_new_session=True)
        with open(f"{folder}/app.pid", "w") as file:
            file.write(str(app.pid))
        with open(f"{folder}/launches", "a") as file:
            file.write(f"{app.pid}\n")
        if ends == "unwatched":
            # `start` has read its settings. Its watcher reads them anew, and a pipe makes it wait there.
            os.rename(f"{folder}/.stoke.json", f"{folder}/settings")
            os.mkfifo(f"{folder}/.stoke.json")
        print(f"{NAME}: {app.pid}")
    if words[0] == "terminate":
        stop(words[1])


def stop(folder):
    try:
        with open(f"{folder}/app.pid") as file:
            os.kill(int(file.read()), signal.SIGKILL)
    except (FileNotFoundError, ProcessLookupError):
        pass
