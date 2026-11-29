# Playtest checklist (v0.2.0)

A 20-minute script for a first playtest of the reworked game. It walks one run from the title screen as deep as you get, with a few things to try on each floor and what to watch for. The numbers it refers to were tuned with a bot ([BALANCE.md](design/BALANCE.md)); this playtest is where a human checks them.

**Play:** https://drflgd.github.io/DCC-Game/ (Chrome, Firefox or Edge on a desktop; keyboard and mouse or a gamepad). Or from source: open `game/project.godot` in Godot 4.7.2 and press F5.

## Before you start (1 minute)

- On the title screen, note the version in the bottom-right corner (`v0.2.0 · <commit>`).
- Choose **Seeded run** and type **5150** for the first run, so your notes match the bot's and the screenshots. Use **New run** (a random seed) for any later run; the seed is on the summary screen.
- Controls: WASD move, mouse aim, left click shoot, Space melee, Shift dodge roll, Q / F abilities, E interact, C consumable, M map, L System log, Esc pause. Gamepad: left stick, right stick, RT, RB, B, LB / LT, A, X, Back, L3, Start. Everything can be remapped under **Settings → Remap controls…**.
- Keep a notepad open. For anything odd, write **seed + floor + room** (the room number shows in the System log, L, as `Room 7 [normal]`) and one line on what happened.

## The script

| Minutes | Floor | Try | Watch for |
| --- | --- | --- | --- |
| 0–4 | **1** (stone crypt) | Clear the three rooms before the boss; open one side room (a treasure or elite room) if the clock allows. Pick up the floor-start loot in the first room. Roll (Shift) through a rat's bite and through a spitting rat's shot. | Does a normal room take about **20–30 s**? Do you always see what hit you (wind-up telegraphs, bullet colours)? Does the dodge roll feel reliable? Is the clock tense or ignorable? |
| 4–7 | **1 boss** (Armored Brute) | Fight it without the map. Roll through the shoulder charge and the ground-pound shockwave ring (or walk to its gap). | The door heals part of your missing HP (the "pre-show touch-up" line in the System log): did you notice it? Do you finish with **half or more of your HP**? Is every attack readable the first time? Does the fight last about **1–1.5 minutes**? |
| 7–8 | Intermission, level-up cards | Read the cards; take whatever looks fun. | Are the cards understandable without the docs? Does the synergy banner appear when a pair completes? |
| 8–11 | **2** | Try a **challenge room** (ring the altar) and a **shrine**. Shoot an explosive barrel next to enemies. Try to trigger a **sponsor crate** (fast multi-kills). | Do challenge rooms feel worth it? Does the ratings meter react to what you do? Is the clock about **a quarter to a third full** at the exit when you did a side room or two? |
| 11–14 | **3** (fungal cavern), Sump Warden | Avoid the spore clouds. In the boss fight, dodge through the ring gaps and the spiral. | Poison from spore clouds stacks: is it readable how to avoid it? Does the warden feel fair? Does a mini-boss show up in a challenge room? |
| 14–18 | **4–5** | Visit the guild hall when hurt (full heal, paused clock). Fight an **elite** (shield, blink, copycat …). | Do deeper rooms feel harder through new enemies and patterns rather than only more HP (target **25–35 s** a room by floor 6)? Do you run low on time anywhere? |
| 18–20 | **5–6**, Grand Marquee | If you get here: the spotlights, pyro lines and the finale beam. | Is the last boss a climax? Does victory feel earned? |

If you die early, start a **New run** and continue the script from the floor you reached; the timings matter more than the outcome.

## Try both floor clocks

The game has two clock modes (**Settings → Floor clock**; a change applies from the next run):

- **Real time** (the default): the clock drains while you play; menus and safe rooms pause it.
- **Per room**: time only passes when you move between rooms. Every door costs 10 s (the HUD clock reads `DOOR -10s`, door labels show the cost); fights, looting and reading are free.

Please play **one run in each mode**, on the same seed if you can (5150, then **Retry seed** after switching the setting). For each, note:

- Did you explore side rooms, or head for the boss? Why?
- Was the clock tense, relaxing, or ignorable? Did you ever run out, and was it your choice?
- In per-room mode, did you plan routes on the map (M)? Did the door costs make backtracking feel bad?
- Which mode would you keep, and why?

The run report and the telemetry file record the mode (`clock_mode`), so you do not need to label the runs yourself.

## After the run (2 minutes)

1. On the summary screen, press **Copy run report**. It puts a short JSON summary on the clipboard: version, seed, floor clock mode, outcome, cause, level, build (perks and synergies) and one record per floor (start time, clock left, time spent and earned, time spent on doors, grace, peak ratings, rooms explored, damage taken).
2. Paste it into your report (a GitHub issue, a chat message or a text file).
3. Answer three questions in one line each:
   - **Best moment** and **worst moment** (with seed + floor + room).
   - **Clock:** too generous, about right, or too tight? (Floor by floor if it changed; for both modes if you played both.)
   - **Difficulty:** where did you die, and did the death feel fair?

### How to report a bug

```text
Seed 5150 · floor 2 · room 7 [elite] · v0.2.0 · abc1234
What I did: rolled into the blinking elite as it blinked.
What happened: took damage during the roll.
Expected: the roll's i-frames to protect me.
```

Screenshots help; the browser's own screenshot shortcut is fine.

## Telemetry from the browser build

The desktop game writes a full telemetry report after every run to `user://telemetry/run-<unix>-<seed>.json` (on Linux `~/.local/share/godot/app_userdata/DCC Game/telemetry/`, on Windows `%APPDATA%\Godot\app_userdata\DCC Game\telemetry\`). It holds the run summary, the clock ledger, seconds per room, event counts, achievements and the announcer lines.

In the browser, `user://` lives in the page's **IndexedDB** (`/userfs`), so the same report is written but there is no file to open: it is only reachable through the browser's developer tools (Application → IndexedDB), which is not something to ask of a playtester. What is feasible, and implemented:

- **Copy run report** on the summary screen calls `DisplayServer.clipboard_set` with the compact JSON above. In the browser build Godot implements it with the page's clipboard API (`navigator.clipboard.writeText`), which browsers allow after a click (the button press counts) on an `https://` page such as GitHub Pages; this was checked in headless Chrome against the exported web build. The game cannot see whether the browser accepted the copy, so the line under the button always says "Run report copied": if pasting gives nothing, copy the seed from the seed field by hand and note the floor you reached.
- What is not feasible without more work: downloading the full report as a file (it needs a JavaScript bridge through `JavaScriptBridge.download_buffer`), and collecting reports automatically (it needs a server). Both are listed as follow-ups in the [roadmap](ROADMAP.md).
