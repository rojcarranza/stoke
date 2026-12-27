/-!
R11: An edit is compiled only against the build the running app was made from.

The definitions say how the watcher, `start` and `relaunch` share the build folder and the copy kept of it, in the words
of docs/ARCHITECTURE.md section 7 ("Fresh rebuild"). The theorem holds for any number of edits, rebuilds, starts and
relaunches, in any order, with a build, a launch or a restore failing and stoke or the app ending at any step.

It covers `KeptBuild` in Sources/StokeCore/KeptBuild.swift and its callers: `freshRebuild` in Sources/stoke/Watcher.swift,
and `start` and `relaunch` in Sources/stoke/Commands.swift. `KeptBuildTests` stops `KeptBuild` at every change to the disk.

What it takes as given: a rename is one step, no xcodebuild or swiftc goes on writing after the stoke that ran it ended,
`start` and `relaunch` do not run at the same time, and nobody else changes the build folder. It also takes as given one
simulator, and that a watcher ends with the `start` that began it when that `start` is stopped halfway. Section 11.1 of
that document says how stoke breaks the rule without these two.
-/

/-- What the build folder holds: one whole build, or nothing whole, such as files of two builds. -/
inductive Folder | whole (build : Nat) | mixed
deriving DecidableEq

/-- What stoke is at. `idle`: no watcher runs. A fresh rebuild goes from `watching` to `rebuilding`, and `start` goes to
`starting`, where `own` says whether it copied a whole build itself. A build that failed is put back in `restoring` or
`startRestoring`. One that worked is `built` until state.json describes it, then `saved` until the copy is gone, and
`launching` until its app runs. -/
inductive Stage
  | idle | watching | rebuilding | restoring | starting (own : Bool) | startRestoring | built | saved | launching
deriving DecidableEq

structure State where
  folder : Folder
  /-- The build that `kept-build` holds, if it exists. A `start` that finds no whole build keeps 0, which is no build. -/
  kept : Option Nat
  /-- The build `state.json` describes, once a `start` worked. -/
  session : Option Nat
  /-- The build the running app was made from, if one runs. -/
  app : Option Nat
  stage : Stage
  /-- How many builds began. The newest has this number. -/
  builds : Nat
  /-- The build folder and the app at each edit compiled so far, the newest first. -/
  edits : List (Folder × Option Nat)
  /-- The build folder and the session at each launch so far, the newest first. -/
  launches : List (Folder × Option Nat)

/-- Before the first `start`. -/
def first : State := ⟨.mixed, none, none, none, .idle, 0, [], []⟩

inductive Event
  /-- The watcher compiles a saved edit. -/
  | edit
  /-- The watcher begins a fresh rebuild: it copies the build folder first. -/
  | rebuild
  /-- `start` ends the watcher. It copies the build folder, unless a copy says that the folder is not whole. -/
  | start
  /-- `relaunch` ends the watcher, unless a copy says that the folder is not whole: then it refuses. -/
  | relaunch
  /-- xcodebuild writes a part of the new build, ends without the whole of it, or ends with it. -/
  | writes | fails | works
  /-- The kept copy goes back into the build folder, a part at a time. The copy's own folder goes last. -/
  | restores | restored
  | savesState | dropsCopy
  | launches | launchFails
  /-- The watcher, `start` or `relaunch` ends at any step: `stop`, a crash, or a step that throws. -/
  | stokeEnds
  | appEnds
deriving DecidableEq

/-- What one event makes of the state, or none where it cannot happen. -/
def next (s : State) : Event → Option State
  | .edit => if s.stage = .watching then some { s with edits := (s.folder, s.app) :: s.edits } else none
  | .rebuild => match s.stage, s.folder with
    | .watching, .whole b => some { s with kept := some b, stage := .rebuilding, builds := s.builds + 1 }
    | _, _ => none
  | .start => match s.kept, s.session, s.folder with
    | none, some _, .whole b => some { s with kept := some b, stage := .starting true, builds := s.builds + 1 }
    | none, _, _ => some { s with kept := some 0, stage := .starting false, builds := s.builds + 1 }
    | some _, _, _ => some { s with stage := .starting false, builds := s.builds + 1 }
  | .relaunch => if s.kept = none ∧ s.session ≠ none then some { s with stage := .launching } else none
  | .writes => match s.stage with
    | .rebuilding | .starting _ => some { s with folder := .mixed }
    | _ => none
  | .fails => match s.stage with
    | .rebuilding => some { s with stage := .restoring }
    | .starting true => some { s with stage := .startRestoring }
    -- The copy found stays, so the folder still shows as not whole.
    | .starting false => some { s with stage := .idle }
    | _ => none
  | .works => match s.stage with
    | .rebuilding | .starting _ => some { s with folder := .whole s.builds, stage := .built }
    | _ => none
  | .restores => if s.stage = .restoring ∨ s.stage = .startRestoring then some { s with folder := .mixed } else none
  | .restored => match s.stage, s.kept with
    | .restoring, some b => some { s with folder := .whole b, kept := none, stage := .watching }
    | .startRestoring, some b => some { s with folder := .whole b, kept := none, stage := .idle }
    | _, _ => none
  | .savesState => if s.stage = .built then some { s with session := some s.builds, stage := .saved } else none
  | .dropsCopy => if s.stage = .saved then some { s with kept := none, stage := .launching } else none
  | .launches =>
    if s.stage = .launching then
      some { s with app := s.session, stage := .watching, launches := (s.folder, s.session) :: s.launches }
    else none
  | .launchFails => if s.stage = .launching then some { s with stage := .idle } else none
  | .stokeEnds => some { s with stage := .idle }
  | .appEnds => some { s with app := none }

