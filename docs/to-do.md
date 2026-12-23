# To do

Known problems and work that is not done yet, as of December 2026. The list is not
in order of priority. The long-term order of work is in design.md.

## Known problems

- `walk check` reports three failures. Shrubs 2, shrubs 4 and trees 9 (the giant
  trees) change slightly in size or fullness with distance.
- The game uses about 4 GB of memory. That is too much for an 8 GB Mac, an iPhone or
  an iPad. The largest parts are not measured yet.
- `walk bench` gave 20.6 ms for each frame at 5120 x 2160 after the new leaves, and
  12.2 ms before them. The game window did not show the same slowdown at 3112 x 1750.
  The cause is not known. Repeat the test with nothing else open.
- The first second after the start has a short stutter.

## Beach

- Show the footprints of the player in the sand.
- Give the conch shells a pink inside. The first attempt looked wrong.
- Make the clouds and their shadows move.

## Forest

- Add shafts of sunlight and more variety in color. The deep forest is dim and too
  evenly green.
- Cover the forest floor with fallen leaves, twigs and ivy.
- Add detail to the bark, and make the branches more crooked.
- Make the leaves of the ground plants less angular up close.

## Not tested yet

- The current version in a window at the full size of the Dell display.
- Any Mac other than the M5 Max.

## Next steps in the game

- Punch trees to gather wood. This is the first real gameplay.
- Gather vines, shells and driftwood. They are already separate objects.
- Draw the whole island from a high ridge, as the last still picture.

## Building ideas

- A hammock, a driftwood signpost and a shade shelter.
