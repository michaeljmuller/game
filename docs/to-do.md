# To do

Known problems and work that is not done yet, as of December 2026. The list is not
in order of priority. The long-term order of work is in design.md.

## Changing the island: next steps

Trees, the tool bar, saving, the pause and the picture key work. These steps come next,
in this order:

1. The player pulls vines down by hand, and the pack counts them.
2. The shovel digs holes and puts the sand back. It digs down only, with no tunnels, and
   shows the place before it digs. Until then the shovel is dim in the tool bar.
3. Wood and a piece of the plane make the axe. Until then the player has it from the start.

Food, requested by Mike and not placed in the order yet:

- A palm that is cut down also gives coconuts.
- Coconuts sometimes lie on the ground under the palms.
- Other food grows on the island, and the player can harvest it. design.md says that each
  region has its own food, and that simple food grows near every place.
- Food needs hunger to be useful. Hunger is described in design.md and is not built yet.

Tools that Mike wants in the future, not placed in the order yet:

- A bow with arrows.
- A fishing pole.
- Each one needs its own poses in the hand window. The bow also needs a left hand, and
  only the right arm exists now.

An idea for the first axe, not decided: vines tie a piece of the smashed plane to a branch.
Mike wants to decide questions of game design like this one later.

Day and night:

- One day lasts 12.5 minutes, as a test. The length for the real game is not decided. It is
  `Day.seconds` in `rules/Sources/IslandRules/Day.swift`.
- The log of a walk does not hold the hour, so `walk here` and `walk replay` show the
  afternoon.
- The Milky Way over the beach is meant to be a little fainter than over the desert, once the
  desert can be visited.
- Animals and the man do the same things at night as by day.
- The clouds move a little fast, so that the movement is visible. The wind is
  `drift` in `WalkRenderer.swift`.
- Moving clouds take about 1.5 ms of drawing time for each frame.
- A moving sun takes about 9% more drawing time, because more shadows are drawn.
- The two moons are far apart, so they are rarely in view together. The path of the small
  moon can move closer to the large one, if Mike wants it.
- Mike asked about the moon illusion, which makes a low moon look larger. The suggestion is
  to draw the moon and the sun about 1.5 times larger near the horizon, and to show Mike
  still pictures first. Mike said not to build it yet.
- Fireflies and glowing mushrooms, which design.md describes, are not built yet.

The hand of the player:

- With the axe at rest, the hand is below the view, so that only the axe shows.
  Raising the hand is offered to Mike, who has not answered yet.
- The axe swings with a stiff arm. The punch bends the elbow, because it follows a recorded
  punch. The axe can get an elbow too, if Mike wants it.
- Mike has not said yet whether the recorded punch looks right in motion. It was only
  judged from still pictures.
- The man on the beach can get the same hands.

Smaller things:

- Birds must take off when a tree falls.
- The player walks through logs on the ground.
- The stumps of the larger trees have visible corners.
- Stumps still grow back into trees. Mike decided in December 2026 that they must not. Cut
  trees must drop seeds that the player plants. The rules are in story.md.
- The player must be able to remove a stump by chopping it.

## Known problems

- Trees and vines still change a little when their detail changes, most visibly at the
  stone arch. `walk approach` measures it. In December 2026, 1.2% of the picture changed
  noticeably for each step.
- On the side away from the sun, trees are about 30% brighter from 65 m on than at 30 m,
  because far shadows have less detail.
- The game uses about 4 GB of memory. That is too much for an 8 GB Mac, an iPhone or
  an iPad. The largest parts are not measured yet.
- The first second after the start has a short stutter.
- Blending between detail levels takes about a quarter of the drawing time, because both
  levels are drawn. `walk cost` measures it.

## Beach

- Show the footprints of the player in the sand.
- Give the conch shells a pink inside. The first attempt looked wrong.
- Show the shadows of the clouds on the land. They are only on the distant water.

## People

- One man walks along the water, as a first test. He looks at a player who is close.
- Rough ground makes a walk uneven, but nobody walks in the forest or on rocks yet.
- The models are needed as bodies for the players in multiplayer. Mike has not decided
  whether they are also characters in the game.
- For multiplayer, the bodies must also run, jump, swim, use tools and carry things. Players
  must be able to look different from each other.
- They do not talk, make footstep sounds or leave footprints yet.
- The clothes do not move on their own in the wind.

## Creek

- Make the water sharper up close, and make it splash around the stones.

## Forest

- Add shafts of sunlight and more variety in color. The deep forest is dim and too
  evenly green.
- Cover the forest floor with fallen leaves, twigs and ivy.
- Add detail to the bark, and make the branches more crooked.
- Make the green and brown ground sharper up close. It looks painted next to the plants.
- Add more variety to the large leaves and seedlings up close.

## Not tested yet

- The current version in a window at the full size of the Dell display.
- Any Mac other than the M5 Max.
- The drawing speed since the new hand and the longer day. Run `walk bench` with the game
  closed and the Mac quiet.
- The sounds of the tools, by ear.
- The picture key C: saving to the Desktop and copying to the clipboard.

## Next steps in the game

- Gather vines, shells and driftwood. They are already separate objects.
- Draw the whole island from a high ridge, as the last still picture.

## Building ideas

- A hammock, a driftwood signpost and a shade shelter.
