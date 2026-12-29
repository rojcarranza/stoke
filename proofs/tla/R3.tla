--------------------------------- MODULE R3 ---------------------------------
\* R3, for the actors of Wait.tla: except during the fresh rebuild, the command `stoke wait` answers 3 when the app runs
\* another build than the session's; when the app has ended and the file version neither fails to compile nor needs a
\* rebuild; and when a file version has no answer and either the watcher is stopped, or the file differs from the build
\* and changed before the watcher last began reading.
\*
\* `wait` reads one thing after another, so each condition is one that held from its first read until it read the log.
\* The file is the one it read, and the app is asked for last. A file outside the hot build is left out: R2 says that
\* it answers 2. So is one that cannot be read: `wait` answers 3 before it asks anything that is here.
\*
\* Time is counted in saves. A file changed when a save gave it another text: the same text saved again is no change.
EXTENDS Wait

VARIABLES
  newest,  \* the version that the watcher took up last since an app reported ready, its generation and its answer
  changed, \* the save that gave the file the text it holds
  began,   \* when the watcher last began reading the files
  truth    \* what held while `wait` looked, whatever `wait` made of it

r3vars == <<vars, newest, changed, began, truth>>

----------------------------------------------------------------------------
\* The answer of a version, told one line of the log at a time. The app that reports ready runs the text it was built
\* from, so that text has its answer until the watcher takes up another one.

NoApp == [text |-> 3, gen |-> 0, answer |-> "none"]

After(told_, line) ==
  CASE line.event = "ready" -> [text |-> line.text, gen |-> 0, answer |-> "unchanged"]
    [] line.event = "compiling" -> [text |-> line.text, gen |-> line.gen, answer |-> "none"]
    [] line.event = "unchanged" -> [text |-> line.text, gen |-> 0, answer |-> "unchanged"]
    [] line.event = "rebuild" /\ line.gen = 0 -> [text |-> line.text, gen |-> 0, answer |-> "rebuild"]
    [] line.event \in {"reloaded", "failed", "rebuild"} /\ line.gen = told_.gen /\ told_.answer = "none" ->
         [told_ EXCEPT !.answer = line.event]
    [] OTHER -> told_

NewestAfter ==
  IF log' = log THEN newest ELSE IF log' = <<>> THEN NoApp ELSE After(newest, log'[Len(log')])

----------------------------------------------------------------------------
\* It is over once the new app reported ready, or the watcher gave it up or ended.
FreshRebuild == watcher.step \in {"build", "empty", "launch"} \/ (watcher.step = "ready" /\ ~app.said)

OtherBuild == app.up /\ app.built # state
Stopped    == watcher.step = "dead"

\* It runs and has read every file once, so it left behind what it has not taken up.
Settled    == ~Stopped /\ ~watcher.first

Now == [noRebuild |-> ~FreshRebuild, other |-> OtherBuild, stopped |-> Stopped, settled |-> Settled,
        built |-> state, newest |-> newest, began |-> began, changed |-> changed]

R3Init == Init /\ newest = After(NoApp, Ready(1, 0)) /\ changed = 0 /\ began = 0 /\ truth = Now

R3Next ==
  /\ Next
  /\ newest' = NewestAfter
  /\ changed' = IF disk' = disk THEN changed ELSE saves'
  /\ began' = IF watcher.step = "begin" /\ watcher'.step = "read" THEN saves ELSE began
  /\ truth' = IF look'.step = "state" THEN Now'
              ELSE IF look.step \in {"state", "watcher", "log"} 
                THEN [Now' EXCEPT !.noRebuild = @ /\ truth.noRebuild, !.other = @ /\ truth.other,
                                  !.stopped = @ /\ truth.stopped, !.settled = @ /\ truth.settled]
              ELSE IF look.step = "file" THEN [truth EXCEPT !.changed = changed]
              ELSE truth

R3Spec == R3Init /\ [][R3Next]_r3vars

R3Seen == IF look.step \in {"file", "app", "done"}
          THEN <<look, truth, disk, saves, changed, app.up /\ app.n = look.n>> ELSE r3vars

----------------------------------------------------------------------------
HasAnswer == truth.newest.text = look.text /\ truth.newest.answer # "none"

\* "stale" exits 3 at once. "pending" exits nothing: `wait` looks again, and exits 3 once its timeout is over. So no
\* exit but 3 is possible in any of these cases. R3 says more: `wait` keeps looking only for a version that the watcher
\* has taken up, or when no watcher that had read every file once ran all through this look. A later look then finds
\* the version taken up, left behind or without a watcher.
R3 ==
  look.step = "done" /\ truth.noRebuild =>
    /\ truth.other => look.answer = "stale"
    /\ ~look.up => \/ look.answer = "stale"
                   \/ HasAnswer /\ truth.newest.answer \in {"failed", "rebuild"} /\ look.answer = truth.newest.answer
    /\ ~HasAnswer /\ truth.stopped => look.answer = "stale"
    /\ ~HasAnswer /\ look.text # truth.built /\ truth.changed <= truth.began =>
         \/ look.answer = "stale"
         \/ look.answer = "pending" /\ (~truth.settled \/ truth.newest.text = look.text)

=============================================================================
