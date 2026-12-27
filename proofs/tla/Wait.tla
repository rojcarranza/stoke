-------------------------------- MODULE Wait --------------------------------
\* What `stoke wait <file>` may claim about one file, from docs/ARCHITECTURE.md sections 4, 7 and 8.
\*
\* The actors: a person who saves the file, the watcher that checks, compiles and drops each saved version, the loader
\* inside the app, the commands `start` and `relaunch`, and one look of `wait`. A look keeps nothing from the look before
\* it, so one look that starts at any moment stands for all of them. Each actor reads and
\* writes at moments of its own, so every step below is one read or one write that another actor can come between.
\* What goes wrong is here too: the app or the watcher ends at any moment, an edit is refused, does not compile, does
\* not link or does not load, and a build or a launch fails.
\*
\* Left out, because they only make `wait` answer 3 where it would keep waiting: the `watching` event and the timeout.
EXTENDS Naturals, Sequences

CONSTANTS
  Saves,      \* how often the file is saved: the size of this check, with the next two
  FreshRebuilds, \* how often the load limit, 50 in stoke, sets off a rebuild
  Commands,   \* how often `start` or `relaunch` runs
  AskLoader   \* TRUE is the design: 0 needs the loader's `reloaded`. FALSE takes a finished compile for a reload

\* The texts the file can hold. Text 2 is text 0 with only a comment changed, so both are the same code.
Texts == 0..2
Code(text) == IF text = 2 THEN 0 ELSE text

VARIABLES
  disk,      \* the text of the file on disk
  saves,
  rebuilds,
  touched,   \* the file was saved since the build under way began
  state,     \* state.json: the text that the session's build compiled, which also stands for its source id
  folder,    \* the build folder: the text its app was compiled from, and whether `kept-build` is there
  app,       \* n: which launch, up: whether it runs, code: the code of the file it runs, loads: the texts it loaded
  drop,      \* the bundles the loader has not taken: generation and text
  told,      \* the events the loader still has to write, two frames after it loaded
  log,       \* events.jsonl from the last `ready` on: `wait` uses nothing older once there is one
  watcher,   \* its step, and what it remembers
  command,   \* the step of `start` or `relaunch`
  commands,
  look       \* the step of `wait`, and what it has read so far

vars == <<disk, saves, rebuilds, touched, state, folder, app, drop, told, log, watcher, command, commands, look>>

----------------------------------------------------------------------------
\* The log

Ready(n, built)   == [event |-> "ready", n |-> n, text |-> built, gen |-> 0]
Line(event, t, g) == [event |-> event, n |-> 0, text |-> t, gen |-> g]

\* A refusal is a `rebuild` with generation 0 here: it answers a text, and no generation.
Starts(e) == e.event \in {"compiling", "unchanged"} \/ (e.event = "rebuild" /\ e.gen = 0)
AboutFile(e) == e.event \in {"compiling", "unchanged", "rebuild", "failed", "reloaded"}
AboutRebuild(e) == e.event \in {"building", "rebuild-failed"}

\* The place of the last event that Wanted accepts, or 0.
Last(events, Wanted(_)) ==
  LET places == {i \in 1..Len(events) : Wanted(events[i])}
  IN IF places = {} THEN 0 ELSE CHOOSE i \in places : \A j \in places : j <= i

IsReady(e) == e.event = "ready"
SinceReady(events) == SubSeq(events, Last(events, IsReady) + 1, Len(events))

RebuildUnderWay(events, watcherRuns) ==
  LET last == Last(events, AboutRebuild) IN watcherRuns /\ last > 0 /\ events[last].event = "building"

\* The outcome the loader, the compiler or the linker wrote for the generation that starts at place i.
Outcome(events, i) ==
  LET found == {j \in (i + 1)..Len(events) :
                  events[j].gen = events[i].gen /\ events[j].event \in {"reloaded", "failed", "rebuild"}}
  IN IF found = {} THEN "none" ELSE events[CHOOSE j \in found : \A k \in found : j <= k].event

