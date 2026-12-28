"""A stand-in for Xcode and the simulator, so that the shipped stoke runs its own `start`, `relaunch` and fresh rebuild
in seconds and without either. DEVELOPER_DIR points stoke's calls at small scripts: the build makes an app folder, a
launch starts a small Mac program as the app and writes the loader's `ready`, and a compile makes an empty file.
Everything else is stoke's own."""

import contextlib
import os
import re
import shlex
import signal
import subprocess

from session import SCHEME, STOKE, Session

BUILD = """#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" != -derivedDataPath ] || derived=$2; shift; done
app="$derived/Build/Products/Debug-iphonesimulator/{scheme}.app"
mkdir -p "$app"
cp {folder}/Info.plist "$app"
cat {folder}/driver-line
. {folder}/build.sh
"""

SIMCTL = """#!/bin/sh
case "$1" in
  install)
    . {folder}/install.sh
    cp "$3/stoke-source-id" {folder}/installed ;;
  launch)
    [ ! -f {folder}/pid ] || kill -9 "$(cat {folder}/pid)" 2>/dev/null
    . {folder}/on_launch.sh
    sleep 3600 >/dev/null 2>&1 &
    echo $! > {folder}/pid
    perl -MTime::HiRes=time -e \
      'printf "{{\\"event\\":\\"ready\\",\\"sourceId\\":\\"%s\\",\\"pid\\":%d,\\"t\\":%.6f}}\\n", @ARGV, time' \
      "$(cat {folder}/installed)" $! >> "$SIMCTL_CHILD_STOKE_SESSION/events.jsonl"
    echo "{scheme}: $!" ;;
esac
"""

# For swiftc and clang: the file after -o, and nothing in it. A case steers the compile of an edit, not the one of the
# loader, which `start` and `relaunch` compile as a dynamic library.
COMPILE = """#!/bin/sh
[ "$1" = -dynamiclib ] || . {folder}/compile.sh
while [ $# -gt 0 ]; do [ "$1" != -o ] || : > "$2"; shift; done
"""

# /usr/bin/xcrun and /usr/bin/xcodebuild hand over to the one in DEVELOPER_DIR.
XCRUN = """#!/bin/sh
tool=$1; shift
exec {folder}/usr/bin/"$tool" "$@"
"""

INFO = """<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>{scheme}</string>
<key>CFBundleExecutable</key><string>{scheme}</string>
</dict></plist>
"""

DRIVER_LINE = (
    "    builtin-SwiftDriver -- {swiftc} -module-name {scheme} -target arm64-apple-ios17.0-simulator -sdk /none"
    " @{folder}/files -emit-module-path {folder}/{scheme}.swiftmodule\n")

STEPS = ["build", "install", "on_launch", "compile"]


def runs(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


class DeveloperSession(Session):
    """A session whose stoke finds the stand-ins in place of Xcode."""

    def __init__(self, folder, built, generation=0):
        self.tools = f"{folder}/developer"
        self.environment = {**os.environ, "DEVELOPER_DIR": self.tools, "STOKE_DEVICE": "none"}
        swiftc, sources = f"{self.tools}/usr/bin/swiftc", [f"{folder}/{name}" for name in built]
        super().__init__(folder, built, {"swiftc": swiftc, "sources": sources}, generation=generation)
        os.makedirs(f"{self.tools}/usr/bin")
        # stoke reads each path in the driver line and in the file list as a shell does.
        names = {"folder": shlex.quote(self.tools), "scheme": SCHEME, "swiftc": shlex.quote(swiftc)}
        scripts = {"xcodebuild": BUILD, "simctl": SIMCTL, "swiftc": COMPILE, "clang": COMPILE, "xcrun": XCRUN}
        for name, text in scripts.items():
            os.chmod(self.write(f"developer/usr/bin/{name}", text.format(**names)), 0o755)
        self.write("developer/Info.plist", INFO.format(**names))
        self.write("developer/driver-line", DRIVER_LINE.format(**names))
        self.write("developer/files", "".join(f"{shlex.quote(source)}\n" for source in sources))
        self.write("developer/pid", str(self.app.pid))
        for step in STEPS:
            self.on(step, "")

    def on(self, step, shell):
        """Runs `shell` in each of these steps from now on. `exit 1` there makes the step fail."""
        # Renamed into place, since the step may be reading it.
        os.replace(self.write(f"developer/{step}.new", f"{shell}\n"), f"{self.tools}/{step}.sh")

    def stoke(self, command):
        """Runs `stoke start` or `stoke relaunch`, and says whether it worked."""
        done = subprocess.run(
            [STOKE, command, "--settings", self.settings], capture_output=True, text=True, env=self.environment)
        return done.returncode == 0

    def last(self, event):
        return next((e for e in reversed(self.events()) if e["event"] == event), None)

    def load(self, generation):
        """Waits until stoke has dropped the generation and confirms it, as the loader does."""
        self.until(f"generation {generation}", lambda: os.path.exists(f"{self.drop}/gen-{generation}.bundle"))
        compiled = self.last("compiling")
        self.event("reloaded", **{key: compiled[key] for key in ["file", "digest", "generation"]})

    def end_app(self):
        with open(f"{self.tools}/pid") as file:
            pid = int(file.read())
        os.kill(pid, signal.SIGKILL)
        if pid == self.app.pid:
            self.app.wait()
        self.until("the app to end", lambda: not runs(pid))

    def stop_watcher(self):
        # Its command line names the settings file, and so do the builds that it started. The slash keeps a session in
        # `1` from ending the processes of one in `10`, which runs beside it.
        subprocess.run(["pkill", "-9", "-f", re.escape(f"{self.folder}/")], check=False)
        if self.watcher:
            self.watcher.wait()

    def close(self):
        with contextlib.suppress(ProcessLookupError):
            self.end_app()
        self.stop_watcher()
        super().close()
        subprocess.run(["chflags", "-R", "nouchg", self.root], check=True)
