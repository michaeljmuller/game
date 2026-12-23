# Island game

An original survival and building game for Mac, iPhone and iPad. Read docs/design.md first,
then docs/to-do.md.

Rules
- Swift and Metal only. No game engine, third-party code or third-party assets. Ask before
  making an exception.
- The game, its name, island, story, art and music are original. Other works inform mood only.
- Build directly on the Mac with Xcode. This is an agreed exception to the containers-only
  rule, because Apple's SDKs do not work in Linux containers. Install nothing else.
- Game rules go in a Swift package with no Apple-only imports, so a Linux server can run
  them later.
- Never require hardware ray tracing in the game. The concept renderer may use it.
- Never reveal story secrets in chat, docs, commit messages or shared screenshots.
- Everything must be runnable by script, for tests and screenshots.
- Commit at milestones. Never push.

Concept art
- cd concepts && swift run -c release concepts aurora|beach|valley|desert [--variation N]
- Images are written to concepts/out, which is not tracked.

Walking on the beach, in real time
- cd concepts && swift run -c release concepts walk [--resolution 67]
- docs/development.md lists the scripted commands, the controls and what each file does.
- Run walk check after a change. Known failures are in docs/to-do.md.
- Before a build, look for an open game window. A build replaces the running program, and
  walk bench is wrong while the game is open. Use --scratch-path to build elsewhere.
- walk here redraws the last view, to see what the player is looking at.

Documents
- docs/README.md lists them. Update them in the same commit as the change they describe.
