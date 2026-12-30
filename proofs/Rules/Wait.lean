/-!
What `stoke wait` answers for one file, written from docs/ARCHITECTURE.md section 8. R9.lean and R10.lean prove their
rules for it. Four more rules are proved here. The first two are parts of R1 and R3 for a log of any length:

  - `stoke wait` never exits 0 once the app that last reported ready has ended.
  - Once that app has ended and no fresh rebuild is under way, `stoke wait` answers at once: 1 or 2 when that is
    the answer to this version of the file, and 3 otherwise.
  - At its timeout, `stoke wait` says that this version of the file is still compiling exactly when the watcher began
    to compile it last, that compile has not ended and the watcher has begun nothing else.
  - At its timeout, `stoke wait` says that this version of the file waits for a compile exactly when the watcher began
    last to compile another version of the file or another file, that compile has not ended, and no bundle of this
    version is waiting for the app to load it.

An edit that only a rebuild brings into the app makes `wait` ask the watcher for one, and look again. Two rules are
proved for that, for a log of any length too:

  - `wait` then holds only while the watcher runs, and a rebuild is under way or is one that the watcher takes up next.
  - It gives up on a rebuild only once the one it asked for is over, or the watcher stopped.

It needs none for exit 0: that comes from `waitAnswer` alone, whether or not a rebuild came before.

The proofs are about this description, not about the Swift code. Two things tie the two: `sh scripts/proofs.sh` runs
the built `stoke` on the cases in proofs/cases, and WaitAnswerTableTests runs `WaitDecision.decide` on the table that
proofs/cases/wait-answers.lean prints from this file, and its next steps on the one of proofs/cases/rebuild-steps.lean.
`scripts/check-wait-proof.sh` checks both tables.
-/

/-- The versions of the file that matter: its text as built, and one edit of it. -/
inductive Version | built | edited
deriving DecidableEq

/-- The lines of events.jsonl since `start` that `wait` for this file reads. A generation is a number, and so is the
reason a failed rebuild gives. -/
inductive Event
  | ready (thisBuild : Bool)
  | building
  | rebuildFailed (reason : Nat)
  | watching
  | compiling (version : Version) (generation : Nat)
  | unchanged (version : Version)
  | refused (version : Version)
  | leftBehind (version : Version)
  | reloaded (generation : Nat)
  | failed (generation : Nat)
  | loadFailed (generation : Nat)
  /-- `wait` asks the watcher for a rebuild. -/
  | asked
  /-- The watcher starts on another file, and compiles it as this generation unless it refuses it or has nothing to
  load. It matters here because the watcher does one thing at a time. -/
  | other (generation : Option Nat)
  /-- The loader, the compiler or the linker tells how another file's generation ended. -/
  | otherEnded (generation : Nat)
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

/-- What the file that `wait` is asked about is to it: a file outside the hot build, or one it cannot read. -/
inductive File | inTheHotBuild | outside | unreadable
deriving DecidableEq

/-- The events after the last `ready`, and whether that `ready` named this session's build. -/
def sinceReady : List Event → Option (Bool × List Event)
  | [] => none
  | e :: rest =>
    match sinceReady rest, e with
    | some found, _ => some found
    | none, .ready thisBuild => some (thisBuild, rest)
    | none, _ => none

/-- The version the watcher starts on with this event, or leaves behind after `relaunch`. -/
def Event.starts : Event → Option Version
  | .compiling v _ | .unchanged v | .refused v | .leftBehind v => some v
  | _ => none

/-- An event after which the app may run something else than the file as built, or the watcher took the file up. A
version left behind is neither. -/
def Event.aboutTheFile : Event → Bool
  | .ready _ | .building | .rebuildFailed _ | .watching | .leftBehind _ | .asked | .other _ | .otherEnded _ => false
  | _ => true

def Event.aboutARebuild : Event → Bool
  | .building | .rebuildFailed _ => true
  | _ => false

def Event.isOther : Event → Bool
  | .other _ => true
  | _ => false

/-- Whether the last event about a fresh rebuild is its start. -/
def rebuildStarted : List Event → Bool
  | [] => false
  | e :: rest => if rest.any Event.aboutARebuild then rebuildStarted rest else e = .building

/-- The watcher runs the fresh rebuild and writes `rebuildFailed` when it fails, so a rebuild is over once the watcher
wrote that or stopped. A rebuild that worked ends in a new `ready`. -/
def rebuildUnderWay (now : Now) (events : List Event) : Bool :=
  now.watcherRuns && rebuildStarted events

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