/-- Every event in order, or none where one of them cannot happen. -/
def run : State → List Event → Option State
  | s, [] => some s
  | s, e :: rest => (next s e).bind (run · rest)

/-- What holds after every event. The rules are its last two parts. -/
structure Sound (s : State) : Prop where
  unmarked : s.kept = none → ∀ b, s.session = some b → s.folder = .whole b
  watching : s.stage = .watching → s.kept = none ∧ s.session ≠ none ∧ (s.app = s.session ∨ s.app = none)
  rebuilding : s.stage = .rebuilding ∨ s.stage = .restoring →
    s.kept = s.session ∧ s.session ≠ none ∧ (s.app = s.session ∨ s.app = none)
  starting : s.stage = .starting true ∨ s.stage = .startRestoring → s.kept = s.session ∧ s.session ≠ none
  marked : ∀ own, s.stage = .starting own → s.kept ≠ none
  built : s.stage = .built → s.kept ≠ none ∧ s.folder = .whole s.builds
  saved : s.stage = .saved → s.session = some s.builds ∧ s.folder = .whole s.builds
  launching : s.stage = .launching → s.kept = none ∧ s.session ≠ none
  edits : ∀ e ∈ s.edits, ∀ b, e.2 = some b → e.1 = .whole b
  launches : ∀ l ∈ s.launches, ∃ b, l = (.whole b, some b)

theorem sound_first : Sound first := by
  constructor <;> simp [first]

theorem sound_next (s t : State) (e : Event) (h : Sound s) (step : next s e = some t) : Sound t := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _⟩ := h
  obtain ⟨_, _, _ | _, _, _, _, _, _⟩ := s
  all_goals cases e <;> simp only [next] at step <;> (repeat' split at step) <;> cases step <;> constructor <;> grind

theorem sound (events : List Event) (s t : State) (h : Sound s) (ran : run s events = some t) : Sound t := by
  induction events generalizing s with
  | nil => cases ran; exact h
  | cons e rest ih =>
    obtain ⟨u, step, rest⟩ := Option.bind_eq_some_iff.mp ran
    exact ih u (sound_next s u e h step) rest

/-- Each edit is noted with what the build folder held and which build the app was, at the moment it was compiled. -/
theorem R11 (events : List Event) (s : State) (ran : run first events = some s)
    (folder : Folder) (build : Nat) (edit : (folder, some build) ∈ s.edits) : folder = .whole build :=
  (sound events first s sound_first ran).edits _ edit build rfl

/-- An app is launched only from the build that state.json describes, so `relaunch` never installs parts of two. -/
theorem a_launch_installs_the_sessions_build (events : List Event) (s : State) (ran : run first events = some s)
    (folder : Folder) (session : Option Nat) (launch : (folder, session) ∈ s.launches) :
    ∃ build, folder = .whole build ∧ session = some build := by
  obtain ⟨b, h⟩ := (sound events first s sound_first ran).launches _ launch
  exact ⟨b, by cases h; exact ⟨rfl, rfl⟩⟩

/-- The rule does not hold merely because nothing is compiled: after a rebuild that wrote and failed, an edit is
compiled for build 1, which still runs, and after one that worked for build 3. -/
example : (run first [.start, .writes, .works, .savesState, .dropsCopy, .launches, .rebuild, .writes, .fails, .restores,
      .restored, .edit, .rebuild, .writes, .works, .savesState, .dropsCopy, .launches, .edit]).map (·.edits)
    = some [(.whole 3, some 3), (.whole 1, some 1)] := by decide

/-- Nor merely because `relaunch` always refuses: after a `start` that wrote and failed it runs the old build. -/
example : (run first [.start, .works, .savesState, .dropsCopy, .launches, .start, .writes, .fails, .restored, .relaunch,
      .launches, .edit]).map (·.edits) = some [(.whole 1, some 1)] := by decide
