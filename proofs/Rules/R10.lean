import Rules.Wait

/-!
R10: With no fresh rebuild under way, `stoke wait` keeps waiting only while the app and the watcher run and this
version of the file has no answer yet.

`wait` keeps waiting after a look whose answer is `pending`, and looks again 0.05 s later. The rule holds for each look
on its own, so it holds for as long as `wait` waits for the answer. After an exit 0, `wait --check` also waits for the
screen's tree, up to 30 s; that wait is not in this rule's proof.
-/

/-- The last line about a fresh rebuild since the app last reported ready is that it began, and its watcher runs. -/
def FreshRebuildUnderWay (now : Now) (log : List Event) : Prop :=
  now.watcherRuns = true ∧ ∃ before after, log = before ++ .building :: after
    ∧ ∀ e ∈ after, e.aboutARebuild = false ∧ ∀ b, e ≠ .ready b

/-- The lines that tell how a compiled generation ended: from the loader, the compiler or the linker. -/
def Event.ends (g : Nat) (e : Event) : Prop := e = .reloaded g ∨ e = .failed g ∨ e = .loadFailed g

/-- Lines after which an earlier line about a version still holds: no app reported ready, and the watcher started on no
version. -/
def Lasting (after : List Event) : Prop := ∀ e ∈ after, e.starts = none ∧ ∀ b, e ≠ .ready b

/-- The log answers this version of the file. -/
inductive HasAnswer (v : Version) : List Event → Prop
  | nobodyEditedIt (before since : List Event) (b : Bool) :
      v = .built → (∀ e ∈ since, e.aboutTheFile = false ∧ ∀ b, e ≠ .ready b) →
      HasAnswer v (before ++ .ready b :: since)
  | sameCode (before after : List Event) : Lasting after → HasAnswer v (before ++ .unchanged v :: after)
  | refused (before after : List Event) : Lasting after → HasAnswer v (before ++ .refused v :: after)
  | ended (before between after : List Event) (g : Nat) (e : Event) :
      e.ends g → Lasting (between ++ e :: after) → HasAnswer v (before ++ .compiling v g :: (between ++ e :: after))

theorem lastStart_end (before after : List Event) (e : Event) (starts : e.starts.isSome = true)
    (lasting : ∀ other ∈ after, other.starts = none) : lastStart (before ++ e :: after) = some (e, after) := by
  have quiet : lastStart after = none := by
    induction after with
    | nil => rfl
    | cons first rest ih => simp_all [lastStart]
  induction before with
  | nil => simp [lastStart, quiet, starts]
  | cons first rest ih => simp [lastStart, ih]

theorem outcome_exists (g : Nat) (e : Event) (ends : e.ends g) (between after : List Event) :
    (outcome g (between ++ e :: after)).isSome = true := by
  induction between with
  | nil => rcases ends with rfl | rfl | rfl <;> simp [outcome]
  | cons first rest ih => cases first <;> simp [outcome, ih] <;> split <;> simp [ih]

theorem rebuildStarted_split {events : List Event} (started : rebuildStarted events = true) :
    ∃ before after, events = before ++ .building :: after ∧ ∀ e ∈ after, e.aboutARebuild = false := by
  induction events with
  | nil => simp [rebuildStarted] at started
  | cons e rest ih =>
    cases later : rest.any Event.aboutARebuild with
    | true =>
      obtain ⟨before, after, rfl, last⟩ := ih (by simpa [rebuildStarted, later] using started)
      exact ⟨e :: before, after, rfl, last⟩
    | false =>
      simp only [rebuildStarted, later, Bool.false_eq_true, ↓reduceIte, decide_eq_true_eq] at started
      subst started
      exact ⟨[], rest, rfl, by simpa using later⟩

/-- What `wait` reads as a rebuild under way is one. -/
theorem under_way {now : Now} {log : List Event} (h : rebuildUnderWay now (current log) = true) :
    FreshRebuildUnderWay now log := by
  simp only [rebuildUnderWay, Bool.and_eq_true] at h
  obtain ⟨runs, started⟩ := h
  obtain ⟨before, after, split, last⟩ := rebuildStarted_split started
  refine ⟨runs, ?_⟩
  cases hs : sinceReady log with
  | none =>
    simp only [current, hs, Option.map_none, Option.getD_none] at split
    exact ⟨before, after, split, fun e inside => ⟨last e inside, sinceReady_none hs e (by simp [split, inside])⟩⟩
  | some found =>
    simp only [current, hs, Option.map_some, Option.getD_some] at split
    obtain ⟨⟨first, whole⟩, none⟩ := sinceReady_some hs
    exact ⟨first ++ before, after, by rw [whole, split]; simp,
      fun e inside => ⟨last e inside, none e (by simp [split, inside])⟩⟩

