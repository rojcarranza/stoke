import Rules.R7

/-! Answers each case of R7.txt with the definitions that R7 is proved for. R7.py describes the words of a case.

Process 0 is the past watcher. The others are numbered in the order in which a case first names them. -/

def files : List (String × File) := [("missing", .missing), ("empty", .empty), ("past", .number 0)]

/-- Which commands say no more than whether a watcher runs. -/
def tellsOnlyWhether (name : String) : Bool := name.startsWith "wait" || name.startsWith "half"

structure Case where
  state : State
  names : List String

def Case.number (c : Case) (name : String) : Nat := c.names.idxOf name

def Case.name (c : Case) (number : Nat) : String := c.names.getD number "nobody"

def process (name : String) (number : Nat) : Process :=
  if name.startsWith "w" && !name.startsWith "wait" then .watcher number else .command number

/-- The next event of a process, in the order its code takes them, or none when it has no more. -/
def nextEvent (s : State) (p : Process) : Option Event :=
  let last := if s.guard = some p then some (.dropsGuard p) else none
  match p with
  | .watcher i => match s.watchers i with
    | .notStarted => some (.takesGuard p)
    | .guarded => some (.triesLock p)
    | .locked => some (.empties i)
    | .emptied => some (.writes i)
    | .written | .refused _ => last
    | .ended => none
  | .command i => match s.commands i with
    | .idle => some (.takesGuard p)
    | .guarded => some (.triesLock p)
    | .testing => some (.letsGo i)
    | .found _ => some (.reads i)
    | .foundNone | .answered _ _ => last
    | .ended => none

def Case.concludes (c : Case) (name : String) : Process → String
  | .watcher i => if c.state.watchers i = .written then "watches" else "fails"
  | .command i => match c.state.commands i with
    | .answered _ (some number) => if tellsOnlyWhether name then "finds one" else s!"finds {c.name number}"
    | _ => "finds none"

/-- What came of an event, from the state after it. -/
def Case.told (c : Case) (name : String) : Event → String
  | .takesGuard _ => "takes the guard"
  | .triesLock (.watcher i) => if c.state.lock = some i then "takes the lock" else "is refused"
  | .triesLock (.command i) => match c.state.commands i with
    | .testing => "finds it free"
    | .found _ => "finds it held"
    | _ => "finds no file"
  | .empties _ => "empties the file"
  | .writes i => s!"writes {c.name i}"
  | .reads i => match c.state.commands i with
    | .answered _ (some number) => s!"reads {c.name number}"
    | _ => "reads nothing"
  | .letsGo _ => "lets go of the lock"
  | .dropsGuard p => s!"drops the guard, {c.concludes name p}"
  | .ends _ => "ends"

def Case.step (c : Case) (word : String) : Except String (Case × String) := do
  let name := (word.dropEndWhile fun letter => letter = '!' || letter = '+').toString
  let c := if c.names.contains name then c else { c with names := c.names ++ [name] }
  let p := process name (c.number name)
  -- What a watcher starts holds neither lock, so nothing changes.
  if word.endsWith "+" then return (c, "compiles")
  let some event := if word.endsWith "!" then some (.ends p) else nextEvent c.state p | return (c, "is over")
  match next (fun _ => true) c.state event with
  | some state =>
    let c := { c with state }
    return (c, c.told name event)
  | none => match event with
    | .takesGuard _ => return (c, "waits")
    | _ => throw s!"{word} cannot happen"

def reply (line : String) : Except String String := do
  let file :: words := line.splitOn " " | throw "no words"
  let some file := files.lookup file | throw s!"{file} is no file"
  let mut c : Case := ⟨first file, ["past"]⟩
  let mut said := []
  for word in words do
    let (after, told) ← c.step word
    c := after
    said := told :: said
  return "; ".intercalate said.reverse

partial def main : IO UInt32 := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return 0
  match reply line.trimAscii.toString with
  | .ok said => IO.println said
  | .error why => IO.eprintln s!"{why}: {line}"; return 1
  main
