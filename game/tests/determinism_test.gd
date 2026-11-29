extends SceneTree
## Determinism regression for seed 424242: same inputs -> same outputs. Probes:
## floor signature, every room's obstacle map, every room's encounter list,
## and a scripted combat trace (d20 rolls, damage, XP, HUD messages).
## Obstacle, encounter and trace constants were regenerated in Wave 2C, when
## threat-budget encounters and the boss-room obstacle cap replaced the count
## tables; a mismatch prints the new hash so intended changes are easy to adopt.
## Run: godot --headless --path game --script res://tests/determinism_test.gd
const Generator = preload("res://scripts/floor_generator.gd")
const RunRules = preload("res://scripts/core/run_rules.gd")
const SEED := 424242
## Wave 2E regenerated SIGNATURE/OBSTACLES/ENCOUNTERS: room 11 became a
## treasure room (13 obstacles, a chest, no enemies) and the guild hall moved
## from room 13 (only reachable through the boss room) to room 18. Pre-2E
## values: b4a17cba2d2d09d31d90f84d8f610610 / 82fdd6810b55c960f1cf3b7bf9ce8a15 /
## 1053351d85fe7132dd1cd5397e7bb9b2. The geometry itself is unchanged:
## GEOMETRY_MD5 is the signature with every kind masked, equal before and after.
## Merging 2E into 2C regenerated OBSTACLES/ENCOUNTERS/TRACE again: the boss
## room obstacle cap (24) now lives in prototype_rules.json room_obstacle_caps,
## elite and trap rooms get their own threat budgets (1.5x / 0.5x), and depth
## scales every budget. Pre-merge 2E values: 3f1f9724997b9976972a33c98ccfc35a /
## 71d3ba0cf8e273eb0b078683661aba0f / 99d79a3e32f45741df61183da0b74fbd.
## Gameplay rework PR 2 (D-16) regenerated OBSTACLES/ENCOUNTERS/TRACE on
## purpose: rooms became 34x18 walkable tiles (36x20 with walls), so obstacle
## candidates, the staging area, door lanes, densities (38 -> 40) and spawn
## cells all moved, and the crawler now enters room 10 at (272, 267) instead
## of (192, 363). The floor graph is untouched: SIGNATURE and GEOMETRY keep
## their values, and the d20 rolls of the trace are unchanged. Pre-PR 2:
## 1b3d7b6829448de54ed77743ccc0ec5f / ecdbbdeabb4ccd583c478e9e49912475 /
## 3a5207df4159cc2358f737b5684bbcd2.
## Gameplay rework PR 3 regenerated TRACE only, on purpose: hits always land
## (the d20 now picks critical / graze / full instead of hit / miss), so the
## first roll (d20 2) is a 4-damage graze instead of a miss, every attack
## rolls its damage dice, and the log reads Hit / Graze / Crit. The RNG is
## still RunState.rng in a fixed order (one d20, then the dice), so the trace
## still replays; floor, geometry, obstacles and encounters are unchanged
## (enemy speeds and wind-ups are not part of the encounter probe). Pre-PR 3
## trace: d1712f76814096bbf53bf6b147655bd2.
## Gameplay rework PR 4 regenerated EVERY fixture on purpose, GEOMETRY too:
## floor 1 has 11 rooms (run.rooms_by_depth) instead of 22, so the generator
## lays out a different graph (plus a hidden secret room); room contents use
## links_with_secret, place destructible props and split encounters into
## waves with spawn candidates and telegraphs; enemy HP and the threat budget
## were rebalanced. The obstacle probe now also lists destructibles and the
## encounter probe every wave (wave index and telegraph), so later waves and
## props are pinned too. The direct Generator call passes the same room count
## and options as Game._start_floor. The crawler now enters room 7 at
## (21, 144) with 11 ticks left. Pre-PR 4: 1b0ee58c39bb5fb500913cf4125d7d4a /
## 1f25c833199dc62df2768615b93107fe / af51196f2ab0ae9ff4fe15284cd720d8 /
## 508c33eb40d7e52a89145add4117e7ad / d61df64649f730023b7a60a290d4f3b4.
## Gameplay rework PR 5 regenerated TRACE only, on purpose: the collapse clock
## is real time, so the trace's first line records the clock in seconds
## ("195.0", the floor's starting time, doors are free) instead of the ticks
## left after the door ("11"). Every other line, the d20 rolls and damage are
## byte-identical: the show layer (ratings, drops, challenges) seeds its own
## RNGs and never draws from RunState.rng. Floor, geometry, obstacles and
## encounters are unchanged. Pre-PR 5 trace: 1a2338e18e0d89fbeb253f88484da960.
## Gameplay rework PR 7 regenerated ENCOUNTERS only, on purpose, and only room
## 4 (the boss room) changed: bosses fight alone (kind_multiplier.boss 0, the
## adds come from their summon patterns), so the two scavengers and the
## spitting rat are gone; the Armored Brute is a scripted boss with 650 HP
## (was 110), and with no escort to draw the room RNG gives it a different
## first cooldown and telegraph. Every other room, the floor, geometry,
## obstacles and the trace are byte-identical. Pre-PR 7 encounters:
## 947022a8419b96832fbf2a7a51ee0083.
## Gameplay rework PR 8 regenerated OBSTACLES, ENCOUNTERS and TRACE, on
## purpose: normal rooms hold 32 static obstacles instead of 40 and half of
## them are skull piles (was 63 %), so the obstacle probe and every spawn
## candidate list that avoids obstacles change; band I and II enemies have
## more HP and the threat budget grows by 6 per floor (was 5), so the waves
## change; the clock starts at 130 s (was 195 s) and the scavenger's first
## graze leaves it at 18 HP (was 12). The floor signature and geometry are
## byte-identical. Pre-PR 8: 0b97df7b25b9169dfdbb1e388345e65a /
## 6296bb572f0b376393464b49d80ad9e1 / 85c0ef13729da82438108aa24503eab6.
## The second PR 8 tuning pass (the Armored Brute at 520 HP) changed the boss
## room's entry, so ENCOUNTERS moved once more (first pass:
## 5d933eb871ffdf22ca529bd49a27a978); everything else is byte-identical.
## Royal cat rework: the cat is on by default (Companion setting "cat"), so
## every fixture probe here pins the companion OFF (start_run(SEED, "", "off"))
## and stays independent of the cat's tuning. No fixture changed: the cat
## never draws from RunState.rng (her missiles roll with her own RNG, seeded
## seed ^ depth), and a cat-on run start gives the same floor and the same
## scripted trace (checked below). Her own behaviour is pinned by a separate
## probe: the same seed and inputs played twice with the cat on give the same
## frame-by-frame trace (missiles, enemy HP, crawler HP).
const SIGNATURE_MD5 := "9e39cf68170c76fa58a8e6cfadb21eb6"
const GEOMETRY_MD5 := "8bb43307fddc691e01240be6c8b92b91"
const OBSTACLES_MD5 := "9d67b6af26d1bdff69fe234de0d7fb08"
const ENCOUNTERS_MD5 := "78a88bfec5097c88feaa537a727a341b"
const TRACE_MD5 := "44b253118f2cf3bb99a87d62dbe86a34"
## First lines of the captured trace, kept readable for debugging diffs.
const TRACE_HEAD := ["7 130.0 (21.0, 144.0)", "2 18 0 Graze Rat Scavenger for 4 damage",
    "2 12 0 Hit Rat Scavenger for 6 damage"]
