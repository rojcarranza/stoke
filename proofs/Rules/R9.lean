import Rules.Wait

/-!
R9: The command `stoke wait` never waits for a fresh rebuild that has failed: once it failed, or the watcher that ran
it stopped, `wait` answers from the app and the watcher as they are now, as if the rebuild had never been tried, and
prints why until an app reports `ready` again.

A failed rebuild is tried again at the next save, so one that failed and one that is under way can stand in the same
log. `wait` may then wait for the one under way, and the reason of the one that failed stays under its answer.

The session's build is one of the things `wait` takes as they are now. A rebuild that built and whose app did not come
up leaves state.json with the new build, so an old app that still runs is then an app of another build, and R3 says 3.

The proof covers every reply that `wait` gives from the log. When it cannot read the file it is asked about, it exits 3
before it has a reply, and prints no reason of a failed rebuild; no case tries that.
-/

/-- Neither an app that reported ready nor anything about a fresh rebuild. -/
def Event.isQuiet : Event → Bool
  | .ready _ | .building | .rebuildFailed _ => false
  | _ => true

/-- Since the app last reported ready this fresh rebuild failed, and none failed after it: the watcher wrote so, or
the watcher stopped after the rebuild began, whether or not another one began since. -/
inductive LastFailedRebuild (now : Now) : List Event → Why → Prop
  | wrote (before after : List Event) (reason : Nat) :
      after.all Event.isQuiet = true → LastFailedRebuild now (before ++ .rebuildFailed reason :: after) (.wrote reason)
  | wroteAndTriedAgain (before between after : List Event) (reason : Nat) :
      between.all Event.isQuiet = true → after.all Event.isQuiet = true → now.watcherRuns = true →
      LastFailedRebuild now (before ++ .rebuildFailed reason :: (between ++ .building :: after)) (.wrote reason)
  | watcherStopped (before after : List Event) :
      after.all Event.isQuiet = true → now.watcherRuns = false →
      LastFailedRebuild now (before ++ .building :: after) .watcherStopped
  | watcherStoppedAndTriedAgain (before between after : List Event) :
      between.all Event.isQuiet = true → after.all Event.isQuiet = true → now.watcherRuns = true →
      LastFailedRebuild now (before ++ .building :: (between ++ .building :: after)) .watcherStopped

/-- Whether the fresh rebuild that began right before these events has failed. -/
def failedIn (now : Now) : List Event → Bool
  | [] => !now.watcherRuns
  | .ready _ :: _ => false
  | .building :: _ | .rebuildFailed _ :: _ => true
  | _ :: rest => failedIn now rest

/-- The log of the same session in which no rebuild that failed was ever tried. -/
def withoutFailedRebuilds (now : Now) : List Event → List Event
  | [] => []
  | .building :: rest =>
    if failedIn now rest then withoutFailedRebuilds now rest else .building :: withoutFailedRebuilds now rest
  | .rebuildFailed _ :: rest => withoutFailedRebuilds now rest
  | e :: rest => e :: withoutFailedRebuilds now rest

theorem sinceReady_without (now : Now) (log : List Event) :
    sinceReady (withoutFailedRebuilds now log)
      = (sinceReady log).map fun found => (found.1, withoutFailedRebuilds now found.2) := by
  induction log with
  | nil => rfl
  | cons e rest ih =>
    cases hr : sinceReady rest <;> cases e <;> simp_all [withoutFailedRebuilds, sinceReady] <;> split
      <;> simp_all [sinceReady]

theorem lastStart_without (now : Now) (events : List Event) :
    lastStart (withoutFailedRebuilds now events)
      = (lastStart events).map fun found => (found.1, withoutFailedRebuilds now found.2) := by
  induction events with
  | nil => rfl
  | cons e rest ih =>
    cases hr : lastStart rest <;> cases e <;> simp_all [withoutFailedRebuilds, lastStart, Event.starts] <;> split
      <;> simp_all [lastStart, Event.starts]

theorem outcome_without (now : Now) (g : Nat) (events : List Event) :
    outcome g (withoutFailedRebuilds now events) = outcome g events := by
  induction events with
  | nil => rfl
  | cons e rest ih =>
    cases e <;> simp_all [withoutFailedRebuilds, outcome] <;> split <;> simp_all [outcome]

