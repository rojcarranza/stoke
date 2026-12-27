import Rules.R2

/-! Answers each case of R2.txt with the definitions that R2 is proved for. R2.py describes the words of a case. -/

def typeKinds : List (String × TypeKind) :=
  [("struct", .struct), ("class", .class), ("enum", .enum), ("extension", .extension)]

def memberKinds : List (String × MemberKind) :=
  [("stored", .stored), ("function", .function), ("computed", .computed), ("enumCase", .enumCase),
    ("nestedType", .nestedType), ("block", .block), ("other", .other)]

def digits (word : String) : Except String Nat :=
  word.toNat?.elim (.error s!"{word} is not a number") .ok

partial def members (found : List Member) : List String → Except String (List Member × List String)
  | "}" :: rest => .ok (found, rest)
  | kind :: name :: signature :: body :: rest => do
    let some kind := memberKinds.lookup kind | .error s!"{kind} is no kind of member"
    let generic := ["<T>", "some", "where"].contains (rest.headD "")
    let member := ⟨(kind, name), ← digits signature, ← digits body, generic⟩
    members (found ++ [member]) (if generic then rest.drop 1 else rest)
  | _ => .error "a type has no end"

partial def file (found : File) : List String → Except String File
  | [] => .ok found
  | "import" :: name :: rest => file { found with imports := found.imports ++ [name] } rest
  | "top" :: value :: rest => do file { found with topLevel := found.topLevel ++ [← digits value] } rest
  | kind :: name :: header :: rest => do
    let some kind := typeKinds.lookup kind | .error s!"{kind} is no kind of type"
    let generic := rest.headD "" != "{"
    let (inside, rest) ← members [] (rest.drop (if generic then 2 else 1))
    file { found with types := found.types ++ [⟨(kind, name), ← digits header, generic, inside⟩] } rest
  | _ => .error "a file ends in the middle of a declaration"

def words (text : String) : List String := (text.splitOn " ").filter (· ≠ "")

def reply (line : String) : Except String String := do
  let [before, after] := line.splitOn " => " | .error "a case has two files"
  let built ← if before = "none" then pure none else some <$> file ⟨[], [], []⟩ (words before)
  return match answer built (← file ⟨[], [], []⟩ (words after)) with
    | .rebuildNeeded => "rebuild needed"
    | .loads => "loads"
    | .unchanged => "unchanged"

partial def main : IO UInt32 := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return 0
  match reply line.trimAscii.toString with
  | .ok said => IO.println said
  | .error why => IO.eprintln s!"{why}: {line}"; return 1
  main