/-- Whether the watcher left this version behind and has started on no other since. -/
def isLeftBehind (onDisk : Version) (since : List Event) : Bool :=
  (lastStart since).any (·.1 = .leftBehind onDisk)

/-- Exit 0 says the app runs this version now. Once that app ended, `wait` waits for a fresh rebuild that is under
way and otherwise says the app ended. -/
def standing (now : Now) (building : Bool) (a : Answer) : Answer :=
  if a.exit = some 0 ∧ now.appRuns = false then (if building then .pending else .stale) else a

def waitAnswer (log : List Event) (now : Now) : Answer :=
  match sinceReady log with
  | none => if rebuildUnderWay now log then .pending else .stale
  | some (thisBuild, since) =>
    let building := rebuildUnderWay now since
    standing now building <|
      if thisBuild = false ∧ building = false then .stale
      else match fileAnswer now.onDisk since with
        | some a => a
        | none =>
          if building then .pending
          else if now.onDisk = .built ∧ since.any Event.aboutTheFile = false then .unchanged
          else if now.appRuns = false then .stale
          else if now.watcherRuns = false then .stale
          else if isLeftBehind now.onDisk since then .stale
          else .pending

/-- The events after the last `ready`, or all of them when there is none: the ones `wait` reads for a rebuild. -/
def current (log : List Event) : List Event := ((sinceReady log).map (·.2)).getD log

/-- Why a fresh rebuild gave no new app: the reason the watcher wrote, or that the watcher stopped before it ended. -/
inductive Why | wrote (reason : Nat) | watcherStopped
deriving DecidableEq

/-- Why the last fresh rebuild that failed did, among events with no `ready`. The one under way has not failed, and a
rebuild that another one follows with no word of its end was cut off with its watcher. -/
def whyIn (now : Now) : List Event → Option Why
  | [] => none
  | e :: rest =>
    match whyIn now rest with
    | some why => some why
    | none =>
      match e with
      | .rebuildFailed reason => some (.wrote reason)
      | .building => if now.watcherRuns && !rest.any Event.aboutARebuild then none else some .watcherStopped
      | _ => none

/-- What one look of `wait` gives: the answer, and the reason it prints under it as `fresh rebuild failed:`. While the
answer is `pending` nothing is printed and `wait` looks again, until its timeout ends it with exit 3. -/
structure Reply where
  answer : Answer
  why : Option Why
deriving DecidableEq

/-- A file outside the hot build needs a rebuild, and one that cannot be read has no version the app could run, whatever
the log says. -/
def reply (log : List Event) (now : Now) (file : File) : Reply where
  answer := match file with
    | .inTheHotBuild => waitAnswer log now
    | .outside => .rebuild
    | .unreadable => .stale
  why := whyIn now (current log)

/-- What `wait` says at its timeout of a version that has no answer: the watcher still compiles it, its bundle is in
drop/ and the app has not loaded it, or it waits for the compile of another version or file. -/
inductive Unanswered | compiling | notLoaded | waits
deriving DecidableEq

/-- `dropped` holds the generations whose bundle is in drop/: the watcher writes no line when a compile ends in one.
Another file may have taken the generation of this version's line: before the watcher drops a bundle, it writes
`compiling` for each file that it is about to try again. -/
def awaitsLoad (onDisk : Version) (since : List Event) (dropped : List Nat) : Bool :=
  match lastStart since with
  | some (.compiling v g, rest) => v = onDisk ∧ outcome g rest = none ∧ .other (some g) ∉ rest ∧ g ∈ dropped
  | _ => false

/-- The watcher begins a version, another file or a fresh rebuild with this line, or tells that a rebuild failed. -/
def Event.begins (e : Event) : Bool := e.starts.isSome || e.isOther || e.aboutARebuild

/-- The line the watcher last began something with, and the lines after it. -/
def lastBegun : List Event → Option (Event × List Event)
  | [] => none
  | e :: rest =>
    match lastBegun rest with
    | some found => some found
    | none => if e.begins then some (e, rest) else none

/-- The watcher does one thing at a time, so what it began last is what it does, until that has ended. -/
def unanswered (log : List Event) (now : Now) (dropped : List Nat) : Option Unanswered :=
  if awaitsLoad now.onDisk (current log) dropped then some .notLoaded
  else match lastBegun (current log) with
    | some (.compiling v g, rest) =>
      if g ∈ dropped ∨ outcome g rest ≠ none then none
      else if v = now.onDisk then some .compiling else some .waits
    | some (.other (some g), rest) => if g ∈ dropped ∨ .otherEnded g ∈ rest then none else some .waits
    | _ => none

