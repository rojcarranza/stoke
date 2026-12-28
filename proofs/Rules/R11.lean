/-!
R11: An edit is compiled only against the build the running app was made from.

The definitions say how the watcher, `start` and `relaunch` share the build folder and the copy kept of it, in the words
of docs/ARCHITECTURE.md section 7 ("Fresh rebuild"), and which apps they leave running, in those of section 8. The theorem
holds for any number of edits, rebuilds, starts and relaunches, on any number of simulators, in any order, with a build, a
launch or a restore failing and stoke or the app ending at any step.

It covers `KeptBuild` in Sources/StokeCore/KeptBuild.swift and its callers: `freshRebuild` in Sources/stoke/Watcher.swift,
and `start` and `relaunch` in Sources/stoke/Commands.swift. `KeptBuildTests` stops `KeptBuild` at every change to the disk.
It covers too how a watcher begins, `run` in Watcher.swift: when `start` or `relaunch` is stopped before its watcher holds
the lock, the next one does not see that watcher, which may begin at any later step.

What it takes as given: a rename is one step, no xcodebuild or swiftc goes on writing after the stoke that ran it ended,
`start` and `relaunch` do not run at the same time, and nobody else changes the build folder.
-/

/-- What the build folder holds: one whole build, or nothing whole, such as files of two builds. -/
inductive Folder | whole (build : Nat) | mixed
deriving DecidableEq

/-- What stoke is at. `idle`: no watcher runs. A fresh rebuild goes from `watching` to `rebuilding`, and `start` goes to
`starting`, where `own` says whether it copied a whole build itself. A build that failed is put back in `restoring` or
`startRestoring`. One that worked is `built` until state.json describes it, then `saved` until the copy is gone, and
`launching` until its app runs. `start` and `relaunch` first pass through `ending`, where they end the earlier apps: the
`byStart` of a build says whether it goes there. -/
inductive Stage
  | idle | watching | rebuilding | restoring | starting (own : Bool) | startRestoring
  | built (byStart : Bool) | saved (byStart : Bool) | ending | launching
deriving DecidableEq

/-- An app that reads this session's folder: the simulator it runs on and the build it was made from. -/
structure App where
  simulator : Nat
  build : Nat
deriving DecidableEq

structure State where
  folder : Folder
  /-- The build that `kept-build` holds, if it exists. A `start` that finds no whole build keeps 0, which is no build. -/
  kept : Option Nat
  /-- The build `state.json` describes, once a `start` worked. -/
  session : Option Nat
  /-- The simulator `state.json` names, and the one that the `start` under way was given. -/
  simulator : Nat
  target : Nat
  /-- Every app that runs, whichever launch it is from. Each loads every edit. -/
  apps : List App
  stage : Stage
  /-- How many builds began. The newest has this number. -/
  builds : Nat
  /-- The build folder and the apps at each edit compiled so far, the newest first. -/
  edits : List (Folder × List App)
  /-- The build folder and the session at each launch so far, the newest first. -/
  launches : List (Folder × Option Nat)
  /-- How many watchers have yet to begin whose `start` or `relaunch` has ended. -/
  late : Nat

/-- Before the first `start`. -/
def first : State := ⟨.mixed, none, none, 0, 0, [], .idle, 0, [], [], 0⟩

inductive Event
  /-- The watcher compiles a saved edit. -/
  | edit
  /-- The watcher begins a fresh rebuild: it copies the build folder first. -/
  | rebuild
  /-- `start` on a simulator ends the watcher. It copies the build folder, unless a copy says that the folder is not
  whole. -/
  | start (simulator : Nat)
  /-- `relaunch` ends the watcher, unless a copy says that the folder is not whole: then it refuses. -/
  | relaunch
  /-- xcodebuild writes a part of the new build, ends without the whole of it, or ends with it. -/
  | writes | fails | works
  /-- The kept copy goes back into the build folder, a part at a time. The copy's own folder goes last. -/
  | restores | restored
  | savesState | dropsCopy
  /-- `start` and `relaunch` end every app that a launch of this session left running, on whichever simulator. -/
  | endsApps
  /-- simctl ends the app on the session's simulator, and no other, and starts the build. -/
  | launches | launchFails
  /-- The app launches, and `start` or `relaunch` is stopped before the watcher it began holds the lock. -/
  | leaves
  /-- A watcher begins, finds that the command that began it has ended, and ends. -/
  | lateBegins
  /-- The watcher, `start` or `relaunch` ends at any step: `stop`, a crash, or a step that throws. -/
  | stokeEnds
  | appEnds (simulator : Nat)
deriving DecidableEq

/-- The apps on any simulator but this one. -/
def elsewhere (simulator : Nat) (apps : List App) : List App := apps.filter (·.simulator ≠ simulator)

