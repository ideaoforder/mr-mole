# Mr. Mole

A cozy 3D game. You're Mr. Mole, and you go around and help people with stuff.
There's no fighting. Finishing jobs earns coins, and coins buy hats.

Made with [Godot 4.7](https://godotengine.org/download). Every character, hat and
item is a Minecraft Bedrock-style model, so you can make your own in
[Blockbench](https://www.blockbench.net) or bring them over from a Minecraft add-on.

**Play it:** https://ideaoforder.github.io/mr-mole/ (the site updates every time you push to `main`)

## Running it

1. Install Godot 4.7 (on a Mac, `brew install --cask godot` works, or download it from godotengine.org).
2. Open Godot, click **Import**, and pick this folder's `project.godot`.
3. Press **F5** (or the ▶ button) to play.

| | Keyboard | Controller |
|---|---|---|
| Walk | WASD / arrow keys | Left stick / d-pad |
| Turn camera | Q / E, or drag with the mouse | Right stick / shoulder buttons |
| Talk, dig into a molehill, or jump | Space / Enter | A |
| Leave the shop / stay put | Esc | B |
| Menu (switch character, start over) | Tab / P | Start (+) |

On an iPad without a controller, touch the screen and on-screen controls appear: a thumbstick
wherever your left thumb lands, A and B buttons on the right, a menu button in the top right, and
drag anywhere else on the right to turn the camera.

**Tunnels:** every molehill connects to every other one, in every kingdom. Walk up to one, press A
to dig in, pick where to go, and you pop out over there. Add more in an area's file:

```json
"molehills": [{ "name": "Home", "at": [1, 7] }, { "name": "Frog Pond", "at": [5, 13] }]
```

## How it's put together

Everything in the world comes from folders, so you can add things without touching code:

```
creatures/<id>/   creature.json + model.geo.json + texture.png   anyone who lives here
hats/<id>/        hat.json + model.geo.json + texture.png        hats for sale at Hatty's
items/<id>/       model.geo.json + texture.png                   things quests ask you to find
characters/<id>/  character.json + model.geo.json + texture.png  who you can play as
areas/<id>.json   each kingdom: its look, trees, props, coins and molehills
```

The code is in `scripts/`:

- `bedrock_model.gd` turns a `.geo.json` + `.png` into a 3D model and animates it. Bones named like
  Minecraft's (`head`, `leftLeg`, `rightArm`, `leg0`…`leg3`, `tail`) swing as the model walks.
  A bone called `propeller` spins. Hats go on the `head` bone.
- `main.gd` builds the world and handles talking, quests and the hat shop.
- `creature.gd`, `player.gd`, `pickup.gd`, `hud.gd`, and `game_state.gd` (coins, hats, saving, controls).

## Making a creature

### Option 1: Blockbench (works on the iPad too, at web.blockbench.net)

1. **File → New → Bedrock Entity.** Build it out of blocks and paint it.
   - Make the front face **north**. That's the way Blockbench's "north" label points.
   - Name the head bone `head` if you want it to be able to wear hats. Name legs `leftLeg`/`rightLeg`
     (or `leg0`–`leg3` for four legs) so they walk.
2. **File → Export → Export Bedrock Geometry**, and save the texture (**right-click the texture → Save As**).
3. Import it:

   ```sh
   bin/import_creature ~/Downloads/dragon.geo.json --name "Sir Dragon"
   ```

### Option 2: from a Minecraft add-on

Export the add-on from Minecraft (or whatever app you made it in) to get a `.mcaddon` or `.mcpack` file, then:

```sh
bin/import_creature ~/Downloads/my_creatures.mcaddon
```

Every custom mob in the add-on comes in. One catch: a mob that reuses one of Minecraft's built-in
bodies (say, a zombie with a new skin) doesn't have its model inside the add-on, so the script will tell
you to rebuild that one in Blockbench.

### Or make it someone you can play as

```sh
bin/import_creature ~/Downloads/worm.mcaddon --name "Mr Worm" --character
```

That puts it in `characters/` instead. Pick who to play as from the menu (**Switch character**). Hats go on
the `head` bone. If the model has no head, they go on its highest block, toward the front.
Characters without legs scrunch along like an inchworm.

### Then make it yours: `creatures/<id>/creature.json`

```json
{
  "name": "Sir Dragon",
  "spawn": [5, -3],
  "behavior": "wander",
  "wander_radius": 5,
  "speed": 1.2,
  "scale": 1.0,
  "says": ["Rawr! I mean... hello!"]
}
```

| Field | What it does |
|---|---|
| `spawn` | `[x, z]` where it lives. The world runs from -20 to 20 each way, and Mr. Mole starts near `[0, 4]`. Leave it out and the game picks a spot. |
| `behavior` | `"wander"` walks around; `"stay"` stands still. |
| `facing` | Which way it faces when standing still, in degrees. `0` is north and `180` is south. |
| `scale` | `2.0` is twice as big. |
| `height` | Lifts it off the ground (the owl uses this to stand on its stump). |
| `says` | What it says when you talk to it, one line per bubble. Write `{player}` for the name of whoever you're playing as. |
| `shop` | `true` opens the hat shop after talking. |
| `quest` | Give it a job for Mr. Mole! See below. |

### Quests

Give a creature one `"quest"`, or a list of `"quests"` that unlock one after another (a chain). Every
quest has a `type`, its lines (`intro`, `waiting`, `done`, `after`), and rewards: `reward` (coins) and,
optionally, `reward_hat`, a one-of-a-kind hat. Those hats have `"shop": false` in their `hat.json`, so
the shop never sells them.

| `type` | What you do | Extra fields |
|---|---|---|
| `collect` | Find N things lying around | `item`, `count`, `spots` |
| `deliver` | Take something to someone (`delivered` is what *they* say) | `item`, `to` |
| `find` | Find someone hiding; they follow you home, even through tunnels (`found` is what *they* say) | `target` |
| `fix` | Find parts, then fix something broken | `item`, `count`, `spots`, `site` |
| `dig` | Dig up buried things at X marks | `item`, `count`, `spots` |

A spot is `[x, z]` in the quest-giver's kingdom, or `{"area": "forest", "at": [7, -1]}` anywhere else, so
quests can send you all over the map. A `site` works the same way, plus `"build": "bridge"` or
`"well"`, and `"facing"` in degrees.

```json
"quests": [
  { "type": "collect", "item": "acorn", "count": 3, "spots": [[12, -10], [15, -5], [9, -14]], "reward": 5,
    "intro": ["Could you find 3 acorns for me?"], "done": ["Thank you!"] },
  { "type": "dig", "item": "doubloon", "count": 3, "spots": [[-6, -13], [13, -5], [-10, 10]],
    "reward": 8, "reward_hat": "pirate_hat",
    "intro": ["I buried treasure and forgot where!"], "done": ["My treasure!"] }
]
```

To make a quest wait for a different one, add `"requires": "granny_hedge"`. A creature's quests are
numbered in order: `freddie_frog` is Freddie's first quest, `freddie_frog#2` his second.

A yellow **!** over someone means they have a job for you. A **?** means it's time to go back to them,
or that a broken thing is ready to fix.

## Making a kingdom

Each kingdom is one file in `areas/`. The Grassy Meadow is `meadow.json`, Winter Wonderland is
`winter.json` and the Forest is `forest.json`. Give a new one a molehill and it joins the tunnels.

```json
{
  "name": "Winter Wonderland",
  "size": 40,
  "player_start": [0, 4],
  "theme": {
    "ground": "#eef3fa",
    "border": "#dfe8f3",
    "sky_top": "#8fb4e0",
    "sky_horizon": "#e8f0fa",
    "tree_style": "pine",
    "snowy_trees": true,
    "leaves": ["#2f5e44", "#376b4d"],
    "weather": "snow"
  },
  "trees": [[-14, -14], [13, -14]],
  "snowmen": [[-4, -2]],
  "molehills": [{ "name": "Snowy Hill", "at": [0, 7] }],
  "coins": [[-6, -10], [12, -4]]
}
```

| Theme setting | Choices |
|---|---|
| `tree_style` | `"round"` (meadow), `"pine"` (winter), `"lollipop"` (forest), `"kelp"` (ocean), `"acacia"` (savanna) |
| `weather` | `""`, `"snow"`, `"fireflies"`, `"bubbles"` |
| `underwater` | `true` puts you in a bubble: slower walking, floaty jumps |
| `flower_style` | `"flower"`, `"shell"`, `"grass"` |
| `fog` | `0` for none, `0.02` or so for a misty forest |
| colours | `ground`, `border`, `sky_top`, `sky_horizon`, `trunk`, `leaves` (a list), `pond`, `flower_colors` |

Things you can place: `trees`, `giant_mushrooms`, `logs` (`[x, z, turn]`), `rocks`, `stumps`, `snowmen`,
`coral`, `shipwreck` (one `[x, z]`), `pond`, `flowers` (how many), `coins`, `molehills`.

### The airship

An area can have an airship you can walk around on while it flies. It waits at a tower and flies one big
loop around the kingdom whenever someone boards:

```json
"airship": { "dock": [12, -2], "height": 9, "loop_radius": 14, "loop_seconds": 45, "deck_coins": 3 }
```

Talking to a creature with `"airship": true` in its `creature.json` (Captain Polly, in the savanna) lets you
board. When it lands, press A on deck to climb down. A creature with `"floats": true` (like Bubbles the
fish) bobs in the water or air instead of standing on the ground.

Creatures live in the meadow unless their `creature.json` says otherwise, like `"area": "winter"`.
Quests can cross kingdoms: Frost the Fox in Winter Wonderland sends you to Granny Hedge in the meadow.

## Making a hat

A hat is made just like a creature: in Blockbench, or as a brand-new mob in a Minecraft add-on app.
(A reskin of a built-in mob won't work, because its model isn't inside the add-on.)

- **Size it for a head 8 pixels wide.** Every hat gets scaled to fit whoever wears it. A good trick is
  to put in an 8×8×8 block as a stand-in head, build the hat around it, and delete it before exporting.
- **The bottom of the hat sits on the ground (y = 0), in the middle.** That's where a mob stands anyway.
  Blocks below the ground hang down around the head, which is what you want for a helmet or a hood.
- **The front faces north**, the same way a creature's face does.
- A part named `propeller` (or anything with "spin" in it) spins all the time, and a part named `tail`
  wiggles.
- Clear pixels in the texture become holes.

Then import it with `--hat`:

```sh
bin/import_creature ~/Downloads/cowboy.mcaddon --name "Cowboy Hat" --hat --price 7
```

That makes `hats/cowboy_hat/` with the model, the texture and a `hat.json`. The price is in coins, and
it's 5 if you leave `--price` out. To change the name or price later, edit `hat.json`:

```json
{ "name": "Cowboy Hat", "price": 7 }
```

The importer tells you if a hat looks like it will float above the head, sit off to one side, or sink
too far down.

## Starter art

The starter characters, hats and items come from `tools/build_art.rb` (plain Ruby, no gems). It draws
each model with a little Ruby DSL and paints the texture, including faces drawn as text:

```ruby
cube [-4, 3, -11], [8, 7, 5], fur, decals: { north: ["........", "........", ".k....k."] }
```

Run `ruby tools/build_art.rb` to rebuild them all, or `ruby tools/build_art.rb mole` for just one. Once
you've edited a model in Blockbench, take it out of that file so a rebuild doesn't overwrite it.

## Publishing

`.github/workflows/pages.yml` exports the web build and puts it on GitHub Pages on every push to `main`.
It uses the single-threaded web export, so it runs on plain GitHub Pages and in iPad Safari, and
Bluetooth controllers like the 8BitDo work there.