var failures := 0
var last_message := ""


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL DETERMINISM: " + detail)


func _on_message(text: String, _category: String) -> void:
    last_message = text


func _run() -> void:
    var run_state: Node = get_root().get_node("RunState")
    get_root().get_node("Events").message.connect(_on_message)
    var game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    game.start_run(SEED, "", "off")
    var rooms: Array = run_state.floor["rooms"]
    var signature: String = Generator.signature(rooms)
    check(signature.md5_text() == SIGNATURE_MD5, "floor signature matches the fixture: "
        + signature.md5_text())
    var masked: Array = []
    for room in rooms:
        var copy: Dictionary = room.duplicate(true)
        copy["kind"] = "x"
        masked.append(copy)
    check(Generator.signature(masked).md5_text() == GEOMETRY_MD5,
        "room geometry and links match the fixture (kinds masked): "
        + Generator.signature(masked).md5_text())
    check(signature == Generator.signature(Generator.generate(SEED,
        RunRules.room_count(1, run_state.config), {"depth": 1, "config": run_state.config})["rooms"]),
        "Game floor equals a direct Generator call")

    var obstacles: PackedStringArray = []
    var encounters: PackedStringArray = []
    for room in rooms:
        var id: int = int(room["id"])
        game._load_room(id)
        var state: Dictionary = run_state.room_states[id]
        var keys: Array = state["blocked"].keys()
        keys.sort()
        var props: PackedStringArray = []
        for prop in state.get("destructibles", []):
            props.append("%s@%s" % [prop["kind"], str(prop["cell"])])
        obstacles.append("%d:%s:%s:%s" % [id, str(keys), str(state["props"]), ",".join(props)])
        var foes: PackedStringArray = []
        var all_waves: Array = [state["enemies"]]
        all_waves.append_array(state.get("waves", []))
        for wave in all_waves:
            for foe in wave:
                foes.append("%s@%s hp%d cd%.6f w%d t%.6f" % [foe["instance_id"] + "/"
                    + foe["definition"], str(foe["pos"]), int(foe["hp"]),
                    float(foe["attack_cooldown"]), int(foe.get("wave", 0)),
                    float(foe.get("telegraph", 0.0))])
        encounters.append("%d:%s" % [id, ",".join(foes)])
    check("|".join(obstacles).md5_text() == OBSTACLES_MD5, "obstacle maps match the fixture: "
        + "|".join(obstacles).md5_text())
    check("|".join(encounters).md5_text() == ENCOUNTERS_MD5, "encounter lists match the fixture: "
        + "|".join(encounters).md5_text())

    var first: PackedStringArray = _combat_trace(game, run_state)
    for i in range(TRACE_HEAD.size()):
        check(i < first.size() and first[i] == TRACE_HEAD[i],
            "trace line %d: %s" % [i, first[i] if i < first.size() else "<missing>"])
    check("\n".join(first).md5_text() == TRACE_MD5, "combat trace matches fixture (got %s):\n"
        % "\n".join(first).md5_text() + "\n".join(first))
    var second: PackedStringArray = _combat_trace(game, run_state)
    check(first == second, "restarting the same seed replays the identical trace")
    # The cat on: same floor, same scripted trace (she never touches RunState.rng).
    var with_cat: PackedStringArray = _combat_trace(game, run_state, "cat")
    check(game.companion != null and game.companion.companion_id == "cmp_royal_cat",
        "the cat probe runs with the royal cat")
    check(Generator.signature(run_state.floor["rooms"]).md5_text() == SIGNATURE_MD5,
        "a cat-on run start lays out the same floor")
    check(with_cat == first, "a cat-on run replays the fixture trace")
    var cat_a: PackedStringArray = _cat_trace(game, run_state)
    var cat_b: PackedStringArray = _cat_trace(game, run_state)
    var differs: int = -1
    for i in range(mini(cat_a.size(), cat_b.size())):
        if cat_a[i] != cat_b[i]:
            differs = i
            break
    check(cat_a.size() > 0 and cat_a == cat_b, "the same seed and inputs with the cat give the same cat trace"
        + ("" if differs < 0 else " (first difference, line %d:\n%s\n%s)" % [differs, cat_a[differs], cat_b[differs]]))
    check(cat_a.size() > 0 and cat_a[-1].begins_with("missiles ") and not cat_a[-1].begins_with("missiles 0 "),
        "the cat trace includes missiles (%s)" % (cat_a[-1] if cat_a.size() > 0 else "<empty>"))

    game.queue_free()
    if failures == 0:
        print("PASS: seed 424242 floor, geometry, obstacles, encounters and combat trace match fixtures; cat trace replays")
    quit(1 if failures > 0 else 0)