/-- What one event makes of the state, or none where it cannot happen. -/
def next (s : State) : Event → Option State
  | .edit => if s.stage = .watching then some { s with edits := (s.folder, s.apps) :: s.edits } else none
  | .rebuild => match s.stage, s.folder with
    | .watching, .whole b => some { s with kept := some b, stage := .rebuilding, builds := s.builds + 1 }
    | _, _ => none
  | .start target =>
    let s := { s with target, builds := s.builds + 1 }
    match s.kept, s.session, s.folder with
    | none, some _, .whole b => some { s with kept := some b, stage := .starting true }
    | none, _, _ => some { s with kept := some 0, stage := .starting false }
    | some _, _, _ => some { s with stage := .starting false }
  | .relaunch => if s.kept = none ∧ s.session ≠ none then some { s with stage := .ending } else none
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
    | .rebuilding => some { s with folder := .whole s.builds, stage := .built false }
    | .starting _ => some { s with folder := .whole s.builds, stage := .built true }
    | _ => none
  | .restores => if s.stage = .restoring ∨ s.stage = .startRestoring then some { s with folder := .mixed } else none
  | .restored => match s.stage, s.kept with
    | .restoring, some b => some { s with folder := .whole b, kept := none, stage := .watching }
    | .startRestoring, some b => some { s with folder := .whole b, kept := none, stage := .idle }
    | _, _ => none
  | .savesState => match s.stage with
    | .built true => some { s with session := some s.builds, simulator := s.target, stage := .saved true }
    | .built false => some { s with session := some s.builds, stage := .saved false }
    | _ => none
  | .dropsCopy => match s.stage with
    | .saved true => some { s with kept := none, stage := .ending }
    | .saved false => some { s with kept := none, stage := .launching }
    | _ => none
  | .endsApps => if s.stage = .ending then some { s with apps := [], stage := .launching } else none
  | .launches => match s.stage, s.session with
    | .launching, some b =>
      some { s with apps := ⟨s.simulator, b⟩ :: elsewhere s.simulator s.apps, stage := .watching,
                    launches := (s.folder, s.session) :: s.launches }
    | _, _ => none
  | .launchFails => if s.stage = .ending ∨ s.stage = .launching then some { s with stage := .idle } else none
  | .leaves => match s.stage, s.session with
    | .launching, some b =>
      some { s with apps := ⟨s.simulator, b⟩ :: elsewhere s.simulator s.apps, stage := .idle,
                    launches := (s.folder, s.session) :: s.launches, late := s.late + 1 }
    | _, _ => none
  | .lateBegins => if s.late = 0 then none else some { s with late := s.late - 1 }
  | .stokeEnds => some { s with stage := .idle }
  | .appEnds simulator => some { s with apps := elsewhere simulator s.apps }

/-- Every event in order, or none where one of them cannot happen. -/
def run : State → List Event → Option State
  | s, [] => some s
  | s, e :: rest => (next s e).bind (run · rest)

/-- An edit was compiled only against the build that each app then running was made from. -/
def Fits (edit : Folder × List App) : Prop := ∀ a ∈ edit.2, edit.1 = .whole a.build

/-- What holds after every event. The rules are its last three parts. -/
structure Sound (s : State) : Prop where
  unmarked : s.kept = none → ∀ b, s.session = some b → s.folder = .whole b
  watching : s.stage = .watching → s.kept = none ∧ s.session ≠ none ∧ ∀ a ∈ s.apps, s.session = some a.build
  rebuilding : s.stage = .rebuilding ∨ s.stage = .restoring →
    s.kept = s.session ∧ s.session ≠ none ∧ ∀ a ∈ s.apps, s.session = some a.build
  /-- From one launch to the next, the watcher's apps are on the simulator that its fresh rebuild launches on. -/
  here : s.stage ∈ [.watching, .rebuilding, .restoring, .built false, .saved false, .launching] →
    ∀ a ∈ s.apps, a.simulator = s.simulator
  starting : s.stage = .starting true ∨ s.stage = .startRestoring → s.kept = s.session ∧ s.session ≠ none
  marked : ∀ own, s.stage = .starting own → s.kept ≠ none
  built : ∀ byStart, s.stage = .built byStart → s.kept ≠ none ∧ s.folder = .whole s.builds
  saved : ∀ byStart, s.stage = .saved byStart → s.session = some s.builds ∧ s.folder = .whole s.builds
  launching : s.stage = .ending ∨ s.stage = .launching → s.kept = none ∧ s.session ≠ none
  edits : ∀ e ∈ s.edits, Fits e
  launches : ∀ l ∈ s.launches, ∃ b, l = (.whole b, some b)
  alone : s.apps.length ≤ 1

theorem elsewhere_keeps (simulator : Nat) (apps : List App) : ∀ a ∈ elsewhere simulator apps, a ∈ apps := by
  intro a h; exact (List.mem_filter.mp h).1

