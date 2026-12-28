"""Answers each case of R2.txt with the shipped stoke: writes the file before and after the edit as Swift, lets
stoke's watcher find the edit, and asks `stoke wait`. The compiler only says that it was asked, and refuses.

A case is `<file as built> => <file as edited>`, in the words that proofs/cases/R2.lean reads too:
  none                                                     the file was not part of the hot build
  import <module>, top <n>                                 an import, a global
  <kind> <name> <header> [<T> | where | of-generic] { }    a type or an extension, with its members
  <kind> <name> <signature> <body> [<T> | some | where]    a member
A number picks one of the texts below, and the same number is always the same text.
"""

import sys
from concurrent.futures import ThreadPoolExecutor

from session import ScratchFolder, Session

HEADERS = ["", ": Sendable", ": Sendable, Equatable"]
RETURNS = ["Int", "String", "Double", "Int", "Int"]
STORED = [
    "var {} = 0", "var {} = 1", "let {} = 0", "@Published var {} = 0",
    "var {} = {{ let two = 3 - 1; return two }}()", "var {} = {{ let two = 3\n-1; return two }}()",
    "var {} = 0 {{ didSet {{ print(0) }} }}",
]
CASES = ["case {}", "case {}(Int)", "indirect case {}"]
# Body 2 has the same tokens as body 0, and other code.
BODIES = ["let total = 3 - step\nreturn total", "let total = 4 - step\nreturn total", "let total = 3\n-step\nreturn total"]
OTHERS = {
    "init()": "init() {{ print({}) }}", "init(_:)": "init(_ title: String) {{ print({}) }}",
    "deinit": "deinit {{ print({}) }}", "subscript(_:)": "subscript(_ index: Int) -> Int {{ {} }}",
    "Length": "typealias Length = Array<Int>.Index{}",
}


def function(name, signature, body, flag):
    base, labels = name[:-1].split("(")
    labels = labels.split(":")[:-1]
    kinds = ["some Equatable" if flag == "some" else RETURNS[signature]] * len(labels)
    parameters = ", ".join(f"{label} value{i}: {kind}" for i, (label, kind) in enumerate(zip(labels, kinds)))
    return (
        ("static " if signature == 4 else "") + f"func {base}{'<T>' if flag == '<T>' else ''}({parameters})"
        + (" throws" if signature == 3 else "") + f" -> {RETURNS[signature]}"
        + (" where Self: Sendable" if flag == "where" else "") + f" {{\n{BODIES[body]}\n}}")


def computed(name, signature, body):
    # Body 3 and up are the first ones again, with the getter spelled out.
    plain, get = BODIES[body % 3], f"get {{\n{BODIES[body % 3]}\n}}"
    if signature == 2:
        plain = f"{get}\nset {{ print(newValue) }}"
    elif signature == 3:
        plain = get.replace("get", "get throws", 1)
    elif body > 2:
        plain = get
    return ("static " if signature == 4 else "") + f"var {name}: {RETURNS[signature]} {{\n{plain}\n}}"


def member(kind, name, signature, body, flag):
    if kind == "function":
        return function(name, signature, body, flag)
    if kind == "computed":
        return computed(name, signature, body)
    if kind == "stored":
        return STORED[signature].format(name)
    if kind == "enumCase":
        return CASES[signature].format(name)
    if kind == "nestedType":
        return f"struct {name} {{\nvar size = {signature}\n}}"
    if kind == "block":
        return f"#if DEBUG\nvar flag = {signature}\n#endif"
    return OTHERS[name].format(signature if name != "Length" else ["", ".Magnitude"][signature])


def swift(words, number):
    """The file as Swift, and the names it extends. Every type is named after its case, since all cases are one app."""
    words, lines, extended, declared = list(words), [], {}, set()
    while words:
        kind, name = words.pop(0), words.pop(0)
        if kind == "import":
            lines.append(f"@preconcurrency import {name[1:]}" if name.startswith("@") else f"import {name}")
            continue
        if kind == "top":
            lines.append(f"let spare{number} = {name}")
            continue
        header, flag, name = HEADERS[int(words.pop(0))], "", f"{name}{number}"
        if words[0] != "{":
            flag = words.pop(0)
        words.pop(0)
        if kind == "extension":
            extended[name] = flag == "of-generic"
        else:
            declared.add(name)
        where = " where Self: Sendable" if flag == "where" else ""
        lines.append(f"{kind} {name}{'<T>' if flag == '<T>' else ''}{header}{where} {{")
        while words[0] != "}":
            fields, member_flag = [words.pop(0) for _ in range(4)], ""
            if words[0] in ["<T>", "some", "where"]:
                member_flag = words.pop(0)
            lines += member(fields[0], fields[1], int(fields[2]), int(fields[3]), member_flag).split("\n")
        words.pop(0)
        lines.append("}")
    return lines, {name: generic for name, generic in extended.items() if name not in declared}


def answer(session, path):
    code, said = session.wait(path)
    compiled = any(e["event"] == "compiling" and e["file"] == path for e in session.events())
    # So that a refusal for want of the file as built never passes for the edit check's own.
    unknown = "not part of the hot build" in said
    if code == 2 and not compiled and unknown == (path not in session.state["builtDigests"]):
        return "rebuild needed"
    if code == 0 and not compiled:
        return "unchanged"
    # The compiler here refuses without a word, so an error with a place is a syntax error that the edit check found.
    if code == 1 and compiled and ": error: " not in said:
        return "loads"
    return f"exit {code}, compiled: {compiled}: {said}".replace("\n", " ")


cases = [line.split(" => ") for line in sys.stdin.read().splitlines()]
built, edited = {}, {}
for number, (before, after) in enumerate(cases):
    name = f"Case{number}.swift"
    if before != "none":
        lines, extended = swift(before.split(), number)
        built[name] = "\n".join(lines) + "\n"
        for base, generic in extended.items():
            built[f"{base}.swift"] = f"struct {base}{'<T>' if generic else ''} {{}}\n"
    # A comment and more space on every line: every case is an edit, and none of it is code.
    edited[name] = "".join(f"    {line}  // edited\n" for line in swift(after.split(), number)[0])

with ScratchFolder() as folder:
    session = Session(folder, built)
    try:
        paths = [session.write(name, text) for name, text in edited.items()]
        session.watch()
        with ThreadPoolExecutor(4) as pool:
            for line in pool.map(lambda path: answer(session, path), paths):
                print(line)
    finally:
        session.close()
