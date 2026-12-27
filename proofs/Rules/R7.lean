/-!
R7: A command never reads the process number a past watcher left, and its look never makes a starting watcher fail,
when the watcher is newer than stoke 0.2.1.

The definitions say how a session's watcher and the commands that look for it share `watcher.lock` and
`watcher.lock.guard`, in the words of docs/ARCHITECTURE.md section 8. The theorem holds for any number of watchers and
commands, each taking its file calls in any order among those of the others, and ending at any of them.

It covers `WatcherLock` in Sources/StokeCore/WatcherLock.swift, and the commands and the watcher that use it in
Sources/stoke/Commands.swift and Sources/stoke/main.swift. WatcherLockTests runs the two orders that broke the rule
before the guard existed.

What it takes as given: the kernel drops both locks of a process as it ends, no process number is used twice, and the
command is as new as the watcher. A command that looks more than once is several commands here.
-/

/-- A watcher or a command that looks for one. A watcher's number is its process number. -/
inductive Process | watcher (number : Nat) | command (number : Nat)
deriving DecidableEq

/-- What `watcher.lock` holds. A watcher that ends before it has written leaves the file empty. -/
inductive File | missing | empty | number (n : Nat)
deriving DecidableEq

def File.read : File → Option Nat
  | .number n => some n
  | _ => none

/-- How far a watcher has come. `refused` keeps the watcher that held the lock then, if one did. -/
inductive Watcher | notStarted | guarded | locked | emptied | written | refused (by_ : Option Nat) | ended
deriving DecidableEq

/-- How far a command has come. `testing`: it found the lock free by taking it. `found` and `answered` keep the watcher
that held the lock when the command looked, and `answered` also the number it read. -/
inductive Command
  | idle | guarded | testing | foundNone | found (holder : Nat) | answered (holder : Nat) (number : Option Nat) | ended
deriving DecidableEq

structure State where
  /-- Who holds `watcher.lock.guard`. -/
  guard : Option Process
  /-- The watcher that holds `watcher.lock`. -/
  lock : Option Nat
  /-- The commands that hold `watcher.lock` to test it. They can share it, and a watcher cannot take it from them. -/
  testers : List Nat
  file : File
  watchers : Nat → Watcher
  commands : Nat → Command

def put {α : Type} (f : Nat → α) (i : Nat) (value : α) : Nat → α := fun j => if j = i then value else f j

/-- One file call of a process, or its end. -/
inductive Event
  | takesGuard (p : Process) | triesLock (p : Process) | dropsGuard (p : Process) | ends (p : Process)
  | empties (watcher : Nat) | writes (watcher : Nat)
  | reads (command : Nat) | letsGo (command : Nat)

/-- Whether a process has what it took the guard for: a watcher has started or failed, and a command has looked. -/
def State.isOver (s : State) : Process → Bool
  | .watcher i => match s.watchers i with
    | .written | .refused _ => true
    | _ => false
  | .command i => match s.commands i with
    | .foundNone | .answered _ _ => true
    | _ => false

