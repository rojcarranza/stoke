/-
What `stoke wait` answers for one file, written from docs/ARCHITECTURE.md section 8, and a proof of these rules:

  1. `stoke wait` never exits 0 once the app that last reported ready has ended.
  2. Once that app has ended and no fresh rebuild is under way, `stoke wait` answers at once: 1 or 2 when that is
     the answer to this version of the file, and 3 otherwise.

It covers `WaitDecision.decide` in Sources/StokeCore/WaitDecision.swift. The proof is about this description, not
about the Swift code. What ties the two is the table `main` prints, kept as wait-answers.txt beside this file:
WaitAnswerTableTests runs the Swift code on every case in it.

`scripts/check-wait-proof.sh` checks the proof and the table; with `--write` it writes the table anew.
-/

/-- The versions of the file that matter: its text as built, and one edit of it. -/
inductive Version | built | edited
deriving DecidableEq

/-- The lines of events.jsonl since `start` that `wait` for this file reads. A generation is a number. -/
inductive Event
  | ready (thisBuild : Bool)
  | building
  | watching
  | compiling (version : Version) (generation : Nat)
  | unchanged (version : Version)
  | refused (version : Version)
  | reloaded (generation : Nat)
  | failed (generation : Nat)
  | loadFailed (generation : Nat)
deriving DecidableEq

inductive Answer | reloaded | unchanged | compileError | rebuild | stale | pending
deriving DecidableEq

def Answer.exit : Answer → Option Nat
  | .reloaded | .unchanged => some 0
  | .compileError => some 1
  | .rebuild => some 2
  | .stale => some 3
  | .pending => none

/-- What `wait` finds beside the log. -/
structure Now where
  onDisk : Version
  appRuns : Bool
  watcherRuns : Bool
  /-- The file changed before the watcher last began reading the files. -/
  changedBeforeWatching : Bool

/-- The events after the last `ready`, and whether that `ready` named this session's build. -/
def sinceReady : List Event → Option (Bool × List Event)
  | [] => none
  | e :: rest =>
    match sinceReady rest, e with
    | some found, _ => some found
    | none, .ready thisBuild => some (thisBuild, rest)
    | none, _ => none

/-- The version the watcher starts on with this event. -/
def Event.starts : Event → Option Version
  | .compiling v _ | .unchanged v | .refused v => some v
  | _ => none

def Event.aboutTheFile : Event → Bool
  | .ready _ | .building | .watching => false
  | _ => true

/-- The event the watcher last started a version with, and the events after it. -/
def lastStart : List Event → Option (Event × List Event)
  | [] => none
  | e :: rest =>
    match lastStart rest with
    | some found => some found
    | none => if e.starts.isSome then some (e, rest) else none

/-- What the loader or linker wrote for generation `g`. -/
def outcome (g : Nat) : List Event → Option Answer
  | [] => none
  | .reloaded n :: rest => if n = g then some .reloaded else outcome g rest
  | .failed n :: rest => if n = g then some .compileError else outcome g rest
  | .loadFailed n :: rest => if n = g then some .rebuild else outcome g rest
  | _ :: rest => outcome g rest

/-- "When its digest is the file's digest, the answer is that event, or the outcome of its generation." -/
def fileAnswer (onDisk : Version) (since : List Event) : Option Answer :=
  match lastStart since with
  | some (.compiling v g, rest) => if v = onDisk then outcome g rest else none
  | some (.unchanged v, _) => if v = onDisk then some .unchanged else none
  | some (.refused v, _) => if v = onDisk then some .rebuild else none
  | _ => none

/-- Exit 0 says the app runs this version now. Once that app ended, `wait` waits for a fresh rebuild that is under
way and otherwise says the app ended. -/
def standing (now : Now) (building : Bool) (a : Answer) : Answer :=
  if a.exit = some 0 ∧ now.appRuns = false then (if building then .pending else .stale) else a

def waitAnswer (log : List Event) (now : Now) : Answer :=
  match sinceReady log with
  | none => if .building ∈ log then .pending else .stale
  | some (thisBuild, since) =>
    let building : Bool := .building ∈ since
    standing now building <|
      if thisBuild = false ∧ building = false then .stale
      else match fileAnswer now.onDisk since with
        | some a => a
        | none =>
          if building then .pending
          else if now.onDisk = .built ∧ since.any Event.aboutTheFile = false then .unchanged
          else if now.appRuns = false then .stale
          else if now.watcherRuns = false then .stale
          else if .watching ∈ since ∧ now.changedBeforeWatching = true
              ∧ since.any (·.starts = some now.onDisk) = false then .stale
          else .pending

theorem standing_zero {now : Now} {building : Bool} {a : Answer}
    (h : (standing now building a).exit = some 0) : now.appRuns = true := by
  cases hr : now.appRuns <;> cases a <;> cases building <;> simp_all [standing, Answer.exit]

/-- Rule 1. -/
theorem exit_zero_only_while_the_app_runs (log : List Event) (now : Now)
    (h : (waitAnswer log now).exit = some 0) : now.appRuns = true := by
  unfold waitAnswer at h
  split at h
  · split at h <;> simp [Answer.exit] at h
  · exact standing_zero h

