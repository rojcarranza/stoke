import Rules.R11

/-! Answers each case of R11.txt with the definitions that R11 is proved for. R11.py describes the words of a case. -/

/-- What happens from the build's first write on, for each way a build ends. A fresh rebuild leaves `endsApps` out. -/
def builds : List (String × List Event) := [
  ("works", [.writes, .works, .savesState, .dropsCopy, .endsApps, .launches]),
  ("met", [.writes, .lateBegins, .works, .savesState, .dropsCopy, .endsApps, .launches]),
  ("unwatched", [.writes, .works, .savesState, .dropsCopy, .endsApps, .leaves]),
  ("uninstalled", [.writes, .works, .savesState, .dropsCopy, .endsApps, .launchFails]),
  ("refused", [.writes, .works, .savesState, .dropsCopy, .endsApps, .launchFails]),
  ("crashes", [.writes, .works, .savesState, .dropsCopy, .endsApps, .appEnds 1, .appEnds 2, .launchFails]),
  ("compile", [.fails, .restored]),
  ("link", [.writes, .fails, .restored]),
  ("script", [.writes, .fails, .restored]),
  ("unrecorded", [.writes, .fails, .restored]),
  ("unrestored", [.writes, .fails, .restores, .stokeEnds]),
  ("killed-early", [.stokeEnds]),
  ("killed-half", [.writes, .stokeEnds]),
  ("killed-late", [.writes, .stokeEnds])]

/-- Takes every event in order. A copy is put back, and the earlier apps are ended, only where the spec says so, so those
may be left out. -/
def follow (s : State) : List Event → Except String State
  | [] => .ok s
  | e :: rest => match next s e with
    | some t => follow t rest
    | none =>
      if e ∈ [.restores, .restored, .endsApps] then follow s rest else .error "a step cannot happen"

def step (s : State) (word : String) : Except String State := do
  let ends name := (builds.lookup name).elim (.error s!"no build ends as {name}") .ok
  match word.splitOn ":" with
  | ["start", build] => follow s (.start 1 :: (← ends build))
  | ["start", build, "elsewhere"] => follow s (.start 2 :: (← ends build))
  | ["rebuild", build] => follow s (.edit :: .rebuild :: (← ends build))
  -- Refused, it changes nothing.
  | ["relaunch"] => if (next s .relaunch).isSome then follow s [.relaunch, .endsApps, .launches] else .ok s
  -- Without a watcher, nothing compiles it.
  | ["edit"] => .ok ((next s .edit).getD s)
  | ["late-watcher"] => follow s [.lateBegins]
  | ["end-app"] => follow s [.appEnds 1, .appEnds 2]
  | ["end-stoke"] => follow s [.stokeEnds]
  | _ => .error s!"{word} is no step"

def told (before after : State) : String :=
  let app := match after.apps with
    | [] => "no app"
    | [app] => s!"app {app.build}"
    | apps => s!"{apps.length} apps"
  let watched := if after.stage = .watching then ", watched" else ""
  let edit := match after.edits with
    | (folder, _ :: _) :: _ =>
      if after.edits.length = before.edits.length then "" else
        match folder with
        | .whole build => s!", edit for {build}"
        | .mixed => ", edit for parts of builds"
    | _ => ""
  app ++ watched ++ edit

def reply (s : State) : List String → Except String (List String)
  | [] => .ok []
  | word :: rest => do
    let t ← step s word
    return told s t :: (← reply t rest)

partial def main : IO UInt32 := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return 0
  match reply first ((line.trimAscii.toString.splitOn " ").filter (· ≠ "")) with
  | .ok said => IO.println ("; ".intercalate said)
  | .error why => IO.eprintln s!"{why}: {line}"; return 1
  main
