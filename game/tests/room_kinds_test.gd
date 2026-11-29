extends SceneTree
## Gameplay rework PR 4: destructible props and explosives, secret rooms,
## trap gauntlets, the challenge altar and room-clear rewards, on Main.tscn
## and the pure modules (props.gd, gauntlet.gd, room_rewards.gd).
## Covers: prop placement (counts, never in staging or door lanes, every door
## reachable with every prop standing) over many seeds; crates and barrels
## breaking to shots and swings and freeing their cell; seeded drops and
## contact pickups; explosive fuses, chain reactions, damage and knockback to
## enemies AND the crawler, the environment_kill flavour of enemy_killed_by;
## secret walls (hidden until 3 hits or a blast, then a real door to a
## reachable secret room); gauntlet layout (far, reachable chest; devices in
## range) and device damage; the challenge altar (unarmed until used, doors
## seal, reward chest on clear); reward rates and pick-1-of-2 pickups.
## Run: godot --headless --path game --script res://tests/room_kinds_test.gd
## Autoloads are fetched at runtime and game scripts load()ed (see run_all.sh);
## pure modules may be preloaded.
const Props = preload("res://scripts/props.gd")
const Gauntlet = preload("res://scripts/gauntlet.gd")
const RoomRewards = preload("res://scripts/room_rewards.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Inventory = preload("res://scripts/inventory.gd")
const Waves = preload("res://scripts/waves.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const RunRules = preload("res://scripts/core/run_rules.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
var failures := 0
var game
var rs: Node
var events: Node
var Generator
var seen: Dictionary = {}


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL ROOM KINDS: " + detail)


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    Generator = load("res://scripts/floor_generator.gd")
    for name in ["prop_broken", "prop_exploded", "secret_revealed", "killed_by", "room_reward",
            "challenge_started", "room_cleared"]:
        seen[name] = []
    events.prop_broken.connect(func(kind, pos, source): seen["prop_broken"].append([kind, source]))
    events.prop_exploded.connect(func(pos, chained): seen["prop_exploded"].append(chained))
    events.secret_revealed.connect(func(room, secret): seen["secret_revealed"].append([room, secret]))
    events.enemy_killed_by.connect(func(id, flavour): seen["killed_by"].append(flavour))
    events.room_reward.connect(func(room, reward): seen["room_reward"].append([room, reward]))
    events.challenge_started.connect(func(room): seen["challenge_started"].append(room))
    events.room_cleared.connect(func(room): seen["room_cleared"].append(room))
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    game.start_run(SEED)
    _test_placement_sweep()
    _test_rewards_pure()
    _test_gauntlet_sweep()
    _test_secret_sweep()
    _test_crates()
    _test_explosives()
    _test_secret_live()
    _test_gauntlet_live()
    _test_challenge()
    _test_room_reward_live()
    game.queue_free()
    if failures == 0:
        print("PASS: prop placement and reachability, crates, drops, explosive chains and env kills, secret walls, gauntlets, challenge altar, room rewards")
    quit(1 if failures > 0 else 0)


func _clear_seen() -> void:
    for name in seen:
        seen[name].clear()


## Puts the crawler into room `id` (loaded fresh) as a transition would.
func _enter(id: int, at: Vector2 = Layout.MID) -> Dictionary:
    rs.current_room_id = id
    rs.visited[id] = true
    game.combat.clear_projectiles()
    game.combat.clear_hazards()
    game._load_room(id)
    game.player.world_position = at
    events.room_entered.emit(id, String(rs.floor["rooms"][id]["kind"]), {}, true)
    rs.hp = 500
    rs.max_hp = 500
    return rs.current_room()


## A fresh, quiet copy of the start room: no enemies, no props, no pickups.
func _quiet_room() -> Dictionary:
    game.start_run(SEED)
    var room: Dictionary = rs.current_room()
    room["enemies"] = []
    room["waves"] = []
    room["incoming"] = []
    room["destructibles"] = []
    room["pickups"] = []
    room["blocked"] = {}
    rs.hp = 500
    rs.max_hp = 500
    _clear_seen()
    return room


func _prop(kind: String, cell: Vector2i, id: String) -> Dictionary:
    var hp: int = int(Props.rules(rs.config)["hp"][kind])
    var prop := {"id": id, "kind": kind, "cell": cell, "pos": Contents.cell_center(cell), "hp": hp,
        "max_hp": hp, "fuse": -1.0, "chained": false}
    rs.current_room()["destructibles"].append(prop)
    rs.current_room()["blocked"][cell] = true
    return prop


func _test_placement_sweep() -> void:
    var rules: Dictionary = Props.rules(rs.config)
    var explosives_seen: Dictionary = {}
    var rooms := 0
    for depth in range(1, 7):
        for seed_value in range(1, 21):
            var floor_data: Dictionary = Generator.generate(seed_value * 31 + depth,
                RunRules.room_count(depth, rs.config), {"depth": depth})
            for room in floor_data["rooms"]:
                var kind: String = String(room["kind"])
                var links: Dictionary = Generator.links_with_secret(room)
                var contents: Dictionary = Contents.generate(seed_value, int(room["id"]), links, kind,
                    int(rs.config.get("obstacle_count", 40)), rs.config.get("room_obstacle_caps", {}))
                var before: Dictionary = contents["blocked"].duplicate()
                var props: Array = Props.place(seed_value, int(room["id"]), kind, contents["blocked"], links, rules)
                var again: Array = Props.place(seed_value, int(room["id"]), kind, before.duplicate(), links, rules)
                check(props == again, "prop placement is deterministic")
                var spec: Dictionary = rules["kinds"].get(kind, {})
                var counts: Dictionary = {}
                for prop in props:
                    counts[prop["kind"]] = int(counts.get(prop["kind"], 0)) + 1
                    var cell: Vector2i = prop["cell"]
                    check(not before.has(cell) and contents["blocked"].has(cell), "a prop takes a free cell and blocks it")
                    check(not Contents.STAGING.has_point(cell) and not Contents.in_door_lane(cell, 3, 3),
                        "props stay out of the staging area and door lanes")
                for prop_kind in counts:
                    var span: Array = spec.get(prop_kind, [0, 0])
                    check(int(counts[prop_kind]) <= int(span[1]), "%s: at most %d %s" % [kind, int(span[1]), prop_kind])
                if ["normal", "elite", "challenge", "boss"].has(kind):
                    var n: int = int(counts.get("explosive", 0))
                    check(n <= 3, "0-3 explosives per combat room (%d)" % n)
                    explosives_seen[n] = true
                    rooms += 1
                if spec.is_empty():
                    check(props.is_empty(), "%s rooms hold no props" % kind)
                check(Contents.exits_reachable(contents["blocked"], links),
                    "every door stays reachable with every prop standing (%s)" % kind)
    check(rooms > 300 and explosives_seen.has(0) and explosives_seen.has(3),
        "combat rooms see 0 to 3 explosives (%s over %d rooms)" % [explosives_seen.keys(), rooms])


func _test_rewards_pure() -> void:
    var db: Dictionary = ContentDB.default_db()
    var rules: Dictionary = RoomRewards.rules(rs.config)
    var counts: Dictionary = {}
    var samples := 600
    for i in range(samples):
        var reward: Dictionary = RoomRewards.roll(db, rules, "normal", 1000 + i * 17, 1 + i % 6, i % 14, 12)
        counts[reward["reward"]] = int(counts.get(reward["reward"], 0)) + 1
        match String(reward["reward"]):
            "credits":
                check(int(reward["credits"]) >= 4, "credits reward pays at least 4")
            "health":
                check(int(reward["health"]) >= 4, "health orb heals at least 4")
            "consumable":
                check(Array(reward["ids"]).size() == 1 and Inventory.kind_of(String(reward["ids"][0])) == "consumable",
                    "consumable reward is one consumable")
            "choice":
                check(Array(reward["ids"]).size() == 2 and reward["ids"][0] != reward["ids"][1],
                    "choice reward offers two different items")
    check(RoomRewards.roll(db, rules, "normal", 77, 2, 5, 12) == RoomRewards.roll(db, rules, "normal", 77, 2, 5, 12),
        "rewards are seeded")
    var choice: float = float(counts.get("choice", 0)) / float(samples)
    var nothing: float = float(counts.get("nothing", 0)) / float(samples)
    var items: float = float(int(counts.get("choice", 0)) + int(counts.get("consumable", 0))) / float(samples)
    check(choice > 0.03 and choice < 0.15, "pick-1-of-2 is occasional (%.2f)" % choice)
    check(nothing > 0.2 and nothing < 0.4, "about a third of rooms give nothing extra (%.2f)" % nothing)
    check(items < 0.35, "items from at most about a third of normal rooms (%.2f)" % items)
    var elite: Dictionary = RoomRewards.roll(db, rules, "elite", 5, 2, 3, 12)
    check(String(elite["reward"]) != "nothing", "elite rooms always reward")
    check(String(RoomRewards.roll(db, rules, "trap", 5, 2, 3, 12)["reward"]) == "nothing",
        "kinds without weights roll nothing")


func _test_gauntlet_sweep() -> void:
    var rules: Dictionary = Gauntlet.rules(rs.config)
    var built := 0
    for seed_value in range(1, 41):
        for links in [{"N": 1}, {"E": 1}, {"S": 1, "W": 2}, {"W": 1, "E": 2}]:
            var contents: Dictionary = Contents.generate(seed_value, 3, links, "trap", 40,
                rs.config.get("room_obstacle_caps", {}), rs.config.get("hazards", {}).get("trap_plates", {}))
            var gauntlet: Dictionary = Gauntlet.build(contents, seed_value, 3, links, 3, rules)
            built += 1
            var chest: Dictionary = {}
            for feature in contents["interactables"]:
                if String(feature["kind"]) == "chest":
                    chest = feature
            check(not chest.is_empty() and String(chest["table"]) == "trap_room", "the gauntlet ends in a trap_room chest")
            var cell: Vector2i = chest["cell"]
            var distance: Dictionary = Gauntlet.door_distances(contents["blocked"], links)
            var reach := 999
            for step in Contents.DIRECTIONS:
                if distance.has(cell + step):
                    reach = mini(reach, int(distance[cell + step]))
            check(reach < 999, "the chest is reachable (seed %d %s)" % [seed_value, links.keys()])
            check(reach >= 10, "the chest is far from every door (%d steps)" % reach)
            check(Contents.exits_reachable(contents["blocked"], links), "doors stay reachable around the chest")
            var lines := 0
            var rollers := 0
            var plates := 0
            for device in gauntlet["devices"]:
                match String(device["kind"]):
                    "spike_line":
                        lines += 1
                    "roller":
                        rollers += 1
                        check(Contents.can_occupy(device["pos"], float(device["radius"]), contents["blocked"]),
                            "a roller starts in free space")
                    "timed_plate":
                        plates += 1
                for c in device.get("cells", []):
                    check(Contents.is_walkable(c, contents["blocked"]), "trap cells stay walkable")
            check(lines >= 1 and lines <= 3 and rollers <= 2 and plates <= 5,
                "device counts in range (%d lines, %d rollers, %d plates)" % [lines, rollers, plates])
    check(built == 160, "160 gauntlets built")
    # Cycle: idle -> warn -> active.
    var device := {"period": 2.0, "phase": 0.0, "warn": 0.6, "active": 0.4}
    check(Gauntlet.cycle_state(device, 0.5) == "idle" and Gauntlet.cycle_state(device, 1.2) == "warn"
        and Gauntlet.cycle_state(device, 1.7) == "active" and Gauntlet.cycle_state(device, 2.1) == "idle",
        "spike cycle: idle, warn, active")
    check(Gauntlet.cycle_index(device, 1.7) == 0 and Gauntlet.cycle_index(device, 2.1) == 1, "cycle index")


func _test_secret_sweep() -> void:
    var floors := 0
    for depth in range(1, 7):
        for seed_value in range(1, 31):
            var floor_data: Dictionary = Generator.generate(seed_value * 13 + depth,
                RunRules.room_count(depth, rs.config), {"depth": depth})
            var secrets: Array = floor_data["specials"].get("secret", [])
            floors += 1
            check(secrets.size() == 1, "one secret room per floor")
            for secret_id in secrets:
                var secret: Dictionary = floor_data["rooms"][int(secret_id)]
                var host_id: int = int(secret["secret_host"])
                var host: Dictionary = floor_data["rooms"][host_id]
                check(Generator.has_hidden_secret(host), "the host hides its secret before the reveal")
                var direction: String = String(host["secret"]["direction"])
                var host_contents: Dictionary = Contents.generate(seed_value, host_id,
                    Generator.links_with_secret(host), String(host["kind"]))
                # Once revealed, the secret door is reachable in the host.
                var revealed: Dictionary = host["neighbors"].duplicate()
                revealed[direction] = int(secret_id)
                check(Contents.exits_reachable(host_contents["blocked"], revealed),
                    "the secret door is reachable in the host once revealed")
                var inside: Dictionary = Contents.generate(seed_value, int(secret_id), secret["neighbors"], "secret")
                check(Contents.exits_reachable(inside["blocked"], secret["neighbors"]), "the secret room's door is reachable")
                var chest: Dictionary = {}
                for feature in inside["interactables"]:
                    if String(feature["kind"]) == "chest":
                        chest = feature
                check(not chest.is_empty() and String(chest["table"]) == "secret_room", "the secret room holds a chest")
                if not chest.is_empty():
                    var free := false
                    for step in Contents.DIRECTIONS:
                        var next: Vector2i = Vector2i(chest["cell"]) + step
                        if Contents.is_walkable(next, inside["blocked"]) \
                                and not Contents.find_path(inside["blocked"], Layout.CENTER_CELL, next).is_empty():
                            free = true
                    check(free, "the secret chest is reachable")
    check(floors == 180, "secret sweep over 180 floors")


func _test_crates() -> void:
    _quiet_room()
    var crate: Dictionary = _prop("crate", Vector2i(24, 9), "t_crate")
    game.player.world_position = Contents.cell_center(Vector2i(17, 9))
    game.player.aim_direction = Vector2.RIGHT
    game.combat.player_fire()
    for _i in range(60):
        game.combat.update_projectiles(FRAME)
    check(int(crate["hp"]) <= 0 and not rs.current_room()["blocked"].has(Vector2i(24, 9)),
        "a shot breaks a crate and frees its cell")
    check(rs.current_room()["destructibles"].is_empty() and seen["prop_broken"] == [["crate", "player"]],
        "prop_broken(crate, player)")
    var barrel: Dictionary = _prop("barrel", Vector2i(19, 9), "t_barrel")
    game.player.world_position = Contents.cell_center(Vector2i(17, 9))
    game.combat.player_melee()
    check(int(barrel["hp"]) == 1 and rs.current_room()["blocked"].has(Vector2i(19, 9)), "a barrel takes two hits")
    game.combat.player_melee()
    check(int(barrel["hp"]) <= 0 and not rs.current_room()["blocked"].has(Vector2i(19, 9)), "the second swing breaks it")
    # Drops: seeded, about the configured rates.
    var rules: Dictionary = Props.rules(rs.config)
    var credits := 0
    var health := 0
    for i in range(400):
        var drop: Dictionary = Props.drop_for({"id": "prop_%d_%d" % [i % 20, i], "kind": "crate"}, rules, 99, i % 20)
        credits += 1 if int(drop["credits"]) > 0 else 0
        health += 1 if int(drop["health"]) > 0 else 0
    check(credits > 80 and credits < 160 and health > 25 and health < 75,
        "crate drops: about 30 %% credits, 12 %% health (%d / %d of 400)" % [credits, health])
    check(Props.drop_for({"id": "x", "kind": "explosive"}, rules, 1, 1) == {"credits": 0, "health": 0},
        "explosives drop nothing")
    # Contact pickups: credits and health orbs.
    game.items.update(FRAME)
    Pickups.current().clear()
    var before: int = Inventory.credits()
    Pickups.spawn(Pickups.CREDITS, Vector2(100, 100), rs.current_room_id, {"count": 7})
    Pickups.spawn(Pickups.HEALTH_ORB, Vector2(140, 100), rs.current_room_id, {"amount": 5})
    rs.hp = rs.max_hp - 6
    var expected: int = rs.max_hp - 1
    game.player.world_position = Vector2(100, 100)
    game.items.update(FRAME)
    game.player.world_position = Vector2(140, 100)
    game.items.update(FRAME)
    check(Inventory.credits() == before + 7 and rs.hp == expected and Pickups.current().is_empty(),
        "credits and health orbs are taken on contact")


func _test_explosives() -> void:
    _quiet_room()
    var Enemies = load("res://scripts/enemy_system.gd")
    var first: Dictionary = _prop("explosive", Vector2i(10, 9), "t_x1")
    var second: Dictionary = _prop("explosive", Vector2i(12, 9), "t_x2")
    var far: Dictionary = _prop("explosive", Vector2i(26, 9), "t_x3")
    var crate: Dictionary = _prop("crate", Vector2i(10, 11), "t_c1")
    var foe: Dictionary = Enemies.make_instance(game.catalogue, "rat_scavenger", Contents.cell_center(Vector2i(11, 7)), 1)
    foe["dormant"] = 999.0
    foe["hp"] = 10
    rs.current_room()["enemies"] = [foe]
    game.player.world_position = Contents.cell_center(Vector2i(12, 11))
    game.player.invulnerability = 0.0
    game.player.dodge_iframes = 0.0
    var hp_before: int = rs.hp
    var player_before: Vector2 = game.player.world_position
    game.props.damage_prop(first, 1, "player")
    check(Props.is_lit(first) and is_equal_approx(float(first["fuse"]), 0.5), "a hit lights a 0.5 s fuse")
    check(rs.current_room()["blocked"].has(Vector2i(10, 9)), "a lit barrel still blocks")
    for _i in range(28):
        game.props.update(FRAME)
    check(int(first["hp"]) > 0 and seen["prop_exploded"].is_empty(), "nothing blows before the fuse ends")
    for _i in range(4):
        game.props.update(FRAME)
    check(int(first["hp"]) <= 0 and seen["prop_exploded"] == [false], "the barrel blows after ~0.5 s")
    check(not rs.current_room()["blocked"].has(Vector2i(10, 9)), "its cell is free")
    check(Props.is_lit(second) and float(second["fuse"]) <= float(Props.rules(rs.config)["chain_fuse"]) + 0.001,
        "the blast lights the barrel next to it (chain)")
    check(not Props.is_lit(far), "a barrel out of reach stays put")
    check(int(crate["hp"]) <= 0, "the blast breaks a crate in reach")
    check(rs.hp < hp_before, "the blast hurts the crawler (%d -> %d)" % [hp_before, rs.hp])
    check(game.player.world_position.distance_to(player_before) > 4.0, "and knocks the crawler back")
    check(int(foe["hp"]) <= 0, "the blast kills a rat in reach")
    for _i in range(20):
        game.props.update(FRAME)
    check(seen["prop_exploded"] == [false, true], "the chained barrel blows next: %s" % [seen["prop_exploded"]])
    var env := false
    for flavour in seen["killed_by"]:
        if bool(flavour["environment_kill"]) and String(flavour["source"]) == "env:explosive":
            env = true
    check(env, "the kill is an environment kill (enemy_killed_by): %s" % [seen["killed_by"]])
    # A crawler kill is not an environment kill.
    _clear_seen()
    var rat: Dictionary = Enemies.make_instance(game.catalogue, "rat_scavenger", Vector2(300, 100), 1)
    rs.current_room()["enemies"] = [rat]
    game.combat.apply_damage(rat, 999, {"source": "player", "slot": "melee"})
    check(seen["killed_by"].size() == 1 and not bool(seen["killed_by"][0]["environment_kill"])
        and String(seen["killed_by"][0]["slot"]) == "melee", "a crawler kill: environment_kill false")
    # Enemy shots break crates too; enemies' own explosions are not "env".
    check(game.combat.is_environment_source("trap:roller") and game.combat.is_environment_source("hazard:spike_plate")
        and not game.combat.is_environment_source("rat_scavenger"), "environment sources")


func _test_secret_live() -> void:
    game.start_run(SEED)
    var secret_id: int = int(rs.floor["specials"]["secret"][0])
    var secret: Dictionary = rs.floor["rooms"][secret_id]
    var host_id: int = int(secret["secret_host"])
    var host: Dictionary = rs.floor["rooms"][host_id]
    var direction: String = String(host["secret"]["direction"])
    var room: Dictionary = _enter(host_id)
    for foe in room["enemies"]:
        foe["hp"] = 0
    room["enemies"] = []
    room["waves"] = []
    _clear_seen()
    check(room.has("secret_wall") and not host["neighbors"].has(direction), "the host has a cracked wall, no door yet")
    var door: Vector2 = Layout.DOOR_CENTERS[direction]
    game._enter_neighbor(direction)
    check(rs.current_room_id == host_id, "no way through before the reveal")
    var inward: Vector2 = (Layout.MID - door).normalized()
    game.player.world_position = door + inward * 60.0
    game.player.aim_direction = -inward
    var shots := 0
    while not bool(room["secret_wall"]["revealed"]) and shots < 10:
        shots += 1
        game.combat.player_fire()
        for _i in range(40):
            game.combat.update_projectiles(FRAME)
            game.props.update(FRAME)
    check(shots == 3 and bool(room["secret_wall"]["revealed"]), "three shots open the wall (%d)" % shots)
    check(int(host["neighbors"].get(direction, -1)) == secret_id and seen["secret_revealed"] == [[host_id, secret_id]],
        "the wall becomes a door to the secret room")
    var clock_before: float = rs.clock
    game.player.world_position = door + inward * 20.0
    game._enter_neighbor(direction)
    check(rs.current_room_id == secret_id and rs.clock == clock_before, "the secret room costs no time")
    var state: Dictionary = rs.current_room()
    var chest: Dictionary = {}
    for feature in state["interactables"]:
        if String(feature["kind"]) == "chest":
            chest = feature
    check(not chest.is_empty() and Waves.hostiles_remaining(state) == false, "a quiet secret room with a chest")
    var credits: int = Inventory.credits()
    game.player.world_position = Vector2(chest["pos"]) + Vector2(0, 16)
    game.services.open_chest(chest)
    var spilled := 0
    for entry in Pickups.current():
        if String(entry["id"]) == Pickups.CREDITS:
            spilled = int(entry["count"])
    check(Array(chest["loot"]).size() == 1 and spilled >= 10, "the secret chest: one uncommon+ item and %d credits" % spilled)
    for id in chest["loot"]:
        check(String(ContentDB.record(id).get("rarity", "")) != "common", "secret loot is never common")
    # A blast next to a cracked wall opens it at once.
    game.start_run(SEED)
    room = _enter(host_id)
    room["enemies"] = []
    room["waves"] = []
    var cell: Vector2i = Contents.cell_of(door + inward * 30.0)
    room["blocked"].erase(cell)
    var barrel: Dictionary = _prop("explosive", cell, "t_wall_x")
    game.player.world_position = Layout.MID
    game.props.damage_prop(barrel, 1, "player")
    for _i in range(40):
        game.props.update(FRAME)
    check(bool(room["secret_wall"]["revealed"]), "an explosion opens the cracked wall")


func _test_gauntlet_live() -> void:
    game.start_run(SEED)
    _clear_seen()
    var trap_id := -1
    for depth in range(1, 4):
        if trap_id >= 0:
            break
        game._start_floor(depth)
        for room in rs.floor["rooms"]:
            if String(room["kind"]) == "trap":
                trap_id = int(room["id"])
    check(trap_id >= 0, "a trap room by floor 3")
    if trap_id < 0:
        return
    var room: Dictionary = _enter(trap_id)
    check(Array(room["enemies"]).is_empty() and Array(room["waves"]).is_empty(), "trap rooms hold no enemies")
    var gauntlet: Dictionary = room["gauntlet"]
    var line: Dictionary = {}
    var roller: Dictionary = {}
    for device in gauntlet["devices"]:
        if String(device["kind"]) == "spike_line" and line.is_empty():
            line = device
        if String(device["kind"]) == "roller" and roller.is_empty():
            roller = device
    check(not line.is_empty(), "the gauntlet has a spike line")
    var cell: Vector2i = line["cells"][int(line["cells"].size() / 2)]
    game.player.world_position = Contents.cell_center(cell)
    game.player.invulnerability = 0.0
    var hp: int = rs.hp
    var hits := 0
    var last: int = rs.hp
    for _i in range(int(float(line["period"]) * 2.0 / FRAME) + 2):
        game.services.update(FRAME)
        game.player.invulnerability = 0.0
        game.player.world_position = Contents.cell_center(cell)
        if rs.hp < last:
            hits += 1
            last = rs.hp
    check(hits == 2, "standing on a spike line: one hit per cycle (%d in two cycles)" % hits)
    check(rs.hp == hp - 2 * int(line["damage"]), "spike damage %d per strike" % int(line["damage"]))
    if not roller.is_empty():
        var start: Vector2 = roller["pos"]
        game.services.update(FRAME)
        check(Vector2(roller["pos"]) != start, "rolling debris moves")
        game.player.world_position = Vector2(roller["pos"]) + Vector2(roller["velocity"]).normalized() * 6.0
        game.player.invulnerability = 0.0
        var before: int = rs.hp
        var at: Vector2 = game.player.world_position
        game.services.update(FRAME)
        check(rs.hp < before and game.player.world_position != at, "the debris hits and shoves the crawler")


func _test_challenge() -> void:
    game.start_run(SEED)
    _clear_seen()
    var challenge_id: int = int(rs.floor["specials"]["challenge"][0])
    var room: Dictionary = _enter(challenge_id, Layout.MID + Vector2(0, 40))
    var altar: Dictionary = {}
    for feature in room["interactables"]:
        if String(feature["kind"]) == "altar":
            altar = feature
    check(not altar.is_empty() and not Waves.armed(room), "an unarmed challenge room with an altar")
    for _i in range(60):
        game.door_lock.update(FRAME)
    check(not game.door_lock.is_locked(), "doors stay open until the altar is used")
    game.player.world_position = Vector2(altar["pos"]) + Vector2(0, 18)
    check(game.services.try_interact() and bool(altar["used"]) and Waves.armed(room), "the altar arms the room")
    check(seen["challenge_started"] == [challenge_id], "challenge_started fires")
    for _i in range(40):
        game.door_lock.update(FRAME)
    check(game.door_lock.is_locked(), "the doors seal")
    var guard := 0
    while Waves.hostiles_remaining(room) and guard < 3000:
        guard += 1
        game.waves.land_all_now()
        for foe in room["enemies"].duplicate():
            if int(foe["hp"]) > 0:
                game.combat.apply_damage(foe, int(foe["hp"]) + 10, {"source": "player"})
        game.waves.update(FRAME)
    check(seen["room_cleared"] == [challenge_id] and int(room["wave"]) == 3, "three waves, then cleared")
    var chest: Dictionary = {}
    for feature in room["interactables"]:
        if String(feature["kind"]) == "chest":
            chest = feature
    check(not chest.is_empty() and String(chest["table"]) == "challenge_room", "a challenge_room chest appears")
    if not chest.is_empty():
        game.services.open_chest(chest)
        check(Array(chest["loot"]).size() == 2, "the challenge chest holds two rewards")
        for id in chest["loot"]:
            check(String(ContentDB.record(id).get("rarity", "")) != "common", "challenge loot is never common: " + String(id))


func _test_room_reward_live() -> void:
    game.start_run(SEED)
    _clear_seen()
    # Find a normal room whose clear reward is a pick-1-of-2 (any floor).
    var db: Dictionary = ContentDB.default_db()
    var rules: Dictionary = RoomRewards.rules(rs.config)
    var target := -1
    for depth in range(1, 7):
        game._start_floor(depth)
        for room in rs.floor["rooms"]:
            if String(room["kind"]) == "normal" and String(RoomRewards.roll(db, rules, "normal", rs.floor_seed(),
                    depth, int(room["id"]), rs.max_hp)["reward"]) == "choice":
                target = int(room["id"])
                break
        if target >= 0:
            break
    check(target >= 0, "some normal room rewards a pick-1-of-2")
    if target < 0:
        return
    var room: Dictionary = _enter(target)
    room["waves"] = []
    for foe in room["enemies"].duplicate():
        game.combat.apply_damage(foe, int(foe["hp"]) + 10, {"source": "player"})
    check(seen["room_reward"] == [[target, "choice"]], "room_reward(choice) on clear: %s" % [seen["room_reward"]])
    var offers: Array = []
    for entry in Pickups.current():
        if String(entry.get("choice_group", "")) != "":
            offers.append(entry)
    check(offers.size() == 2, "two offers lie on the floor")
    if offers.size() != 2:
        return
    # Touching an offer does not take it; interact does, and the other vanishes.
    game.player.world_position = offers[0]["pos"]
    game.items.update(FRAME)
    check(Pickups.current().size() >= 2, "offers are not taken on contact")
    var id: String = String(offers[0]["id"])
    game.items.refresh_prompt()
    check(game.items.prompt.contains("pick 1 of 2"), "the prompt says pick 1 of 2: " + game.items.prompt)
    check(game.items.try_interact(), "interact takes the offer")
    var owned: bool = Inventory.passive_count(id) > 0 or rs.inventory["melee"] == id \
        or rs.inventory["ranged"] == id or rs.inventory["active"] == id
    var left := 0
    for entry in Pickups.current():
        if String(entry.get("choice_group", "")) != "":
            left += 1
    check(owned and left == 0, "the offer is taken and the other one vanishes (%s, %d left)" % [id, left])