theorem fileAnswer_exists {v : Version} {log : List Event} {b : Bool} {since : List Event}
    (reported : sinceReady log = some (b, since)) (has : HasAnswer v log) :
    (fileAnswer v since).isSome = true ∨ (v = .built ∧ since.any Event.aboutTheFile = false) := by
  have started (before after : List Event) (e : Event) (starts : e.starts.isSome = true) (lasting : Lasting after)
      (split : sinceReady (before ++ e :: after) = some (b, since)) : lastStart since = some (e, after) := by
    have notReady : ∀ other ∈ e :: after, ∀ b, other ≠ .ready b := by
      intro other inside c same
      rcases List.mem_cons.mp inside with rfl | inside
      · simp [same, Event.starts] at starts
      · exact (lasting other inside).2 c same
    rw [sinceReady_end _ _ notReady] at split
    cases hb : sinceReady before with
    | none => simp [hb] at split
    | some found =>
      simp only [hb, Option.map_some, Option.some.injEq, Prod.mk.injEq] at split
      rw [← split.2]
      exact lastStart_end _ _ _ starts fun other inside => (lasting other inside).1
  cases has with
  | nobodyEditedIt before after c built quiet =>
    right
    refine ⟨built, ?_⟩
    rw [show before ++ .ready c :: after = (before ++ [.ready c]) ++ after by simp,
      sinceReady_end _ _ fun e inside => (quiet e inside).2] at reported
    have one : ∀ before : List Event, sinceReady (before ++ [.ready c]) = some (c, []) := by
      intro before
      induction before with
      | nil => rfl
      | cons e rest ih => simp [sinceReady, ih]
    simp only [one, Option.map_some, List.nil_append, Option.some.injEq, Prod.mk.injEq] at reported
    rw [← reported.2, List.any_eq_false]
    exact fun e inside => by simp [(quiet e inside).1]
  | sameCode before after lasting => left; simp [fileAnswer, started _ _ _ rfl lasting reported]
  | refused before after lasting => left; simp [fileAnswer, started _ _ _ rfl lasting reported]
  | ended before between after g e ends lasting =>
    left
    simp [fileAnswer, started _ _ _ rfl lasting reported, outcome_exists g e ends]

theorem R10 (log : List Event) (now : Now) (inTheHotBuild : Bool) (noRebuild : ¬ FreshRebuildUnderWay now log)
    (waits : (reply log now inTheHotBuild).answer = .pending) :
    now.appRuns = true ∧ now.watcherRuns = true ∧ ¬ HasAnswer now.onDisk log := by
  have over : rebuildUnderWay now (current log) = false := by
    cases h : rebuildUnderWay now (current log) with
    | false => rfl
    | true => exact absurd (under_way h) noRebuild
  cases inTheHotBuild with
  | false => simp [reply] at waits
  | true =>
    simp only [reply, ↓reduceIte] at waits
    cases h : sinceReady log with
    | none => simp_all [waitAnswer, current]
    | some found =>
      obtain ⟨thisBuild, since⟩ := found
      simp only [current, h, Option.map_some, Option.getD_some] at over
      suffices now.appRuns = true ∧ now.watcherRuns = true ∧ fileAnswer now.onDisk since = none
          ∧ (now.onDisk = .built → since.any Event.aboutTheFile = true) by
        refine ⟨this.1, this.2.1, fun has => ?_⟩
        rcases fileAnswer_exists h has with found | ⟨built, untouched⟩
        · simp [this.2.2.1] at found
        · simp [this.2.2.2 built] at untouched
      cases hf : fileAnswer now.onDisk since with
      | some a =>
        rcases fileAnswer_is_an_answer _ _ _ hf with r | r | r | r <;> cases thisBuild <;> cases hr : now.appRuns
          <;> simp_all [waitAnswer, standing, Answer.exit]
      | none =>
        cases thisBuild <;> cases hr : now.appRuns <;> cases hw : now.watcherRuns <;> cases hd : now.onDisk
          <;> cases ha : since.any Event.aboutTheFile
          <;> simp_all [waitAnswer, standing, Answer.exit]

/-- `wait` does wait: for an edit that still compiles, and not for one that has its answer. -/
example : (reply [.ready true, .watching, .compiling .edited 1] ⟨.edited, true, true, false⟩ true).answer = .pending
    ∧ (reply [.ready true, .watching, .compiling .edited 1, .failed 1] ⟨.edited, true, true, false⟩ true).answer
      = .compileError := by decide
