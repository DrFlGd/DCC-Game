# Changelog

All notable player-facing changes. Versions follow [semantic versioning](https://semver.org/); the version lives in `config/version` in [`game/project.godot`](game/project.godot).

## Unreleased

### A new look for the crawler, and a royal cat

- **The crawler is restyled** after the owner's reference render: short dark hair and a black bandana mask, a black leather vest with padded shoulders, a long black cape, bare arms with a dark armoured gauntlet on the right hand, pink-white boxers with red hearts, black knee pads and boots. Same facings, animations and sheet layout; the strike is now a gauntlet punch. The mint ring under the crawler stays.
- **Her Royal Purrness**, a crowned tabby in sunglasses, now follows you on every run. She trots after you, sits on your shoulder when you stand still, and every 2 seconds fires a small homing **magic missile** at the nearest enemy she can see (1–2 damage, a little more on deeper floors). Her kills give you the XP and credits. She cannot be targeted or hurt, so there is nothing to babysit. The HUD shows a small **CAT** charge bar next to your stamina.
- New setting **Companion: Cat / Off / Hound**. Off turns her off; Hound brings back the Scrap Hound prototype (it bites, can be downed and revived). Like the floor clock, a change applies from the next run.
- The run report counts her damage (`companion_damage`) and kills (`companion_kills`).

## v0.3.0 — the broadcast look and a per-room clock

**Play it in the browser: https://drflgd.github.io/DCC-Game/**

### The dungeon as a live broadcast (art direction, #26)

- A fixed **32-colour palette** and a style guide ([STYLE_GUIDE](docs/art/STYLE_GUIDE.md)) for 16 px pixel art.
- **New generated sprites** for every enemy, boss, mini-boss, the crawler and the companion: five facings and idle, walk, wind-up, strike, hurt and death animations; bosses change look per phase.
- **3/4-view walls**, a cached floor layer and **2D lighting** (torches, sconces, glowing hazards and barrels). New setting **Lighting: Full / Reduced / Off**, and a **broadcast filter** toggle; turn either off if the browser build stutters.
- **Broadcast presentation:** a LIVE bug with a viewer count that follows your Ratings, lower thirds for elites and mini-bosses, an ON AIR card for boss intros, an INSTANT REPLAY letterbox when a boss goes down, and drones, posters and spotlights in boss arenas.
- **Effects:** kill confetti, dodge dust, explosion smoke; a mint ring under the crawler so you can find it in a crowd.
- Terrain tiles and item icons now load from swappable maps (`tiles.json`, `items.json`), so a licensed asset pack drops in with no code change.

### Floor clock: real time or per room (#27)

- New setting **Floor clock** (Settings, from the title screen or the pause menu): **Real time** (the default, unchanged) or **Per room**. Playtest feedback was that the real-time clock forces a sprint to the exit with no exploring; in per-room mode time only passes when you move between rooms.
- **Per room:** nothing drains while you fight, loot or read. Every door move costs **10 s** (a visited room too; the exit is free). Each floor starts with time for the main route plus an exploration allowance (150 s on floor 1 up to 210 s on floor 6 with the starting values). Clears, secrets, ratings and perks still buy time back (same per-floor cap); running out still starts the 10 s grace, during which doors are free.
- The HUD clock reads `DOOR -10s`, every move pops a `-10s`, and door labels on the walls and the floor map show each move's cost (`-10s +5s`).
- The mode is fixed when a run starts; changing it mid-run applies from the next run. The summary screen, **Copy run report** and the telemetry file say which mode was played.
- The per-room numbers are untuned starting values, to be set by playtesting; every one is in `game/data/prototype_rules.json` under `collapse.clock.per_room` ([COLLAPSE_SYSTEM §14](docs/design/COLLAPSE_SYSTEM.md#14-clock-modes-real-time-and-per-room)).

## v0.2.0 — the gameplay rework

The eight-PR gameplay rework ([plan](docs/plans/2026-11-29-gameplay-rework-plan.md)) turns the v0.1.0 slice into a faster, louder action roguelite. **Play it in the browser: https://drflgd.github.io/DCC-Game/**

### Play anywhere (PR 1, #17)

- A **browser build** of every push to `main` at https://drflgd.github.io/DCC-Game/, and of every pull request at `/pr-<number>/`. It runs on any static host: single-threaded, no special headers.
- The browser build has no Quit button and no window-size settings; settings, the profile and telemetry are kept in the browser's storage.

### A bigger, sharper screen (PR 2, #18)

- The game renders at **640×360** and scales by whole numbers, so pixels stay crisp at 1280×720, 1920×1080 and up.
- Rooms are **36×20 tiles** with wider fights and more room to move. The HUD is a thin overlay strip instead of side panels.

### Combat that feels good (PR 3, #19)

- **Hits always land.** The d20 now decides critical hits (DEX widens your crit range); armour turns some hits into grazes instead of misses. The same rule applies to enemies.
- **Faster tempo:** the crawler moves at 160 px/s, shots fly at 350–400 px/s, enemies chase faster and wind up quicker. Enemies flank, strafe and spread out.
- **Readable and punchy:** bright hit flashes, outlines on enemies, distinct colours for your shots and theirs, hit-stop, recoil and bigger death bursts.

### Rooms worth entering (PR 4, #20)

- Combat rooms come in **2–3 waves** with visible spawn telegraphs; doors stay sealed until the last wave falls.
- Shorter floors of **11–14 rooms** with a guaranteed mix: challenge rooms (ring the altar for three hard waves and a chest), shrines with trade-offs, trap gauntlets, elite rooms, treasure, a shop and a hidden secret room behind a cracked wall.
- **Crates, barrels and explosive barrels** that matter in fights: explosions chain, hurt everyone and count as environment kills.
- Every cleared room rolls a **reward** (credits, a health orb, a consumable or a pick-1-of-2).

### The show (PR 5, #21)

- The **collapse clock is real time** in seconds. Doors are free; room clears, wave clears, secrets and good ratings buy time back ("+8s"). Menus and safe rooms pause it, shrines slow it. At zero: a 10-second grace with falling debris.
- A **ratings meter** (Dead Air → Watchable → Trending → Must-See → Legendary) fed by multi-kills, crits, close dodges, explosions, no-hit and speed clears; it decays when you play passively.
- High ratings drop **sponsor crates** mid-fight (health, credits, a consumable or a 10-second buff). About a third of combat rooms post a **sponsor challenge** ("melee only", "no hits") for a prize crate.
- A compact two-toast announcer feed that never covers the action.

### Builds (PR 6, #22)

- **Level-up is a pick of 1 of 3 cards** — mostly perks weighted toward your build, sometimes a stat package or a skill rank — with one paid reroll. Abilities still grow on their own.
- **38 behaviour-changing perks** with tags (pierce, ricochet, shards on kill, explode on death, burning dodge trails, bullet-reflecting melee, orbitals, chain lightning, homing…) and **12 synergies** with a banner when one comes online.
- **Trimmed controls:** move, aim, shoot, melee, dodge, two ability slots, interact and one consumable slot.

### Bosses and elites (PR 7, #23)

- **Three scripted bosses**, one per pair of floors: the Armored Brute (1–2), the Sump Warden (3–4) and the new **Grand Marquee** (5–6). Each has three phases, phase roars that change the arena, and weighted patterns built from telegraphed attacks that always leave a dodge gap.
- A sponsored **intro card**, a boss bar with phase pips, boss sponsor challenges, slow motion and a loot box when it falls.
- **Eight elite modifiers** that change behaviour, not just HP (volatile, splitting, overclocked, riot shield, leeching, blinking, copycat, rallying), and two **mini-bosses** in challenge rooms from floor 3.

### Balance and release (PR 8)

- A **balance pass** measured with a dodging auto-play bot that plays whole runs as a competent, an average or a passive player ([BALANCE.md](docs/design/BALANCE.md)).
- **A tighter collapse clock.** Floors start with about the time a good player needs for the route to the boss (130 s on floor 1 up to 205 s on floor 6, was 195–315 s). Clears, waves, secrets, ratings and perk triggers buy back smaller amounts (+5 s a room, +10 s for elite and challenge rooms), and at most a fifth of the floor's start time per floor; the boss kill, shrines and used items are not capped.
- **Bosses that reward the dodge roll.** The Armored Brute is a gentler first boss (less HP, lighter hits, longer pauses). The Sump Warden and the Grand Marquee shoot faster and denser patterns and pause less. On the second floor of each pair the boss comes back as a **rematch** with more HP and harder hits (and, from floor 4, shorter pauses).
- **Pre-show touch-up:** walking into a boss room for the first time heals 60 % of your missing HP, so a boss fight never starts on a sliver of health.
- **Rooms that take a little longer as you go deeper:** tougher floor 1–4 enemies and a bigger encounter budget per floor.
- **Fixed:** poison, burning and other damage-over-time effects re-applied themselves on every tick, so one poisoning stacked to five and never wore off.
- Cleaner rooms: fewer decorative skull piles (barrels and crates stay as cover).
- **Copy run report** on the run summary screen puts the seed, the floors and the build on your clipboard, ready to paste into a playtest report ([PLAYTEST.md](docs/PLAYTEST.md)).
- The System log (L, now also L3 on a gamepad) is listed and remappable on the controls screen again.

## v0.1.0 — the vertical slice

The first tagged build: a six-floor run from the title screen to a win or a death, built in Waves 1–3 of the [full-game plan](docs/plans/2026-10-25-full-game-plan.md). Seeded floors with special rooms, a tick-based collapse clock with a grace period, d20 combat with melee patterns and ranged weapons, a dodge roll, 12 enemies and two bosses, levels, skills, items and loot, two biomes and a guild interior, the System announcer with achievements and telemetry, generated audio, remappable controls and accessibility options, the Scrap Hound companion prototype, and export presets for Linux, Windows and macOS.
