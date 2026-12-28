/-!
R2: A stored property added, removed or changed, a member added or removed, a changed signature, a new type, nested
type or enum case, a generic type or function, top-level code, an import removed or changed, a file where only import
lines changed or a file outside the hot build is never loaded: it answers rebuild needed.

The definitions say what the edit check answers, in the words of docs/PRD.md section 4 and docs/ARCHITECTURE.md
section 6: an edit loads only when it changes nothing but bodies that can be replaced. `NeverLoaded` lists the edits
the rule names, one line for each, and the theorem says that every one of them answers rebuild needed.

A file is what the compiler reads of it: comments and layout are not in it. A text such as a signature is a number
here, because the rule only asks whether two texts are the same. A file with a syntax error is not one of these files:
what it declares cannot be told, and `stoke` answers that it does not compile.
-/

inductive MemberKind | stored | function | computed | enumCase | nestedType | block | other
deriving DecidableEq

/-- What names a member: its kind and its name, for a function with its argument labels. -/
abbrev MemberKey := MemberKind × String

structure Member where
  key : MemberKey
  /-- Everything but the body of a function or a computed property, and the whole text of any other member. -/
  signature : Nat
  /-- 0 for a member that is neither a function nor a computed property. -/
  body : Nat
  generic : Bool
deriving DecidableEq

inductive TypeKind | struct | class | enum | extension
deriving DecidableEq

abbrev TypeKey := TypeKind × String

structure TypeDecl where
  key : TypeKey
  /-- Everything before the opening brace. -/
  header : Nat
  /-- Whether the type is generic, and for an extension whether the type it extends is. -/
  generic : Bool
  members : List Member
deriving DecidableEq

structure File where
  imports : List String
  /-- Top-level code: everything that is neither an import nor a type. -/
  topLevel : List Nat
  types : List TypeDecl
deriving DecidableEq

inductive Answer | rebuildNeeded | loads | unchanged
deriving DecidableEq

/-- The declarations of one key, in the file's order: overloads that share their labels, or two extensions of a type.
The first of them before the edit is compared with the first after it, and so on. -/
def named {α κ : Type} [DecidableEq κ] (key : α → κ) (k : κ) (all : List α) : List α := all.filter (key · = k)

def pairwise {α : Type} (ok : α → α → Bool) : List α → List α → Bool
  | [], [] => true
  | a :: as, b :: bs => ok a b && pairwise ok as bs
  | _, _ => false

/-- Every declaration has its counterpart, and `ok` holds for each pair. -/
def matched {α κ : Type} [DecidableEq κ] (key : α → κ) (ok : α → α → Bool) (old new : List α) : Bool :=
  (old ++ new).all fun d => pairwise ok (named key (key d) old) (named key (key d) new)

def Member.hasBody (m : Member) : Bool := m.key.1 = .function || m.key.1 = .computed

/-- A member may stay as it is, or change the body of a function or computed property where nothing is generic. -/
def memberMayLoad (inGenericType : Bool) (old new : Member) : Bool :=
  old = new || (old.signature = new.signature && new.hasBody && !new.generic && !inGenericType)

/-- The members whose order counts: stored properties, enum cases, and `#if` blocks, which may hold either. -/
def ordered (members : List Member) : List Member :=
  members.filter fun m => m.key.1 = .stored || m.key.1 = .enumCase || m.key.1 = .block

def typeMayLoad (old new : TypeDecl) : Bool :=
  old.header = new.header && ordered old.members = ordered new.members
    && matched Member.key (memberMayLoad new.generic) old.members new.members

/-- Whether only comments, layout or the place of a declaration whose order does not count changed. -/
def sameCode (old new : List TypeDecl) : Bool :=
  matched TypeDecl.key
    (fun a b => a.header = b.header && matched Member.key (fun m n => m = n) a.members b.members) old new

/-- What `stoke wait` answers for an edit. `built` is the file as the hot build compiled it, or none for a file that
was not part of it. -/
def answer (built : Option File) (edited : File) : Answer :=
  match built with
  | none => .rebuildNeeded
  | some built =>
    if built.topLevel ≠ edited.topLevel then .rebuildNeeded
    else if !matched TypeDecl.key typeMayLoad built.types edited.types then .rebuildNeeded
    else if !built.imports.all (edited.imports.contains ·) then .rebuildNeeded
    else if sameCode built.types edited.types then
      if built.imports = edited.imports then .unchanged else .rebuildNeeded
    else .loads

