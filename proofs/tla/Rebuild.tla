------------------------------- MODULE Rebuild -------------------------------
\* When the app is rebuilt and relaunched, from docs/PRD.md section 6.1 and docs/ARCHITECTURE.md sections 7 and 8.
\*
\* The actors: a person who saves edits, the watcher that loads them and runs the fresh rebuild, the app, and the
\* commands `start` and `relaunch`. `wait` asks for a rebuild with an edit that cannot be loaded, at any moment, since it
\* reads the log and writes to it while the others go on. A load is a bundle that the watcher hands to the loader: Swift cannot unload one, so
\* each stays in the app's memory. A bundle that does not open counts too, which can only bring the rebuild forward.
\* What goes wrong is here too: a build or a launch fails, the disk refuses to write state.json, and the app or the watcher
\* ends at any moment.
\*
\* Left out: what `wait` answers meanwhile (Wait.tla) and which build an edit is compiled for (Rules/R11.lean).
EXTENDS Naturals

CONSTANTS
  Limit,     \* the loads that trigger a rebuild, 50 in stoke
  Loads,     \* how many loads there are in all: the size of this check, with the next one
  Commands,  \* how often `start` or `relaunch` runs
  Asks,      \* how often `wait` asks for a rebuild
  Relaunches \* TRUE is the design. FALSE leaves the launch out after a build that worked

VARIABLES
  loads,     \* the loads so far, of all apps
  app,       \* up: whether it runs, build: which build it is, loads: the bundles it was handed
  count,     \* the watcher's own count, which it saves in state.json
  saved,     \* the count in state.json, where the next watcher finds it
  built,     \* the build that state.json describes
  tried,     \* whether a rebuild began after the app's newest load
  watcher,   \* its step
  command,   \* the step of `start` or `relaunch`
  commands,
  asked,     \* whether the log's newest ask has no build and no launch after it
  asks

vars == <<loads, app, count, saved, built, tried, watcher, command, commands, asked, asks>>

Init ==
  /\ loads = 0 /\ app = [up |-> TRUE, build |-> 1, loads |-> 0]
  /\ count = 0 /\ saved = 0 /\ built = 1 /\ tried = FALSE
  /\ watcher = "idle" /\ command = "none" /\ commands = 0
  /\ asked = FALSE /\ asks = 0

----------------------------------------------------------------------------
\* The watcher. It takes one save at a time, so nothing else loads while a rebuild runs.

\* An edit that is refused or does not compile hands over nothing.
HandsOver ==
  /\ watcher = "idle" /\ loads < Loads /\ loads' = loads + 1
  /\ app' = [app EXCEPT !.loads = @ + 1] /\ tried' = FALSE
  /\ count' = count + 1 /\ watcher' = "count"
  /\ UNCHANGED <<saved, built, command, commands, asked, asks>>

\* A disk that refuses the write leaves an older count in state.json, and the watcher goes on with its own. It may refuse
\* the loads around the limit here: any more of them only add states, since `start` and `relaunch` write 0 there first.
Counts ==
  /\ watcher = "count" /\ saved' \in {count} \cup (IF count \in (Limit - 1)..(Limit + 1) THEN {saved} ELSE {})
  /\ watcher' = IF count >= Limit THEN "build" ELSE "idle"
  /\ tried' = (count >= Limit) /\ asked' = (asked /\ count < Limit)
  /\ UNCHANGED <<loads, app, count, built, command, commands, asks>>

\* The app keeps its build and its loads, so the next load tries again. A build that state.json cannot describe has failed too.
BuildFails ==
  /\ watcher = "build" /\ watcher' = "idle"
  /\ UNCHANGED <<loads, app, count, saved, built, tried, command, commands, asked, asks>>

BuildWorks ==
  /\ watcher = "build" /\ built' = built + 1 /\ saved' = 0
  /\ watcher' = "launch"
  /\ UNCHANGED <<loads, app, count, tried, command, commands, asked, asks>>

Launch(build) == [up |-> TRUE, build |-> build, loads |-> 0]

LaunchWorks ==
  /\ watcher = "launch" /\ Relaunches /\ app' = Launch(built) /\ tried' = FALSE
  /\ count' = 0 /\ watcher' = "idle" /\ asked' = FALSE
  /\ UNCHANGED <<loads, saved, built, command, commands, asks>>

