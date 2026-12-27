# Vision

Status: approved 2026-12-27
Size: medium
Joined: 2026-12-27

stoke is hot reload for iOS apps in the simulator, for the developer who owns the apps and the coding agents that change their screens.

## Problem

Changing how an iOS screen looks means waiting for a rebuild, install and relaunch to see each try.
In a lab run on a real SwiftUI app, that took 16.7 s.
The hot reload tool the app had then showed a height edit in 2.7 s, but sent an added fade to the full rebuild, and none of the 37 agent sessions that built or tested the app after it arrived ran it.

## Who it is for

- Coding agents changing a SwiftUI screen, which need commands with exit codes that say what happened and text they can read in one pass.
- The developer who owns the apps, who needs to see an edit on the simulator in seconds and to know which state the running app is in.

## Why now

Agents change screens in these apps now, and a tool they leave unused saves them nothing.

## Appetite

The time to finish the features in the [product requirements](docs/PRD.md).
Then the count of how often agents use it decides what happens next.

## Principles

- We choose a rebuild over a guess: when stoke is unsure whether an edit can be replaced correctly, it answers exit 2.
- We choose an honest answer over a fast one: exit 0 waits for the loader to confirm the load.
- We choose to stay outside the app's project: the loader is inserted at launch, and the project file is not edited.
- We choose an exact pin over the newest release: each app moves to a new stoke when its owner chooses.
- We choose a normal build for evidence: the hot session is for iterating only.

## Never

- Change an app's normal Debug or Release builds.
- Claim a reload that did not happen.
- Replace an app's UI tests or their pictures.

## Success signal

Two weeks after the first app switches, sessions that change how a screen looks run a hot session as a matter of course, and a session that skips it says why.
If almost none use it, look again at whether stoke is worth keeping.

## Decision

Go.
The engine and the screen tree are built, and the first app has switched.