theorem outcome_is_an_answer (g : Nat) (events : List Event) (a : Answer) (h : outcome g events = some a) :
    a = .reloaded ∨ a = .compileError ∨ a = .rebuild := by
  induction events with
  | nil => simp [outcome] at h
  | cons e rest ih =>
    cases e <;> simp only [outcome] at h <;> (try split at h) <;> simp_all

theorem fileAnswer_is_an_answer (v : Version) (since : List Event) (a : Answer) (h : fileAnswer v since = some a) :
    a = .reloaded ∨ a = .unchanged ∨ a = .compileError ∨ a = .rebuild := by
  unfold fileAnswer at h
  split at h <;> (try split at h) <;> simp_all
  rcases outcome_is_an_answer _ _ _ h with r | r | r <;> simp [r]

/-- Rule 2. -/
theorem an_ended_app_is_answered_at_once (log : List Event) (now : Now) (thisBuild : Bool) (since : List Event)
    (reported : sinceReady log = some (thisBuild, since)) (noRebuild : Event.building ∉ since)
    (ended : now.appRuns = false) :
    waitAnswer log now = .stale
      ∨ ((waitAnswer log now = .compileError ∨ waitAnswer log now = .rebuild)
          ∧ fileAnswer now.onDisk since = some (waitAnswer log now)) := by
  cases thisBuild
  · simp [waitAnswer, reported, noRebuild, standing, Answer.exit]
  · cases hf : fileAnswer now.onDisk since with
    | none =>
      cases onDisk : now.onDisk <;> cases mentioned : since.any Event.aboutTheFile
        <;> simp_all [waitAnswer, standing, Answer.exit]
    | some a =>
      rcases fileAnswer_is_an_answer _ _ _ hf with h | h | h | h
        <;> simp [waitAnswer, reported, noRebuild, hf, ended, standing, h, Answer.exit]

/-- The rules are not met by never answering 0: a file nobody edited answers 0 while the app runs. -/
example : (waitAnswer [.ready true, .watching] ⟨.built, true, true, true⟩).exit = some 0 := by decide

/-- Every log of up to `length` more events that the watcher and the loader can write: the watcher numbers
generations from 1 after each `ready`, and each compiled generation gets at most one outcome. -/
def logs (length compiled : Nat) (unanswered : List Nat) : List (List Event) :=
  match length with
  | 0 => [[]]
  | length + 1 =>
    let next := compiled + 1
    [[]]
      ++ [true, false].flatMap (fun b => (logs length 0 []).map (.ready b :: ·))
      ++ [.building, .watching, .unchanged .built, .unchanged .edited, .refused .built, .refused .edited].flatMap
        (fun e => (logs length compiled unanswered).map (e :: ·))
      ++ [.built, .edited].flatMap
        (fun v => (logs length next (next :: unanswered)).map (.compiling v next :: ·))
      ++ unanswered.flatMap (fun g => [.reloaded g, .failed g, .loadFailed g].flatMap
        (fun e => (logs length compiled (unanswered.erase g)).map (e :: ·)))

def Version.word : Version → String | .built => "built" | .edited => "edited"

def Event.word : Event → String
  | .ready true => "ready"
  | .ready false => "ready-other-build"
  | .building => "building"
  | .watching => "watching"
  | .compiling v g => s!"compiling-{v.word}-{g}"
  | .unchanged v => s!"unchanged-{v.word}"
  | .refused v => s!"refused-{v.word}"
  | .reloaded g => s!"reloaded-{g}"
  | .failed g => s!"failed-{g}"
  | .loadFailed g => s!"load-failed-{g}"

def Answer.letter : Answer → String
  | .reloaded => "R" | .unchanged => "U" | .compileError => "1" | .rebuild => "2" | .stale => "3" | .pending => "."

def row (log : List Event) : String :=
  let answers := [Version.built, .edited].flatMap fun onDisk => [true, false].flatMap fun appRuns =>
    [true, false].flatMap fun watcherRuns => [true, false].map fun changedBeforeWatching =>
      (waitAnswer log ⟨onDisk, appRuns, watcherRuns, changedBeforeWatching⟩).letter
  String.join answers ++ " " ++ " ".intercalate (log.map Event.word)

/-- Prints the table, one log per line after its 16 answers (R reloaded, U unchanged, 1, 2 and 3 the exit codes, a
dot no answer yet), in the order `row` lists them: every log of up to two events with no `ready`, of up to `length`
events after a `ready` of this session's build, and of one fewer after a `ready` of another build. -/
def main (arguments : List String) : IO Unit := do
  let length := (arguments.head?.bind String.toNat?).getD 3
  for log in (logs 2 0 []).filter (fun log => (sinceReady log).isNone) do IO.println (row log)
  for log in logs length 0 [] do IO.println (row (.ready true :: log))
  for log in logs (length - 1) 0 [] do IO.println (row (.ready false :: log))

#print axioms exit_zero_only_while_the_app_runs
#print axioms an_ended_app_is_answered_at_once
