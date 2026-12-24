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
    M               sound on or off (the game remembers the choice)
    1  2  3         hands, axe, shovel (the shovel does nothing yet)
    Mouse button    strike a tree. Hold it to strike again and again
    E               pick up a log
    P               pause, and continue
    T               stop the sun where it is, and let it move again
    C               save a picture on the Desktop and copy it to the clipboard
    -  =            sharpness: 50%, 67% or 100% of full resolution
    Esc             release the mouse

To close the game, press Esc, then close the window.

The game saves changes to the island in
`~/Library/Application Support/Island game/island.json`. To start with an untouched island,
add `--new`. The old island stays in the same folder, under another name. Scripted runs
never read or change the saved island.

On a laptop's own display, the window opens at 67% of the width and height of the
screen. On a separate display, it opens at 90%. To choose another size, add
`--window` and a percentage from 20 to 100:

    swift run -c release concepts walk --window 80

## Change something

All code is in `concepts/Sources/concepts`. These files in `Walk` are good places
to start:

- `Jungle.swift` decides where plants, rocks and shells go, and how many there are.
- `BeachPlants.swift` makes the shrubs, small trees, palms, conch shells and stumps
  of the beach.
- `Plants.swift` makes the jungle trees and shrubs. A few numbers describe each
  sort, such as height, spread and leaf size.
- `Ferns.swift` makes the ferns, and the soft grass around rocks, logs and trees.
- `Twigs.swift` draws the leaves and flowers.
- `Life.swift` controls the animals.
- `Obstacles.swift` is the map that a walking person uses to go around things. It includes
  low things, which the player can step over. It covers only the path of the man.
- `Person.swift` decides where the people walk and how they move. `PersonShape.swift` makes
  the body, the face and the clothes.
- `Ambience.swift` makes the sound.
- `Walker.swift` controls how the player moves.

The other important files are:

- `../rules` is a separate package with the rules: how many blows a tree takes, what it
  leaves behind, when it grows back, and what is saved. It uses nothing from Apple, so that a
  Linux server can run it later. To test it, run `swift test` in that folder.
- `../rules/Sources/IslandRules/Day.swift` holds the length of a day, the phases of the moons
  and the times when the station passes. Reading it spoils a surprise.
- `Walk/Heavens.swift` holds the paths of the sun and the moons, and the colors of the sky at
  each hour. `moveClouds` in `WalkRenderer.swift` moves the clouds: it always draws their next
  version, a few rows in each frame. `walk clouds` saves pictures of 24 seconds of it.
- `Walk/Woods.swift` shows what the rules decide: trees that shudder, fall and break.
- `Walk/Timber.swift` makes the stumps and logs from the shapes of the trees.
- `Walk/Hands.swift` holds the movement of the hand, and the shape and movement of the axe.
  The shape of the hand is in `Hand/HandModel.swift`.
- `Walk/Hard.swift` finds what a swing hits that cannot be cut: metal, stone, dead wood or
  the ground. Each has its own sound, and the axe bounces off. A swing that meets nothing
  goes all the way through.
- `Walk/ToolBar.swift` draws the tool bar.
- `Walk/WalkRenderer.swift` draws each frame.
- `Walk/WalkWindow.swift` opens the window and reads the keyboard and mouse.
- `Walk/SlowFrames.swift` records slow frames and finds the reason for them.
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

- `walk check` tests walking, collisions, animals, people and plant detail, and makes sure that
  no stone, log or rock floats.
- `walk wood` saves pictures of the hand, the axe, a falling tree and its logs.
  Add `punch` for a whole punch in twelve steps.
- `walk day` saves pictures of four places at eight hours of the day. Names after the command
  limit it, such as `walk day sea forest`.
- `walk moons` saves close pictures of the moon at different ages, the Milky Way and the
  station.
- `walk play` opens the window and plays by itself for less than 30 seconds. It cuts a tree,
  takes a log, saves a picture and pauses. Do not touch the mouse. Every line must say `ok`.
- `walk approach` measures how much the picture jumps when detail appears.
- `walk shots` saves a picture from each test view. Names after the command limit
  it to some views, such as `walk shots start sea mounds`.
- `walk bench` measures the drawing time for each frame, over one whole day. With `still`
  after it, the sun does not move. Close the game first,
  because a second copy makes the result too high.
- `walk shimmer` measures the flicker of distant water.
- `walk trees` looks at the same trees from 14 to 420 metres away, from the sunny side
  and from the shady side. It makes sure that their brightness stays nearly the same. The
  limit is wider on the shady side.
- `walk cost` measures how much time each part of the picture takes, and lists the objects
  with the most triangles. It hides most of the effect of other programs, so it is the best
  way to compare two versions. `walk cost total` measures only the whole picture.
