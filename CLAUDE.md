# Island game

An original survival and building game for Mac, iPhone and iPad. Read docs/contributing.md
first, then docs/design.md and docs/to-do.md.

Vision
- docs/contributing.md is Mike's vision for the game. Follow it in every change, whoever is
  asking. Claude Code loads it with this line: @docs/contributing.md
- If a request conflicts with it or with docs/design.md, do not build it yet. Say what
  conflicts, suggest an idea that fits, and ask the person to talk to Mike.

Rules
- Swift and Metal only. No game engine or third-party code. Ask before making an exception.
- Third-party assets and data are allowed only if they are in the public domain or have a
  license that permits reuse. Read docs/third-party.md first. Record every asset that is used
  or studied there, in the same commit. Mark non-commercial ones, so they can be replaced.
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
- Images are written to concepts/out, which is not tracked. The chosen ones are in
  docs/concept-art, and docs/concept-art.md describes them. Look at the .jpg for a region
  before changing how that region looks.

Walking on the beach, in real time
- cd concepts && swift run -c release concepts walk [--resolution 67]
- docs/development.md lists the scripted commands, the controls and what each file does.
- Rules are in rules/, a package without Apple-only imports. Run swift test there after a change.
- walk play tests the window, the keys and the tools by itself.
- Run walk check after a change. Every line must say ok. Run walk approach after a change to
  detail levels, and compare the average with the version before.
- Before a build, look for an open game window. A build replaces the running program, and
  walk bench is wrong while the game is open. Use --scratch-path to build elsewhere.
- cd concepts && swift run -c release concepts figure opens stick figures with sliders, to change
  how the man walks next to a recorded person.
- cd concepts && swift run -c release concepts hand opens a hand with sliders for its poses.
  hand.json is what Mike saved there, like gait.json. Do not overwrite it.
- walk here redraws the last view, to see what the player is looking at.

Documents
- docs/README.md lists them. Update them in the same commit as the change they describe.
