import Rules.R8

/-! Answers each case of R8.txt with the definitions that R8 is proved for. R8.py describes the words of a case. -/

def kinds : List (String × Kind) := [
  ("window", .plain), ("view", .plain), ("navigation-bar", .navigationBar), ("tab-bar", .tabBar), ("toolbar", .toolbar),
  ("scroll", .scrollView), ("switch", .switch), ("text-field", .textField), ("text-view", .textView),
  ("slider", .slider), ("item", .item)]

def traits : List (String × Trait) := [
  ("+key", .keyboardKey), ("+toggle", .toggle), ("+search", .searchField), ("+adjustable", .adjustable),
  ("+link", .link), ("+button", .button), ("+header", .header), ("+image", .image), ("+text", .staticText)]

def roles : List (Role × String) := [
  (.button, "button"), (.link, "link"), (.switch, "switch"), (.textfield, "textfield"),
  (.searchfield, "searchfield"), (.adjustable, "adjustable"), (.slider, "slider")]

/-- The exit code of `wait`, and what the loader answers to it. -/
def standing (screen : Screen) : List (String × Nat × List Answer) := [
  ("unchanged", 0, [.screen false screen]), ("reloaded", 0, [.screen false screen]),
  ("launched", 0, [.screen false screen]), ("unchecked", 0, []),
  ("error", 1, []), ("refused", 2, []), ("stale", 3, []),
  ("loading", 0, [.screen true ⟨[], screen.frame⟩, .screen false screen]),
  ("loading-broken", 0, [.screen true ⟨[], screen.frame⟩, .screen false screen]),
  ("inactive", 0, [.cannotRead]), ("unwritable", 0, [.cannotRead]), ("unreadable", 0, [.unreadable]),
  ("silent", 0, [])]

def number (word : String) : Except String Rat := do
  let (sign, digits) := if word.startsWith "-" then ((-1 : Rat), (word.drop 1).toString) else (1, word)
  let (whole, part) := match digits.splitOn "." with
    | [whole, part] => (whole, part)
    | _ => (digits, "")
  let some all := (whole ++ part).toNat? | throw s!"{word} is no number"
  return sign * all / (10 ^ part.length : Nat)

def spoken (word : String) : String := if word = "_" then " \t\n" else word

/-- What a word says of a view. -/
def say (v : Facts) (word : String) : Except String Facts := do
  if let some trait := traits.lookup word then return { v with traits := trait :: v.traits }
  match word with
  | "hidden" | "clear" => return { v with unseen := true }
  -- Neither changes what is on the screen.
  | "faint" | "listed" | "counted" => return v
  | "elements-hidden" => return { v with elementsHidden := true }
  | "modal" => return { v with isModal := true }
  | _ => match word.splitOn "=" with
    | ["label", text] => return { v with label := spoken text }
    | ["hint", text] => return { v with placeholder := spoken text }
    | ["at", text] =>
      let [x, y, width, height] ← (text.splitOn ",").mapM number | throw s!"{text} is no frame"
      return { v with isElement := true, frame := ⟨⟨x, width⟩, ⟨y, height⟩⟩ }
    | _ => throw s!"{word} is no word"

/-- Reads views up to a `)` or the end, and returns the words after it. -/
partial def views (found : List View) : List String → Except String (List View × List String)
  | [] => return (found, [])
  | ")" :: rest => return (found, rest)
  | word :: rest => do
    let some kind := kinds.lookup word | throw s!"{word} is no kind of view"
    let mut v : Facts := ⟨kind, false, false, false, false, [], "", "", ⟨⟨0, 0⟩, ⟨0, 0⟩⟩⟩
    let mut rest := rest
    while !rest.isEmpty && !["(", ")"].contains (rest.headD "") && (kinds.lookup (rest.headD "")).isNone do
      v ← say v (rest.headD "")
      rest := rest.tail
    let mut children := []
    if rest.head? = some "(" then (children, rest) ← views [] rest.tail
    views (found ++ [.mk v children]) rest

def roleAt (screen : Screen) (at_ : List Nat) : String :=
  let role := (controlsOn screen).find? (·.at_ = at_) |>.bind fun e => roles.lookup e.facts.role
  s!"{role.getD "no control"} {".".intercalate (at_.map toString)}"

def told (screen : Screen) : Line → String
  | .didNotRun => "the checks did not run"
  | .fault (.small one) => s!"small-tap-target {roleAt screen one}"
  | .fault (.unlabeled one) => s!"unlabeled-control {roleAt screen one}"
  | .fault (.overlapping one other) =>
    " ".intercalate ("overlapping-controls" :: [roleAt screen one, roleAt screen other].mergeSort (· ≤ ·))

def reply (line : String) : Except String String := do
  let how :: text := line.splitOn " " | throw "no words"
  let spaced := ((" ".intercalate text).replace "(" " ( ").replace ")" " ) "
  let (windows, []) ← views [] ((spaced.splitOn " ").filter (· ≠ "")) | throw "a ) too many"
  let screen : Screen := ⟨windows, ⟨⟨0, 393⟩, ⟨0, 852⟩⟩⟩
  let some (exit, answers) := (standing screen).lookup how | throw s!"nothing stands as {how}"
  let lines := (added (how ≠ "unchecked") exit answers).map (told screen)
  return s!"exit {exit}: " ++ if lines.isEmpty then "nothing more" else "; ".intercalate (lines.mergeSort (· ≤ ·))

partial def main : IO UInt32 := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return 0
  match reply line.trimAscii.toString with
  | .ok said => IO.println said
  | .error why => IO.eprintln s!"{why}: {line}"; return 1
  main