/-- The lines that tell how a compiled generation ended: from the loader, the compiler or the linker. -/
def Event.ends (g : Nat) (e : Event) : Prop := e = .reloaded g ∨ e = .failed g ∨ e = .loadFailed g

/-- The watcher began to compile this version, and nothing after that tells that it does something else: no app reported
ready, the watcher started on no other version or file and on no rebuild, the generation has no outcome and no bundle. -/
def StillCompiling (log : List Event) (v : Version) (dropped : List Nat) : Prop :=
  ∃ before g after, log = before ++ .compiling v g :: after ∧ g ∉ dropped
    ∧ ∀ e ∈ after, (∀ b, e ≠ .ready b) ∧ e.starts = none ∧ e.aboutARebuild = false ∧ e.isOther = false ∧ ¬ e.ends g

/-- The same of another file. -/
def OtherStillCompiling (log : List Event) (dropped : List Nat) : Prop :=
  ∃ before g after, log = before ++ .other (some g) :: after ∧ g ∉ dropped
    ∧ ∀ e ∈ after, (∀ b, e ≠ .ready b) ∧ e.starts = none ∧ e.aboutARebuild = false ∧ e.isOther = false
      ∧ e ≠ .otherEnded g

/-- The watcher compiled this version last of the file's, its bundle is in drop/, and no line since tells what became of
it: no app reported ready, the generation has no outcome and no other file took it. -/
def AwaitsLoad (log : List Event) (v : Version) (dropped : List Nat) : Prop :=
  ∃ before g after, log = before ++ .compiling v g :: after ∧ g ∈ dropped
    ∧ ∀ e ∈ after, (∀ b, e ≠ .ready b) ∧ e.starts = none ∧ e ≠ .other (some g) ∧ ¬ e.ends g

theorem standing_zero {now : Now} {building : Bool} {a : Answer}
    (h : (standing now building a).exit = some 0) : now.appRuns = true := by
  cases hr : now.appRuns <;> cases a <;> cases building <;> simp_all [standing, Answer.exit]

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

theorem an_ended_app_is_answered_at_once (log : List Event) (now : Now) (thisBuild : Bool) (since : List Event)
    (reported : sinceReady log = some (thisBuild, since)) (noRebuild : rebuildUnderWay now since = false)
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

theorem sinceReady_end (before after : List Event) (none_after : ∀ e ∈ after, ∀ b, e ≠ .ready b) :
    sinceReady (before ++ after) = (sinceReady before).map fun found => (found.1, found.2 ++ after) := by
  have quiet : sinceReady after = none := by
    induction after with
    | nil => rfl
    | cons e rest ih =>
      have := ih fun other inside => none_after other (List.mem_cons_of_mem _ inside)
      cases e <;> simp_all [sinceReady]
  induction before with
  | nil => simpa [sinceReady] using quiet
  | cons e rest ih => cases hr : sinceReady rest <;> cases e <;> simp_all [sinceReady]

theorem sinceReady_none {log : List Event} (h : sinceReady log = none) : ∀ e ∈ log, ∀ b, e ≠ .ready b := by
  induction log with
  | nil => simp
  | cons e rest ih => cases hr : sinceReady rest <;> cases e <;> simp_all [sinceReady]

theorem sinceReady_some {log since : List Event} {b : Bool} (h : sinceReady log = some (b, since)) :
    (∃ before, log = before ++ since) ∧ ∀ e ∈ since, ∀ b, e ≠ .ready b := by
  induction log with
  | nil => simp [sinceReady] at h
  | cons e rest ih =>
    cases hr : sinceReady rest with
    | some found =>
      simp only [sinceReady, hr, Option.some.injEq] at h
      subst h
      obtain ⟨⟨before, split⟩, none⟩ := ih hr
      exact ⟨⟨e :: before, by rw [List.cons_append, ← split]⟩, none⟩
    | none =>
      have quiet := sinceReady_none hr
      cases e <;> simp [sinceReady, hr] at h
      obtain ⟨_, rfl⟩ := h
      exact ⟨⟨[_], rfl⟩, quiet⟩

theorem lastStart_none {events : List Event} (nothing : lastStart events = none) : ∀ e ∈ events, e.starts = none := by
  induction events with
  | nil => simp
  | cons e rest ih => cases later : lastStart rest <;> simp_all [lastStart]

