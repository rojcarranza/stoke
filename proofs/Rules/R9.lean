import Rules.Wait

/-!
R9: The command `stoke wait` never waits for a fresh rebuild that has failed: once it failed, or the watcher that ran
it stopped, `wait` answers from the app and the watcher as they are now, as if the rebuild had never been tried, and
prints why until an app reports `ready` again.

The session's build is one of the things `wait` takes as they are now. A rebuild that built and whose app did not come
up leaves state.json with the new build, so an old app that still runs is then an app of another build, and R3 says 3.
-/

/-- Neither an app that reported ready nor anything about a fresh rebuild. -/
def Event.isQuiet : Event → Bool
  | .ready _ | .building | .rebuildFailed _ => false
  | _ => true

/-- Since the app last reported ready a fresh rebuild was tried, and it failed: the last line about a rebuild says so,
or says that one began and the watcher that ran it has stopped. -/
inductive FreshRebuildFailed (now : Now) : List Event → Why → Prop
  | wrote (before after : List Event) (reason : Nat) :
      after.all Event.isQuiet = true → FreshRebuildFailed now (before ++ .rebuildFailed reason :: after) (.wrote reason)
  | watcherStopped (before after : List Event) :
      after.all Event.isQuiet = true → now.watcherRuns = false →
      FreshRebuildFailed now (before ++ .building :: after) .watcherStopped

/-- The log of a session in which no fresh rebuild was tried. -/
def withoutRebuilds (log : List Event) : List Event := log.filter (!·.aboutARebuild)

theorem sinceReady_without (log : List Event) :
    sinceReady (withoutRebuilds log) = (sinceReady log).map fun found => (found.1, withoutRebuilds found.2) := by
  induction log with
  | nil => rfl
  | cons e rest ih =>
    cases hr : sinceReady rest <;> cases e <;> simp_all [withoutRebuilds, sinceReady, Event.aboutARebuild]

theorem lastStart_without (events : List Event) :
    lastStart (withoutRebuilds events) = (lastStart events).map fun found => (found.1, withoutRebuilds found.2) := by
  induction events with
  | nil => rfl
  | cons e rest ih =>
    cases hr : lastStart rest <;> cases e
      <;> simp_all [withoutRebuilds, lastStart, Event.aboutARebuild, Event.starts]

theorem outcome_without (g : Nat) (events : List Event) : outcome g (withoutRebuilds events) = outcome g events := by
  induction events with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [withoutRebuilds, outcome, Event.aboutARebuild]

theorem fileAnswer_without (v : Version) (events : List Event) :
    fileAnswer v (withoutRebuilds events) = fileAnswer v events := by
  unfold fileAnswer
  rw [lastStart_without]
  cases lastStart events with
  | none => rfl
  | some found => obtain ⟨e, rest⟩ := found; cases e <;> simp [outcome_without]

theorem any_without (p : Event → Bool) (rebuilds : ∀ e : Event, e.aboutARebuild = true → p e = false)
    (events : List Event) : (withoutRebuilds events).any p = events.any p := by
  induction events with
  | nil => rfl
  | cons e rest ih => cases h : e.aboutARebuild <;> simp_all [withoutRebuilds]

theorem rebuildStarted_without (events : List Event) : rebuildStarted (withoutRebuilds events) = false := by
  induction events with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [withoutRebuilds, rebuildStarted, Event.aboutARebuild]

theorem a_failed_rebuild_changes_no_answer (log : List Event) (now : Now)
    (over : rebuildUnderWay now (current log) = false) :
    waitAnswer log now = waitAnswer (withoutRebuilds log) now := by
  have about := any_without Event.aboutTheFile (by intro e; cases e <;> simp [Event.aboutARebuild, Event.aboutTheFile])
  have starts := any_without (·.starts = some now.onDisk)
    (by intro e; cases e <;> simp [Event.aboutARebuild, Event.starts])
  have watching (events : List Event) : Event.watching ∈ withoutRebuilds events ↔ Event.watching ∈ events := by
    simp [withoutRebuilds, Event.aboutARebuild]
  have without (events : List Event) : rebuildUnderWay now (withoutRebuilds events) = false := by
    simp [rebuildUnderWay, rebuildStarted_without]
  unfold waitAnswer
  rw [sinceReady_without]
  cases h : sinceReady log with
  | none =>
    have over : rebuildUnderWay now log = false := by simpa [current, h] using over
    simp only [Option.map_none, over, without]
  | some found =>
    obtain ⟨thisBuild, since⟩ := found
    have over : rebuildUnderWay now since = false := by simpa [current, h] using over
    simp only [Option.map_some, over, without, fileAnswer_without, about, starts, watching]

theorem current_at (before after : List Event) (e : Event) (one : e.aboutARebuild = true)
    (quiet : after.all Event.isQuiet = true) : ∃ earlier, current (before ++ e :: after) = earlier ++ e :: after := by
  have notReady : ∀ other ∈ e :: after, ∀ b, other ≠ .ready b := by
    intro other inside b same
    rcases List.mem_cons.mp inside with rfl | inside
    · simp [same, Event.aboutARebuild] at one
    · simpa [same, Event.isQuiet] using List.all_eq_true.mp quiet other inside
  unfold current
  rw [sinceReady_end _ _ notReady]
  cases sinceReady before with
  | none => exact ⟨before, rfl⟩
  | some found => exact ⟨found.2, rfl⟩

