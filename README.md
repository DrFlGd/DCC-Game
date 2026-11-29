# DCC Game

**▶ Play it in your browser: https://drflgd.github.io/DCC-Game/** (Chrome, Firefox or Edge on a desktop; keyboard and mouse or a gamepad. No install.)

DCC Game is a fast top-down action roguelite. You play a **crawler** fighting down six procedurally generated dungeon floors while a **collapse clock** counts down in real time. A cheerful, indifferent dungeon **System** runs it all like a game show: the audience rates your fights, sponsors drop crates when the ratings spike, and every floor ends with a scripted boss. The premise comes from the "the dungeon is a game show" idea in LitRPG dungeon-crawler fiction. Everything in the game is original: the names, the writing, the enemies, the items and the generated art. No book text or characters are used.

It is built in **Godot 4.7.2 (GDScript)** and runs in the browser and on desktop PC (Linux, Windows, macOS). Version **0.2.0** finishes the eight-PR gameplay rework ([changelog](CHANGELOG.md)). A full run lasts about 15–20 minutes. Art and audio are still **placeholders**, and the numbers were tuned with an auto-play bot, not yet with people (see [Status and limitations](#status-and-limitations) and the [playtest script](docs/PLAYTEST.md)).

| | |
| --- | --- |
| ![Title screen with the build version in the corner](docs/art/screenshots/01-title.png) | ![A stone crypt room on floor 1: rats close in while the crawler shoots](docs/art/screenshots/02-stone-crypt-fight.png) |
| Title screen | Stone crypt, floor 1 |
| ![A fungal cavern room on floor 3 with spore patches and enemy telegraphs](docs/art/screenshots/03-fungal-cavern.png) | ![The level-up screen: three perk cards to pick from and a reroll](docs/art/screenshots/04-level-up-cards.png) |
| Fungal cavern, floor 3 | Level-up: pick 1 of 3 cards |
| ![The Grand Marquee boss on floor 5 mid-pattern, with its boss bar](docs/art/screenshots/05-grand-marquee.png) | |
| The Grand Marquee, floor 5 | |

*Screenshots are real 1280×720 captures (the 640×360 canvas at 2×) from the game, made with `tools/capture.sh --set readme` on seed 5150.*

## How to play

Each floor is a map of 11–14 rooms. **Beat the boss** (the red room on the map, **M**), then **take the exit** (the gold room) before the clock runs out. Fights seal the doors until the last wave falls. Side rooms hold loot, XP, shops, shrines and the guild hall (a full heal with the clock paused), but the clock keeps running while you explore. Clearing rooms and fighting with style buy some time back ("+5s"), up to a limit per floor. At zero you get a 10-second **grace period** with falling debris: gain any time to stabilise the floor, or it collapses on you.

Hits always land; the d20 decides critical hits and grazes. Every enemy and boss attack is **telegraphed**: watch the wind-up, then **dodge-roll** through it (the roll has invulnerability frames). Level-ups pause the game and offer **1 of 3 cards**, mostly perks that change how you fight; pairs of perks complete **synergies**. Clear floor 6 to win. The run summary shows your seed and a **Copy run report** button for playtest notes.

### Controls

| Keyboard / mouse | Gamepad | Action |
| --- | --- | --- |
| WASD / arrow keys | Left stick | Move |
| Mouse | Right stick | Aim (whichever device you used last) |
| Left mouse (hold) | RT (hold) | Shoot |
| Space (hold) | RB (hold) | Melee |
| Shift | B | Dodge roll |
| Q | LB | Ability 1 (an active skill or the active item) |
| F | LT | Ability 2 |
| E | A | Interact: chest, shrine, rest, shop, pick up, swap |
| C | X | Use the consumable |
| M | Back | Floor map |
| L | L3 | System log |
| Esc | Start | Pause: stats, inventory, skills, achievements, settings |
| R / N | — | Restart with the same seed / a new seed |

Every action can be rebound under **Settings → Remap controls…** (saved to `user://settings.cfg`). Menus work with the keyboard alone (arrows / Tab, Enter, Esc) or the gamepad alone (D-pad, A, B). F9 (give a level) and F8 (toggle the companion) are developer keys. The full table, aiming rules and accessibility options are in [`game/README.md`](game/README.md#input-and-accessibility).

## Features

- **Six floors, three biomes.** Seeded floor graphs with branches and loops: combat rooms in 2–3 telegraphed waves, challenge rooms (ring the altar for three hard waves and a chest), elite rooms, trap gauntlets, shrines with trade-offs, treasure, a shop, the guild hall and a secret room behind a cracked wall. Stone crypt (floors 1–2), fungal cavern with poison spore clouds (3–4) and a drowned stage (5–6, tinted crypt art for now). Crates, barrels and chain-reacting explosive barrels double as cover.
- **The collapse clock.** Real time in seconds. Doors are free; menus and safe rooms pause it, shrines slow it. Clears, secrets and good ratings buy time back, capped per floor, so speed matters more than farming. Or switch **Settings → Floor clock** to **Per room**: time stands still inside rooms and every door move costs 10 s instead, so exploring is a route-planning choice rather than a race (applies from the next run).
- **The show.** A ratings meter (Dead Air → Watchable → Trending → Must-See → Legendary) fed by multi-kills, crits, close dodges, explosions and clean or fast clears; it decays when you play passively. High ratings drop **sponsor crates**; about a third of combat rooms post a **sponsor challenge** ("melee only", "no hits") for a prize.
- **Combat that reads.** 160 px/s movement, fast shots, hit-stop, recoil and bright hit flashes; enemies flank, strafe and wind up visibly. 10 enemy types in seven roles, **eight elite modifiers** that change behaviour (volatile, splitting, overclocked, riot shield, leeching, blinking, copycat, rallying) and two mini-bosses.
- **Three scripted bosses.** The Armored Brute (floors 1–2), the Sump Warden (3–4) and the Grand Marquee (5–6), each with three phases, phase roars that change the arena and patterns that always leave a dodge gap. On the second floor of each pair the boss comes back tougher (a rematch).
- **Builds.** 38 behaviour-changing perks (pierce, ricochet, shards on kill, explode on death, burning dodge trails, bullet-reflecting melee, orbitals, chain lightning, homing…) and 12 synergies; 10 weapons, active items, consumables and 8 skills that grow on their own.
- **The System.** An announcer with 300+ original lines in a compact two-toast feed, 32 achievements, a lifetime profile and a telemetry report after every run.
- **Generated audio, settings and accessibility.** Synthesised sound effects, ambience and music on separate buses; full keyboard + mouse or gamepad play with remapping, text scale, high contrast, reduced flash, colour-blind-friendly telegraph patterns and optional aim assist.
- **Companion (prototype, off by default).** The Scrap Hound follows you and bites; turn it on with `companion.enabled` or **F8**.

## Run, test and build

**Play from source.** Install [Godot 4.7.2 stable, the standard (non-.NET) build](https://godotengine.org/download/archive/4.7.2-stable/). In the Project Manager, choose **Import → `game/project.godot`**, then press **F5**.

**Run the tests** (headless; about two minutes):

```sh
GODOT=/path/to/godot bash game/tests/run_all.sh --clean
```

This runs the import step, a compile check of every script, 31 test suites (among them the balance guard, `balance_test.gd`) and a short launch of the main scene. `--clean` deletes `game/.godot` first. Use it if a step crashes with exit code 139 (a stale import cache after new audio assets).

**CI.** [`.github/workflows/godot-ci.yml`](.github/workflows/godot-ci.yml) runs the same script (with `--clean`) on pull requests and on pushes to `main` that touch `game/` or `tools/`.

**Play in the browser.** Every push to `main` is published at **https://drflgd.github.io/DCC-Game/**, and every pull request at `https://drflgd.github.io/DCC-Game/pr-<number>/` (a bot comment on the pull request links it). [`.github/workflows/web-preview.yml`](.github/workflows/web-preview.yml) builds and deploys them to the `gh-pages` branch. GitHub Pages must be switched on once by a repository admin: **Settings → Pages → Source → GitHub Actions**. Details: [Browser build](game/README.md#browser-build).

**Balance sweep.** `tools/balance_sweep.sh [--quick]` runs the auto-play bot's probes (full runs, floors, rooms and bosses for three player profiles) and writes logs and JSON to `captures/balance/`; see [BALANCE.md](docs/design/BALANCE.md#7-how-to-re-run).

**Screenshots for pull requests.** `tools/capture.sh --seed N --out DIR` saves 1280×720 shots of the title, the first room, a fight, the pause menu and the level-up overlay (Godot under Xvfb). See [Capture screenshots](game/README.md#capture-screenshots).

**Builds.** [`game/export_presets.cfg`](game/export_presets.cfg) defines **Linux x86_64**, **Windows x86_64** and an **unsigned universal macOS** zip, each with the game data packed into the binary, plus a single-threaded **Web** build. You need the 4.7.2 export templates installed. Then:

```sh
mkdir -p builds/linux builds/windows
python3 tools/stamp_version.py                     # writes game/version.json {version, commit, built_at}
godot --headless --path game --export-release "Linux x86_64" ../builds/linux/dcc-game
godot --headless --path game --export-release "Windows x86_64" ../builds/windows/dcc-game.exe
python3 tools/stamp_version.py --reset             # back to the committed "dev" default
```

The title screen shows `v<version> · <commit>` in the bottom-right corner. The version comes from `config/version` in `game/project.godot`; the commit is stamped at build time and reads `dev` in source builds.

**Cutting a release.** Bump `config/version` in `game/project.godot`, merge, then push a matching tag:

```sh
git tag v0.2.0 && git push origin v0.2.0
```

[`.github/workflows/godot-export.yml`](.github/workflows/godot-export.yml) then:
1. Checks that the tag matches `config/version`.
2. Runs the tests.
3. Stamps the version.
4. Exports all three platforms.
5. Smoke-launches the Linux build.
6. Uploads the zips.
7. Opens a **draft** GitHub Release for a person to review and publish (see [Rights and licensing](#rights-and-licensing)).

You can also run the export by hand with *Run workflow* to get the zips as workflow artifacts without making a release.

**Regenerating placeholder assets.** All of these scripts are deterministic and need Python 3; the first three also need Pillow:
- `python3 tools/gen_biome_tileset.py`: biome tile atlases
- `tools/sprites/gen_sprites.py` (Pillow + numpy): every character sprite sheet (enemies, bosses, crawler, companion, camera drone); `tools/sprites/gen_items.py`: item, prop and broadcast decor icons
- `tools/gen_icon.py`: the app icon
- `tools/gen_sfx.py`: all audio (standard library only)

## Repository map

```text
README.md                  this file
CHANGELOG.md               player-facing changes per version
game/                      the Godot project (engineering reference: game/README.md)
  project.godot            settings, autoloads, Input Map, version, icon
  export_presets.cfg       Linux / Windows / macOS / Web export presets
  version.json             build stamp (committed default: commit "dev")
  scenes/Main.tscn         the single scene; Game builds everything else in code
  scripts/                 game logic: core/ (autoloads, settings, input), content/, ui/
  data/                    JSON: rules, enemies, biomes, announcer, audio, achievements, companions,
                           content/ (weapons, items, skills, effects, loot tables)
  assets/                  biomes/, characters/, enemies/, audio/, ui/ (see assets/README.md)
  tests/                   run_all.sh and the *_test.gd suites
tools/                     asset generators, stamp_version.py, capture.sh + screenshot.gd (Xvfb shots),
                           web_capture.js (browser build in headless Chromium),
                           room_pace.gd + balance_sweep.sh (the auto-play balance bot)
docs/                      roadmap, design docs, decisions, plans, research, art mock-ups and screenshots
data/canon/                schema for the research catalogue (empty apart from an example record)
.github/workflows/         godot-ci.yml (tests), godot-export.yml (builds and releases),
                           web-preview.yml (browser build on GitHub Pages for main and PRs)
```

## Design documents

| Document | Covers |
| --- | --- |
| [Roadmap](docs/ROADMAP.md) | Vision, decision log D-01…D-19, what exists, next milestones, risks |
| [Game design](docs/design/GAME_DESIGN.md) | Run loop, what persists, intermission, summary, screen flow, the System, scope and IP |
| [Collapse system](docs/design/COLLAPSE_SYSTEM.md) | The real-time clock: drain and room rates, starting time by depth, time gains and their per-floor cap, the grace period, feasibility; the per-room clock mode |
| [Balance](docs/design/BALANCE.md) | Targets, the auto-play bot and its profiles, before/after results, known gaps, how to re-run |
| [Playtest script](docs/PLAYTEST.md) | A 20-minute first playtest: what to try per floor, what to watch for, how to report |
| [Ratings and sponsors](docs/design/RATINGS_AND_SPONSORS.md) | The ratings meter, style events, combo and decay, sponsor crates and buffs, sponsor challenges, the toast feed |
| [Combat and RPG](docs/design/COMBAT_AND_RPG.md) | Input and accessibility, dodge, melee and ranged, damage pipeline, statuses, door lock, skills, inventory, companions |
| [Content rules](docs/design/CONTENT_RULES.md) | Weapons, items, skills, effects, statuses, loot tables as data |
| [Procedural generation](docs/design/PROCEDURAL_GENERATION.md) | Floor graph, depth scaling, special rooms, feasibility, map, biome assignment |
| [Enemy tiers](docs/design/ENEMY_TIERS.md) and [encounter rules](docs/design/ENCOUNTER_RULES.md) | Roles, bands, guardrails, roster, elites, bosses, threat budgets, spawns |
| [Biomes and tilesets](docs/design/BIOMES_AND_TILESETS.md) | Six-biome catalogue, the 16×16 atlas standard, mock-ups |
| [Room, enemy and RPG prototype spec](docs/design/ROOM_ENEMY_RPG_PROTOTYPE.md) | Original fixed-room prototype (rooms are now 36×20, D-16), obstacles, enemy JSON, d20 rules |
| [ADR-001](docs/decisions/ADR-001-engine-and-platform.md) | Engine and platform decision (Godot 4.7.2, GDScript) |
| [Full-game plan](docs/plans/2026-10-25-full-game-plan.md) | The three waves of pull requests that built the current game, with outcomes |
| [Gameplay rework plan](docs/plans/2026-11-29-gameplay-rework-plan.md) | The approved eight-PR rework: browser build, 640×360 playfield, combat feel, rooms, the show layer, builds, bosses, balance |
| [Catalogue guide](docs/research/CATALOG_GUIDE.md) and [source index](docs/research/SOURCE_INDEX.md) | Rules for research notes: citations, spoilers, canon vs adapted vs original |

## Status and limitations

- **Placeholder art and audio.** The biome tiles (apart from the crypt sampler), most enemy sprites, the companion, the icon and every sound are generated stand-ins. Characters have eight facing poses but no walk or attack animations.
- **No mid-run saves.** Only settings, the profile (achievements, lifetime stats) and telemetry persist. Quitting ends the run.
- **Balance is bot-tuned, not playtested.** The clock, bosses and encounter budgets were tuned with a dodging auto-play bot over many seeded runs ([BALANCE.md](docs/design/BALANCE.md)); loot rates, ratings weights and perk values come from the design docs. The first human playtest follows [PLAYTEST.md](docs/PLAYTEST.md).
- **Partial biome coverage.** Two dungeon biomes and the guild interior have art. Floors 5–6 reuse tinted crypt art, and there are no new biome hazards after floor 4.
- **Not built yet:** the companion is a flagged prototype, and there are no classes, no meta-progression and no weapon swap.
- **Saved data has moved.** Settings and the profile live under Godot's `app_userdata/DCC Game/` folder. The project was renamed from "DCC Game — Technical Prototype", so data saved under the old name is not picked up.

## Rights and licensing

- **No licence file yet.** The repository has none, so all rights are reserved by the owner unless a licence is added.
- **Original content.** Game text, names, enemies, items and generated art and audio are original to this project. The generated WAVs may be treated as CC0 ([`game/assets/audio/README.md`](game/assets/audio/README.md)).
- **Stone crypt sampler caveat.** The stone crypt's base tiles (`stone_crypt/tileset_16x16.png`, copied into rows 0–1 of `tileset_16x16_full.png`) come from a free 16×16 dungeon tile sampler the owner supplied. That sampler grants no explicit licence or right to redistribute. The crawler and rat sheets were also supplied by the owner. Confirm the rights before any public release; `stone_crypt/tileset_16x16_original.png` is an all-generated stand-in for the crypt tiles. See [`game/assets/README.md`](game/assets/README.md).
- **IP.** The project grew out of research notes on an existing copyrighted book series. The design keeps all game-facing expression original. Any public or commercial release still needs the IP review described in D-12 ([GAME_DESIGN.md §9](docs/design/GAME_DESIGN.md#9-scope-and-ip--d-12)). This repository grants no rights to anyone else's characters, settings, names or artwork.
