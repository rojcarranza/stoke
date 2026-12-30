import Rules.Wait

/-! Prints docs/proofs/wait-answers.txt, on which WaitAnswerTableTests runs `WaitDecision.decide`.
`scripts/check-wait-proof.sh` checks that the file is what this prints; with `--write` it writes the file anew. -/

/-- Every log of up to `length` more events that the watcher and the loader can write: the watcher numbers
generations from 1 after each `ready`, each compiled generation gets at most one outcome, and only a rebuild that
started can fail. -/
def logs (length compiled : Nat) (unanswered : List Nat) (rebuilding : Bool) : List (List Event) :=
  match length with
  | 0 => [[]]
  | length + 1 =>
    let next := compiled + 1
    [[]]
      ++ [true, false].flatMap (fun b => (logs length 0 [] false).map (.ready b :: ·))
      ++ (logs length compiled unanswered true).map (.building :: ·)
      ++ (if rebuilding then (logs length compiled unanswered false).map (.rebuildFailed 0 :: ·) else [])
      ++ [.watching, .unchanged .built, .unchanged .edited, .refused .built, .refused .edited,
          .leftBehind .edited].flatMap (fun e => (logs length compiled unanswered rebuilding).map (e :: ·))
      ++ [.built, .edited].flatMap
        (fun v => (logs length next (next :: unanswered) rebuilding).map (.compiling v next :: ·))
      ++ unanswered.flatMap (fun g => [.reloaded g, .failed g, .loadFailed g].flatMap
        (fun e => (logs length compiled (unanswered.erase g) rebuilding).map (e :: ·)))

def Answer.letter : Answer → String
  | .reloaded => "R" | .unchanged => "U" | .compileError => "1" | .rebuild => "2" | .stale => "3" | .pending => "."

def row (log : List Event) : String :=
  let answers := [Version.built, .edited].flatMap fun onDisk => [true, false].flatMap fun appRuns =>
    [true, false].map fun watcherRuns => (waitAnswer log ⟨onDisk, appRuns, watcherRuns⟩).letter
  String.join answers ++ " " ++ " ".intercalate (log.map Event.word)

/-- Prints the table, one log per line after its 8 answers (R reloaded, U unchanged, 1, 2 and 3 the exit codes, a
dot no answer yet), in the order `row` lists them: every log of up to two events with no `ready`, of up to `length`
events after a `ready` of this session's build, of one fewer after a `ready` of another build, and every log of two
events after a `ready` of this session's build and then a failed rebuild. -/
def main (arguments : List String) : IO Unit := do
  let length := (arguments.head?.bind String.toNat?).getD 3
  for log in (logs 2 0 [] false).filter (fun log => (sinceReady log).isNone) do IO.println (row log)
  for log in logs length 0 [] false do IO.println (row (.ready true :: log))
  for log in logs (length - 1) 0 [] false do IO.println (row (.ready false :: log))
  for log in (logs 2 0 [] false).filter (·.length = 2) do
    IO.println (row (.ready true :: log ++ [.building, .rebuildFailed 0]))

#print axioms exit_zero_only_while_the_app_runs
#print axioms an_ended_app_is_answered_at_once
#print axioms still_compiling_is_said_exactly_while_it_compiles
#print axioms waiting_is_said_exactly_while_another_compile_goes_on