## Same probe as the capture script run against main.gd: enter the first
## normal neighbour of the start room, kill everything with fixed attack
## numbers, then take enemy hits until death.
func _combat_trace(game, run_state: Node, companion: String = "off") -> PackedStringArray:
    game.start_run(SEED, "", companion)
    var rooms: Array = run_state.floor["rooms"]
    var trace: PackedStringArray = []
    var start: Dictionary = rooms[0]
    for direction in ["N", "E", "S", "W"]:
        if start["neighbors"].has(direction) and \
                rooms[int(start["neighbors"][direction])]["kind"] == "normal":
            game._enter_neighbor(direction)
            break
    trace.append("%d %.1f %s" % [run_state.current_room_id, run_state.clock,
        str(game.player.world_position)])
    var foes: Array = run_state.current_room()["enemies"]
    for _i in range(60):
        if foes.is_empty():
            break
        game.combat.hit_enemy(0, 5, 6, 2)
        trace.append("%d %d %d %s" % [foes.size(),
            int(foes[0]["hp"]) if not foes.is_empty() else -1, run_state.xp, last_message])
    for _i in range(12):
        if run_state.hp <= 0:
            break
        game.player.invulnerability = 0.0
        game.combat.hit_player(4, 6, 1)
        trace.append("%d %s %s" % [run_state.hp, run_state.outcome, last_message])
    return trace


## Royal cat probe: seed 424242 with the cat, the crawler steps into the first
## normal neighbour and stands still (i-frames held) while the room plays for
## 8 s of whole Game frames. One line per 0.25 s: the cat's position, missiles
## fired, damage dealt, each enemy's HP, the crawler's HP; the last line sums
## up the missiles and companion_damage.
func _cat_trace(game, run_state: Node) -> PackedStringArray:
    game.start_run(SEED, "", "cat")
    # Hit-stop deliberately survives room changes (fx.gd), so a freeze left by
    # the previous probe's death would shift these frames: start from none.
    game.combat.hitstop = 0.0
    var rooms: Array = run_state.floor["rooms"]
    var start: Dictionary = rooms[0]
    for direction in ["N", "E", "S", "W"]:
        if start["neighbors"].has(direction) and \
                rooms[int(start["neighbors"][direction])]["kind"] == "normal":
            game._enter_neighbor(direction)
            break
    var trace: PackedStringArray = []
    for frame in range(480):
        game.player.invulnerability = 1.0
        game._physics_process(1.0 / 60.0)
        if frame % 15 == 14:
            var hps: PackedStringArray = []
            for foe in run_state.current_room().get("enemies", []):
                hps.append("%s:%d" % [foe["instance_id"], int(foe["hp"])])
            trace.append("%s %d %d | %s | %d" % [str(game.companion.position()),
                game.companion.missiles_fired, game.companion.damage_dealt, ",".join(hps), run_state.hp])
    trace.append("missiles %d damage %d" % [game.companion.missiles_fired,
        int(run_state.telemetry.get("companion_damage", 0))])
    return trace
