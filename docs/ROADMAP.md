# DCC Game — Roadmap

**Status:** Playable vertical slice (Waves 1–3 of the [full-game plan](plans/2026-10-25-full-game-plan.md) merged); next is balance and playtesting  
**Last updated:** 2026-11-29  
**Owner:** Project team  
**Scope:** An original top-down roguelite built on the "the dungeon is a game show" premise, made in Godot 4.7.2 + GDScript for desktop PC.

## 1. Game vision

Build a **top-down, single-player roguelite dungeon crawler** that has the room-to-room action and build variety of games like *The Binding of Isaac*, and adds:

- **Much larger floors**, generated as connected rooms on a grid.
- **A tunable collapse clock** driven by room transitions, with configurable rules for boss rooms, guild halls, revisits and other special rooms.
- **Omnidirectional action combat**: projectiles, melee weapons, active items, skills, and later companion support.
- **RPG depth**: experience, levels, attributes, skills, equipment and build synergies.
- **An escalating descent**: harder enemies, encounters, hazards and bosses at greater depth.
- **Readable presentation**: original 16-bit-inspired pixel art and clear telegraphs, with a snarky dungeon System narrating.

**Non-goals for now:** online multiplayer; more than one playable protagonist; final art, animation, voice acting or narrative; reproducing another game's or book's assets, text, characters or level designs.

## 2. Decision log

*Implemented* means the default has been built and tested. *Accepted* means the owner has signed it off. A decision can be implemented and still wait for sign-off and playtesting. Each row links to the design section that records the decision and any deviations.

