"""stoke's own watcher and `stoke wait`, with a compiler that is held up, then one that ends while no app loads."""
import os, sys, time
sys.path.insert(0, os.environ["CASES"])
from developer import DeveloperSession
from session import ScratchFolder
CARD = 'struct Card {\n    var title: String { "Card" }\n}\n'
with ScratchFolder() as folder:
    s = DeveloperSession(folder, {"Card.swift": CARD})
    try:
        s.on("compile", f"while [ ! -f '{folder}/go' ]; do sleep 0.05; done")
        s.watch()
        path = s.write("Card.swift", CARD.replace('"Card"', '"Edited"'))
        s.until("the compile", lambda: s.last("compiling"))
        print("the watcher's note:", {k: v for k, v in s.last("compiling").items() if k in ("event", "generation")})
        def ask(what, timeout):
            code, said = s.wait(path, timeout)
            print(f"\n{what}\n$ stoke wait Card.swift --timeout {timeout}\n{said.replace(folder + '/', '')}exit {code}")
        ask("The compile is held up:", 3)
        open(f"{folder}/go", "w").close()
        s.until("the bundle", lambda: os.path.exists(f"{s.drop}/gen-1.bundle"))
        ask("The compile has ended, and the app has not loaded the bundle:", 1)
        s.load(1)
        ask("The app has loaded it:", 1)
    finally:
        s.close()
