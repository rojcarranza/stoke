import Rules.Wait

/-! Prints docs/proofs/rebuild-steps.txt, on which WaitAnswerTableTests runs `WaitDecision.rebuildStep` and
`WaitDecision.openAsk`. `scripts/check-wait-proof.sh` checks that the file is what this prints; with `--write` it
writes the file anew. -/

/-- Every log of exactly this many of the events that matter for a rebuild. -/
def logs : Nat → List (List Event)
  | 0 => [[]]
  | length + 1 =>
    [.ready true, .building, .rebuildFailed 0, .asked, .refused .edited].flatMap
      fun e => (logs length).map (e :: ·)

/-- No ask of its own, and then each ask in the log as its own. -/
def ownAsks : List Event → List (Option (List Event))
  | log => none :: go log
where
  go : List Event → List (Option (List Event))
    | [] => []
    | .asked :: rest => some rest :: go rest
    | _ :: rest => go rest

def Step.letter : Step → String
  | .ask => "A" | .hold => "." | .answer => "!"

def row (log : List Event) : String :=
  let steps := [true, false].flatMap fun watcherRuns => (ownAsks log).map fun own =>
    (rebuildStep log own ⟨.edited, true, watcherRuns, true⟩).letter
  (if openAsk log then "open " else "none ") ++ String.join steps ++ " " ++ " ".intercalate (log.map Event.word)

/-- Prints one line for each log of up to `length` events: whether the watcher finds an open ask, the next step of
`wait` (A asks, a dot holds, ! answers) without an ask of its own and with each ask in the log as its own, first while
the watcher runs and then once it stopped, and the log. -/
def main (arguments : List String) : IO Unit := do
  let length := (arguments.head?.bind String.toNat?).getD 4
  for length in List.range (length + 1) do
    for log in logs length do IO.println (row log)

#print axioms a_held_wait_has_a_rebuild_coming
#print axioms a_wait_gives_up_only_on_a_rebuild_that_is_over