/-- What an event does, or none when it cannot happen now. `newer` says which watchers are newer than stoke 0.2.1: an
older one starts without the guard. -/
def next (newer : Nat → Bool) (s : State) : Event → Option State
  | .takesGuard (.watcher i) =>
    if s.watchers i ≠ .notStarted then none
    else if newer i = false then some { s with watchers := put s.watchers i .guarded }
    else if s.guard ≠ none then none
    else some { s with guard := some (.watcher i), watchers := put s.watchers i .guarded }
  | .takesGuard (.command i) =>
    if s.commands i ≠ .idle ∨ s.guard ≠ none then none
    else some { s with guard := some (.command i), commands := put s.commands i .guarded }
  -- Neither waits for the lock, so whoever holds it, a watcher's try fails.
  | .triesLock (.watcher i) =>
    if s.watchers i ≠ .guarded then none
    else
      let s := if s.file = .missing then { s with file := .empty } else s
      if s.lock = none ∧ s.testers = [] then some { s with lock := some i, watchers := put s.watchers i .locked }
      else some { s with watchers := put s.watchers i (.refused s.lock) }
  | .triesLock (.command i) =>
    if s.commands i ≠ .guarded then none
    else if s.file = .missing then some { s with commands := put s.commands i .foundNone }
    else match s.lock with
      | none => some { s with testers := i :: s.testers, commands := put s.commands i .testing }
      | some holder => some { s with commands := put s.commands i (.found holder) }
  | .empties i =>
    if s.watchers i ≠ .locked then none
    else some { s with file := .empty, watchers := put s.watchers i .emptied }
  | .writes i =>
    if s.watchers i ≠ .emptied then none
    else some { s with file := .number i, watchers := put s.watchers i .written }
  | .reads i => match s.commands i with
    | .found holder => some { s with commands := put s.commands i (.answered holder s.file.read) }
    | _ => none
  | .letsGo i =>
    if s.commands i ≠ .testing then none
    else some { s with testers := s.testers.filter (· ≠ i), commands := put s.commands i .foundNone }
  | .dropsGuard p => if s.guard = some p ∧ s.isOver p = true then some { s with guard := none } else none
  | .ends (.watcher i) => some { s with
      guard := if s.guard = some (.watcher i) then none else s.guard
      lock := if s.lock = some i then none else s.lock
      watchers := put s.watchers i .ended }
  | .ends (.command i) => some { s with
      guard := if s.guard = some (.command i) then none else s.guard
      testers := s.testers.filter (· ≠ i)
      commands := put s.commands i .ended }

/-- No process has started, and the file holds whatever a past session left. -/
def first (file : File) : State := ⟨none, none, [], file, fun _ => .notStarted, fun _ => .idle⟩

inductive Reachable (newer : Nat → Bool) : State → Prop
  | first (file) : Reachable newer (first file)
  | step {s t} (e) : Reachable newer s → next newer s e = some t → Reachable newer t

/-- A command read another number than that of the watcher it found: one that a past watcher left, or none. -/
def ReadsAnotherNumber (s : State) : Prop :=
  ∃ command holder number, s.commands command = .answered holder number ∧ number ≠ some holder

/-- A watcher failed to start while no watcher held the lock: a command's look held it. -/
def ALookMadeAWatcherFail (s : State) : Prop := ∃ watcher, s.watchers watcher = .refused none

/-- What holds after every event when every watcher takes the guard. -/
structure Sound (s : State) : Prop where
  watcherGuard : ∀ i, s.watchers i = .guarded ∨ s.watchers i = .locked ∨ s.watchers i = .emptied →
    s.guard = some (.watcher i)
  commandGuard : ∀ i, s.commands i = .guarded ∨ s.commands i = .testing → s.guard = some (.command i)
  foundGuard : ∀ i h, s.commands i = .found h → s.guard = some (.command i)
  tester : ∀ i, i ∈ s.testers → s.commands i = .testing
  holder : ∀ i, s.lock = some i → s.watchers i = .locked ∨ s.watchers i = .emptied ∨ s.watchers i = .written
  starting : ∀ i, s.watchers i = .locked ∨ s.watchers i = .emptied → s.lock = some i
  writer : ∀ i, s.watchers i = .written → s.lock = some i ∧ s.file = .number i
  found : ∀ i h, s.commands i = .found h → s.file = .number h
  answered : ∀ i h n, s.commands i = .answered h n → n = some h
  refused : ∀ i b, s.watchers i = .refused b → b ≠ none

theorem sound_first (file : File) : Sound (first file) := by constructor <;> simp [first]