\* Section 8: what the log says about a text, before `wait` asks whether the app still runs.
Says(events, built, watcherRuns, text) ==
  IF Last(events, IsReady) = 0 THEN (IF RebuildUnderWay(events, watcherRuns) THEN "pending" ELSE "stale")
  ELSE
    LET ready == events[Last(events, IsReady)]
        since == SinceReady(events)
        building == RebuildUnderWay(since, watcherRuns)
        start == Last(since, Starts)
        mine == start > 0 /\ since[start].text = text
        outcome == IF since[start].event # "compiling" THEN since[start].event ELSE Outcome(since, start)
    IN IF ready.text # built /\ ~building THEN "stale"
       ELSE IF mine /\ outcome # "none" THEN outcome
       ELSE IF mine /\ ~AskLoader THEN "reloaded"
       ELSE IF building THEN "pending"
       ELSE IF text = built /\ Last(since, AboutFile) = 0 THEN "unchanged"
       ELSE "pending"

----------------------------------------------------------------------------
Whole(text) == [text |-> text, kept |-> FALSE]
Building    == [text |-> disk, kept |-> TRUE]

\* What an ended watcher or app remembered plays no part any more.
DeadWatcher == [step |-> "dead", handled |-> 0, built |-> 0, gen |-> 0, live |-> FALSE, text |-> 0]
Looks == [step |-> "state", built |-> 0, watcherRuns |-> FALSE, says |-> [t \in Texts |-> "pending"],
          n |-> 0, code |-> 0, loads |-> {}, text |-> 0, answer |-> "none", up |-> FALSE]

Init ==
  /\ disk = 0 /\ saves = 0 /\ rebuilds = 0 /\ touched = FALSE /\ state = 0 /\ folder = Whole(0)
  /\ app = [n |-> 1, up |-> TRUE, code |-> 0, loads |-> {}]
  /\ drop = <<>> /\ told = <<>>
  /\ log = <<Ready(1, 0)>>
  /\ watcher = [step |-> "idle", handled |-> 0, built |-> 0, gen |-> 0, live |-> FALSE, text |-> 0]
  /\ command = "none" /\ commands = 0
  /\ look = Looks

Save ==
  /\ saves < Saves /\ saves' = saves + 1 /\ touched' = TRUE
  /\ \E t \in Texts \ {disk} : disk' = t
  /\ UNCHANGED <<rebuilds, state, folder, app, drop, told, log, watcher, command, commands, look>>

----------------------------------------------------------------------------
\* The loader

\* It takes every bundle that waits, in order. Each loads or does not.
Load ==
  /\ app.up /\ told = <<>> /\ drop # <<>>
  /\ \E works \in [1..Len(drop) -> BOOLEAN] :
       LET good == {i \in 1..Len(drop) : works[i]}
           newest == CHOOSE i \in good : \A j \in good : j <= i
       IN /\ app' = [app EXCEPT !.code = IF good = {} THEN @ ELSE Code(drop[newest].text),
                                !.loads = @ \cup {drop[i].text : i \in good}]
          /\ told' = [i \in 1..Len(drop) |->
                       Line(IF works[i] THEN "reloaded" ELSE "rebuild", drop[i].text, drop[i].gen)]
  /\ drop' = <<>>
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, folder, log, watcher, command, commands, look>>

Tell ==
  /\ app.up /\ told # <<>>
  /\ log' = Append(log, Head(told)) /\ told' = Tail(told)
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, folder, app, drop, watcher, command, commands, look>>

AppEnds ==
  /\ app.up /\ app' = [app EXCEPT !.up = FALSE, !.code = 0, !.loads = {}] /\ told' = <<>>
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, folder, drop, log, watcher, command, commands, look>>