theorem lastStart_some {events after : List Event} {e : Event} (found : lastStart events = some (e, after)) :
    (∃ before, events = before ++ e :: after) ∧ ∀ other ∈ after, other.starts = none := by
  induction events with
  | nil => simp [lastStart] at found
  | cons first rest ih =>
    cases later : lastStart rest with
    | some other =>
      simp only [lastStart, later, Option.some.injEq] at found
      obtain ⟨⟨before, split⟩, quiet⟩ := ih (later.trans (congrArg some found))
      exact ⟨⟨first :: before, by simp [split]⟩, quiet⟩
    | none =>
      simp only [lastStart, later, Option.ite_none_right_eq_some, Option.some.injEq, Prod.mk.injEq] at found
      obtain ⟨_, rfl, rfl⟩ := found
      exact ⟨⟨[], rfl⟩, lastStart_none later⟩

theorem lastStart_end (before after : List Event) (e : Event) (starts : e.starts.isSome = true)
    (lasting : ∀ other ∈ after, other.starts = none) : lastStart (before ++ e :: after) = some (e, after) := by
  have quiet : lastStart after = none := by
    induction after with
    | nil => rfl
    | cons first rest ih => simp_all [lastStart]
  induction before with
  | nil => simp [lastStart, quiet, starts]
  | cons first rest ih => simp [lastStart, ih]

theorem outcome_none {g : Nat} {events : List Event} : outcome g events = none ↔ ∀ e ∈ events, ¬ e.ends g := by
  induction events with
  | nil => simp [outcome]
  | cons e rest ih => cases e <;> simp [outcome, Event.ends, ih] <;> split <;> simp_all [Event.ends]

theorem lastBegun_none {events : List Event} (nothing : lastBegun events = none) : ∀ e ∈ events, e.begins = false := by
  induction events with
  | nil => simp
  | cons e rest ih => cases later : lastBegun rest <;> simp_all [lastBegun]

theorem lastBegun_some {events after : List Event} {e : Event} (found : lastBegun events = some (e, after)) :
    (∃ before, events = before ++ e :: after) ∧ ∀ other ∈ after, other.begins = false := by
  induction events with
  | nil => simp [lastBegun] at found
  | cons first rest ih =>
    cases later : lastBegun rest with
    | some other =>
      simp only [lastBegun, later, Option.some.injEq] at found
      obtain ⟨⟨before, split⟩, quiet⟩ := ih (later.trans (congrArg some found))
      exact ⟨⟨first :: before, by simp [split]⟩, quiet⟩
    | none =>
      simp only [lastBegun, later, Option.ite_none_right_eq_some, Option.some.injEq, Prod.mk.injEq] at found
      obtain ⟨_, rfl, rfl⟩ := found
      exact ⟨⟨[], rfl⟩, lastBegun_none later⟩

theorem lastBegun_end (before after : List Event) (e : Event) (begins : e.begins = true)
    (lasting : ∀ other ∈ after, other.begins = false) : lastBegun (before ++ e :: after) = some (e, after) := by
  have quiet : lastBegun after = none := by
    induction after with
    | nil => rfl
    | cons first rest ih => simp_all [lastBegun]
  induction before with
  | nil => simp [lastBegun, quiet, begins]
  | cons first rest ih => simp [lastBegun, ih]

theorem begins_nothing {e : Event} :
    e.begins = false ↔ e.starts = none ∧ e.aboutARebuild = false ∧ e.isOther = false := by
  cases e <;> simp [Event.begins, Event.starts, Event.isOther, Event.aboutARebuild]

theorem current_split (log : List Event) :
    (∃ before, log = before ++ current log) ∧ ∀ e ∈ current log, ∀ b, e ≠ .ready b := by
  unfold current
  cases h : sinceReady log with
  | none => exact ⟨⟨[], rfl⟩, by simpa using sinceReady_none h⟩
  | some found => exact sinceReady_some h

theorem current_end (before after : List Event) (noReady : ∀ e ∈ after, ∀ b, e ≠ .ready b) :
    ∃ first, current (before ++ after) = first ++ after := by
  unfold current
  rw [sinceReady_end _ _ noReady]
  cases sinceReady before <;> simp

