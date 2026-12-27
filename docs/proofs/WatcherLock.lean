/-
How a session's watcher and the commands that look for it share `watcher.lock` and `watcher.lock.guard`, written from
docs/ARCHITECTURE.md section 8, and a proof of these rules:

  1. A command that looks for the watcher never names a past one: the number it gives is that of the watcher that
     held the lock when it looked.
  2. A watcher is refused only because another watcher holds the lock, never because a command looks.

It covers `WatcherLock` in Sources/StokeCore/WatcherLock.swift, for any number of watchers and commands, taking their
steps in any order and ending at any step. The proof is about this description, not about the Swift code.
WatcherLockTests runs the Swift code in the two orders that broke the rules before the guard existed.

What it takes as given: the kernel drops both locks of a process that ends at once, no process number is used
twice, and every watcher and command takes the guard, which stoke 0.2.1 does not.

`scripts/check-wait-proof.sh` checks the proof.
-/

/-- A process: a watcher or a command that looks for one. A watcher's number is its process number. -/
inductive Process | watcher (number : Nat) | command (number : Nat)
deriving DecidableEq

/-- Where a watcher is. `refused by` keeps who held the lock as a watcher then, if any did. -/
inductive Watcher
  | notStarted | guarded | locked | written | running
  | refused (by_ : Option Nat)
  | ended
deriving DecidableEq

/-- Where a command is. `found` and `answered` keep the watcher that held the lock when the command tested it. -/
inductive Command
  | idle | guarded | testing
  | found (holder : Nat)
  | answered (holder : Nat) (number : Option Nat)
  | ended
deriving DecidableEq

structure State where
  /-- Who holds `watcher.lock.guard`. -/
  guard : Option Process
  /-- The watcher that holds `watcher.lock`. -/
  lock : Option Nat
  /-- The number `watcher.lock` holds. -/
  file : Option Nat
  watchers : Nat → Watcher
  commands : Nat → Command

def put {α : Type} (f : Nat → α) (i : Nat) (value : α) : Nat → α := fun j => if j = i then value else f j

/-- No process has started, and the file holds whatever a past session left. -/
def Start (s : State) : Prop :=
  s.guard = none ∧ s.lock = none ∧ (∀ i, s.watchers i = .notStarted) ∧ ∀ i, s.commands i = .idle

inductive Step : State → State → Prop
  | watcherTakesGuard (s i) : s.watchers i = .notStarted → s.guard = none →
      Step s { s with guard := some (.watcher i), watchers := put s.watchers i .guarded }
  | watcherTakesLock (s i) : s.watchers i = .guarded → s.lock = none → (∀ j, s.commands j ≠ .testing) →
      Step s { s with lock := some i, watchers := put s.watchers i .locked }
  /-- The lock is tried without waiting, so a command that holds it to test it would refuse the watcher too. -/
  | watcherIsRefused (s i) : s.watchers i = .guarded → (s.lock ≠ none ∨ ∃ j, s.commands j = .testing) →
      Step s { s with guard := none, watchers := put s.watchers i (.refused s.lock) }
  | watcherWrites (s i) : s.watchers i = .locked →
      Step s { s with file := some i, watchers := put s.watchers i .written }
  | watcherDropsGuard (s i) : s.watchers i = .written →
      Step s { s with guard := none, watchers := put s.watchers i .running }
  | watcherEnds (s i) :
      Step s { s with
        guard := if s.guard = some (.watcher i) then none else s.guard
        lock := if s.lock = some i then none else s.lock
        watchers := put s.watchers i .ended }
  | commandTakesGuard (s i) : s.commands i = .idle → s.guard = none →
      Step s { s with guard := some (.command i), commands := put s.commands i .guarded }
  | commandTakesFreeLock (s i) : s.commands i = .guarded → s.lock = none →
      Step s { s with commands := put s.commands i .testing }
  | commandFindsLockHeld (s i holder) : s.commands i = .guarded → s.lock = some holder →
      Step s { s with commands := put s.commands i (.found holder) }
  | commandReads (s i holder) : s.commands i = .found holder →
      Step s { s with guard := none, commands := put s.commands i (.answered holder s.file) }
  /-- Also how a command that found the lock free lets go of both. -/
  | commandEnds (s i) :
      Step s { s with
        guard := if s.guard = some (.command i) then none else s.guard
        commands := put s.commands i .ended }