/-- `old` and `new` are the same declaration before and after the edit: the same place among those of one key. -/
def Counterparts {α κ : Type} [DecidableEq κ] (key : α → κ) (olds news : List α) (old new : α) : Prop :=
  ∃ (k : κ) (i : Nat), (named key k olds)[i]? = some old ∧ (named key k news)[i]? = some new

/-- How many declarations of one key there are. -/
def number {α κ : Type} [DecidableEq κ] (key : α → κ) (k : κ) (all : List α) : Nat := (named key k all).length

/-- The edits the rule names. -/
inductive NeverLoaded : Option File → File → Prop
  | outsideTheHotBuild (edited) : NeverLoaded none edited
  | topLevelCode {built edited : File} : built.topLevel ≠ edited.topLevel → NeverLoaded (some built) edited
  | importRemovedOrChanged {built edited : File} (line) :
      line ∈ built.imports → line ∉ edited.imports → NeverLoaded (some built) edited
  | onlyImportLines {built edited : File} :
      built.imports ≠ edited.imports → built.types = edited.types → NeverLoaded (some built) edited
  | newType {built edited : File} (k) :
      number TypeDecl.key k built.types < number TypeDecl.key k edited.types → NeverLoaded (some built) edited
  | storedPropertyAddedRemovedOrChanged {built edited : File} (old new) :
      Counterparts TypeDecl.key built.types edited.types old new →
      old.members.filter (·.key.1 = .stored) ≠ new.members.filter (·.key.1 = .stored) →
      NeverLoaded (some built) edited
  | memberAddedOrRemoved {built edited : File} (old new) (k) :
      Counterparts TypeDecl.key built.types edited.types old new →
      number Member.key k old.members ≠ number Member.key k new.members →
      NeverLoaded (some built) edited
  | newNestedTypeOrEnumCase {built edited : File} (old new) (k) :
      Counterparts TypeDecl.key built.types edited.types old new →
      k.1 = .nestedType ∨ k.1 = .enumCase →
      number Member.key k old.members < number Member.key k new.members →
      NeverLoaded (some built) edited
  | signatureChanged {built edited : File} (old new) (m n) :
      Counterparts TypeDecl.key built.types edited.types old new →
      Counterparts Member.key old.members new.members m n →
      m.signature ≠ n.signature →
      NeverLoaded (some built) edited
  | genericType {built edited : File} (old new) (m n) :
      Counterparts TypeDecl.key built.types edited.types old new →
      new.generic = true →
      Counterparts Member.key old.members new.members m n → m ≠ n →
      NeverLoaded (some built) edited
  | genericFunction {built edited : File} (old new) (m n) :
      Counterparts TypeDecl.key built.types edited.types old new →
      Counterparts Member.key old.members new.members m n → m ≠ n →
      n.generic = true →
      NeverLoaded (some built) edited

theorem pairwise_length {α : Type} {ok : α → α → Bool} :
    ∀ {as bs : List α}, pairwise ok as bs = true → as.length = bs.length
  | [], [], _ => rfl
  | [], _ :: _, h => by simp [pairwise] at h
  | _ :: _, [], h => by simp [pairwise] at h
  | _ :: as, _ :: bs, h => by
    simp [pairwise] at h
    simp [pairwise_length h.2]

theorem pairwise_at {α : Type} {ok : α → α → Bool} :
    ∀ {as bs : List α} {i : Nat} {a b : α}, pairwise ok as bs = true → as[i]? = some a → bs[i]? = some b → ok a b = true
  | [], _, _, _, _, _, ha, _ => by simp at ha
  | _ :: _, [], _, _, _, _, _, hb => by simp at hb
  | _ :: _, _ :: _, 0, _, _, h, ha, hb => by
    simp [pairwise] at h ha hb
    subst ha hb
    exact h.1
  | _ :: as, _ :: bs, i + 1, _, _, h, ha, hb => by
    simp [pairwise] at h ha hb
    exact pairwise_at h.2 ha hb

theorem matched_named {α κ : Type} [DecidableEq κ] {key : α → κ} {ok : α → α → Bool} {old new : List α}
    (h : matched key ok old new = true) (k : κ) : pairwise ok (named key k old) (named key k new) = true := by
  by_cases found : ∃ d ∈ old ++ new, key d = k
  · obtain ⟨d, inside, rfl⟩ := found
    exact List.all_eq_true.mp h d inside
  · have none (l : List α) (sub : ∀ d ∈ l, d ∈ old ++ new) : named key k l = [] := by
      simp only [named, List.filter_eq_nil_iff, decide_eq_true_eq]
      exact fun d hd e => found ⟨d, sub d hd, e⟩
    rw [none old (by simp +contextual), none new (by simp +contextual)]
    rfl

