/-!
R8: With `--check`, `stoke wait` reports each fault its three layout checks describe, and says so when they could not
run.

The first half of the definitions says what a fault is, in the words of docs/ARCHITECTURE.md section 9: what assistive
technology comes to on the screen, what a control is, and when a control is too small, has no label or overlaps
another. The second half, from `View.elements` on, works out what `wait --check` prints. The theorem says that the two
agree on every screen, with any number of views nested to any depth and frames of any size.

It covers the loader's screen reader (Sources/stoke/Loader), `LayoutChecks`, and `wait` in Sources/stoke/Commands.swift.

What it takes as given: a view has one parent, and the answer that `wait` read is the loader's.
-/

/-- One axis of a frame, in points. -/
structure Span where
  start : Rat
  size : Rat

structure Frame where
  across : Span
  down : Span

/-- The two spans share a stretch longer than `more`. -/
def Span.Share (more : Rat) (a b : Span) : Prop :=
  ∃ first last, last - first > more ∧ a.start ≤ first ∧ last ≤ a.start + a.size ∧ b.start ≤ first ∧
    last ≤ b.start + b.size

/-- What UIKit has a view as. `item` is an accessibility element that is no view, such as SwiftUI's. -/
inductive Kind
  | plain | navigationBar | tabBar | toolbar | scrollView | switch | textField | textView | slider | item
deriving DecidableEq

inductive Trait
  | keyboardKey | toggle | searchField | adjustable | link | button | header | image | staticText
deriving DecidableEq

/-- What UIKit says of one view or element. `unseen`: the view is hidden, or all but transparent. -/
structure Facts where
  kind : Kind
  unseen : Bool
  elementsHidden : Bool
  isModal : Bool
  isElement : Bool
  traits : List Trait
  label : String
  placeholder : String
  frame : Frame

/-- A view or an element with what it holds, from the lowest to the topmost. -/
inductive View | mk (facts : Facts) (children : List View)

def View.facts : View → Facts | mk facts _ => facts
def View.children : View → List View | mk _ children => children

/-- The windows, and the frame that they show. Each window is read by itself. -/
structure Screen where
  windows : List View
  frame : Frame

/-! What a fault is. -/

def Facts.IsSkipped (v : Facts) : Prop := v.unseen = true ∨ v.elementsHidden = true

/-- A modal view that shows hides what lies under it from assistive technology. -/
def Facts.Covers (v : Facts) : Prop := v.isModal = true ∧ v.unseen = false ∧ v.kind ≠ .item

/-- `Reads views at_ way v`: from `views`, assistive technology comes to `v` by the numbers `at_`, through the views
`way`. An element is read as a whole, so nothing inside it is. -/
inductive Reads : List View → List Nat → List Facts → View → Prop
  | here {views i v} : views[i]? = some v → (∀ j above, i < j → views[j]? = some above → ¬ above.facts.Covers) →
      ¬ v.facts.IsSkipped → Reads views [i] [v.facts] v
  | inside {views i v at_ way w} : views[i]? = some v →
      (∀ j above, i < j → views[j]? = some above → ¬ above.facts.Covers) →
      ¬ v.facts.IsSkipped → v.facts.isElement = false → Reads v.children at_ way w →
      Reads views (i :: at_) (v.facts :: way) w

def Facts.IsBar (v : Facts) : Prop := v.kind = .navigationBar ∨ v.kind = .tabBar ∨ v.kind = .toolbar

/-- What it holds can pass under a bar. A text view is a scroll view too: its text does. -/
def Facts.Scrolls (v : Facts) : Prop := v.kind = .scrollView ∨ v.kind = .textView

/-- A person taps or types into it. A key belongs to the system's keyboard. -/
def Facts.IsControl (v : Facts) : Prop :=
  v.kind = .switch ∨ v.kind = .textField ∨ v.kind = .textView ∨ v.kind = .slider ∨
    .keyboardKey ∉ v.traits ∧ ∃ t ∈ v.traits, t = .toggle ∨ t = .searchField ∨ t = .adjustable ∨ t = .link ∨ t = .button

