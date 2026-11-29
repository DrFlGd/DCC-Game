# DCC Game: gameplay rework build plan

**Date:** 2026-11-29 · **Approved by Jerred:** all three review decisions (be ambitious with gameplay; 640×360 with 36×20-tile rooms; stay on Godot and add a browser build).
**Review:** https://claude.ai/artifact/Bn3obDUZQ6kQwLXKGh4Xze · **Base:** main @ 45492bc (v0.1.0)

## Rules

- One PR at a time from branch `claude/project-thread-d5cbw8`. After each merge, the branch restarts from main.
- Workers: high effort. Each PR runs `bash game/tests/run_all.sh --clean` locally, CI green, diff reviewed, then merged (Jerred's standing merge policy).
- Determinism per seed stays a hard rule. Fixtures may be re-baselined when the PR intends it, with the reason stated in the PR.
- All flavor is original. "Sponsors", "ratings", "audience" are concepts only; no book text or characters.
- Every PR after PR 1 includes before/after screenshots from the capture harness and a link to its browser build.

## PRs

1. **Browser build and capture harness.** Godot web export preset (single-threaded, no SharedArrayBuffer), a workflow that builds on every push to main and every PR and deploys to GitHub Pages (`/` for main, `/pr-N/` for PRs) with a comment linking the build. A capture script (headless Chromium via Playwright against the web build, or Godot under Xvfb) that takes scripted screenshots and short clips at fixed seeds.
2. **Playfield.** 640×360 internal resolution, `viewport` stretch with integer scaling. Rooms 36×20 tiles (34×18 walkable) at 16 px. Obstacle generator, reachability, door placement and minimap scaled to the new shape. Side panels become an overlay HUD (HP, clock, ratings, abilities). Determinism fixtures re-baselined.
3. **Combat feel.** Hits always land; the d20 decides crits only (DEX widens the crit range); AC becomes damage reduction or a graze. Same rule for enemies hitting the crawler. Tempo: crawler ~160 px/s, shots 350–400 px/s, chasers 70–110 px/s, shorter wind-ups. Readability: dimmer floor decor, enemy outlines, bright hit flash, distinct bullet colors for friend and foe, bigger death bursts.
4. **Room structure.** 2–3 spawn waves per combat room with visible spawn telegraphs. 10–14 rooms per floor. Room mix: challenge rooms, shrines with trade-offs, trap gauntlets, shops, elite rooms, secret rooms. Destructible and explosive props that matter in fights. Room-clear rewards.
5. **The show layer.** Real-time collapse clock in seconds; room clears and style buy time back. Ratings meter fed by multi-kills, no-hit clears, speed clears, close dodges, environmental and prop kills, and decays with passive play. Rating thresholds trigger mid-fight sponsor drops. Per-room sponsor challenges ("clear with melee only" for a bonus crate). Announcer reacts to all of it.
6. **Build overhaul.** 30+ behavior-changing passives with tags and synergies (pierce, ricochet, split on kill, explode on death, burn trails on dodge, bullet-reflecting melee, orbitals, chain lightning...). Level-up becomes a 1-of-3 perk pick; stats rise under the hood. Inputs trimmed to move, aim, shoot, melee, dodge, two abilities, interact, one consumable.
7. **Bosses and elites.** Rework both bosses as multi-phase pattern fights at the new tempo, add a third boss, and add elite modifiers that change behavior rather than HP.
8. **Balance and release.** An auto-play or scripted telemetry run across seeds, a tuning pass on clock, ratings, enemy budgets and drop rates, a playtest checklist, docs and ROADMAP updated, v0.2.0 release with the browser build linked.