theorem matched_number {α κ : Type} [DecidableEq κ] {key : α → κ} {ok : α → α → Bool} {old new : List α}
    (h : matched key ok old new = true) (k : κ) : number key k old = number key k new :=
  pairwise_length (matched_named h k)

theorem matched_counterparts {α κ : Type} [DecidableEq κ] {key : α → κ} {ok : α → α → Bool} {olds news : List α}
    {old new : α} (h : matched key ok olds news = true) (c : Counterparts key olds news old new) : ok old new = true := by
  obtain ⟨k, i, ho, hn⟩ := c
  exact pairwise_at (matched_named h k) ho hn

theorem pairwise_same {α : Type} {ok : α → α → Bool} (same : ∀ a, ok a a = true) :
    ∀ l : List α, pairwise ok l l = true
  | [] => rfl
  | a :: l => by simp [pairwise, same a, pairwise_same same l]

theorem matched_same {α κ : Type} [DecidableEq κ] {key : α → κ} {ok : α → α → Bool} (same : ∀ a, ok a a = true)
    (l : List α) : matched key ok l l = true := by
  simp only [matched, List.all_eq_true]
  exact fun d _ => pairwise_same same _

theorem stored_of_ordered {olds news : List Member} (h : ordered olds = ordered news) :
    olds.filter (·.key.1 = .stored) = news.filter (·.key.1 = .stored) := by
  have again (l : List Member) : (ordered l).filter (·.key.1 = .stored) = l.filter (·.key.1 = .stored) := by
    simp only [ordered, List.filter_filter]
    congr 1
    funext m
    cases m.key.1 <;> simp
  rw [← again olds, ← again news, h]

theorem type_that_may_load {old new : TypeDecl} (h : typeMayLoad old new = true) :
    ordered old.members = ordered new.members
      ∧ matched Member.key (memberMayLoad new.generic) old.members new.members = true := by
  simp only [typeMayLoad, Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.2, h.2⟩

theorem R2 (built : Option File) (edited : File) (edit : NeverLoaded built edited) :
    answer built edited = .rebuildNeeded := by
  cases built with
  | none => rfl
  | some built =>
    simp only [answer]
    split
    · rfl
    rename_i top
    split
    · rfl
    rename_i types
    simp only [Bool.not_eq_true', Bool.not_eq_false] at types
    split
    · rfl
    rename_i imports
    have type {old new : TypeDecl} (c : Counterparts TypeDecl.key built.types edited.types old new) :=
      type_that_may_load (matched_counterparts types c)
    have member {old new : TypeDecl} {m n : Member} (c : Counterparts TypeDecl.key built.types edited.types old new)
        (d : Counterparts Member.key old.members new.members m n) : memberMayLoad new.generic m n = true :=
      matched_counterparts (type c).2 d
    cases edit with
    | topLevelCode differs => exact absurd differs top
    | importRemovedOrChanged line was gone => simp at imports; exact absurd (imports line was) gone
    | onlyImportLines differs same =>
      have same : sameCode built.types edited.types = true := by
        rw [← same]
        exact matched_same (fun a => by simp [matched_same]) _
      simp [same, differs]
    | newType k more => have := matched_number types k; omega
    | storedPropertyAddedRemovedOrChanged old new c differs => exact absurd (stored_of_ordered (type c).1) differs
    | memberAddedOrRemoved old new k c differs => exact absurd (matched_number (type c).2 k) differs
    | newNestedTypeOrEnumCase old new k c _ more => have := matched_number (type c).2 k; omega
    | signatureChanged old new m n c d differs =>
      have := member c d
      simp only [memberMayLoad, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at this
      rcases this with rfl | this
      · exact absurd rfl differs
      · exact absurd this.1.1.1 differs
    | genericType old new m n c generic d differs => have := member c d; simp [memberMayLoad, generic, differs] at this
    | genericFunction old new m n c d differs generic =>
      have := member c d; simp [memberMayLoad, generic, differs] at this

/-- The rule is not met by refusing everything: a changed body loads, and a file nobody changed answers so. -/
example :
    let card (body : Nat) : File := ⟨["SwiftUI"], [], [⟨(.struct, "Card"), 0, false, [⟨(.computed, "body"), 0, body, false⟩]⟩]⟩
    answer (some (card 0)) (card 1) = .loads ∧ answer (some (card 0)) (card 0) = .unchanged := by decide