/-- What the spec finds is there: the last thing the watcher began, for any log. -/
theorem begun_last (log : List Event) (e : Event) (after : List Event) (begins : e.begins = true) :
    lastBegun (current log) = some (e, after)
      ↔ (∃ before, log = before ++ e :: after) ∧ ∀ other ∈ after, (∀ b, other ≠ .ready b) ∧ other.begins = false := by
  constructor
  · intro found
    obtain ⟨⟨between, split⟩, quiet⟩ := lastBegun_some found
    obtain ⟨⟨first, whole⟩, noReady⟩ := current_split log
    exact ⟨⟨first ++ between, by rw [whole, split]; simp⟩,
      fun other inside => ⟨noReady other (by simp [split, inside]), quiet other inside⟩⟩
  · rintro ⟨⟨before, rfl⟩, quiet⟩
    obtain ⟨first, split⟩ := current_end before (e :: after) (by
      intro other inside b same
      rcases List.mem_cons.mp inside with rfl | inside
      · simp [same, Event.begins, Event.starts, Event.isOther, Event.aboutARebuild] at begins
      · exact (quiet other inside).1 b same)
    rw [split]
    exact lastBegun_end _ _ _ begins fun other inside => (quiet other inside).2

theorem compiling_last {log : List Event} {v : Version} {dropped : List Nat} :
    StillCompiling log v dropped
      ↔ ∃ g after, lastBegun (current log) = some (.compiling v g, after) ∧ g ∉ dropped ∧ outcome g after = none := by
  constructor
  · rintro ⟨before, g, after, split, absent, quiet⟩
    exact ⟨g, after, (begun_last _ _ _ rfl).mpr ⟨⟨before, split⟩, fun e inside => ⟨(quiet e inside).1,
      begins_nothing.mpr ⟨(quiet e inside).2.1, (quiet e inside).2.2.1, (quiet e inside).2.2.2.1⟩⟩⟩, absent,
      outcome_none.mpr fun e inside => (quiet e inside).2.2.2.2⟩
  · rintro ⟨g, after, found, absent, noEnd⟩
    obtain ⟨⟨before, split⟩, quiet⟩ := (begun_last _ _ _ rfl).mp found
    refine ⟨before, g, after, split, absent, fun e inside => ?_⟩
    obtain ⟨starts, rebuild, other⟩ := begins_nothing.mp (quiet e inside).2
    exact ⟨(quiet e inside).1, starts, rebuild, other, outcome_none.mp noEnd e inside⟩

theorem other_compiling_last {log : List Event} {dropped : List Nat} :
    OtherStillCompiling log dropped
      ↔ ∃ g after, lastBegun (current log) = some (.other (some g), after) ∧ g ∉ dropped ∧ .otherEnded g ∉ after := by
  constructor
  · rintro ⟨before, g, after, split, absent, quiet⟩
    exact ⟨g, after, (begun_last _ _ _ rfl).mpr ⟨⟨before, split⟩, fun e inside => ⟨(quiet e inside).1,
      begins_nothing.mpr ⟨(quiet e inside).2.1, (quiet e inside).2.2.1, (quiet e inside).2.2.2.1⟩⟩⟩, absent,
      fun inside => (quiet _ inside).2.2.2.2 rfl⟩
  · rintro ⟨g, after, found, absent, noEnd⟩
    obtain ⟨⟨before, split⟩, quiet⟩ := (begun_last _ _ _ rfl).mp found
    refine ⟨before, g, after, split, absent, fun e inside => ?_⟩
    obtain ⟨starts, rebuild, other⟩ := begins_nothing.mp (quiet e inside).2
    exact ⟨(quiet e inside).1, starts, rebuild, other, fun same => noEnd (same ▸ inside)⟩

theorem awaitsLoad_iff (log : List Event) (v : Version) (dropped : List Nat) :
    awaitsLoad v (current log) dropped = true ↔ AwaitsLoad log v dropped := by
  constructor
  · intro awaits
    unfold awaitsLoad at awaits
    split at awaits
    case h_2 => simp at awaits
    case h_1 w g rest found =>
      simp only [decide_eq_true_eq] at awaits
      obtain ⟨rfl, noEnd, notTaken, inDrop⟩ := awaits
      obtain ⟨⟨between, split⟩, quiet⟩ := lastStart_some found
      obtain ⟨⟨first, whole⟩, noReady⟩ := current_split log
      exact ⟨first ++ between, g, rest, by rw [whole, split]; simp, inDrop, fun e inside =>
        ⟨noReady e (by simp [split, inside]), quiet e inside, fun same => notTaken (same ▸ inside),
          outcome_none.mp noEnd e inside⟩⟩
  · rintro ⟨before, g, after, rfl, inDrop, quiet⟩
    obtain ⟨first, split⟩ := current_end before (.compiling v g :: after) (by
      intro e inside
      rcases List.mem_cons.mp inside with rfl | inside
      · simp
      · exact (quiet e inside).1)
    have found := lastStart_end first after (.compiling v g) rfl fun e inside => (quiet e inside).2.1
    have noEnd : outcome g after = none := outcome_none.mpr fun e inside => (quiet e inside).2.2.2
    have notTaken : .other (some g) ∉ after := fun inside => (quiet _ inside).2.2.1 rfl
    simp [awaitsLoad, split, found, noEnd, notTaken, inDrop]

