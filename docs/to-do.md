# To do

Known problems and work that is not done yet, as of December 2026. The list is not
in order of priority. The long-term order of work is in design.md.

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
- Make the clouds and their shadows move.

## People

- Two copies of one man are on the beach, as a first test. One walks along the water and
  the other stands near the start. They look at a player who is close.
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

## Next steps in the game

- Punch trees to gather wood. This is the first real gameplay.
- Gather vines, shells and driftwood. They are already separate objects.
- Draw the whole island from a high ridge, as the last still picture.

## Building ideas

- A hammock, a driftwood signpost and a shade shelter.
