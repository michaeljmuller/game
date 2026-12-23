# Concept art

The still pictures that set the look of each region. The reasons behind the look
are in design.md. Only the beach can be explored in the game so far.

Each picture is in the `concept-art` folder in two versions. The `.jpg` file is
small, and coding agents can read it. The `.heic` file has the full size of
5120 x 2160 and shows HDR on screens that support it.

- `beach-morning`: the crash beach in the morning, with the seaplane.
- `beach-golden`: the same beach in warmer, lower light.
- `valley-burning`: the valley as a damaged place, during the wildfire.
- `valley-healed`: the same valley after the player heals it.
- `desert-afternoon`: red mesas and an oasis, late in the afternoon.
- `desert-milky-way`: the same desert on a moonless night.
- `peak-moonlit`: the snowy peak under an aurora. The snow keeps its natural
  color, because Mike chose this version over green and purple ones.

The beach in the game is newer than the beach pictures. Its sand, sea, clouds and
plants follow later notes from Mike, which are in design.md.

## Draw the pictures again

Code generates every picture. Run these commands from the `concepts` folder:

    swift run -c release concepts beach
    swift run -c release concepts valley
    swift run -c release concepts desert
    swift run -c release concepts aurora --variation 3

The new pictures go to `concepts/out`. To replace a picture here, copy it from
there. The code for each region is in `BeachScene.swift`, `ValleyScene.swift`,
`DesertScene.swift` and `AuroraScene.swift`, in `concepts/Sources/concepts`.