/-- `Control screen at_ way v`: `v` is a control on the screen, at `at_`: the number of its window, then those of the
views inside it. `way` ends with `v`. -/
def Control (screen : Screen) (at_ : List Nat) (way : List Facts) (v : Facts) : Prop :=
  ∃ window rest view, at_ = window :: rest ∧ (∃ w, screen.windows[window]? = some w ∧ Reads [w] (0 :: rest) way view) ∧
    view.facts = v ∧ v.isElement = true ∧ v.IsControl ∧
    v.frame.across.Share 0 screen.frame.across ∧ v.frame.down.Share 0 screen.frame.down

/-- VoiceOver reads a text field with no label by its placeholder. -/
def Facts.spoken (v : Facts) : String := if v.label = "" ∧ v.kind = .textField then v.placeholder else v.label

def IsBlank (text : String) : Prop := ∀ letter ∈ text.toList, letter = ' ' ∨ letter = '\t' ∨ letter = '\n'

/-- Sizes count as they are printed, to a tenth of a point: 43.95 is the least that prints as 44. -/
def leastTarget : Rat := 4395 / 100

inductive Fault
  | small (control : List Nat) | unlabeled (control : List Nat) | overlapping (one other : List Nat)
deriving DecidableEq

/-- The three layout checks. -/
def Describes (screen : Screen) : Fault → Prop
  | .small at_ => ∃ way v, Control screen at_ way v ∧ (v.frame.across.size < leastTarget ∨ v.frame.down.size < leastTarget) ∧
      ¬ ∃ bar ∈ way, bar.IsBar
  | .unlabeled at_ => ∃ way v, Control screen at_ way v ∧ IsBlank v.spoken
  | .overlapping one other => one ≠ other ∧ ∃ way v way' v', Control screen one way v ∧ Control screen other way' v' ∧
      v.frame.across.Share (1 / 2) v'.frame.across ∧ v.frame.down.Share (1 / 2) v'.frame.down ∧
      ¬ ((∃ bar ∈ way, bar.IsBar) ∧ ((∃ bar ∈ way', bar.IsBar) ∨ ∃ s ∈ way', s.Scrolls)) ∧
      ¬ ((∃ bar ∈ way', bar.IsBar) ∧ ∃ s ∈ way, s.Scrolls)

/-! What `wait --check` prints. -/

/-- What the loader answers when the command asks for the screen. `isLoading`: it read the screen while it was loading
an edit, for which the app takes the screen down. -/
inductive Answer | cannotRead | unreadable | screen (isLoading : Bool) (read : Screen)

/-- The screen that the checks run on. The command asks again after a reading during a load, and gives up in the end. -/
def reading : List Answer → Option Screen
  | .screen false read :: _ => some read
  | .screen true _ :: later => reading later
  | _ => none

inductive Role
  | button | link | switch | textfield | searchfield | adjustable | slider | key | header | image | text | element
deriving DecidableEq

def Facts.role (v : Facts) : Role :=
  match v.kind with
  | .switch => .switch
  | .textField | .textView => .textfield
  | .slider => .slider
  | _ =>
    if .keyboardKey ∈ v.traits then .key
    else if .toggle ∈ v.traits then .switch
    else if .searchField ∈ v.traits then .searchfield
    else if .adjustable ∈ v.traits then .adjustable
    else if .link ∈ v.traits then .link
    else if .button ∈ v.traits then .button
    else if .header ∈ v.traits then .header
    else if .image ∈ v.traits then .image
    else if .staticText ∈ v.traits then .text
    else .element

def Role.isControl : Role → Bool
  | .button | .link | .switch | .textfield | .searchfield | .adjustable | .slider => true
  | _ => false

structure Place where
  inBar : Bool
  scrolls : Bool

def Place.within (place : Place) (v : Facts) : Place where
  inBar := place.inBar || v.kind = .navigationBar || v.kind = .tabBar || v.kind = .toolbar
  scrolls := place.scrolls || v.kind = .scrollView || v.kind = .textView

/-- An element that the loader comes to: the numbers that lead to it, where it lies, and what UIKit says of it. -/
structure Element where
  at_ : List Nat
  place : Place
  facts : Facts

def Facts.covers (v : Facts) : Bool := v.isModal && !v.unseen && v.kind != .item

mutual
def View.elements (place : Place) : View → List Element
  | .mk v children =>
    if v.unseen || v.elementsHidden then []
    else if v.isElement then [⟨[], place.within v, v⟩]
    else elementsAmong (place.within v) 0 children

/-- `number` is that of the first view. -/
def elementsAmong (place : Place) (number : Nat) : List View → List Element
  | [] => []
  | v :: above =>
    (if above.any (·.facts.covers) then []
      else (v.elements place).map fun e => { e with at_ := number :: e.at_ }) ++
    elementsAmong place (number + 1) above
end

def elementsIn (number : Nat) : List View → List Element
  | [] => []
  | window :: others =>
    (window.elements ⟨false, false⟩).map (fun e => { e with at_ := number :: e.at_ }) ++ elementsIn (number + 1) others

def Span.shares (more : Rat) (a b : Span) : Bool :=
  min (a.start + a.size) (b.start + b.size) - max a.start b.start > more

def controlsOn (screen : Screen) : List Element :=
  (elementsIn 0 screen.windows).filter fun e =>
    e.facts.role.isControl && e.facts.frame.across.shares 0 screen.frame.across &&
      e.facts.frame.down.shares 0 screen.frame.down

def Element.isSmall (e : Element) : Bool :=
  !e.place.inBar && min e.facts.frame.across.size e.facts.frame.down.size < leastTarget

def Element.isUnlabeled (e : Element) : Bool :=
  e.facts.spoken.toList.all fun letter => letter = ' ' || letter = '\t' || letter = '\n'

def Element.overlaps (a b : Element) : Bool :=
  !(a.place.inBar && (b.place.inBar || b.place.scrolls)) && !(b.place.inBar && a.place.scrolls) &&
    a.facts.frame.across.shares (1 / 2) b.facts.frame.across && a.facts.frame.down.shares (1 / 2) b.facts.frame.down

def faultsAmong : List Element → List Fault
  | [] => []
  | e :: others =>
    (if e.isSmall then [.small e.at_] else []) ++ (if e.isUnlabeled then [.unlabeled e.at_] else []) ++
      (others.filter e.overlaps).map (fun other => .overlapping e.at_ other.at_) ++ faultsAmong others

inductive Line | fault (found : Fault) | didNotRun

/-- The lines that `wait` adds to its answer. -/
def added (check : Bool) (exit : Nat) (answers : List Answer) : List Line :=
  if check && exit = 0 then
    match reading answers with
    | some screen => (faultsAmong (controlsOn screen)).map .fault
    | none => [.didNotRun]
  else []

/-! The proof. -/

theorem shares_iff (more : Rat) (a b : Span) : a.shares more b = true ↔ a.Share more b := by
  simp only [Span.shares, Span.Share, decide_eq_true_eq]
  constructor
  · intro h
    exact ⟨max a.start b.start, min (a.start + a.size) (b.start + b.size), h, by grind, by grind, by grind, by grind⟩
  · rintro ⟨first, last, h⟩
    grind

theorem isControl_iff (v : Facts) : v.role.isControl = true ↔ v.IsControl := by
  unfold Facts.role Facts.IsControl
  cases v.kind <;> simp [Role.isControl] <;> grind

theorem isUnlabeled_iff (e : Element) : e.isUnlabeled = true ↔ IsBlank e.facts.spoken := by
  simp [Element.isUnlabeled, IsBlank, or_assoc]

theorem covers_iff (v : Facts) : v.covers = true ↔ v.Covers := by
  simp [Facts.covers, Facts.Covers, and_assoc]

/-- `place`, once a reader has come through the views `way`. -/
def Place.through (place : Place) (way : List Facts) : Place := way.foldl .within place

theorem through_inBar (way : List Facts) (place : Place) :
    (place.through way).inBar = true ↔ place.inBar = true ∨ ∃ bar ∈ way, bar.IsBar := by
  induction way generalizing place with
  | nil => simp [Place.through]
  | cons v rest ih =>
    have := ih (place.within v)
    simp only [Place.through, List.foldl_cons] at this ⊢
    rw [this]; simp [Place.within, Facts.IsBar]; grind

theorem through_scrolls (way : List Facts) (place : Place) :
    (place.through way).scrolls = true ↔ place.scrolls = true ∨ ∃ s ∈ way, s.Scrolls := by
  induction way generalizing place with
  | nil => simp [Place.through]
  | cons v rest ih =>
    have := ih (place.within v)
    simp only [Place.through, List.foldl_cons] at this ⊢
    rw [this]; simp [Place.within, Facts.Scrolls]; grind

/-- What the walk from `place` says of the element at `at_`: a reader comes to it. -/
def Found (place : Place) (views : List View) (e : Element) : Prop :=
  ∃ way w, Reads views e.at_ way w ∧ w.facts = e.facts ∧ e.facts.isElement = true ∧ e.place = place.through way

/-- The same for one view, by itself. -/
def FoundIn (place : Place) (v : View) (e : Element) : Prop :=
  ¬ v.facts.IsSkipped ∧
    (e = ⟨[], place.within v.facts, v.facts⟩ ∧ v.facts.isElement = true ∨
      v.facts.isElement = false ∧ Found (place.within v.facts) v.children e)

theorem found_iff (place : Place) (views : List View) (e : Element) :
    Found place views e ↔ ∃ i v at_, e.at_ = i :: at_ ∧ views[i]? = some v ∧
      (∀ j above, i < j → views[j]? = some above → ¬ above.facts.Covers) ∧ FoundIn place v { e with at_ := at_ } := by
  constructor
  · rintro ⟨way, w, reads, facts, element, place_⟩
    generalize hat : e.at_ = at_ at reads
    cases reads with
    | @here _ i v some_ clear shown =>
      exact ⟨i, w, [], rfl, some_, clear, shown, .inl ⟨by cases e; simp_all [Place.through], by rw [facts]; exact element⟩⟩
    | @inside _ i v rest way _ some_ clear shown notElement reads =>
      exact ⟨i, v, rest, rfl, some_, clear, shown, .inr ⟨notElement, way, w, reads, facts, element, place_⟩⟩
  · rintro ⟨i, v, at_, hat, some_, clear, shown, ⟨same, element⟩ | ⟨notElement, way, w, reads, facts, element, place_⟩⟩
    · injection same with h₁ h₂ h₃
      subst h₁
      exact ⟨[v.facts], v, hat ▸ .here some_ clear shown, h₃.symm, by rw [h₃]; exact element, h₂⟩
    · exact ⟨v.facts :: way, w, hat ▸ .inside some_ clear shown notElement reads, facts, element, place_⟩

theorem uncovered_iff (above : List View) :
    above.any (·.facts.covers) = false ↔ ∀ (j : Nat) (view : View), above[j]? = some view → ¬ view.facts.Covers := by
  simp only [List.any_eq_false, covers_iff, List.mem_iff_getElem?]
  exact ⟨fun h j view found => h view ⟨j, found⟩, fun h view ⟨j, found⟩ => h j view found⟩

mutual
theorem mem_elements (place : Place) : ∀ (v : View) (e : Element), e ∈ v.elements place ↔ FoundIn place v e
  | .mk v children, e => by
    have among := mem_elementsAmong (place.within v) 0 children e
    simp only [Nat.zero_add] at among
    rw [← found_iff] at among
    simp only [View.elements, FoundIn, View.facts, View.children, Facts.IsSkipped]
    split
    · simp_all
    · split <;> simp_all

theorem mem_elementsAmong (place : Place) (number : Nat) : ∀ (views : List View) (e : Element),
    e ∈ elementsAmong place number views ↔ ∃ i v at_, e.at_ = (number + i) :: at_ ∧ views[i]? = some v ∧
      (∀ j above, i < j → views[j]? = some above → ¬ above.facts.Covers) ∧ FoundIn place v { e with at_ := at_ }
  | [], e => by simp [elementsAmong]
  | v :: above, e => by
    have here := mem_elements place v
    have later := mem_elementsAmong place (number + 1) above e
    rw [elementsAmong, List.mem_append, later]
    constructor
    · rintro (first | ⟨i, w, at_, hat, some_, clear, found⟩)
      · split at first
        · simp at first
        · next clear =>
          obtain ⟨inner, mem, rfl⟩ := List.mem_map.1 first
          refine ⟨0, v, inner.at_, rfl, rfl, fun j view after some_ => ?_, (here _).1 mem⟩
          obtain ⟨j, rfl⟩ := Nat.exists_eq_add_of_lt after
          exact (uncovered_iff above).1 (by simpa using clear) j view (by simpa using some_)
      · refine ⟨i + 1, w, at_, by rw [hat]; congr 1; omega, by simpa using some_, fun j view after some_ => ?_, found⟩
        cases j with
        | zero => omega
        | succ j => exact clear j view (by omega) (by simpa using some_)
    · rintro ⟨i, w, at_, hat, some_, clear, found⟩
      cases i with
      | zero =>
        left
        have clear : above.any (·.facts.covers) = false :=
          (uncovered_iff above).2 fun j view some_ => clear (j + 1) view (by omega) (by simpa using some_)
        obtain rfl : v = w := by simpa using some_
        rw [clear]
        exact List.mem_map.2 ⟨_, (here _).2 found, by cases e; simp_all⟩
      | succ i =>
        exact .inr ⟨i, w, at_, by rw [hat]; congr 1; omega, by simpa using some_,
          fun j view after some_ => clear (j + 1) view (by omega) (by simpa using some_), found⟩
end

theorem mem_elementsIn (number : Nat) (windows : List View) (e : Element) :
    e ∈ elementsIn number windows ↔ ∃ i window at_, e.at_ = (number + i) :: at_ ∧ windows[i]? = some window ∧
      FoundIn ⟨false, false⟩ window { e with at_ := at_ } := by
  induction windows generalizing number with
  | nil => simp [elementsIn]
  | cons window others ih =>
    rw [elementsIn, List.mem_append, ih, List.mem_map]
    constructor
    · rintro (⟨inner, mem, rfl⟩ | ⟨i, w, at_, hat, some_, found⟩)
      · exact ⟨0, window, inner.at_, rfl, rfl, (mem_elements _ _ _).1 mem⟩
      · exact ⟨i + 1, w, at_, by rw [hat]; congr 1; omega, by simpa using some_, found⟩
    · rintro ⟨i, w, at_, hat, some_, found⟩
      cases i with
      | zero =>
        obtain rfl : window = w := by simpa using some_
        exact .inl ⟨_, (mem_elements _ _ _).2 found, by cases e; simp_all⟩
      | succ i => exact .inr ⟨i, w, at_, by rw [hat]; congr 1; omega, by simpa using some_, found⟩

/-- A window by itself has nothing above it. -/
theorem foundIn_iff (place : Place) (v : View) (e : Element) :
    FoundIn place v e ↔ ∃ way w, Reads [v] (0 :: e.at_) way w ∧ w.facts = e.facts ∧ e.facts.isElement = true ∧
      e.place = place.through way := by
  have := found_iff place [v] { e with at_ := 0 :: e.at_ }
  simp only [Found] at this
  rw [this]
  constructor
  · exact fun found => ⟨0, v, e.at_, rfl, rfl, by intro j _ _ _; cases j <;> simp_all, found⟩
  · rintro ⟨i, w, at_, hat, some_, _, found⟩
    cases i with
    | zero =>
      obtain rfl : v = w := by simpa using some_
      obtain rfl : e.at_ = at_ := by simpa using hat
      exact found
    | succ i => simp at some_

/-- The controls that the checks run on are those on the screen. -/
theorem mem_controlsOn (screen : Screen) (e : Element) :
    e ∈ controlsOn screen ↔
      ∃ way, Control screen e.at_ way e.facts ∧ e.place = Place.through ⟨false, false⟩ way := by
  simp only [controlsOn, List.mem_filter, Bool.and_eq_true, isControl_iff, shares_iff, mem_elementsIn, foundIn_iff,
    Control, Nat.zero_add]
  grind

theorem reads_same {views at_ way w} (h : Reads views at_ way w) : ∀ {way' w'}, Reads views at_ way' w' →
    way = way' ∧ w = w' := by
  induction h with
  | here some_ _ _ =>
    intro way' w' h'
    cases h' with
    | here some_' _ _ => simp_all
    | inside _ _ _ _ inner => cases inner
  | inside some_ _ _ _ inner ih =>
    intro way' w' h'
    cases h' with
    | here _ _ _ => cases inner
    | inside some_' _ _ _ inner' =>
      obtain rfl := Option.some.inj (some_.symm.trans some_')
      have := ih inner'
      simp_all

/-- What stands at a place is one control, which a reader comes to in one way. -/
theorem control_same {screen : Screen} {at_ : List Nat} {way way' : List Facts} {v v' : Facts}
    (h : Control screen at_ way v) (h' : Control screen at_ way' v') : way = way' ∧ v = v' := by
  obtain ⟨window, rest, view, hat, ⟨w, some_, reads⟩, rfl, _⟩ := h
  obtain ⟨window', rest', view', hat', ⟨w', some_', reads'⟩, rfl, _⟩ := h'
  obtain ⟨rfl, rfl⟩ : window = window' ∧ rest = rest' := by simpa [hat] using hat'
  obtain rfl := Option.some.inj (some_.symm.trans some_')
  exact (reads_same reads reads').imp id (congrArg _)

def Apart (elements : List Element) : Prop := elements.Pairwise fun a b => a.at_ ≠ b.at_

theorem apart_numbered {elements : List Element} (number : Nat) (h : Apart elements) :
    Apart (elements.map fun e => { e with at_ := number :: e.at_ }) :=
  List.pairwise_map.2 (h.imp fun apart same => apart (List.cons.inj same).2)

mutual
theorem apart_elements (place : Place) : ∀ v : View, Apart (v.elements place)
  | .mk v children => by
    have := apart_elementsAmong (place.within v) 0 children
    simp only [View.elements]
    split
    · exact .nil
    · split
      · exact List.pairwise_singleton _ _
      · exact this

theorem apart_elementsAmong (place : Place) (number : Nat) : ∀ views : List View,
    Apart (elementsAmong place number views)
  | [] => by simp [elementsAmong, Apart]
  | v :: above => by
    have here := apart_elements place v
    have later := apart_elementsAmong place (number + 1) above
    refine List.pairwise_append.2 ⟨?_, later, fun a first b others => ?_⟩
    · split
      · exact .nil
      · exact apart_numbered number here
    · split at first
      · simp at first
      · obtain ⟨_, _, rfl⟩ := List.mem_map.1 first
        obtain ⟨i, _, _, hat, _⟩ := (mem_elementsAmong _ _ _ _).1 others
        rw [hat]
        intro same
        have := (List.cons.inj same).1
        omega
end

theorem apart_elementsIn (number : Nat) (windows : List View) : Apart (elementsIn number windows) := by
  induction windows generalizing number with
  | nil => simp [elementsIn, Apart]
  | cons window others ih =>
    refine List.pairwise_append.2 ⟨apart_numbered number (apart_elements _ _), ih _, fun a first b later => ?_⟩
    obtain ⟨_, _, rfl⟩ := List.mem_map.1 first
    obtain ⟨i, _, _, hat, _⟩ := (mem_elementsIn _ _ _).1 later
    rw [hat]
    intro same
    have := (List.cons.inj same).1
    omega

theorem apart_controlsOn (screen : Screen) : Apart (controlsOn screen) := (apart_elementsIn _ _).filter _

theorem mem_faultsAmong (elements : List Element) (f : Fault) : f ∈ faultsAmong elements ↔
    (∃ e ∈ elements, e.isSmall = true ∧ f = .small e.at_) ∨
    (∃ e ∈ elements, e.isUnlabeled = true ∧ f = .unlabeled e.at_) ∨
    ∃ a b, [a, b].Sublist elements ∧ a.overlaps b = true ∧ f = .overlapping a.at_ b.at_ := by
  induction elements with
  | nil => simp [faultsAmong]
  | cons e others ih =>
    simp only [faultsAmong, List.mem_append, ih, List.mem_map, List.mem_filter]
    constructor
    · rintro (((h | h) | ⟨other, ⟨mem, over⟩, rfl⟩) | h | h | ⟨a, b, sub, h⟩)
      · split at h <;> simp_all
      · split at h <;> simp_all
      · exact .inr (.inr ⟨e, other, (List.singleton_sublist.2 mem).cons_cons e, over, rfl⟩)
      · grind
      · grind
      · exact .inr (.inr ⟨a, b, sub.cons e, h⟩)
    · rintro (⟨a, mem, small, rfl⟩ | ⟨a, mem, blank, rfl⟩ | ⟨a, b, sub, over, rfl⟩)
      · rcases List.mem_cons.1 mem with rfl | mem
        · simp [small]
        · exact .inr (.inl ⟨a, mem, small, rfl⟩)
      · rcases List.mem_cons.1 mem with rfl | mem
        · simp [blank]
        · exact .inr (.inr (.inl ⟨a, mem, blank, rfl⟩))
      · cases sub with
        | cons _ sub => exact .inr (.inr (.inr ⟨a, b, sub, over, rfl⟩))
        | cons_cons _ sub => exact .inl (.inr ⟨b, ⟨List.singleton_sublist.1 sub, over⟩, rfl⟩)

theorem sublist_of_ne {elements : List Element} {a b : Element} (ha : a ∈ elements) (hb : b ∈ elements)
    (apart : a.at_ ≠ b.at_) : [a, b].Sublist elements ∨ [b, a].Sublist elements := by
  induction elements with
  | nil => simp at ha
  | cons e others ih =>
    rcases List.mem_cons.1 ha with rfl | later <;> rcases List.mem_cons.1 hb with rfl | later'
    · exact absurd rfl apart
    · exact .inl ((List.singleton_sublist.2 later').cons_cons _)
    · exact .inr ((List.singleton_sublist.2 later).cons_cons _)
    · exact (ih later later').imp (.cons _) (.cons _)

theorem isSmall_iff (e : Element) (way : List Facts) (through : e.place = Place.through ⟨false, false⟩ way) :
    e.isSmall = true ↔ (e.facts.frame.across.size < leastTarget ∨ e.facts.frame.down.size < leastTarget) ∧
      ¬ ∃ bar ∈ way, bar.IsBar := by
  have := through_inBar way ⟨false, false⟩
  rw [← through] at this
  simp only [Element.isSmall, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq]
  grind

theorem overlaps_iff (a b : Element) (way way' : List Facts) (through : a.place = Place.through ⟨false, false⟩ way)
    (through' : b.place = Place.through ⟨false, false⟩ way') :
    a.overlaps b = true ↔
      a.facts.frame.across.Share (1 / 2) b.facts.frame.across ∧ a.facts.frame.down.Share (1 / 2) b.facts.frame.down ∧
      ¬ ((∃ bar ∈ way, bar.IsBar) ∧ ((∃ bar ∈ way', bar.IsBar) ∨ ∃ s ∈ way', s.Scrolls)) ∧
      ¬ ((∃ bar ∈ way', bar.IsBar) ∧ ∃ s ∈ way, s.Scrolls) := by
  have bars := through_inBar way ⟨false, false⟩
  have bars' := through_inBar way' ⟨false, false⟩
  have scrolls := through_scrolls way ⟨false, false⟩
  have scrolls' := through_scrolls way' ⟨false, false⟩
  rw [← through] at bars scrolls
  rw [← through'] at bars' scrolls'
  simp only [Bool.false_eq_true, false_or] at bars bars' scrolls scrolls'
  rw [← bars, ← bars', ← scrolls, ← scrolls', ← shares_iff, ← shares_iff]
  simp only [Element.overlaps, Bool.and_eq_true, Bool.not_eq_true']
  grind

theorem overlaps_comm (a b : Element) : a.overlaps b = b.overlaps a := by
  have (more : Rat) (a b : Span) : a.shares more b = b.shares more a := by simp only [Span.shares]; grind
  simp only [Element.overlaps, this _ a.facts.frame.across, this _ a.facts.frame.down]
  grind

/-- An overlap is one fault whichever of its two controls the line names first. -/
def Fault.turned : Fault → Fault
  | .overlapping one other => .overlapping other one
  | f => f

theorem turned_turned (f : Fault) : f.turned.turned = f := by cases f <;> rfl

theorem describes_turned {screen : Screen} {f : Fault} (h : Describes screen f) : Describes screen f.turned := by
  cases f with
  | overlapping one other =>
    obtain ⟨apart, way, v, way', v', here, there, across, down, bars, bar⟩ := h
    have turn {more : Rat} {a b : Span} : a.Share more b → b.Share more a := fun ⟨first, last, h⟩ =>
      ⟨first, last, by grind⟩
    exact ⟨apart.symm, way', v', way, v, there, here, turn across, turn down, by grind, by grind⟩
  | _ => exact h

theorem describes_of_mem {screen : Screen} {f : Fault} (h : f ∈ faultsAmong (controlsOn screen)) :
    Describes screen f := by
  rcases (mem_faultsAmong _ _).1 h with ⟨e, mem, small, rfl⟩ | ⟨e, mem, blank, rfl⟩ | ⟨a, b, sub, over, rfl⟩
  · obtain ⟨way, control, through⟩ := (mem_controlsOn _ _).1 mem
    exact ⟨way, _, control, (isSmall_iff e way through).1 small⟩
  · obtain ⟨way, control, _⟩ := (mem_controlsOn _ _).1 mem
    exact ⟨way, _, control, (isUnlabeled_iff e).1 blank⟩
  · obtain ⟨way, control, through⟩ := (mem_controlsOn _ _).1 (sub.subset (by simp : a ∈ [a, b]))
    obtain ⟨way', control', through'⟩ := (mem_controlsOn _ _).1 (sub.subset (by simp : b ∈ [a, b]))
    have apart : a.at_ ≠ b.at_ := by simpa [Apart] using (apart_controlsOn screen).sublist sub
    exact ⟨apart, way, _, way', _, control, control', (overlaps_iff a b way way' through through').1 over⟩

theorem describes_iff (screen : Screen) (f : Fault) : Describes screen f ↔
    f ∈ faultsAmong (controlsOn screen) ∨ f.turned ∈ faultsAmong (controlsOn screen) := by
  constructor
  · intro h
    simp only [mem_faultsAmong]
    cases f with
    | small at_ =>
      obtain ⟨way, v, control, small⟩ := h
      let e : Element := ⟨at_, .through ⟨false, false⟩ way, v⟩
      exact .inl (.inl ⟨e, (mem_controlsOn _ _).2 ⟨way, control, rfl⟩, (isSmall_iff e way rfl).2 small, rfl⟩)
    | unlabeled at_ =>
      obtain ⟨way, v, control, blank⟩ := h
      let e : Element := ⟨at_, .through ⟨false, false⟩ way, v⟩
      exact .inl (.inr (.inl ⟨e, (mem_controlsOn _ _).2 ⟨way, control, rfl⟩, (isUnlabeled_iff e).2 blank, rfl⟩))
    | overlapping one other =>
      obtain ⟨apart, way, v, way', v', control, control', over⟩ := h
      let a : Element := ⟨one, .through ⟨false, false⟩ way, v⟩
      let b : Element := ⟨other, .through ⟨false, false⟩ way', v'⟩
      have over : a.overlaps b = true := (overlaps_iff a b way way' rfl rfl).2 over
      have ha : a ∈ controlsOn screen := (mem_controlsOn _ _).2 ⟨way, control, rfl⟩
      have hb : b ∈ controlsOn screen := (mem_controlsOn _ _).2 ⟨way', control', rfl⟩
      rcases sublist_of_ne ha hb apart with sub | sub
      · exact .inl (.inr (.inr ⟨a, b, sub, over, rfl⟩))
      · exact .inr (.inr (.inr ⟨b, a, sub, overlaps_comm a b ▸ over, rfl⟩))
  · rintro (h | h)
    · exact describes_of_mem h
    · exact turned_turned f ▸ describes_turned (describes_of_mem h)

theorem read_of_reading {answers : List Answer} {screen : Screen} (h : reading answers = some screen) :
    .screen false screen ∈ answers := by
  induction answers with
  | nil => simp [reading] at h
  | cons answer later ih =>
    unfold reading at h
    split at h <;> simp_all

/-- R8. After an exit 0, `--check` prints a line for each fault on the screen and for nothing else, or says that the
checks did not run. So no line at all means that the loader read the screen, not during a load, and found no fault. -/
theorem R8 (answers : List Answer) :
    (∀ screen, reading answers = some screen →
      (∀ f, Describes screen f ↔ .fault f ∈ added true 0 answers ∨ .fault f.turned ∈ added true 0 answers) ∧
      .didNotRun ∉ added true 0 answers) ∧
    (reading answers = none → added true 0 answers = [.didNotRun]) ∧
    (added true 0 answers = [] → ∃ screen, .screen false screen ∈ answers ∧ ∀ f, ¬ Describes screen f) := by
  refine ⟨fun screen read => ⟨fun f => ?_, ?_⟩, fun none_ => ?_, fun silent => ?_⟩
  · simp [added, read, describes_iff]
  · simp [added, read]
  · simp [added, none_]
  · cases read : reading answers with
    | none => simp [added, read] at silent
    | some screen =>
      refine ⟨screen, read_of_reading read, fun f described => ?_⟩
      simp only [added, read] at silent
      simp_all [describes_iff]