/-- A version whose compile goes on has no bundle that waits for the app. -/
theorem compiling_awaits_no_load {log : List Event} {v : Version} {dropped : List Nat}
    (compiling : StillCompiling log v dropped) : awaitsLoad v (current log) dropped = false := by
  obtain ⟨before, g, after, rfl, absent, quiet⟩ := compiling
  obtain ⟨first, split⟩ := current_end before (.compiling v g :: after) (by
    intro e inside
    rcases List.mem_cons.mp inside with rfl | inside
    · simp
    · exact (quiet e inside).1)
  have found := lastStart_end first after (.compiling v g) rfl fun e inside => (quiet e inside).2.1
  simp [awaitsLoad, split, found, absent]

theorem still_compiling_is_said_exactly_while_it_compiles (log : List Event) (now : Now) (dropped : List Nat) :
    unanswered log now dropped = some .compiling ↔ StillCompiling log now.onDisk dropped := by
  constructor
  · intro said
    unfold unanswered at said
    split at said
    · simp at said
    · split at said
      case h_1 v g rest found =>
        split at said
        · simp at said
        · rename_i goesOn
          simp only [not_or, Decidable.not_not] at goesOn
          split at said
          · rename_i same
            exact compiling_last.mpr ⟨g, rest, same ▸ found, goesOn.1, goesOn.2⟩
          · simp at said
      case h_2 => split at said <;> simp at said
      case h_3 => simp at said
  · intro compiling
    obtain ⟨g, after, found, absent, noEnd⟩ := compiling_last.mp compiling
    simp [unanswered, compiling_awaits_no_load compiling, found, absent, noEnd]

theorem waiting_is_said_exactly_while_another_compile_goes_on (log : List Event) (now : Now) (dropped : List Nat) :
    unanswered log now dropped = some .waits
      ↔ ¬ AwaitsLoad log now.onDisk dropped
        ∧ (OtherStillCompiling log dropped ∨ ∃ v, v ≠ now.onDisk ∧ StillCompiling log v dropped) := by
  rw [← awaitsLoad_iff]
  constructor
  · intro said
    unfold unanswered at said
    split at said
    · simp at said
    · rename_i noLoad
      refine ⟨noLoad, ?_⟩
      split at said
      case h_1 v g rest found =>
        split at said
        · simp at said
        · rename_i goesOn
          simp only [not_or, Decidable.not_not] at goesOn
          split at said
          · simp at said
          · rename_i older
            exact .inr ⟨v, older, compiling_last.mpr ⟨g, rest, found, goesOn.1, goesOn.2⟩⟩
      case h_2 g rest found =>
        split at said
        · simp at said
        · rename_i goesOn
          simp only [not_or] at goesOn
          exact .inl (other_compiling_last.mpr ⟨g, rest, found, goesOn.1, goesOn.2⟩)
      case h_3 => simp at said
  · rintro ⟨noLoad, other | ⟨v, older, compiling⟩⟩
    · obtain ⟨g, after, found, absent, noEnd⟩ := other_compiling_last.mp other
      simp [unanswered, noLoad, found, absent, noEnd]
    · obtain ⟨g, after, found, absent, noEnd⟩ := compiling_last.mp compiling
      simp [unanswered, noLoad, found, absent, noEnd, older]

/-- The rules are not met by never answering 0: a file nobody edited answers 0 while the app runs. -/
example : (waitAnswer [.ready true, .watching] ⟨.built, true, true⟩).exit = some 0 := by decide

/-- Nor by waiting for ever: once a rebuild failed, a file nobody edited is answered again. -/
example : waitAnswer [.ready true, .watching, .building] ⟨.built, true, true⟩ = .pending
    ∧ waitAnswer [.ready true, .watching, .building, .rebuildFailed 0] ⟨.built, true, true⟩ = .unchanged := by decide