theorem elsewhere_is_none (simulator : Nat) (apps : List App) (h : ∀ a ∈ apps, a.simulator = simulator) :
    elsewhere simulator apps = [] := by
  simpa [elsewhere, List.filter_eq_nil_iff] using h

theorem elsewhere_is_no_longer (simulator : Nat) (apps : List App) : (elsewhere simulator apps).length ≤ apps.length :=
  List.length_filter_le _ _

theorem sound_first : Sound first := by
  constructor <;> simp [first]

theorem sound_next (s t : State) (e : Event) (h : Sound s) (step : next s e = some t) : Sound t := by
  obtain ⟨_, _, _, _, _, _, _, _, _, _, _, _⟩ := h
  have keeps := elsewhere_keeps
  have none_left := elsewhere_is_none s.simulator s.apps
  have no_longer := elsewhere_is_no_longer
  have fits : Fits (s.folder, s.apps) ↔ ∀ a ∈ s.apps, s.folder = .whole a.build := Iff.rfl
  obtain ⟨_, _, _ | _, _, _, _, _, _, _, _, _⟩ := s
  all_goals cases e <;> simp only [next] at step <;> (repeat' split at step) <;> cases step <;> constructor <;> grind

theorem sound (events : List Event) (s t : State) (h : Sound s) (ran : run s events = some t) : Sound t := by
  induction events generalizing s with
  | nil => cases ran; exact h
  | cons e rest ih =>
    obtain ⟨u, step, rest⟩ := Option.bind_eq_some_iff.mp ran
    exact ih u (sound_next s u e h step) rest

/-- Each edit is noted with what the build folder held and which apps ran, at the moment it was compiled. -/
theorem R11 (events : List Event) (s : State) (ran : run first events = some s)
    (folder : Folder) (apps : List App) (edit : (folder, apps) ∈ s.edits) (app : App) (runs : app ∈ apps) :
    folder = .whole app.build :=
  (sound events first s sound_first ran).edits _ edit app runs

/-- An app is launched only from the build that state.json describes, so `relaunch` never installs parts of two. -/
theorem a_launch_installs_the_sessions_build (events : List Event) (s : State) (ran : run first events = some s)
    (folder : Folder) (session : Option Nat) (launch : (folder, session) ∈ s.launches) :
    ∃ build, folder = .whole build ∧ session = some build := by
  obtain ⟨b, h⟩ := (sound events first s sound_first ran).launches _ launch
  exact ⟨b, by cases h; exact ⟨rfl, rfl⟩⟩

/-- A session has one app at any moment, whatever simulators its launches were on, so no other one loads an edit or
writes an answer. The specs in proofs/tla have one app for this reason. -/
theorem one_app_runs (events : List Event) (s : State) (ran : run first events = some s) : s.apps.length ≤ 1 :=
  (sound events first s sound_first ran).alone

/-- What a `start` does from its first look at the build folder to the launch, when nothing fails. -/
def starts (simulator : Nat) : List Event :=
  [.start simulator, .writes, .works, .savesState, .dropsCopy, .endsApps, .launches]

/-- The rule does not hold merely because nothing is compiled: after a rebuild that wrote and failed, an edit is
compiled for build 1, which still runs, and after one that worked for build 3. -/
example : (run first (starts 1 ++ [.rebuild, .writes, .fails, .restores, .restored, .edit, .rebuild, .writes, .works,
      .savesState, .dropsCopy, .launches, .edit])).map (·.edits)
    = some [(.whole 3, [⟨1, 3⟩]), (.whole 1, [⟨1, 1⟩])] := by decide

/-- Nor merely because `relaunch` always refuses: after a `start` that wrote and failed it runs the old build. -/
example : (run first (starts 1 ++ [.start 1, .writes, .fails, .restored, .relaunch, .endsApps, .launches, .edit])).map
      (·.edits) = some [(.whole 1, [⟨1, 1⟩])] := by decide

/-- Nor merely because a second simulator never gets an app: a `start` there that fails leaves the first app alone, and
one that works leaves only its own. -/
example : (run first (starts 1 ++ [.start 2, .writes, .fails, .restored])).map (·.apps) = some [⟨1, 1⟩]
    ∧ (run first (starts 1 ++ starts 2 ++ [.edit])).map (·.edits) = some [(.whole 2, [⟨2, 2⟩])] := by decide

/-- Nor merely because no watcher is ever late: one begins during the next build, and the edit after it is compiled for
that build. -/
example : (run first [.start 1, .works, .savesState, .dropsCopy, .endsApps, .leaves, .start 1, .writes, .lateBegins,
      .works, .savesState, .dropsCopy, .endsApps, .launches, .edit]).map (fun s => (s.edits, s.late))
    = some ([(.whole 2, [⟨1, 2⟩])], 0) := by decide
