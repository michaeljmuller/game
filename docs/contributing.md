# Contributing

What a contributor needs to know about Mike's vision for the game before
changing it. The full design is in design.md. How to build and test is in
development.md.

## Stick to the vision

This is Mike's game, and it follows Mike's taste. Contributions of all kinds are
welcome when they fit the vision below. Popularity in other survival games is not
a reason to add a feature.

If an idea conflicts with this document or with design.md, talk to Mike before
building it. Mike can change the vision.

The center of the game is building, gathering, crafting and exploring.
Immersion is a large part of what Mike enjoys, so every place is beautiful, or
is waiting for the player to make it beautiful.

Mike likes places that lead the player on without an obvious path. A stream is a
great example. Glades, valleys and other natural features also encourage a
visit. The rules are under "Invitations to explore" in design.md.

The pictures in concept-art.md show the look to aim for in each region.

## How the regions fit together

The goal is one large island that holds a beach, an overgrown valley, a mesa
desert and a snowy peak. Such different places cannot exist on one real island.
That is a clue to the mystery.

- The player crashes at the beach and can walk to every other region from there,
  in any order. Something in each region makes the player curious about others.
- Each region has its own materials, creatures, building styles and night sky.
  The player never needs one region's materials to enter, live in or heal another.
- Each region has places that are damaged in their own way. The player builds or
  repairs something, and nature recovers in stages. The burning and healed valley
  pictures show one place before and after.
- What the player finds in the regions explains, piece by piece, what happened
  on the island.

The beach comes first. Gathering, building, hunger and healing must work there
before the other regions become places to explore. The regions, the paths between
them and the order of work are described in design.md.

## Beyond the island

The island is the first place, not the only one. Much later, expansions can take
the player to the old space station that crosses the sky, and then to alien
worlds. Do not build these yet. They matter now for two reasons:

- The station is part of the design from the start. It passes overhead from time to
  time, without an announcement or a marker, so that players wonder about it.
- The game rules and saved games must not assume that there is only one place,
  one sky or one set of regions.

Every new world follows the same vision: sunny, beautiful or waiting to be
healed, and low stakes.

## Difficulty

Mike wants low stakes.

- The player cannot die. Hunger makes the player very slow and blurs the edges
  of the view, and food fixes it.
- Tools never break or wear out. Mike finds that annoying.
- Nothing destroys what a player built. Mike dislikes raids and disasters that
  ruin a player's work.
- Regions are different, not harder. All of them are open from the start, and
  nothing has to be unlocked.
- The weather is always good. Rain, storms and falling snow do not appear.

Some players like a harder game. Raids and similar challenges can become an
option later, if Mike shares the game. They stay off by default.

## Combat

Some combat is acceptable, but it is not a priority. Building and exploring come
first. The game must be enjoyable for a player who avoids every fight.

## Influences

These works inspire the mood and the kinds of activity. Do not copy their names,
characters, stories, art, music or maps.

- Raft and Valheim: Mike loves both. They represent the building, gathering,
  crafting and exploring at the center of this game. Changing the terrain is one
  of Mike's favorite parts of Valheim. Raids are the part to leave out. The space
  station is a bit of a reference to Odin in Valheim.
- Lost, the TV series: a crash on the shore of a beautiful island, and a
  mysterious backstory.
- Dies the Fire, a novel by S. M. Stirling: combustion engines and electricity stop
  working overnight. Mike's idea for the story reminds him of it: something mysterious
  happens to the world while the player is flying, and the player crashes and works
  out what happened.
- Rendezvous with Rama, a novel by Arthur C. Clarke: its sense of wonder.
- The Vanishing of Ethan Carter: its realistic look and atmosphere, in place of
  the low-resolution style that is common in small games. Its brownish tint is
  the part to leave out. Mike wants vivid color and bright HDR light. Mike could
  also want a big reveal at the end, as this game has, but a less sad one.
- Planet of the Apes, possibly: the kind of reveal at its end.
- Steve Troughton-Smith's experiments: very small games in Swift, made with an AI
  agent and without a game engine. The demos are at
  https://mastodon.social/@stroughtonsmith and the main threads are listed at the
  end of design.md.

Mike is a sucker for a science fiction backstory to a fantasy world.

The player also starts by punching trees, a tradition of survival games that
Mike wants to keep.

## Project rules

- Follow the rules in CLAUDE.md. They cover original work, tools and story
  secrets.
- Record every third-party asset in third-party.md, whether the game uses it or it was
  only studied.
- Do not reveal story secrets, even to Mike. Mike wants to be surprised.
- Run `walk check` after a change. Every line must say `ok`.