| ID | Decision | Status |
| --- | --- | --- |
| D-01 | Engine and platform | **Accepted and implemented** ([ADR-001](decisions/ADR-001-engine-and-platform.md)): Godot 4.7.2 stable, GDScript, desktop PC first. There are export presets for Linux, Windows and unsigned macOS (Wave 3D). **Browser build (2026-11-29):** a single-threaded Web preset, published to GitHub Pages for `main` (site root) and every pull request (`/pr-<number>/`) by `web-preview.yml` ([ADR-001 update](decisions/ADR-001-engine-and-platform.md#update--2026-11-29-browser-build)). |
| D-02 | Aiming and input | **Implemented (Wave 3C)** ([COMBAT_AND_RPG §2](design/COMBAT_AND_RPG.md#2-input--d-02)): mouse or right-stick aim, chosen by the last-used device, with 8° gamepad aim assist. Controls are remappable, and there are text scale, high-contrast, reduced-flash and patterned-telegraph options. |
| D-03 | What the collapse clock charges for | **Implemented (Wave 2E; replaced in gameplay rework PR 5)** ([COLLAPSE_SYSTEM §3](design/COLLAPSE_SYSTEM.md#3-what-the-clock-charges-for--d-03)): the clock is real time, so only time spent costs time. Doors are free (first entry and revisits); room clears (+8 s, +15 s elite and challenge), wave clears (+2 s), secrets, items, shrines and the ratings meter buy seconds back. Safe rooms pause the clock and a shrine slows it. A door is never refused. |
| D-04 | Clock unit and starting time | **Implemented (Waves 2A, 2E; seconds since gameplay rework PR 5)** ([COLLAPSE_SYSTEM §4](design/COLLAPSE_SYSTEM.md#4-starting-time--d-04)): seconds, paused in every menu and modal. Start = ⌈1.15 × (route pace + 4 s transit per room) + 20 s + 2 s × visible rooms⌉ to 5 s, which gives 195 / 220 / 245 / 270 / 290 / 315 s on floors 1–6. Room pace comes from `tools/room_pace.gd`; a competent bot exits floors 1–3 with most of the clock left and a passive one runs low. |
| D-05 | What happens at zero | **Implemented (Wave 2E; unchanged in PR 5)** ([COLLAPSE_SYSTEM §6](design/COLLAPSE_SYSTEM.md#6-zero-clock-outcome--d-05)): a 10 s grace period with debris waves; any time gained stabilises the floor. A second grace lasts 5 s, and the third zero collapses the floor. |
| D-06 | Floor size and shape | **Implemented (Waves 2A, 2E; revised in gameplay rework PR 4)** ([PROCEDURAL_GENERATION, PR 4](design/PROCEDURAL_GENERATION.md#gameplay-rework-pr-4-current-rules)): 11 / 12 / 12 / 13 / 13 / 14 rooms on floors 1–6, then +2 per floor (cap 24), plus one hidden secret room. Every 3rd–4th room is not a plain fight (challenge, shrine, trap gauntlet, shop, elite, treasure, secret), with per-floor guarantees. Floors that fail the feasibility check are re-rolled. |
| D-07 | Locking doors during fights; room re-entry | **Implemented (Wave 2D)** ([COMBAT_AND_RPG §9](design/COMBAT_AND_RPG.md#9-d-07--door-lock-and-room-persistence)): doors seal 0.5 s after you enter a hostile room and open on clear or grace. Enemies do not respawn. A 15 s failsafe handles enemies that cannot reach you. |
| D-08 | Death, unlocks and resets | **Partly implemented (Waves 2A, 2G)** ([GAME_DESIGN §4](design/GAME_DESIGN.md#4-what-persists--d-08)): each run is a full reset; only achievements, lifetime stats and telemetry persist. **Open:** unlock-based meta-progression. |
| D-09 | Inventory and resources | **Implemented (Wave 2B; revised in gameplay rework PR 6)** ([COMBAT_AND_RPG §12](design/COMBAT_AND_RPG.md#12-d-09--inventory-and-resources)): 1 melee and 1 ranged weapon, **two ability slots** that hold active skills or the active item, unlimited perks (passive items, stacking to `stack_max`), **one consumable slot** (was a 6-slot belt), credits, and one stamina pool. There is no mana. `swap_weapon` and `next_consumable` were removed. |
| D-10 | Companions | **Prototype implemented (Wave 3E)** ([COMBAT_AND_RPG §13](design/COMBAT_AND_RPG.md#13-companions--d-10)): the Scrap Hound, behind `companion.enabled` (off by default). Playtest pending. |
| D-11 | Book scope, citations and spoilers (research only) | **Proposed** ([SOURCE_INDEX](research/SOURCE_INDEX.md)): chapter-level citations and per-record spoiler levels. The catalogue is still empty. |
| D-12 | Private prototype or wider distribution; IP | **Proposed** ([GAME_DESIGN §9](design/GAME_DESIGN.md#9-scope-and-ip--d-12)): a private, non-commercial prototype with all game-facing expression original. The export workflow therefore only creates **draft** releases. **Open:** owner decision and an IP and asset-rights review. |
| D-13 | Tile size | **Accepted and implemented**: 16×16 native tiles. The crypt's missing corners, south wall and door states were generated in Wave 3B ([BIOMES §0](design/BIOMES_AND_TILESETS.md#0-implementation-status-wave-3b)). Art direction PR: 3/4 walls (north face, lifted side and south caps, y-sorted actors) in the same 36×20 rooms, the 32-colour master palette, and tiles loaded by mapping so a licensed 16 px pack drops in ([STYLE_GUIDE](art/STYLE_GUIDE.md)). |
| D-14 | Melee rules | **Implemented (Waves 2B, 2D)** ([COMBAT_AND_RPG §4](design/COMBAT_AND_RPG.md#4-melee--d-14)): arc, thrust and spin patterns per weapon, with wind-up, active and recovery frames, multi-target hits and knockback. Playtest pending. |
| D-15 | Biome catalogue and tilesets | **Implemented (Wave 3B)** ([BIOMES §0](design/BIOMES_AND_TILESETS.md#0-implementation-status-wave-3b)): six biomes catalogued and assigned by depth. Stone crypt, fungal cavern and guild interior have art and hazards; the other three use a tinted fallback. Art direction PR: each biome also has a lighting ambient and torch colour (`data/lighting.json`), and `tiles.json` accepts extra atlases, variants and layers for a bought pack. |
| D-16 | Room geometry vs screen scaling | **Implemented (gameplay rework PR 2)** ([PROCEDURAL_GENERATION §1](design/PROCEDURAL_GENERATION.md), [gameplay rework](plans/2026-11-29-gameplay-rework-plan.md)): every room is 36×20 tiles of 16 px including a 1-tile wall ring (576×320 px), with a 34×18-tile (544×288 px) walkable interior and doors at each wall's midpoint. The game renders on a 640×360 canvas (`canvas_items` stretch, `keep` aspect, integer scaling, 1280×720 default window); the room fills it below a 40 px HUD strip. Window size and resolution presets change only the whole-number scale. *Deviation:* `canvas_items` instead of `viewport` stretch, so text stays sharp at 2× and above (see `game/project.godot`). |
| D-17 | Enemies, AI and navigation in data | **Implemented (Wave 2C)** ([ENEMY_TIERS §0](design/ENEMY_TIERS.md#0-implementation-status-wave-2c), [ENCOUNTER_RULES §0](design/ENCOUNTER_RULES.md#0-implementation-status-wave-2c)): schema v2 with 12 enemies, two elite modifiers, two phased bosses, depth budgets and per-band guardrails. |
| D-18 | Six-stat d20 RPG | **Implemented (Waves 1A, 2F; revised in gameplay rework PR 6)** ([COMBAT_AND_RPG §11](design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills)): six abilities, AC, proficiency, XP and levels, and an 8-skill tree. Since PR 6 abilities grow automatically (+1 to two abilities per level, cycled) instead of by free points, and skill ranks come from level-up cards instead of skill points. Builds come from 38 tagged perks and 12 synergies. **Open:** classes, saving throws, spells. |
| D-19 | Level-up and pause UI | **Implemented (Waves 1A, 2A, 3C; level-up replaced in gameplay rework PR 6)**: every level-up offers a seeded pick of 1 of 3 cards (mostly perks weighted by your build tags, sometimes a stat package or a skill rank) with one paid reroll ([COMBAT_AND_RPG §11](design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills)); a pause menu with stats, inventory (perks and synergies), skills and achievements pages, settings, resolution presets, and full gamepad navigation. |

Record final choices with their date, alternatives and rationale under `docs/decisions/`.

## 3. What exists

The game can be played from the title screen to a win on floor 6. The run ends in a summary for every outcome: victory, death, collapse or abandoning the run. Each system below links to the section of the [engineering README](../game/README.md) that describes it.

| System | State | Where |
| --- | --- | --- |
| **Run loop** | Title screen (random or typed seed); six floors with fresh budgets; intermission (half heal, Descend); victory on floor 6; a summary for every outcome; settings saved to disk. | [Run flow](../game/README.md#run-flow-and-screens) |
| **Floors** | A seeded graph of 11–14 rooms on floors 1–6, with branches and loops. Start, boss, guild hall and exit rooms, plus treasure, elite, challenge, trap gauntlet, shrine and hidden secret rooms. Combat rooms play in 2–3 waves and hold crates, barrels and explosive barrels. Infeasible floors are re-rolled. Obstacles are reachability-checked. A minimap and a full floor map (M). | [Clock and floor](../game/README.md#editing-the-clock-and-floor) |
| **Collapse clock** | A real-time clock in seconds (PR 5), paused in menus and safe rooms, slowed in shrines. Clears, waves, secrets, items and ratings buy time back; the HUD shows m:ss with colour, a pulse under 30 s and "+8s" floats. Grace period with debris; a stabilise rule; hard collapse. Clock ledger and telemetry. | [COLLAPSE_SYSTEM](design/COLLAPSE_SYSTEM.md) |
| **The show** | A 0–100 ratings meter with five tiers (Dead Air to Legendary), 17 style events, a combo multiplier, passive decay and a damage drop. Sponsor crates with a 0.8 s telegraph (health, credits, a consumable or one of four 10 s buffs), ratings seconds on every clear, an end-of-floor bonus, and sponsor challenges (9 types) on about 35 % of combat rooms. | [RATINGS_AND_SPONSORS](design/RATINGS_AND_SPONSORS.md) |
| **Combat** | d20 hits; melee arc, thrust and spin; ranged single, spread, burst and beam. Dodge with i-frames, and stamina. Knockback, hit-stop, shake, damage numbers. Doors seal during fights. | [Feel](../game/README.md#feel) |
| **Enemies** | 10 normal enemies in 7 roles; 8 behaviour elite modifiers with auras, icons and callouts; 2 scripted mini-bosses in challenge rooms from floor 3. Every attack is telegraphed. Summons, hazards and support wards. Biome affinities. | [ENEMY_TIERS](design/ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7) |
| **Bosses** | Three scripted 3-phase bosses, one per pair of floors (Armored Brute, Sump Warden, Grand Marquee). Each has weighted patterns built from 12 telegraphed primitives, every one with a dodge gap that a test checks. Phase roars change the arena. A boss bar with phase pips, a 1.5 s sponsored intro card that freezes the clock, ratings for no-hit phases, fast phases and perfect dodges, and boss sponsor challenges. Boss down brings slow motion, a loot box, a ratings payout and clock seconds. | [ENEMY_TIERS §0.2](design/ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7) |
| **RPG and builds** | 6 abilities with automatic growth; a pick-1-of-3 level-up card (perk, stat package or skill rank) with a credit reroll; 38 tagged perks and 12 synergies with a banner and an inventory list; 8 skills with ranks and prerequisites; 2 ability slots (skills or the active item); INT scales skills. | [Skills](../game/README.md#skills), [COMBAT_AND_RPG §11](design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills) |
| **Items and loot** | 10 weapons, 4 actives, 40 passives (38 lootable perks), 6 consumables, 13 statuses; six rarities including `sponsored`. Effect triggers (incl. `on_crit`), behaviour-changing ops (shards, ground fire, chain lightning, bounces, homing, orbitals). Chests, room-clear drops, boss loot boxes, sponsor-crate perks. Credits and a guild-hall shop. | [Items and loot](../game/README.md#items-and-loot) |
| **Biomes** | Stone crypt (floors 1–2), fungal cavern (3–4) with spore and puddle hazards, and a guild interior, all with generated atlases. Three more biomes use a tinted fallback. | [Biomes](../game/README.md#biomes) |
| **The System** | Event-driven toasts and a compact two-toast feed, a log with 290+ original lines, 32 achievements, a profile, and per-run telemetry. | [The System](../game/README.md#the-system) |
| **Audio** | 38 generated WAVs (effects, ambience, music); four buses with volume settings; state-driven crossfades. | [Audio](../game/README.md#audio) |
| **Art and presentation** | Art direction PR: the "live broadcast" look ([STYLE_GUIDE](art/STYLE_GUIDE.md)): a 32-colour palette; generated sprite sheets for every enemy, boss, mini-boss, the crawler, the companion and a camera drone (six animations, phase sheets); 3/4 walls; 2D lighting with a Full / Reduced / Off setting; a broadcast filter, LIVE bug, lower thirds and instant replay; palette particles. Tiles and item icons load by mapping for a licensed pack. | [Art pipeline](../game/README.md#art-pipeline) |
| **Input and accessibility** | Switches between keyboard and gamepad by the last-used device; gamepad aim assist and reticle; remappable controls; text scale, high contrast, reduced flash, patterned telegraphs. | [Input and accessibility](../game/README.md#input-and-accessibility) |
| **Companion** | The Scrap Hound prototype behind a flag: follows, targets, bites, can be downed and revived, and can be told to stay. | [Companion](../game/README.md#companion-prototype) |
| **Release pipeline** | Export presets for Linux, Windows, macOS and the browser; a version stamp shown on the title screen; a tag-driven export workflow that creates draft releases; browser builds on GitHub Pages for `main` and every PR; CI with a clean import; a screenshot harness for PRs. | [Run tests](../game/README.md#run-tests), [root README](../README.md#run-test-and-build) |
| **Tests** | `run_all.sh` runs the import, a compile check, 30 headless suites and a scene launch. Seed 424242 is pinned by the determinism fixtures. | [Run tests](../game/README.md#run-tests) |

## 4. Next milestones

**Gameplay rework (2026-11-29).** The owner approved an eight-PR rework that comes before the list below: [plan](plans/2026-11-29-gameplay-rework-plan.md). In order: (1) browser build and capture harness, (2) 640×360 playfield with 36×20-tile rooms (done: D-16), (3) combat feel (done: hits always land with a DEX-widened crit range and an AC graze rule, crawler 160 px/s and faster shots and enemies, flanking / strafing / separation AI, hit-stop, outlines, particles and recoil; [COMBAT_AND_RPG §3.1, §6.1, §8](design/COMBAT_AND_RPG.md#31-tempo-pr-3)), (4) room structure (done: 2–3 telegraphed waves per combat room, 11–14 room floors with a guaranteed mix of challenge / shrine / trap / shop / elite / treasure / secret rooms, destructible and explosive props, seeded room-clear rewards; [ENCOUNTER_RULES §3.1](design/ENCOUNTER_RULES.md#31-waves-gameplay-rework-pr-4), [PROCEDURAL_GENERATION, PR 4](design/PROCEDURAL_GENERATION.md#gameplay-rework-pr-4-current-rules)), (5) the show layer (done: a real-time collapse clock in seconds, a ratings meter with style events, combo and tiers, sponsor crates and buffs, sponsor challenges, a compact toast feed; [COLLAPSE_SYSTEM](design/COLLAPSE_SYSTEM.md), [RATINGS_AND_SPONSORS](design/RATINGS_AND_SPONSORS.md)), (6) build overhaul (done: 38 tagged perks with new triggers and ops, 12 synergies, a seeded pick-1-of-3 level-up with a reroll, a `sponsored` rarity, trimmed inputs with two ability slots and one consumable, a compact pickup card and a non-overlapping toast feed; [COMBAT_AND_RPG §2, §11, §12](design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills), [CONTENT_RULES](design/CONTENT_RULES.md)), (7) bosses and elites (done: a data-driven boss framework in `bosses.json` with phases, weighted patterns, telegraphed primitives with checked dodge gaps, phase roars and arena changes; the brute and the warden reworked and the Grand Marquee added for floors 5–6; a boss bar and a sponsored intro card; boss ratings, sponsor challenges and the boss-down payout; 8 behaviour elite modifiers in elite rooms and, by depth, normal rooms; mini-bosses in challenge rooms from floor 3; [ENEMY_TIERS §0.2](design/ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7), [ENCOUNTER_RULES §3.3](design/ENCOUNTER_RULES.md#33-bosses-elites-and-mini-bosses-pr-7)), (8) balance and the v0.2.0 release. PR 1 adds the Web preset, the [`web-preview.yml`](../.github/workflows/web-preview.yml) GitHub Pages deploy (`/` for `main`, `/pr-<number>/` per pull request) and the screenshot harness (`tools/capture.sh`, see [Capture screenshots](../game/README.md#capture-screenshots)); every later PR attaches before/after shots and links its browser build. Several items below (balance, content, bosses) are folded into that plan.

**Art direction PR (2026-11-29).** Done on its own branch beside the rework: the style guide, generated sprites v2, 3/4 walls, lighting, the broadcast layer and the asset-pack drop-in. The owner's next art step is buying a 16 px terrain and item pack (shopping list: [STYLE_GUIDE §8](art/STYLE_GUIDE.md#8-asset-pack-shopping-list-and-drop-in-format)); mapping it is a data change.

In rough priority order. Each item should become one or more pull requests with tests, like the waves in the [plan](plans/2026-10-25-full-game-plan.md).

1. **Balance pass and playtest loop.** Play many seeded runs. Read the per-run telemetry (`user://telemetry/`) to tune clock budgets, room counts, threat budgets, loot rates, skill values and boss HP. Write down the target numbers ([GAME_DESIGN §10](design/GAME_DESIGN.md#10-pacing-targets-for-telemetry-checks)) and add a telemetry summary script. Then confirm or revise the *Proposed* decisions and get the owner's sign-off.
2. **Unblock CI.** Fix Actions billing. Run `godot-ci.yml` and a `workflow_dispatch` of `godot-export.yml` once to prove the template install on GitHub's runners.
3. **Mid-run saves.** Save and resume at floor boundaries (the intermission) first, then optionally at room entry. `RunState` is already the single source of truth, and every random stream is seeded.
4. **More biomes' art and hazards.** Flooded catacombs (floors 5–6), maintenance tunnels and the bone foundry, each with its hazards from [BIOMES_AND_TILESETS §4](design/BIOMES_AND_TILESETS.md#4-biome-specifications). Animated doors and tiles.
5. **More content.** Band IV–V enemies and bosses for floors 7+, bosses' art beyond the generated sheets, more weapons, items and synergies, and a skill tree beyond 8 skills, possibly with class paths (D-18).
6. **Meta-progression (D-08).** Decide whether to have unlocks between runs, then fill the reserved `RunState` hooks.
7. **Companions beyond the prototype.** Playtest the Scrap Hound, then add recruitment, commands, more companion types and companion equipment or skills (D-10).
8. **Real art and audio.** Map a licensed 16 px pack onto the tile and icon slots (replacing the crypt sampler, rights) and art for the three fallback biomes; characters stay generated (art direction PR). A real soundtrack.
9. **Localisation.** Move UI and announcer text to translation tables. The text-scale work already handles longer strings.
10. **Store packaging.** Signed and notarised macOS builds, a Windows code signature, and itch.io and Steam pages and depots. This waits on D-12 and the rights review.

## 5. Risks still open

| Risk | Mitigation |
| --- | --- |
| **Balance has never been playtested.** The clock may be trivial or punishing, and fights too long or too short. | Milestone 1: telemetry-driven tuning and a short playtest checklist per change. |
| Big floors may get repetitive. | Track decision density and seconds per room in telemetry; add room features and events per biome. |
| The collapse clock may make seeds unwinnable or discourage exploring. | The feasibility re-roll and route sweep are tested; keep watching skip rates and collapse rates in telemetry. |
| **Asset rights.** The crypt sampler tiles have no explicit licence. | Keep releases as drafts; switch to `tileset_16x16_original.png` or licensed art before any public build. Note that the GitHub Pages browser build (2026-11-29) is publicly reachable, like the now-public repository. |
| **IP and distribution (D-12)** are undecided. | All game-facing expression is original; get an owner decision and review before publishing. |
| CI has never run on GitHub since the billing block. | Local `run_all.sh --clean` and local exports are the gate until Actions is restored. |
| Content becomes hard to tune as it grows. | Shared JSON schemas, validators in tests, and deterministic seeds. |
| Deeper floors could become plain HP inflation. | Grow difficulty through roles, combinations, telegraph speed and hazards, within the band guardrails. |

## 6. Research and the canon catalogue

The book research is separate from the game and **never ships**. Its rules are in the [catalogue guide](research/CATALOG_GUIDE.md) and the [source index](research/SOURCE_INDEX.md), and its schema is in [`data/canon/`](../data/canon/README.md). In short:
- Keep what the source shows separate from any gameplay adaptation.
- Cite every canon claim by book and chapter.
- Summarise in your own words, never with pasted passages.
- Never fabricate an entry.
- Tag spoilers.
- Mark every game concept `canon`, `adapted` or `original`. Game-facing names and text are always original.

The catalogue is empty apart from one example record. Research is not a gate for any game milestone.

## 7. Definition of done

A design, content or code task is done when it:
1. Exists in the repository as a version-controlled document, data file or working feature.
2. Records its assumptions and open questions instead of presenting them as settled rules.
3. Has behaviour a player or a test can observe, with a headless test where the logic allows it.
4. Leaves `game/tests/run_all.sh --clean` passing.
5. Updates the relevant design doc section and this roadmap if it changes a decision or milestone.

**Change control:** update this roadmap when a milestone lands, a decision changes status, or a playtest disproves an assumption.