----------------------------------------------------------------------------
\* The watcher. "dead" is a watcher that ended.

WatcherAlone == UNCHANGED <<disk, saves, rebuilds, state, folder, app, told, command, commands, look>>

Reads ==
  /\ watcher.step = "idle" /\ disk # watcher.handled
  /\ watcher' = [watcher EXCEPT !.step = "check", !.handled = disk, !.text = disk]
  /\ UNCHANGED <<touched, drop, log>> /\ WatcherAlone

\* The edit check. Whether it may refuse is another rule's matter, so here it may refuse any text.
\* `live` says that a generation was dropped since the launch: the text as built is then compiled again too.
Refuses ==
  /\ watcher.step = "check" /\ watcher' = [watcher EXCEPT !.step = "idle"]
  /\ log' = Append(log, Line("rebuild", watcher.text, 0))
  /\ UNCHANGED <<touched, drop>> /\ WatcherAlone

Accepts ==
  /\ watcher.step = "check"
  /\ IF Code(watcher.text) = Code(watcher.built) /\ ~watcher.live
     THEN /\ log' = Append(log, Line("unchanged", watcher.text, 0))
          /\ watcher' = [watcher EXCEPT !.step = "idle"]
     ELSE /\ log' = Append(log, Line("compiling", watcher.text, watcher.gen + 1))
          /\ watcher' = [watcher EXCEPT !.step = "compile"]
  /\ UNCHANGED <<touched, drop>> /\ WatcherAlone

\* swiftc or the linker fails. The generation's number is used again.
CompileFails ==
  /\ watcher.step = "compile" /\ watcher' = [watcher EXCEPT !.step = "idle"]
  /\ \E event \in {"failed", "rebuild"} : log' = Append(log, Line(event, watcher.text, watcher.gen + 1))
  /\ UNCHANGED <<touched, drop>> /\ WatcherAlone

Drops ==
  /\ watcher.step = "compile"
  /\ drop' = Append(drop, [gen |-> watcher.gen + 1, text |-> watcher.text])
  /\ watcher' = [watcher EXCEPT !.gen = @ + 1, !.live = TRUE, !.step = "idle"]
  /\ UNCHANGED <<touched, log>> /\ WatcherAlone

\* The load that reaches the limit may be another file's, so the fresh rebuild may start whenever the watcher is idle.
\* The watcher gives the loader ten seconds to answer, and then goes on without it.
Rebuilds ==
  /\ watcher.step = "idle" /\ rebuilds < FreshRebuilds /\ rebuilds' = rebuilds + 1
  /\ watcher' = [watcher EXCEPT !.step = "build"]
  /\ log' = Append(log, Line("building", 0, 0)) /\ touched' = FALSE /\ folder' = Building
  /\ UNCHANGED <<disk, saves, state, app, drop, told, command, commands, look>>

RebuildFails ==
  /\ watcher.step = "build" /\ watcher' = [watcher EXCEPT !.step = "idle"]
  /\ log' = Append(log, Line("rebuild-failed", 0, 0)) /\ folder' = Whole(state)
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, app, drop, told, command, commands, look>>

\* A file saved during a build makes stoke build again, so the build that counts compiled the text on disk.
BuildsAgain ==
  /\ watcher.step = "build" \/ command = "build"
  /\ touched /\ touched' = FALSE /\ folder' = Building
  /\ UNCHANGED <<disk, saves, rebuilds, state, app, drop, told, log, watcher, command, commands, look>>

RebuildWorks ==
  /\ watcher.step = "build" /\ ~touched /\ state' = disk /\ folder' = [folder EXCEPT !.kept = FALSE]
  /\ watcher' = [watcher EXCEPT !.step = "empty", !.built = disk]
  /\ UNCHANGED <<disk, saves, rebuilds, touched, app, drop, told, log, command, commands, look>>