inductive Reachable : State → Prop
  | start (s) : Start s → Reachable s
  | step (s t) : Reachable s → Step s t → Reachable t

/-- What holds after every step; the two rules are its last two parts. -/
structure Sound (s : State) : Prop where
  watcherGuard : ∀ i, s.watchers i = .guarded ∨ s.watchers i = .locked ∨ s.watchers i = .written →
    s.guard = some (.watcher i)
  commandGuard : ∀ i, s.commands i = .guarded ∨ s.commands i = .testing →
    s.guard = some (.command i)
  foundGuard : ∀ i h, s.commands i = .found h → s.guard = some (.command i)
  owner : ∀ i, s.lock = some i → s.watchers i = .locked ∨ s.watchers i = .written ∨ s.watchers i = .running
  writer : ∀ i, s.watchers i = .written ∨ s.watchers i = .running → s.lock = some i ∧ s.file = some i
  locked : ∀ i, s.watchers i = .locked → s.lock = some i
  found : ∀ i h, s.commands i = .found h → s.file = some h
  answered : ∀ i h n, s.commands i = .answered h n → n = some h
  refused : ∀ i b, s.watchers i = .refused b → b ≠ none

theorem sound_start (s : State) (h : Start s) : Sound s := by
  obtain ⟨_, _, _, _⟩ := h
  constructor <;> grind

theorem sound_step (s t : State) (h : Sound s) (step : Step s t) : Sound t := by
  obtain ⟨_, _, _, _, _, _, _, _, _⟩ := h
  cases step <;> constructor <;> grind [put]

theorem sound (s : State) (h : Reachable s) : Sound s := by
  induction h with
  | start s h => exact sound_start s h
  | step s t _ step ih => exact sound_step s t ih step

theorem a_past_watcher_is_never_named (s : State) (h : Reachable s) (i holder : Nat) (number : Option Nat)
    (answer : s.commands i = .answered holder number) : number = some holder :=
  (sound s h).answered i holder number answer

theorem only_a_watcher_refuses_a_watcher (s : State) (h : Reachable s) (i : Nat) (by_ : Option Nat)
    (refused : s.watchers i = .refused by_) : by_ ≠ none :=
  (sound s h).refused i by_ refused

/-- The rules do not hold merely because nothing happens: a command can find a watcher that started over a past
number in the file, here watcher 1 over number 7. -/
theorem a_running_watcher_can_be_found :
    ∃ s, Reachable s ∧ s.watchers 1 = .running ∧ s.commands 0 = .answered 1 (some 1) := by
  have h := Reachable.start ⟨none, none, some 7, fun _ => .notStarted, fun _ => .idle⟩ (by simp [Start])
  have h := h.step _ _ (.watcherTakesGuard _ 1 rfl rfl)
  have h := h.step _ _ (.watcherTakesLock _ 1 rfl rfl (by simp))
  have h := h.step _ _ (.watcherWrites _ 1 rfl)
  have h := h.step _ _ (.watcherDropsGuard _ 1 rfl)
  have h := h.step _ _ (.commandTakesGuard _ 0 rfl rfl)
  have h := h.step _ _ (.commandFindsLockHeld _ 0 1 rfl rfl)
  have h := h.step _ _ (.commandReads _ 0 1 rfl)
  exact ⟨_, h, rfl, rfl⟩

#print axioms a_past_watcher_is_never_named
#print axioms only_a_watcher_refuses_a_watcher
#print axioms a_running_watcher_can_be_found
