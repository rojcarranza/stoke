--------------------------------- MODULE R5 ---------------------------------
\* When the loader may load new code, from docs/ARCHITECTURE.md sections 4 and 5: it asks the app to take its screen
\* down, waits two frames, loads each new bundle, asks for the screen back and waits two frames more.
\*
\* The actors: the watcher that drops bundles, the loader, the screen that draws frames, a person who edits the
\* settings, and the commands and the fresh rebuild that launch the app. A bundle can arrive at any moment, and any
\* time can pass between two frames, as when the app is in the background. The loader runs on the app's main queue, so
\* each of its steps is whole.
\*
\* Left out: what the app does when it is asked, and an app that ended, which loads nothing.
EXTENDS Naturals

CONSTANTS
  Bundles,   \* how many bundles there are in all: the size of this check, with the next one
  Launches,  \* how often `start`, `relaunch` or the fresh rebuild launches the app
  OneRound,  \* TRUE is the design. FALSE lets a bundle that arrives during a round begin another one
  OwnLoader, \* TRUE is the design. FALSE lets `relaunch` insert the loader that an older stoke left
  NeedsName  \* TRUE is the design. FALSE launches with settings that name no redraw notification

VARIABLES
  dropped,   \* the newest bundle in the drop folder
  taken,     \* the newest bundle that a round took up
  loaded,    \* how many times the app loaded a bundle
  rounds,    \* each round under way: what it does next, and the frames until then
  again,     \* whether a bundle arrived during a round
  screen,    \* what the app was last asked: up, down or, before anything, nothing
  frames,    \* the frames since then, counted up to two
  app,       \* asks: whether its loader can ask, own: whether its loader is this stoke's
  named,     \* whether the settings name the redraw notification now
  left,      \* whether the loader that the last `start` left is this stoke's
  launches

vars == <<dropped, taken, loaded, rounds, again, screen, frames, app, named, left, launches>>

Round(next, number) == [next |-> next, frames |-> 2, number |-> number]

\* A session can go back to an older stoke, whose loader is still in the app then. The rule is about this one.
Init ==
  /\ dropped = 0 /\ taken = 0 /\ loaded = 0 /\ rounds = {} /\ again = FALSE
  /\ screen = "nothing" /\ frames = 0 /\ named = TRUE /\ launches = 0
  /\ left \in BOOLEAN /\ app = [asks |-> TRUE, own |-> left, this |-> FALSE]

----------------------------------------------------------------------------
Drops ==
  /\ dropped < Bundles /\ dropped' = dropped + 1
  /\ UNCHANGED <<taken, loaded, rounds, again, screen, frames, app, named, left, launches>>

Ask(what) ==
  IF app.asks THEN screen' = what /\ frames' = 0 ELSE UNCHANGED <<screen, frames>>

\* Runs when the folder changed and when the app's scene becomes active. An older loader loads at once.
Looks ==
  /\ dropped > taken
  /\ IF ~app.own
     THEN /\ taken' = dropped /\ loaded' = loaded + 1 /\ Ask("up") /\ UNCHANGED <<rounds, again>>
     ELSE IF OneRound /\ rounds # {}
     THEN again' = TRUE /\ UNCHANGED <<taken, loaded, rounds, screen, frames>>
     ELSE /\ taken' = dropped /\ Ask("down") /\ rounds' = rounds \cup {Round("load", dropped)}
          /\ UNCHANGED <<loaded, again>>
  /\ UNCHANGED <<dropped, app, named, left, launches>>

Seen == IF frames < 2 THEN frames + 1 ELSE 2

\* A frame counts for every round, and the ones whose second frame this is go on. TLC tries them in each order: a round
\* that is due goes on before the next frame.
Due == {round \in rounds : round.frames = 0}

Frame ==
  /\ Due = {} /\ frames' = Seen
  /\ rounds' = {[round EXCEPT !.frames = @ - 1] : round \in rounds}
  /\ UNCHANGED <<dropped, taken, loaded, again, screen, app, named, left, launches>>

\* The bundles load and the screen is asked back in one step of the main queue.
Loads ==
  \E round \in Due :
    /\ round.next = "load" /\ loaded' = loaded + 1 /\ Ask("up")
    /\ rounds' = (rounds \ {round}) \cup {Round("answer", round.number)}
    /\ UNCHANGED <<dropped, taken, again, app, named, left, launches>>

\* The screen is back, so the loader writes its answers and looks once more when a bundle came meanwhile.
Answers ==
  \E round \in Due :
    /\ round.next = "answer" /\ again' = FALSE
    /\ IF again /\ dropped > taken
       THEN /\ taken' = dropped /\ Ask("down") /\ rounds' = (rounds \ {round}) \cup {Round("load", dropped)}
       ELSE rounds' = rounds \ {round} /\ UNCHANGED <<taken, screen, frames>>
    /\ UNCHANGED <<dropped, loaded, app, named, left, launches>>

----------------------------------------------------------------------------
EditsSettings ==
  /\ named' = ~named
  /\ UNCHANGED <<dropped, taken, loaded, rounds, again, screen, frames, app, left, launches>>

\* Another process, so nothing of the last one is left. The drop folder is emptied first.
Launch(own, asks) ==
  /\ launches < Launches /\ launches' = launches + 1
  /\ app' = [asks |-> asks, own |-> own, this |-> TRUE]
  /\ taken' = dropped /\ rounds' = {} /\ again' = FALSE /\ screen' = "nothing" /\ frames' = 0
  /\ UNCHANGED <<dropped, loaded, named>>

Start == (named \/ ~NeedsName) /\ left' = TRUE /\ Launch(TRUE, named)

\* The build stays, and so does the loader in the session, unless `relaunch` puts its own there.
Relaunch == (named \/ ~NeedsName) /\ left' = (left \/ OwnLoader) /\ Launch(left \/ OwnLoader, named)

\* The watcher read the settings when it began, and `app` tells what it read.
FreshRebuild == app.this /\ left' = TRUE /\ Launch(TRUE, app.asks)

Next ==
  \/ Drops \/ Looks \/ Frame \/ Loads \/ Answers
  \/ EditsSettings \/ Start \/ Relaunch \/ FreshRebuild

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
\* R5. Whenever an app that this stoke launched loads new code, the last thing it was asked is to take its screen down,
\* and it began two frames since.
R5 == [][(loaded' # loaded /\ app.this) => (screen = "down" /\ frames = 2)]_vars

\* Not a rule: a check that must fail, since bundles do load.
NothingLoads == [][loaded' = loaded \/ ~app.this]_vars

=============================================================================