\* A launch empties the drop folder, then ends the old app and starts the installed build.
Empties ==
  /\ watcher.step = "empty" /\ watcher' = [watcher EXCEPT !.step = "launch"]
  /\ drop' = <<>> /\ UNCHANGED <<touched, log>> /\ WatcherAlone

Launched == [n |-> app.n + 1, up |-> TRUE, code |-> Code(folder.text), loads |-> {}]

Relaunches ==
  /\ watcher.step = "launch" /\ watcher' = [watcher EXCEPT !.step = "ready"]
  /\ app' = Launched /\ told' = <<>>
  /\ UNCHANGED <<disk, saves, rebuilds, touched, state, folder, drop, log, command, commands, look>>

LaunchFails ==
  /\ watcher.step \in {"launch", "ready"} /\ watcher' = DeadWatcher
  /\ log' = Append(log, Line("rebuild-failed", 0, 0))
  /\ UNCHANGED <<touched, drop>> /\ WatcherAlone

SeesReady ==
  /\ watcher.step = "ready" /\ app.up /\ log' = <<Ready(app.n, state)>>
  /\ watcher' = [watcher EXCEPT !.step = "idle", !.handled = watcher.built, !.gen = 0, !.live = FALSE]
  /\ UNCHANGED <<touched, drop>> /\ WatcherAlone

WatcherEnds ==
  /\ watcher.step # "dead" /\ watcher' = DeadWatcher
  /\ UNCHANGED <<touched, drop, log>> /\ WatcherAlone

----------------------------------------------------------------------------
\* `start` ends the watcher, empties the log, builds and launches. `relaunch` launches the session's build again, and
\* its watcher takes the text on disk as already seen.

CommandAlone == UNCHANGED <<disk, saves, rebuilds, look>>

Start ==
  /\ command = "none" /\ commands < Commands /\ commands' = commands + 1
  /\ command' = "log" /\ watcher' = DeadWatcher
  /\ UNCHANGED <<touched, state, folder, app, drop, told, log>> /\ CommandAlone

StartEmptiesLog ==
  /\ command = "log" /\ command' = "build" /\ log' = <<>> /\ touched' = FALSE /\ folder' = Building
  /\ UNCHANGED <<state, app, drop, told, watcher, commands>> /\ CommandAlone

StartFails ==
  /\ command \in {"build", "empty", "launch", "ready"} /\ command' = "none"
  /\ folder' = Whole(state)
  /\ UNCHANGED <<touched, state, app, drop, told, log, watcher, commands>> /\ CommandAlone

StartBuilds ==
  /\ command = "build" /\ ~touched /\ state' = disk /\ folder' = [folder EXCEPT !.kept = FALSE]
  /\ command' = "empty"
  /\ UNCHANGED <<touched, app, drop, told, log, watcher, commands>> /\ CommandAlone

\* While `kept-build` is there, the build folder may hold parts of two builds, and `relaunch` refuses. The 3 stands for
\* `--from-disk`.
Relaunch ==
  /\ command = "none" /\ commands < Commands /\ commands' = commands + 1
  /\ ~folder.kept
  /\ command' = "empty" /\ watcher' = [DeadWatcher EXCEPT !.handled = 3]
  /\ UNCHANGED <<touched, state, folder, app, drop, told, log>> /\ CommandAlone

CommandEmpties ==
  /\ command = "empty" /\ command' = "launch" /\ drop' = <<>>
  /\ UNCHANGED <<touched, state, folder, app, told, log, watcher, commands>> /\ CommandAlone

CommandLaunches ==
  /\ command = "launch" /\ command' = "ready" /\ app' = Launched /\ told' = <<>>
  /\ UNCHANGED <<touched, state, folder, drop, log, watcher, commands>> /\ CommandAlone

AppReady ==
  /\ command = "ready" /\ app.up /\ log' = <<Ready(app.n, state)>> /\ command' = "watch"
  /\ UNCHANGED <<touched, state, folder, app, drop, told, watcher, commands>> /\ CommandAlone

