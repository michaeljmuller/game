# Development

How to run, play, change and test the game. The tools to install first are in
prerequisites.md. The reasons behind the game are in design.md.

## Run the game

Run these commands from the top folder of the project:

    cd concepts
    swift run -c release concepts walk

Always include `-c release`. Without it, the game is very slow.

The first start is slower, because it builds the program and generates the
terrain. The game saves the terrain in `concepts/out/cache` for later starts.

## Controls

    Click           start to look around with the mouse
    W A S D         walk (the arrow keys also work)
    Shift           run
    Space           jump
    F               full screen
    1  2  3         sharpness: 50%, 67% or 100% of full resolution
    Esc             release the mouse

To close the game, press Esc, then close the window.

## Change something

All code is in `concepts/Sources/concepts`. These files in `Walk` are good places
to start:

- `Jungle.swift` decides where plants, rocks and shells go, and how many there are.
- `BeachPlants.swift` makes the shrubs, small trees, palms, conch shells and stumps
  of the beach.
- `Plants.swift` makes the jungle trees and shrubs. A few numbers describe each
  sort, such as height, spread and leaf size.
- `Twigs.swift` draws the leaves and flowers.
- `Life.swift` controls the animals.
- `Ambience.swift` makes the sound.
- `Walker.swift` controls how the player moves.

The other important files are:

- `Walk/WalkRenderer.swift` draws each frame.
- `Walk/WalkWindow.swift` opens the window and reads the keyboard and mouse.
- `Walk/WalkMode.swift` runs the scripted commands below.
- `Shaders/walk.metal` holds the colors, light, wind, sand and sea of the game.
  Shaders are small programs that run on the graphics chip.
- `Shaders/scene.metal` holds the noise, sky and rock that the game and the still
  pictures share.
- `BeachScene.swift` and `Terrain.swift` hold the shape of the island.

After a change, run the game again with the same command. It builds the new version
first. Changes do not appear in a window that is already open.

Close the game before a new build. A build replaces the program file.

## Test without a window

Run each command from the `concepts` folder, after
`swift run -c release concepts`. For example:

    swift run -c release concepts walk check

- `walk check` tests walking, collisions, animals and plant detail.
- `walk shots` saves a picture from each test view. Names after the command limit
  it to some views, such as `walk shots start sea mounds`.
- `walk bench` measures the drawing time for each frame. Close the game first,
  because a second copy makes the result too high.
- `walk shimmer` measures the flicker of distant water.
- `walk animals` takes a close picture of each animal.
- `walk twigs` saves the leaf pictures and measures them.
- `walk sound` tests the sound without playing it.
- `walk movie` records a walk with sound.
- `walk replay` draws the slowest places from the last play session again.
- `walk here` draws the last view from the last play session again. Claude Code uses
  it to see what a player sees.
- `walk --seconds 24` opens a window, walks by itself and prints the frame rate.
  The screen must be unlocked.

Pictures, movies and play logs go to `concepts/out`. Git does not track that folder.

The three failures in `walk check` that to-do.md lists are known.

## Still pictures

The project started with still pictures of each region. Each command draws one
region:

    swift run -c release concepts aurora
    swift run -c release concepts beach
    swift run -c release concepts valley
    swift run -c release concepts desert

`--variation 1` draws only the first version of a picture.

## Work together

- Pull the latest version before each session.
- Commit small changes often, with a short message that says what changed.
- When a change affects a document, update the document in the same commit.
- Follow the rules in CLAUDE.md. The game uses only original work, and nobody
  writes story secrets in documents, commit messages or shared pictures.