theorem fileAnswer_without (now : Now) (v : Version) (events : List Event) :
    fileAnswer v (withoutFailedRebuilds now events) = fileAnswer v events := by
  unfold fileAnswer
  rw [lastStart_without]
  cases lastStart events with
  | none => rfl
  | some found => obtain ⟨e, rest⟩ := found; cases e <;> simp [outcome_without]

theorem any_without (now : Now) (p : Event → Bool) (rebuilds : ∀ e : Event, e.aboutARebuild = true → p e = false)
    (events : List Event) : (withoutFailedRebuilds now events).any p = events.any p := by
  have building : p .building = false := rebuilds _ rfl
  have failed (reason : Nat) : p (.rebuildFailed reason) = false := rebuilds _ rfl
  induction events with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [withoutFailedRebuilds] <;> split <;> simp_all

theorem no_rebuild_started {events : List Event} (none : events.any Event.aboutARebuild = false) :
    rebuildStarted events = false := by
  induction events with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [rebuildStarted, Event.aboutARebuild]

theorem quiet_iff {events : List Event} (noReady : ∀ e ∈ events, ∀ b, e ≠ .ready b) :
    events.all Event.isQuiet = !events.any Event.aboutARebuild := by
  induction events with
  | nil => rfl
  | cons e rest ih =>
    have := ih fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    cases e <;> simp_all [Event.isQuiet, Event.aboutARebuild]

theorem failedIn_iff {now : Now} {events : List Event} (noReady : ∀ e ∈ events, ∀ b, e ≠ .ready b) :
    failedIn now events = !(now.watcherRuns && !events.any Event.aboutARebuild) := by
  induction events with
  | nil => simp [failedIn]
  | cons e rest ih =>
    have := ih fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    cases e <;> simp_all [failedIn, Event.aboutARebuild]

theorem rebuildStarted_skips {e : Event} {rest : List Event} (other : e ≠ .building) :
    rebuildStarted (e :: rest) = rebuildStarted rest := by
  cases later : rest.any Event.aboutARebuild with
  | true => rw [rebuildStarted, ite_eq_left later]
  | false => rw [no_rebuild_started later, rebuildStarted, ite_eq_right (by simp [later])]; simp [other]

theorem nothing_added {now : Now} (events : List Event) : (withoutFailedRebuilds now events).Sublist events := by
  induction events with
  | nil => exact .slnil
  | cons e rest ih => cases e <;> simp [withoutFailedRebuilds, ih] <;> split <;> simp [ih, ih.cons]