StartsWatcher ==
  /\ command = "watch" /\ command' = "none"
  /\ watcher' = [step |-> "idle", handled |-> IF watcher.handled = 3 THEN disk ELSE state, built |-> state,
                 gen |-> 0, live |-> FALSE, text |-> 0]
  /\ UNCHANGED <<touched, state, folder, app, drop, told, log, commands>> /\ CommandAlone

----------------------------------------------------------------------------
\* `wait`: five reads, one after the other, then the answer. What the log says is kept for every text, because `wait`
\* reads the file after the log. `n`, `code` and `loads` are what the app ran at the moment `wait` read the log.

WaitAlone == UNCHANGED <<disk, saves, rebuilds, touched, state, folder, app, drop, told, log, watcher, command, commands>>

ReadsState ==
  /\ look.step = "state" /\ look' = [look EXCEPT !.step = "watcher", !.built = state] /\ WaitAlone

AsksWatcher ==
  /\ look.step = "watcher"
  /\ look' = [look EXCEPT !.step = "log", !.watcherRuns = watcher.step # "dead"] /\ WaitAlone

ReadsLog ==
  /\ look.step = "log"
  /\ LET last == Last(log, IsReady) IN
     look' = [look EXCEPT !.step = "file", !.built = 0, !.watcherRuns = FALSE,
                          !.says = [t \in Texts |-> Says(log, look.built, look.watcherRuns, t)],
                          !.n = IF last = 0 THEN 0 ELSE log[last].n, !.code = app.code, !.loads = app.loads]
  /\ WaitAlone

ReadsFile ==
  /\ look.step = "file" /\ look' = [look EXCEPT !.step = "app", !.text = disk] /\ WaitAlone

\* The app that last reported ready is asked for by its process, so a later launch does not count as that app.
AsksApp ==
  /\ look.step = "app"
  /\ LET says == look.says[look.text]
         runs == app.up /\ app.n = look.n
         answer == IF says \in {"reloaded", "unchanged"} /\ ~runs THEN "stale" ELSE says
     IN look' = [look EXCEPT !.step = "done", !.answer = answer, !.up = runs]
  /\ WaitAlone

----------------------------------------------------------------------------
Next ==
  \/ Save \/ Load \/ Tell \/ AppEnds
  \/ Reads \/ Refuses \/ Accepts \/ CompileFails \/ Drops
  \/ Rebuilds \/ RebuildFails \/ BuildsAgain \/ RebuildWorks \/ Empties \/ Relaunches \/ LaunchFails \/ SeesReady
  \/ WatcherEnds
  \/ Start \/ StartEmptiesLog \/ StartFails \/ StartBuilds \/ Relaunch \/ CommandEmpties \/ CommandLaunches
  \/ AppReady \/ StartsWatcher
  \/ ReadsState \/ AsksWatcher \/ ReadsLog \/ ReadsFile \/ AsksApp

Spec == Init /\ [][Next]_vars

\* The configs stop at the answer: `look` keeps what R1 asks about it, and nothing later changes that.
Unanswered == look.step # "done"

\* Once `wait` has read the log, only the file and whether that app still runs can change its answer, so TLC takes two
\* states that differ in anything else for one.
Seen == IF look.step \in {"file", "app", "done"} THEN <<look, disk, saves, app.up /\ app.n = look.n>> ELSE vars

\* R1: exit 0 is "reloaded" or "unchanged". Either is true only when the app that reported ready still runs as `wait`
\* answers, and ran the file's code when `wait` read the log. "reloaded" also needs the loader to have loaded this
\* very text into that app.
R1 ==
  look.step = "done" /\ look.answer \in {"reloaded", "unchanged"} =>
    /\ look.up
    /\ look.code = Code(look.text)
    /\ look.answer = "reloaded" => look.text \in look.loads

=============================================================================
