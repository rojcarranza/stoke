------------------------------- MODULE Failed -------------------------------
\* What a compile error and a failed load do, from docs/PRD.md sections 4 and 6.1 and docs/ARCHITECTURE.md sections 4,
\* 7 and 8. The actors and their steps are those of Wait.tla. This module only watches them: it keeps what became of
\* the version the watcher took last, the last code that loaded whole, and whether each failure left the app running.
\*
\* Wait.tla takes from dlopen that a bundle loads whole or not at all. R4.broken.cfg shows what depends on that, and
\* R4.py tries it on a bundle that lacks a symbol. The pill's file and state.json are not here: R4.py tries a disk that
\* refuses to write them, which changes no answer.
EXTENDS Wait

VARIABLES
  last,  \* the version the watcher took last since the app reported ready: its text, its generation and its fate
  good,  \* the code of the last bundle that loaded whole since the launch, or of the build before any did
  saw,   \* `last`, `good` and whether the app runs the session's build, at the moment `wait` read the log
  spared \* whether every failure so far was noted down and left the app running

watched == <<vars, last, good, saw, spared>>

None == [text |-> 3, gen |-> 0, fate |-> "none"]
Fated(fate) == [last EXCEPT !.fate = fate]

InitFailed ==
  /\ Init /\ last = None /\ good = 0
  /\ saw = [last |-> None, good |-> 0, sessions |-> TRUE] /\ spared = TRUE

\* A fate is known once its author wrote it down: the compiler and the linker as they fail, the loader two frames after
\* it tried. The loader's word counts for the version it names, and for `last` only when that is the one.
LastNow ==
  LET wrote == log'[Len(log')] IN
  IF log' = log THEN last
  ELSE IF log' = <<>> \/ wrote.event = "ready" THEN None
  ELSE IF Starts(wrote) THEN [text |-> wrote.text, gen |-> wrote.gen, fate |-> "none"]
  ELSE IF ~AboutFile(wrote) \/ wrote.gen # last.gen THEN last
  ELSE IF wrote.event = "failed" THEN Fated("compile error")
  ELSE IF wrote.event = "reloaded" THEN Fated("loaded")
  ELSE Fated("failed load")

\* The loader took the waiting bundles, and `told'` says for each one whether all of it loaded.
Loading == drop # <<>> /\ drop' = <<>> /\ told' # told /\ app'.n = app.n
GoodNow ==
  IF ~app'.up THEN 0
  ELSE IF app'.n # app.n THEN Code(folder.text)
  ELSE IF Loading /\ \E i \in 1..Len(told') : told'[i].event = "reloaded"
  THEN Code(told'[CHOOSE i \in 1..Len(told') : /\ told'[i].event = "reloaded"
                                               /\ \A j \in (i + 1)..Len(told') : told'[j].event # "reloaded"].text)
  ELSE good

SawNow ==
  IF look.step = "log" /\ look'.step = "file"
  THEN [last |-> last, good |-> good,
        sessions |-> LET ready == Last(log, IsReady) IN ready > 0 /\ log[ready].text = look.built]
  ELSE saw

\* The watcher gives a compile up when it goes on to the next version without a bundle, and the loader takes bundles when
\* they go while no launch is under way. A failure is noted down in the log, or in what the loader still has to write.
GivesUp == watcher.step = "compile" /\ watcher'.step \in {"idle", "say"} /\ drop' = drop
Takes == drop # <<>> /\ drop' = <<>> /\ watcher' = watcher /\ command' = command
SparedNow ==
  /\ spared
  /\ GivesUp =>
       /\ log' # log /\ log'[Len(log')].event \in {"failed", "rebuild"}
       /\ log'[Len(log')].text = watcher.text /\ log'[Len(log')].gen = watcher.gen + 1
  /\ Takes => Len(told') = Len(drop) /\ \A i \in 1..Len(drop) : told'[i].gen = drop[i].gen
  /\ GivesUp \/ Takes => app'.up = app.up /\ app'.n = app.n

NextFailed == Next /\ last' = LastNow /\ good' = GoodNow /\ saw' = SawNow /\ spared' = SparedNow

SpecFailed == InitFailed /\ [][NextFailed]_watched

SeenFailed == IF look.step \in {"file", "app", "done"} THEN <<Seen, saw, spared>> ELSE <<vars, last, good, spared>>

\* The broken setup: the loader binds a bundle's symbols only when they are used, so a bundle that lacks one takes
\* effect all the same, and still counts as failed.
LoadsLazily ==
  /\ app.up /\ told = <<>> /\ drop # <<>>
  /\ \E works \in [1..Len(drop) -> BOOLEAN] :
       /\ app' = [app EXCEPT !.code = Code(drop[Len(drop)].text), !.loads = @ \cup {drop[i].text : i \in 1..Len(drop)}]
       /\ told' = [i \in 1..Len(drop) |->
                    Line(IF works[i] THEN "reloaded" ELSE "rebuild", drop[i].text, drop[i].gen)]
  /\ drop' = <<>>
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, folder, log, watcher, command, commands, look>>

----------------------------------------------------------------------------
\* R4: a failure leaves the app running and is noted down, and the app always runs the last good code, whatever failed
\* since. `wait` answers 1, "failed", for this version of the file exactly when it does not compile, and 2, "rebuild",
\* once it compiled and its bundle did not link or load. Another rule comes first: an app of another build than the
\* session's is stale, exit 3.
R4 ==
  /\ spared
  /\ app.up => app.code = good
  /\ look.step = "done" =>
       LET mine == saw.last.text = look.text
           compileError == mine /\ saw.last.fate = "compile error"
           failedLoad == mine /\ saw.last.fate = "failed load"
       IN /\ look.answer = "failed" => compileError
          /\ saw.sessions /\ compileError => look.answer = "failed"
          /\ saw.sessions /\ failedLoad => look.answer = "rebuild"
          /\ look.answer = "failed" \/ (look.answer = "rebuild" /\ failedLoad) => look.code = saw.good

=============================================================================