- `walk creek` makes sure that the water of the creek is level from bank to bank and
  that its ripples move downstream.
- `walk animals` takes a close picture of each animal.
- `walk people` takes pictures of the man on the beach, and of the steps of the man who
  walks. Names limit it, such as `walk people face step0`.
- `walk gif` saves a moving picture of the man who walks.
- `walk gait` prints how fast each part of the walking man moves through two steps.
- `walk twigs` saves the leaf pictures and measures them.
- `walk sound` tests the sound without playing it.
- `walk movie` records a walk with sound.
- `walk replay` draws the slowest places from the last play session again.
- `walk slow` explains the slow frames of the last play session. See the next section.
- `walk here` draws the last view from the last play session again. Claude Code uses
  it to see what a player sees.
- `walk --seconds 24` opens a window, walks by itself and prints the frame rate.
  The screen must be unlocked.

Pictures, movies and play logs go to `concepts/out`. Git does not track that folder.

Every line of `walk check` must say `ok`.

## Change how the man walks

    swift run -c release concepts figure

This opens a window with stick figures. One is the man in the game, and the other is a
recorded person. They walk in step. The sliders change the man's walk at once. "Save for
the game" writes `concepts/gait.json`, which the game reads when it opens. Without that
file, the game uses the normal settings. Drag the picture to turn it. The space bar stops
and starts the walk, and the right arrow key shows the next moment.

The ground buttons show how the walk changes on pavement, beach, forest floor and loose
rock. Rough ground makes the steps uneven, slower, shorter and higher. `Walk/Footing.swift`
decides how rough each place is. The Unevenness slider multiplies that.

- `figure compare` prints how the man's walk differs from the recorded walks. Add `curves`
  for every detail, or a folder name to compare with other recordings.
- `figure film` saves `out/figures.gif`, which shows the man next to a recorded person.
- `figure fit` calculates the average walk of the people in `assets/motion/cmu/average`
  and writes it to `Figure/WalkCurves.swift`.
- `figure punches` does the same for a punch. It reads the boxing recordings in
  `assets/motion/cmu/punches` and writes `Figure/PunchCurve.swift`. The player's arm follows
  that curve, in `punch` in `Walk/Hands.swift`. The movement is not changed. Only the place of
  the whole arm is, so that the fist lands near the middle of the view.
  When something is close, the fist stops at its surface. `walk people punch` shows it.

The heels of recorded people are an estimate, because the recordings contain only the ankle,
the ball of the foot and the toes.

The figures use the same code as the game, `Walk/Person.swift`, so nothing has to be copied.
`Figure/Gait.swift` holds the settings. The recordings are not part of the game. Only the
averaged curves are. To add a recording of a walk in a straight line, put its BVH file in
`assets/motion/cmu/other`, and record it in third-party.md:

## The hand window

To change how the player's hand holds things, run this in the folder `concepts`:

    swift run -c release concepts hand

The window shows a hand on the beach, drawn by the renderer of the game. There is one pose
for the fist and one for the axe. Each joint has a slider. Drag to turn the hand, and scroll
to zoom. "At rest" and "Hit" show it through the eyes of the player. Save writes both poses
to `concepts/hand.json`.

`hand shots` saves pictures of both poses from all sides. Add `fist` or `grip` for only one.
Add `start` for the built-in poses instead of the saved ones.

The game draws the same hand. It reads the saved poses when it starts. A build puts a copy of
the arm and the poses inside the program, through the links in `Sources/concepts/Models`. The
program uses that copy of the poses when it runs outside the folder `concepts`.

- `Hand/HandModel.swift` bends the arm in `assets/models/makehuman`. It evens out
  pinched skin, and presses fingers flat where they touch each other or the palm.
- `Hand/HandMode.swift` places the hand and saves the pictures.
- `Hand/HandWindow.swift` makes the window and the sliders.


    curl -LO https://raw.githubusercontent.com/meshula/cmu-mocap/HEAD/data/104/104_19.bvh

## Find out why a frame was slow

The game records every frame that lasted longer than 20 ms while a window is open. A
frame at 60 frames a second lasts 16.7 ms. To see the reasons, play first, then run:

    swift run -c release concepts walk slow

The report counts the reasons and lists the ten worst frames, with the time, the place
and the work that took longer than usual. It also draws the worst places again.

The recording itself takes some time. To play without it, start the game with:

    swift run -c release concepts walk --no-record

No new build is necessary. All of the recording is in `Walk/SlowFrames.swift`, and the
rest of the game skips it when it is off. The recordings are the `slow-` files in
`concepts/out/logs`. They stay on the Mac.

## Still pictures

The project started with still pictures of each region. The pictures and the
commands that draw them are in concept-art.md.

The vision and project rules to follow are in contributing.md.