/-! What `wait` does about an edit that only a rebuild brings into the app, and which asks the watcher takes up. -/

inductive Step | ask | hold | answer
deriving DecidableEq

def Event.isReady : Event → Bool
  | .ready _ => true
  | _ => false

/-- `afterAsk` holds the events after the line this `wait` wrote to ask for a rebuild with this very edit, and is none
when it wrote none. -/
def rebuildStep (log : List Event) (afterAsk : Option (List Event)) (now : Now) : Step :=
  if now.watcherRuns = false then .answer
  else if rebuildUnderWay now (current log) then .hold
  else match afterAsk with
    | none => .ask
    | some after =>
      if .building ∈ after then .answer
      else if after.any Event.isReady then .ask
      else .hold

def Event.settlesAnAsk : Event → Bool
  | .building | .ready _ => true
  | _ => false

/-- Whether the watcher finds an ask to take up: one that no rebuild and no launch came after. -/
def openAsk : List Event → Bool
  | [] => false
  | e :: rest => if rest.any fun e => e.settlesAnAsk || e = .asked then openAsk rest else e = .asked

theorem an_ask_that_nothing_settled_is_open (before after : List Event)
    (unsettled : after.any Event.settlesAnAsk = false) : openAsk (before ++ .asked :: after) = true := by
  have here : ∀ after : List Event, after.any Event.settlesAnAsk = false → openAsk (.asked :: after) = true := by
    intro after
    induction after with
    | nil => intro _; rfl
    | cons e rest ih =>
      intro h
      simp only [List.any_cons, Bool.or_eq_false_iff] at h
      have open_rest := ih h.2
      cases asked : rest.any fun e => e.settlesAnAsk || e = .asked
      · by_cases e = .asked <;> simp_all [openAsk]
      · simp_all [openAsk]
  induction before with
  | nil => exact here after unsettled
  | cons e rest ih => simp_all [openAsk]

theorem a_held_wait_has_a_rebuild_coming (log : List Event) (now : Now) (afterAsk : Option (List Event))
    (mine : ∀ after, afterAsk = some after → ∃ before, log = before ++ .asked :: after)
    (held : rebuildStep log afterAsk now = .hold) :
    now.watcherRuns = true ∧ (rebuildUnderWay now (current log) = true ∨ openAsk log = true) := by
  unfold rebuildStep at held
  split at held
  · simp at held
  · rename_i runs
    refine ⟨by simpa using runs, ?_⟩
    split at held
    · rename_i underWay; exact .inl underWay
    · split at held
      · simp at held
      · rename_i after
        split at held
        · simp at held
        · rename_i noBuild
          split at held
          · simp at held
          · rename_i noReady
            obtain ⟨before, rfl⟩ := mine after rfl
            refine .inr (an_ask_that_nothing_settled_is_open before after ?_)
            simp only [List.any_eq_false]
            intro e inside
            simp only [List.any_eq_true, not_exists, not_and] at noReady
            have := noReady e inside
            cases e <;> simp_all [Event.settlesAnAsk, Event.isReady]

theorem a_wait_gives_up_only_on_a_rebuild_that_is_over (log : List Event) (now : Now)
    (afterAsk : Option (List Event)) (given_up : rebuildStep log afterAsk now = .answer) :
    now.watcherRuns = false
      ∨ (rebuildUnderWay now (current log) = false ∧ ∃ after, afterAsk = some after ∧ .building ∈ after) := by
  unfold rebuildStep at given_up
  repeat' split at given_up
  all_goals simp_all

/-- The first rule is not met by never holding, nor the second by never giving up. -/
example : rebuildStep [.ready true, .refused .edited] none ⟨.edited, true, true⟩ = .ask
    ∧ rebuildStep [.ready true, .refused .edited, .asked] (some []) ⟨.edited, true, true⟩ = .hold
    ∧ rebuildStep [.ready true, .refused .edited, .asked, .building, .rebuildFailed 0]
        (some [.building, .rebuildFailed 0]) ⟨.edited, true, true⟩ = .answer := by decide

/-! The words for a log and for what `wait` finds beside it, in docs/proofs/wait-answers.txt and in the cases of R9 and
R10, which proofs/cases/wait.py describes. No rule rests on them. -/

def Version.word : Version → String | .built => "built" | .edited => "edited"