theorem quiet_is_not_about_a_rebuild {after : List Event} (quiet : after.all Event.isQuiet = true) :
    after.any Event.aboutARebuild = false := by
  induction after with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [Event.isQuiet, Event.aboutARebuild]

theorem whyIn_last (now : Now) (before after : List Event) (e : Event) (one : e.aboutARebuild = true) :
    whyIn now (before ++ e :: after) = whyIn now (e :: after) := by
  induction before with
  | nil => rfl
  | cons first rest ih => rw [← ih]; simp [whyIn, one]

theorem rebuildStarted_last (before after : List Event) (e : Event) (one : e.aboutARebuild = true)
    (quiet : after.all Event.isQuiet = true) : rebuildStarted (before ++ e :: after) = decide (e = .building) := by
  induction before with
  | nil => simp [rebuildStarted, quiet_is_not_about_a_rebuild quiet]
  | cons first rest ih => simp [rebuildStarted, one, ih]

/-- Once a fresh rebuild failed, `wait` prints why and no longer takes it for one that is under way. -/
theorem a_failed_rebuild_is_over_and_named {now : Now} {log : List Event} {why : Why}
    (failed : FreshRebuildFailed now log why) :
    rebuildUnderWay now (current log) = false ∧ whyIn now (current log) = some why := by
  cases failed with
  | wrote before after reason quiet =>
    obtain ⟨earlier, split⟩ := current_at before after (.rebuildFailed reason) rfl quiet
    rw [split, whyIn_last _ _ _ _ rfl]
    simp [rebuildUnderWay, rebuildStarted_last _ _ (.rebuildFailed reason) rfl quiet, whyIn,
      quiet_is_not_about_a_rebuild quiet]
  | watcherStopped before after quiet stopped =>
    obtain ⟨earlier, split⟩ := current_at before after .building rfl quiet
    rw [split, whyIn_last _ _ _ _ rfl]
    simp [rebuildUnderWay, stopped, whyIn, quiet_is_not_about_a_rebuild quiet]

theorem current_is_the_end (log : List Event) :
    (∃ before, log = before ++ current log) ∧ ∀ e ∈ current log, ∀ b, e ≠ .ready b := by
  unfold current
  cases h : sinceReady log with
  | none => exact ⟨⟨[], rfl⟩, by simpa using sinceReady_none h⟩
  | some found => exact sinceReady_some h

theorem a_named_reason_is_of_a_failed_rebuild {now : Now} {log : List Event} {why : Why}
    (named : whyIn now (current log) = some why) : FreshRebuildFailed now log why := by
  obtain ⟨⟨before, split⟩, noReady⟩ := current_is_the_end log
  rw [split]
  generalize current log = events at named noReady
  clear split
  induction events generalizing before with
  | nil => simp [whyIn] at named
  | cons e rest ih =>
    cases later : rest.any Event.aboutARebuild with
    | true =>
      rw [show before ++ e :: rest = (before ++ [e]) ++ rest by simp]
      exact ih _ (by simpa [whyIn, later] using named) fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    | false =>
      have quiet : rest.all Event.isQuiet = true := by
        rw [List.all_eq_true]
        intro other inside
        have notReady := noReady other (List.mem_cons_of_mem _ inside)
        have notARebuild := List.any_eq_false.mp later other inside
        cases other <;> simp_all [Event.isQuiet, Event.aboutARebuild]
      cases e <;> simp [whyIn, later] at named
      · obtain ⟨stopped, rfl⟩ := named
        exact .watcherStopped _ _ quiet stopped
      · subst named
        exact .wrote _ _ _ quiet

theorem R9 (log : List Event) (now : Now) (inTheHotBuild : Bool) :
    (∀ why, FreshRebuildFailed now log why →
      (reply log now inTheHotBuild).answer = (reply (withoutRebuilds log) now inTheHotBuild).answer
        ∧ (reply log now inTheHotBuild).why = some why)
    ∧ ((∀ why, ¬ FreshRebuildFailed now log why) → (reply log now inTheHotBuild).why = none) := by
  constructor
  · intro why failed
    obtain ⟨over, named⟩ := a_failed_rebuild_is_over_and_named failed
    exact ⟨by simp [reply, a_failed_rebuild_changes_no_answer log now over], named⟩
  · intro never
    cases named : (reply log now inTheHotBuild).why with
    | none => rfl
    | some why => exact absurd (a_named_reason_is_of_a_failed_rebuild named) (never why)

/-- A rebuild can fail, and an app that reports ready again ends its reason. -/
example : (reply [.ready true, .building, .rebuildFailed 7] ⟨.built, true, true, true⟩ true) = ⟨.unchanged, some (.wrote 7)⟩
    ∧ (reply [.ready true, .building, .rebuildFailed 7, .ready true] ⟨.built, true, true, true⟩ true)
      = ⟨.unchanged, none⟩ := by decide