theorem sound_next {newer : Nat → Bool} (new : ∀ i, newer i = true) {s t : State} {e : Event} (h : Sound s)
    (step : next newer s e = some t) : Sound t := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _⟩ := h
  have done {u : State} (same : some u = some t) : t = u := (Option.some.inj same).symm
  have aTester : s.testers = [] ∨ ∃ i, i ∈ s.testers := by cases s.testers <;> simp
  cases e with
  | takesGuard p | triesLock p | dropsGuard p | ends p =>
    cases p <;> simp only [next, new] at step <;> (repeat' split at step) <;> first
      | contradiction
      | (rw [done step]; constructor <;> grind [put, State.isOver])
  | empties i | writes i | reads i | letsGo i =>
    simp only [next] at step
    split at step <;> first
      | contradiction
      | (rw [done step]; constructor <;> grind [put, File.read])

theorem sound {newer : Nat → Bool} (new : ∀ i, newer i = true) {s : State} (h : Reachable newer s) : Sound s := by
  induction h with
  | first file => exact sound_first file
  | step e _ step ih => exact sound_next new ih step

theorem R7 (newer : Nat → Bool) (everyWatcherIsNewer : ∀ i, newer i = true) (s : State) (h : Reachable newer s) :
    ¬ ReadsAnotherNumber s ∧ ¬ ALookMadeAWatcherFail s := by
  refine ⟨?_, ?_⟩
  · rintro ⟨i, holder, number, answered, other⟩
    exact other ((sound everyWatcherIsNewer h).answered i holder number answered)
  · rintro ⟨i, refused⟩
    exact (sound everyWatcherIsNewer h).refused i none refused rfl

/-- The state after these events, if each of them can happen. -/
def after (newer : Nat → Bool) (s : State) (events : List Event) : Option State := events.foldlM (next newer) s

theorem reachable_after {newer : Nat → Bool} {events : List Event} {s t : State} (h : Reachable newer s)
    (happen : after newer s events = some t) : Reachable newer t := by
  induction events generalizing s with
  | nil => simp only [after, List.foldlM_nil, Option.pure_def, Option.some.injEq] at happen; exact happen ▸ h
  | cons e rest ih =>
    simp only [after, List.foldlM_cons, Option.bind_eq_bind, Option.bind_eq_some_iff] at happen
    obtain ⟨u, step, rest⟩ := happen
    exact ih (h.step e step) rest

def start (i : Nat) : List Event :=
  [.takesGuard (.watcher i), .triesLock (.watcher i), .empties i, .writes i, .dropsGuard (.watcher i)]

/-- The rule is not met by finding no watcher and refusing none: over number 7 of a past watcher, a command finds
watcher 1 by its number, and watcher 1 refuses watcher 2. -/
example : ∃ s, Reachable (fun _ => true) s ∧ s.commands 0 = .answered 1 (some 1) ∧ s.watchers 2 = .refused (some 1) := by
  let events := start 1 ++ [.takesGuard (.command 0), .triesLock (.command 0), .reads 0, .dropsGuard (.command 0),
    .takesGuard (.watcher 2), .triesLock (.watcher 2)]
  exact ⟨_, reachable_after (events := events) (.first (.number 7)) rfl, rfl, rfl⟩

/-- Both halves need the rule's condition. Over a watcher of stoke 0.2.1 that has not written yet a command reads the
past number, and a command's look refuses such a watcher. -/
example : (∃ s, Reachable (fun _ => false) s ∧ ReadsAnotherNumber s)
    ∧ ∃ s, Reachable (fun _ => false) s ∧ ALookMadeAWatcherFail s := by
  let look : List Event := [.takesGuard (.command 0), .triesLock (.command 0)]
  let starts : List Event := [.takesGuard (.watcher 1), .triesLock (.watcher 1)]
  exact ⟨⟨_, reachable_after (events := starts ++ look ++ [.reads 0]) (.first (.number 7)) rfl,
      0, 1, some 7, rfl, by decide⟩,
    ⟨_, reachable_after (events := look ++ starts) (.first (.number 7)) rfl, 1, rfl⟩⟩