def Event.word : Event → String
  | .ready true => "ready"
  | .ready false => "ready-other-build"
  | .building => "building"
  | .rebuildFailed _ => "rebuild-failed"
  | .watching => "watching"
  | .compiling v g => s!"compiling-{v.word}-{g}"
  | .unchanged v => s!"unchanged-{v.word}"
  | .refused v => s!"refused-{v.word}"
  | .leftBehind v => s!"left-behind-{v.word}"
  | .reloaded g => s!"reloaded-{g}"
  | .failed g => s!"failed-{g}"
  | .loadFailed g => s!"load-failed-{g}"
  | .asked => "rebuild-asked"
  | .other none => "other"
  | .other (some g) => s!"other-{g}"
  | .otherEnded g => s!"other-reloaded-{g}"

def Version.read : String → Except String Version
  | "built" => .ok .built
  | "edited" => .ok .edited
  | word => .error s!"{word} is no version"

def readNumber (word : String) : Except String Nat := word.toNat?.elim (.error s!"{word} is no number") .ok

/-- The reason of a failed rebuild is its place in the log, so that no two are the same. -/
def Event.read (place : Nat) (word : String) : Except String Event :=
  match word.splitOn "-" with
  | ["ready"] => .ok (.ready true)
  | ["ready", "other", "build"] => .ok (.ready false)
  | ["building"] => .ok .building
  | ["rebuild", "failed"] => .ok (.rebuildFailed place)
  | ["watching"] => .ok .watching
  | ["rebuild", "asked"] => .ok .asked
  | ["compiling", v, g] => return .compiling (← Version.read v) (← readNumber g)
  | ["unchanged", v] => return .unchanged (← Version.read v)
  | ["refused", v] => return .refused (← Version.read v)
  | ["left", "behind", v] => return .leftBehind (← Version.read v)
  | ["reloaded", g] => return .reloaded (← readNumber g)
  | ["failed", g] => return .failed (← readNumber g)
  | ["load", "failed", g] => return .loadFailed (← readNumber g)
  | ["other"] => .ok (.other none)
  | ["other", g] => return .other (some (← readNumber g))
  | ["other", "reloaded", g] | ["other", "failed", g] | ["other", "load", "failed", g] =>
    return .otherEnded (← readNumber g)
  | _ => .error s!"{word} is no event"

def readLog (place : Nat) : List String → Except String (List Event)
  | [] => .ok []
  | word :: rest => return (← Event.read place word) :: (← readLog (place + 1) rest)

def readEither (yes no word : String) : Except String Bool :=
  if word = yes then .ok true else if word = no then .ok false else .error s!"{word} is neither {yes} nor {no}"

def Reply.words (r : Reply) : String :=
  (match r.answer with
    | .reloaded => "exit 0, reloaded"
    | .unchanged => "exit 0, unchanged"
    | .compileError => "exit 1"
    | .rebuild => "exit 2"
    | .stale => "exit 3"
    | .pending => "waits")
  ++ match r.why with
    | none => ""
    | some (.wrote reason) => s!", fresh rebuild failed for reason {reason}"
    | some .watcherStopped => ", fresh rebuild failed as the watcher stopped"

def Unanswered.words : Unanswered → String
  | .compiling => ", still compiling"
  | .notLoaded => ", compiled and not loaded"
  | .waits => ", waits for a compile"

/-- What the spec answers to one case. When the file was last saved plays no part in the answer. `dropped-1` is a bundle
in drop/ and no line of the log. -/
def answerCase (line : String) : Except String String := do
  let [found, log] := line.splitOn " | " | .error "a case has two parts"
  let [_, word, app, watcher, saved] := found.splitOn " " | .error "the first part has five words"
  let _ ← readEither "saved-before" "saved-after" saved
  let file := if word = "outside" then File.outside else if word = "unreadable" then .unreadable else .inTheHotBuild
  let now : Now := {
    onDisk := ← if file = .inTheHotBuild then Version.read word else .ok .edited
    appRuns := ← readEither "app-runs" "app-ended" app
    watcherRuns := ← readEither "watcher-runs" "watcher-stopped" watcher }
  let (dropped, lines) := ((log.splitOn " ").filter (· ≠ "")).partition (·.startsWith "dropped-")
  let dropped ← dropped.mapM fun word => readNumber (word.drop "dropped-".length).toString
  let log ← readLog 0 lines
  let reply := reply log now file
  let unanswered := if reply.answer = .pending then unanswered log now dropped else none
  return reply.words ++ (unanswered.map Unanswered.words).getD ""