\* No app runs the new build, so no edit can load, and the watcher says so and ends.
LaunchFails ==
  /\ watcher = "launch" /\ Relaunches /\ watcher' = "failed"
  /\ \E up \in {app.up, FALSE} : app' = [app EXCEPT !.up = up]
  /\ UNCHANGED <<loads, count, saved, built, tried, command, commands, asked, asks>>

----------------------------------------------------------------------------
\* `stop`, a crash or a computer that shuts down.
WatcherEnds ==
  /\ watcher \notin {"dead", "failed"} /\ watcher' = "dead"
  /\ UNCHANGED <<loads, app, count, saved, built, tried, command, commands, asked, asks>>

\* The watcher does not ask whether the app runs, so an ended app is rebuilt and relaunched too.
AppEnds ==
  /\ app.up /\ app' = [app EXCEPT !.up = FALSE]
  /\ UNCHANGED <<loads, count, saved, built, tried, watcher, command, commands, asked, asks>>

\* Each ends the watcher first, launches the app anew and starts a watcher that reads its count from state.json.
Command ==
  /\ command = "none" /\ commands < Commands /\ commands' = commands + 1
  /\ watcher' = "dead" /\ \E what \in {"start", "relaunch"} : command' = what
  /\ UNCHANGED <<loads, app, count, saved, built, tried, asked, asks>>

CommandSaves ==
  /\ command \in {"start", "relaunch"}
  /\ built' = (IF command = "start" THEN built + 1 ELSE built) /\ saved' = 0 /\ command' = "launch"
  /\ asked' = (asked /\ command # "start")
  /\ UNCHANGED <<loads, app, count, tried, watcher, commands, asks>>

CommandLaunches ==
  /\ command = "launch" /\ command' = "watch" /\ app' = Launch(built) /\ tried' = FALSE
  /\ asked' = FALSE
  /\ UNCHANGED <<loads, count, saved, built, watcher, commands, asks>>

StartsWatcher ==
  /\ command = "watch" /\ command' = "none" /\ count' = saved /\ watcher' = "idle"
  /\ UNCHANGED <<loads, app, saved, built, tried, commands, asked, asks>>

CommandFails ==
  /\ command # "none" /\ command' = "none"
  /\ UNCHANGED <<loads, app, count, saved, built, tried, watcher, commands, asked, asks>>

----------------------------------------------------------------------------
\* `wait` saw the watcher run, which may have ended since.
Ask ==
  /\ asks < Asks /\ asks' = asks + 1 /\ asked' = TRUE
  /\ UNCHANGED <<loads, app, count, saved, built, tried, watcher, command, commands>>

\* The watcher looks for an ask between two looks for saves.
TakesUpAsk ==
  /\ watcher = "idle" /\ asked /\ asked' = FALSE /\ watcher' = "build" /\ tried' = TRUE
  /\ UNCHANGED <<loads, app, count, saved, built, command, commands, asks>>

----------------------------------------------------------------------------
Watcher == HandsOver \/ TakesUpAsk \/ Counts \/ BuildFails \/ BuildWorks \/ LaunchWorks \/ LaunchFails

Next ==
  \/ Watcher \/ WatcherEnds \/ AppEnds \/ Ask
  \/ Command \/ CommandSaves \/ CommandLaunches \/ StartsWatcher \/ CommandFails

\* A step the watcher can take is taken in the end: xcodebuild ends, and a launch is given up after 60 s. Nobody has to
\* save, end an app or run a command.
Spec == Init /\ [][Next]_vars /\ WF_vars(TakesUpAsk \/ Counts \/ BuildFails \/ BuildWorks \/ LaunchWorks \/ LaunchFails)

Ended == watcher \in {"dead", "failed"}
Due == app.loads >= Limit /\ ~tried

\* R6. The 50th load, and each one after it, triggers a rebuild before the watcher takes another save, and no earlier
\* load does: a build with fewer loads began because `wait` asked. An ask is taken up unless another app came up
\* meanwhile, about which `wait` asks anew. Once the build worked, the app is relaunched from it before the watcher takes another save; when that
\* launch fails the watcher ends, as `start` has to begin again.
R6 ==
  /\ [](watcher = "idle" => ~Due /\ app.build = built)
  /\ [][watcher # "build" /\ watcher' = "build" => app.loads >= Limit \/ asked]_vars
  /\ asked ~> (~asked \/ Ended)
  /\ Due ~> (watcher = "build" \/ Ended)
  /\ watcher = "launch" ~> ((app.up /\ app.build = built /\ app.loads = 0) \/ Ended)

=============================================================================