theorem rebuildStarted_without {now : Now} {events : List Event} (runs : now.watcherRuns = true)
    (noReady : ∀ e ∈ events, ∀ b, e ≠ .ready b) :
    rebuildStarted (withoutFailedRebuilds now events) = rebuildStarted events := by
  induction events with
  | nil => rfl
  | cons e rest ih =>
    have noReady' : ∀ e ∈ rest, ∀ b, e ≠ .ready b := fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    have same := ih noReady'
    by_cases building : e = .building
    · subst building
      rw [withoutFailedRebuilds, failedIn_iff noReady', runs]
      cases later : rest.any Event.aboutARebuild with
      | true => simpa [rebuildStarted, later] using same
      | false =>
        have still : (withoutFailedRebuilds now rest).any Event.aboutARebuild = false := by
          rw [List.any_eq_false] at later ⊢
          exact fun e inside => later e ((nothing_added rest).subset inside)
        simp only [Bool.not_false, Bool.true_and, Bool.not_true, Bool.false_eq_true, ↓reduceIte, rebuildStarted, still,
          later]
    · rw [rebuildStarted_skips building, ← same]
      cases e <;> simp_all [withoutFailedRebuilds, rebuildStarted_skips]

theorem rebuildUnderWay_without {now : Now} {events : List Event} (noReady : ∀ e ∈ events, ∀ b, e ≠ .ready b) :
    rebuildUnderWay now (withoutFailedRebuilds now events) = rebuildUnderWay now events := by
  cases runs : now.watcherRuns with
  | false => simp [rebuildUnderWay, runs]
  | true => simp [rebuildUnderWay, runs, rebuildStarted_without runs noReady]

theorem a_failed_rebuild_changes_no_answer (log : List Event) (now : Now) :
    waitAnswer log now = waitAnswer (withoutFailedRebuilds now log) now := by
  have about := any_without now Event.aboutTheFile
    (by intro e; cases e <;> simp [Event.aboutARebuild, Event.aboutTheFile])
  have starts := any_without now (·.starts = some now.onDisk)
    (by intro e; cases e <;> simp [Event.aboutARebuild, Event.starts])
  have watching (events : List Event) : Event.watching ∈ withoutFailedRebuilds now events ↔ Event.watching ∈ events := by
    have same := any_without now (· = .watching) (by intro e; cases e <;> simp [Event.aboutARebuild]) events
    have holds (events : List Event) : events.any (· = .watching) = true ↔ Event.watching ∈ events := by
      simp only [List.any_eq_true, decide_eq_true_eq, exists_eq_right]
    rw [← holds, ← holds, same]
  unfold waitAnswer
  rw [sinceReady_without]
  cases h : sinceReady log with
  | none => simp only [Option.map_none, rebuildUnderWay_without (sinceReady_none h)]
  | some found =>
    obtain ⟨thisBuild, since⟩ := found
    simp only [Option.map_some, rebuildUnderWay_without (sinceReady_some h).2, fileAnswer_without, about, starts,
      watching]

theorem current_is_the_end (log : List Event) :
    (∃ before, log = before ++ current log) ∧ ∀ e ∈ current log, ∀ b, e ≠ .ready b := by
  unfold current
  cases h : sinceReady log with
  | none => exact ⟨⟨[], rfl⟩, by simpa using sinceReady_none h⟩
  | some found => exact sinceReady_some h

theorem quiet_events {events : List Event} (quiet : events.all Event.isQuiet = true) :
    events.any Event.aboutARebuild = false ∧ ∀ e ∈ events, ∀ b, e ≠ .ready b := by
  constructor
  · induction events with
    | nil => rfl
    | cons e rest ih => cases e <;> simp_all [Event.isQuiet, Event.aboutARebuild]
  · intro e inside b same
    simpa [same, Event.isQuiet] using List.all_eq_true.mp quiet e inside

theorem whyIn_quiet {now : Now} {events : List Event} (quiet : events.all Event.isQuiet = true) :
    whyIn now events = none := by
  induction events with
  | nil => rfl
  | cons e rest ih => cases e <;> simp_all [Event.isQuiet, whyIn]

theorem whyIn_skips {now : Now} {between rest : List Event} (quiet : between.all Event.isQuiet = true) :
    whyIn now (between ++ rest) = whyIn now rest := by
  induction between with
  | nil => rfl
  | cons e more ih => cases e <;> simp_all [Event.isQuiet, whyIn] <;> split <;> simp_all

theorem whyIn_end {now : Now} {after : List Event} {why : Why} (named : whyIn now after = some why)
    (before : List Event) : whyIn now (before ++ after) = some why := by
  induction before with
  | nil => exact named
  | cons e rest ih => simp [whyIn, ih]

theorem named_at {now : Now} {before after : List Event} {why : Why} (named : whyIn now after = some why)
    (noReady : ∀ e ∈ after, ∀ b, e ≠ .ready b) : whyIn now (current (before ++ after)) = some why := by
  unfold current
  rw [sinceReady_end _ _ noReady]
  cases sinceReady before with
  | none => exact whyIn_end named before
  | some found => exact whyIn_end named found.2

theorem a_failed_rebuild_is_named {now : Now} {log : List Event} {why : Why}
    (failed : LastFailedRebuild now log why) : whyIn now (current log) = some why := by
  cases failed with
  | wrote before after reason quiet =>
    refine named_at (by simp [whyIn, whyIn_quiet quiet]) ?_
    simpa using (quiet_events quiet).2
  | wroteAndTriedAgain before between after reason quiet quiet' runs =>
    refine named_at (by simp [whyIn, whyIn_skips quiet, whyIn_quiet quiet', runs, (quiet_events quiet').1]) ?_
    have := (quiet_events quiet).2
    have := (quiet_events quiet').2
    intro e inside
    simp only [List.mem_cons, List.mem_append] at inside
    rcases inside with rfl | inside | rfl | inside <;> simp_all
  | watcherStopped before after quiet stopped =>
    refine named_at (by simp [whyIn, whyIn_quiet quiet, stopped]) ?_
    simpa using (quiet_events quiet).2
  | watcherStoppedAndTriedAgain before between after quiet quiet' runs =>
    refine named_at (by simp [whyIn, whyIn_skips quiet, whyIn_quiet quiet', runs, (quiet_events quiet').1,
      Event.aboutARebuild]) ?_
    have := (quiet_events quiet).2
    have := (quiet_events quiet').2
    intro e inside
    simp only [List.mem_cons, List.mem_append] at inside
    rcases inside with rfl | inside | rfl | inside <;> simp_all

/-- Events with no `ready` that name no failed rebuild hold none, or only the one under way. -/
theorem none_named {now : Now} {events : List Event} (noReady : ∀ e ∈ events, ∀ b, e ≠ .ready b)
    (unnamed : whyIn now events = none) :
    events.all Event.isQuiet = true
      ∨ now.watcherRuns = true ∧ ∃ between after, events = between ++ .building :: after
          ∧ between.all Event.isQuiet = true ∧ after.all Event.isQuiet = true := by
  induction events with
  | nil => exact .inl rfl
  | cons e rest ih =>
    have noReady' : ∀ e ∈ rest, ∀ b, e ≠ .ready b := fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    cases later : whyIn now rest with
    | some why => simp [whyIn, later] at unnamed
    | none =>
      cases quiet : e.isQuiet with
      | true =>
        rcases ih noReady' later with all | ⟨runs, between, after, split, one, two⟩
        · exact .inl (by simp [quiet, all])
        · exact .inr ⟨runs, e :: between, after, by simp [split], by simp [quiet, one], two⟩
      | false =>
        cases e <;> simp [Event.isQuiet] at quiet
        · exact absurd rfl (noReady _ (List.mem_cons_self) _)
        · simp [whyIn, later] at unnamed
          exact .inr ⟨unnamed.1, [], rest, rfl, rfl, by rw [quiet_iff noReady']; simpa using unnamed.2⟩
        · simp [whyIn, later] at unnamed

theorem a_named_reason_is_of_a_failed_rebuild {now : Now} {log : List Event} {why : Why}
    (named : whyIn now (current log) = some why) : LastFailedRebuild now log why := by
  obtain ⟨⟨before, split⟩, noReady⟩ := current_is_the_end log
  rw [split]
  generalize current log = events at named noReady
  clear split
  induction events generalizing before with
  | nil => simp [whyIn] at named
  | cons e rest ih =>
    have noReady' : ∀ e ∈ rest, ∀ b, e ≠ .ready b := fun other inside => noReady other (List.mem_cons_of_mem _ inside)
    cases later : whyIn now rest with
    | some other =>
      rw [show before ++ e :: rest = (before ++ [e]) ++ rest by simp]
      exact ih _ (by simpa [whyIn, later] using named) noReady'
    | none =>
      rcases none_named noReady' later with quiet | ⟨runs, between, after, rfl, one, two⟩
      · cases e <;> simp [whyIn, later] at named
        · obtain ⟨again, rfl⟩ := named
          refine .watcherStopped _ _ quiet ?_
          cases runs : now.watcherRuns with
          | false => rfl
          | true =>
            obtain ⟨other, inside, about⟩ := again runs
            exact absurd about (List.any_eq_false.mp (quiet_events quiet).1 other inside)
        · subst named
          exact .wrote _ _ _ quiet
      · cases e <;> simp [whyIn, later] at named
        · obtain ⟨_, rfl⟩ := named
          exact .watcherStoppedAndTriedAgain _ _ _ one two runs
        · subst named
          exact .wroteAndTriedAgain _ _ _ _ one two runs

theorem R9 (log : List Event) (now : Now) (inTheHotBuild : Bool) :
    (reply log now inTheHotBuild).answer = (reply (withoutFailedRebuilds now log) now inTheHotBuild).answer
    ∧ ∀ why, (reply log now inTheHotBuild).why = some why ↔ LastFailedRebuild now log why := by
  constructor
  · simp [reply, a_failed_rebuild_changes_no_answer log now]
  · exact fun why => ⟨a_named_reason_is_of_a_failed_rebuild, a_failed_rebuild_is_named⟩

/-- A rebuild can fail, its reason stays while the next one runs, and an app that reports ready again ends it. -/
example : (reply [.ready true, .building, .rebuildFailed 7] ⟨.built, true, true, true⟩ true) = ⟨.unchanged, some (.wrote 7)⟩
    ∧ (reply [.ready true, .building, .rebuildFailed 7, .building] ⟨.built, true, true, true⟩ true)
      = ⟨.pending, some (.wrote 7)⟩
    ∧ (reply [.ready true, .building, .rebuildFailed 7, .building, .ready true] ⟨.built, true, true, true⟩ true)
      = ⟨.unchanged, none⟩ := by decide
