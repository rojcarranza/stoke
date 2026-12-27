/-
How the watcher, `start` and `relaunch` share the build folder and the kept copy of it, written from
docs/ARCHITECTURE.md section 7 ("Fresh rebuild"), and a proof of these rules:

  1. An edit is compiled only against the build the running app was made from, however far a failed fresh rebuild came
     and wherever stoke ended.
  2. `relaunch` never installs a build other than the one the session's state describes.

It covers `KeptBuild` in Sources/StokeCore/KeptBuild.swift and its callers, `freshRebuild` in Watcher.swift and `start`
and `relaunch` in Commands.swift, for any number of rebuilds, failures and ends at any step. The proof is about this
description, not about the Swift code. KeptBuildTests stops the Swift code of `KeptBuild` at every step.

What it takes as given: a rename is one step, `start` begins with a whole build of its own, and no xcodebuild goes on
writing after `start` ran.

`scripts/check-wait-proof.sh` checks the proof.
-/

/-- What the build folder holds: one whole build, or files of several. -/
inductive Folder | whole (build : Nat) | mixed
deriving DecidableEq

/-- What the watcher does. `rebuilt` has a whole new build whose state is not saved yet; `saved` has saved it. -/
inductive Watcher | none | loading | rebuilding | restoring | rebuilt (build : Nat) | saved (build : Nat)
deriving DecidableEq

structure State where
  folder : Folder
  /-- The kept copy, under its final name. -/
  kept : Option Nat
  /-- The build `state.json` describes. -/
  session : Nat
  /-- The build the running app was made from, if one runs. -/
  app : Option Nat
  watcher : Watcher
  /-- The build folder and the app at each edit compiled so far. -/
  edits : List (Folder × Option Nat)
  /-- The build folder and the session at each relaunch so far. -/
  relaunches : List (Folder × Nat)

def Start (s : State) : Prop :=
  s.folder = .whole s.session ∧ s.kept = none ∧ s.app = some s.session ∧ s.watcher = .loading ∧ s.edits = [] ∧
    s.relaunches = []

inductive Step : State → State → Prop
  | editCompiles (s) : s.watcher = .loading → Step s { s with edits := (s.folder, s.app) :: s.edits }
  /-- The copy is made beside its final name and renamed; ending before that changes nothing. -/
  | keeps (s b) : s.watcher = .loading → s.folder = .whole b → Step s { s with kept := some b, watcher := .rebuilding }
  | buildWrites (s) : s.watcher = .rebuilding → Step s { s with folder := .mixed }
  | buildFails (s) : s.watcher = .rebuilding → Step s { s with watcher := .restoring }
  | restoreMoves (s) : s.watcher = .restoring → Step s { s with folder := .mixed }
  /-- The last move makes the folder whole, and only then does the copy's folder go. -/
  | restoreEnds (s b) : s.watcher = .restoring → s.kept = some b →
      Step s { s with folder := .whole b, kept := none, watcher := .loading }
  | buildWorks (s b) : s.watcher = .rebuilding → Step s { s with folder := .whole b, watcher := .rebuilt b }
  | stateIsSaved (s b) : s.watcher = .rebuilt b → Step s { s with session := b, watcher := .saved b }
  /-- The app the state described has ended by the time the new one is ready. -/
  | newAppRuns (s b) : s.watcher = .saved b → Step s { s with kept := none, app := some b, watcher := .loading }
  | copyIsDropped (s b) : s.watcher = .saved b → Step s { s with kept := none, app := none, watcher := .none }
  /-- `stop`, `start`, `relaunch`, a crash or a failed restore ends the watcher at any step. -/
  | watcherEnds (s) : Step s { s with watcher := .none }
  | relaunches (s) : s.watcher = .none → s.kept = none →
      Step s { s with app := some s.session, watcher := .loading, relaunches := (s.folder, s.session) :: s.relaunches }
  | starts (s b) : s.watcher = .none →
      Step s { s with folder := .whole b, kept := none, session := b, app := some b, watcher := .loading }

inductive Reachable : State → Prop
  | start (s) : Start s → Reachable s
  | step (s t) : Reachable s → Step s t → Reachable t

/-- What holds after every step; the two rules are its last two parts. -/
structure Sound (s : State) : Prop where
  unmarked : s.kept = none → s.folder = .whole s.session
  loading : s.watcher = .loading → s.kept = none ∧ s.app = some s.session
  copy : ∀ b, s.kept = some b → s.watcher = .rebuilding ∨ s.watcher = .restoring →
    b = s.session ∧ s.app = some s.session
  marked : s.watcher = .rebuilding ∨ s.watcher = .restoring → s.kept ≠ none
  rebuilt : ∀ b, s.watcher = .rebuilt b → s.kept ≠ none ∧ s.folder = .whole b
  saved : ∀ b, s.watcher = .saved b → s.folder = .whole b ∧ s.session = b
  edits : ∀ e ∈ s.edits, ∃ b, e = (.whole b, some b)
  relaunches : ∀ r ∈ s.relaunches, r.1 = .whole r.2

theorem sound_start (s : State) (h : Start s) : Sound s := by
  obtain ⟨_, _, _, _, _, _⟩ := h
  constructor <;> grind

theorem sound_step (s t : State) (h : Sound s) (step : Step s t) : Sound t := by
  obtain ⟨_, _, _, _, _, _, _, _⟩ := h
  cases step <;> constructor <;> grind

theorem sound (s : State) (h : Reachable s) : Sound s := by
  induction h with
  | start s h => exact sound_start s h
  | step s t _ step ih => exact sound_step s t ih step

theorem an_edit_is_compiled_for_the_running_app (s : State) (h : Reachable s) (folder : Folder) (app : Option Nat)
    (edit : (folder, app) ∈ s.edits) : ∃ b, folder = .whole b ∧ app = some b := by
  obtain ⟨b, e⟩ := (sound s h).edits _ edit
  exact ⟨b, by cases e; exact ⟨rfl, rfl⟩⟩

theorem a_relaunch_installs_the_sessions_build (s : State) (h : Reachable s) (folder : Folder) (session : Nat)
    (relaunch : (folder, session) ∈ s.relaunches) : folder = .whole session :=
  (sound s h).relaunches _ relaunch

/-- The rules do not hold merely because nothing loads: an edit is compiled after a rebuild that wrote and failed. -/
theorem an_edit_loads_after_a_failed_rebuild :
    ∃ s, Reachable s ∧ s.edits = [(.whole 1, some 1)] ∧ s.session = 1 := by
  have h := Reachable.start ⟨.whole 1, none, 1, some 1, .loading, [], []⟩ (by simp [Start])
  have h := h.step _ _ (.keeps _ 1 rfl rfl)
  have h := h.step _ _ (.buildWrites _ rfl)
  have h := h.step _ _ (.buildFails _ rfl)
  have h := h.step _ _ (.restoreEnds _ 1 rfl rfl)
  have h := h.step _ _ (.editCompiles _ rfl)
  exact ⟨_, h, rfl, rfl⟩

#print axioms an_edit_is_compiled_for_the_running_app
#print axioms a_relaunch_installs_the_sessions_build
#print axioms an_edit_loads_after_a_failed_rebuild
