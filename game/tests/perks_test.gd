extends SceneTree
## Gameplay rework PR 6 (build overhaul): perks, synergies, level-up cards,
## rarity tables, the consumable slot, the two ability slots and the trimmed
## input map.
## - Every lootable passive has a probe in PROBES (the table must cover them
##   all) that gives the crawler that perk alone in a clean arena, does the
##   thing it reacts to and checks the visible result.
## - Stacking: two copies where stack_max allows (thorns, bounces, pierce,
##   orbitals, streak heal).
## - Synergies: activation / deactivation events and banners, distinct-perk
##   rule, synergy effects live in the loadout.
## - Level-up: auto stats, pending picks, offers seeded by (seed, level,
##   reroll) and independent of RunState.rng, tag / synergy weighting,
##   reroll cost and limit, applying perk / stat / skill cards.
## - Rarity tables: sponsored perks only from sponsor tables, boss and
##   challenge tables lean rare.
## - Consumable slot (one stack, swap on pickup) and ability slots (skills
##   and the active item, exactly two).
## - Input: the controls screen lists only existing actions; old saves migrate.
## Run: godot --headless --path game --script res://tests/perks_test.gd
const Inventory = preload("res://scripts/inventory.gd")
const Loadout = preload("res://scripts/loadout.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const LootRules = preload("res://scripts/content/loot_rules.gd")
const Synergies = preload("res://scripts/content/synergies.gd")
const PerkOffers = preload("res://scripts/content/perk_offers.gd")
const SkillSystem = preload("res://scripts/skill_system.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Props = preload("res://scripts/props.gd")
const Contents = preload("res://scripts/room_contents.gd")
const SponsorDrops = preload("res://scripts/show/sponsor_drops.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
var failures := 0
var checks := 0
var game
var rs: Node
var events: Node
var Enemies
var Combat
var Announcer
var ItemCard
var activated: Array = []
var deactivated: Array = []

## Probe per lootable passive: id -> method name. Every lootable passive in
## items.json must be listed (checked in _test_probe_table).
const PROBES := {
    "itm_hazard_vest": "_probe_thorns", "itm_knockoff_sneakers": "_probe_sneakers",
    "itm_serrated_lanyard": "_probe_lanyard", "itm_lighter_bandolier": "_probe_bandolier",
    "itm_ricochet_wax": "_probe_ricochet", "itm_spite_battery": "_probe_spite",
    "itm_vampire_straw": "_probe_streak_heal", "itm_last_gasp_adrenaline": "_probe_last_gasp",
    "itm_sponsor_stopwatch": "_probe_stopwatch", "itm_golden_trophy": "_probe_trophy",
    "itm_drill_bit_tips": "_probe_pierce", "itm_shrapnel_coupons": "_probe_shards",
    "itm_volatile_name_tags": "_probe_kill_blast", "itm_hot_soles": "_probe_fire_trail",
    "itm_cardboard_cutout": "_probe_decoy", "itm_return_policy": "_probe_reflect",
    "itm_ceiling_fan_blades": "_probe_orbitals", "itm_static_buildup": "_probe_chain",
    "itm_heat_seeking_glue": "_probe_homing", "itm_snowball_rounds": "_probe_growth",
    "itm_bowling_ball_rounds": "_probe_bowling", "itm_sewing_needle_rounds": "_probe_needle",
    "itm_commercial_break_shield": "_probe_calm_shield", "itm_shop_vac": "_probe_magnet",
    "itm_hype_glasses": "_probe_crit_per_tier", "itm_syndication_deal": "_probe_ratings_floor",
    "itm_sponsor_hotline": "_probe_drop_rate", "itm_live_studio_audience": "_probe_combo_blast",
    "itm_overtime_clause": "_probe_crit_time", "itm_hazmat_permit": "_probe_hazmat",
    "itm_crowd_pleaser_trigger": "_probe_combo_rate", "itm_closing_argument": "_probe_closer",
    "itm_shoulder_pads": "_probe_dash", "itm_party_favors": "_probe_melee_blast",
    "itm_tip_jar": "_probe_tip_jar", "itm_coupon_book": "_probe_coupon",
    "itm_second_opinion": "_probe_crit_stun", "itm_rabbit_reflexes": "_probe_dodge_reload",
}


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error("FAIL PERKS: " + detail)


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    Enemies = load("res://scripts/enemy_system.gd")
    Combat = load("res://scripts/combat.gd")
    Announcer = load("res://scripts/ui/announcer.gd")
    ItemCard = load("res://scripts/ui/item_card.gd")
    events.synergy_activated.connect(func(id): activated.append(id))
    events.synergy_deactivated.connect(func(id): deactivated.append(id))
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    game.start_run(SEED)
    _test_probe_table()
    for id in PROBES.keys():
        _arena()
        call(String(PROBES[id]))
    _test_stacking()
    _test_synergies()
    _test_level_up()
    _test_offers()
    _test_rarity_tables()
    _test_consumable_slot()
    _test_ability_slots()
    _test_input()
    _test_layout()
    game.queue_free()
    if failures == 0:
        print("PASS (%d checks): every perk fires, stacking, synergies, level-up cards, offers and rerolls, rarity tables, consumable slot, ability slots, input trim and migration, card and toast layout" % checks)
    quit(1 if failures > 0 else 0)


# --- Helpers ----------------------------------------------------------------------

## A clean, obstacle-free current room; no perks, statuses or cooldowns.
func _arena(at: Vector2 = Vector2(100, 192)) -> void:
    if rs.outcome != "running" or rs.hp <= 0:
        game.start_run(SEED)
    var room: Dictionary = rs.current_room()
    room["blocked"] = {}
    room["enemies"] = []
    room["waves"] = []
    room["incoming"] = []
    room["destructibles"] = []
    room["pickups"] = []
    game.combat.clear_projectiles()
    game.combat.clear_hazards()
    game.combat.orbitals = []
    game.player.world_position = at
    game.player.aim_direction = Vector2.RIGHT
    game.player.invulnerability = 0.0
    game.player.dodge_iframes = 0.0
    game.player.dodge_time = 0.0
    game.player.fire_cooldown = 0.0
    game.player.melee_cooldown = 0.0
    game.player.dodge_cooldown = 0.0
    rs.statuses = {}
    rs.inventory["passives"] = []
    rs.inventory["effect_cooldowns"] = {}
    rs.inventory["active"] = ""
    rs.inventory["active_state"] = {}
    rs.build = {"kill_streak": 0, "streak_timer": 0.0, "calm": 0.0, "shots": 0, "synergies": []}
    rs.show = {}
    game.show_director.state()
    _sync()
    rs.hp = maxi(1, rs.max_hp - 6)


func _sync() -> void:
    events.inventory_changed.emit()
    game.items.recompute()


## Gives the crawler exactly these perks (ids or [id, count]).
func _give(list: Array) -> void:
    var passives: Array = []
    for entry in list:
        if entry is Array:
            passives.append({"id": String(entry[0]), "count": int(entry[1])})
        else:
            passives.append({"id": String(entry), "count": 1})
    rs.inventory["passives"] = passives
    _sync()


func _foe(at: Vector2, hp: int = 500, id: String = "") -> Dictionary:
    var foe: Dictionary = Enemies.make_instance(game.catalogue, "rat_scavenger", at, 1, "",
        id if id != "" else "p_%d_%d" % [int(at.x), int(at.y)])
    foe["xp"] = 0
    foe["hp"] = hp
    foe["max_hp"] = hp
    foe["dormant"] = 999.0
    rs.current_room()["enemies"].append(foe)
    return foe


func _stat(name: String) -> float:
    return float(Loadout.player_stats().get(name, 0.0))


func _kill(foe: Dictionary, slot: String = "melee") -> void:
    game.combat.apply_damage(foe, 9999, {"source": "player", "slot": slot,
        "weapon_id": Inventory.weapon_id(slot)})


func _crit(foe: Dictionary, amount: int = 1) -> void:
    game.combat.apply_damage(foe, amount, {"source": "player", "slot": "ranged",
        "weapon_id": Inventory.weapon_id("ranged"), "critical": true})


func _hit(foe: Dictionary, slot: String, amount: int = 1) -> void:
    game.combat.apply_damage(foe, amount, {"source": "player", "slot": slot,
        "weapon_id": Inventory.weapon_id(slot)})


func _strike_player(attacker: Dictionary, amount: int = 1) -> void:
    game.player.invulnerability = 0.0
    game.player.dodge_iframes = 0.0
    game.combat.apply_damage(game.player, amount, {"source": "rat_scavenger", "attacker": attacker,
        "damage_kind": "strike"})


func _shots() -> Array:
    return game.combat.projectiles.filter(func(p): return String(p["owner"]) == "player")


# --- Probe table ------------------------------------------------------------------

func _test_probe_table() -> void:
    var lootable: Array = []
    for record in ContentDB.default_db()["items"]:
        if String(record["kind"]) == "passive" and not Array(record.get("tags", [])).has("no_loot"):
            lootable.append(String(record["id"]))
            check(PROBES.has(String(record["id"])), "perk %s has a probe" % record["id"])
    check(lootable.size() >= 30, "at least 30 lootable perks (%d)" % lootable.size())
    for id in PROBES.keys():
        check(lootable.has(id), "probe %s is a lootable perk" % id)
    var flat := 0
    for id in lootable:
        var only_flat := true
        for effect_id in ContentDB.item(id).get("effects", []):
            var effect: Dictionary = ContentDB.effect(String(effect_id))
            if String(effect["trigger"]) != "passive" or not ["damage_bonus", "max_hp", "ac",
                    "attack_bonus"].has(String(effect.get("stat", ""))):
                only_flat = false
        if only_flat:
            flat += 1
    check(flat == 0, "no lootable perk is only a flat +damage / +HP / +AC bonus (%d)" % flat)


# --- Probes -------------------------------------------------------------------------

func _probe_thorns() -> void:
    var foe: Dictionary = _foe(Vector2(112, 192))
    _give(["itm_hazard_vest"])
    check(rs.ac == 12 + 1 or rs.ac >= 13, "hazard vest +1 AC (AC %d)" % rs.ac)
    _strike_player(foe)
    check(int(foe["hp"]) == 497, "thorns: a strike on you deals 3 back (%d)" % foe["hp"])
    game.player.invulnerability = 0.0
    game.combat.apply_damage(game.player, 1, {"source": "rat_scavenger", "attacker": foe,
        "damage_kind": "projectile"})
    check(int(foe["hp"]) == 497, "thorns ignore bullets")


func _probe_sneakers() -> void:
    var base: float = float(rs.config.get("player_speed", 105.0))
    _give(["itm_knockoff_sneakers"])
    check(is_equal_approx(game.items.move_speed(), base * 1.12), "sneakers: +12% speed")
    game.combat.on_player_dodged(Vector2.RIGHT)
    check(rs.statuses.has("hasted"), "sneakers: a dodge hastes you")


func _probe_lanyard() -> void:
    var foe: Dictionary = _foe(Vector2(120, 192))
    _give(["itm_serrated_lanyard"])
    for _i in range(30):
        _hit(foe, "melee")
    check(StatusSystem.statuses_of(foe).has("bleeding"), "lanyard: melee hits make bleeding")


func _probe_bandolier() -> void:
    var foe: Dictionary = _foe(Vector2(120, 192))
    _give(["itm_lighter_bandolier"])
    for _i in range(40):
        _hit(foe, "ranged")
    check(StatusSystem.statuses_of(foe).has("burning"), "bandolier: shots ignite")


func _probe_ricochet() -> void:
    _give(["itm_ricochet_wax"])
    check(int(Loadout.attack_profile("ranged").get("bounces", 0)) == 1, "ricochet wax: 1 bounce")
    var shot: Dictionary = _shot_at_wall()
    check(shot.get("bounced", false), "ricochet wax: the shot bounces off the wall and flies on")


## Fires one crawler shot east at the room's east wall; true in "bounced"
## when it survived the contact with its x velocity flipped.
func _shot_at_wall() -> Dictionary:
    game.player.world_position = Vector2(520, 144)
    game.player.aim_direction = Vector2.RIGHT
    game.combat.player_fire()
    var shots: Array = _shots()
    if shots.is_empty():
        return {}
    var shot: Dictionary = shots[0]
    for _i in range(30):
        game.combat.update_projectiles(FRAME)
    var alive: bool = game.combat.projectiles.has(shot)
    return {"bounced": alive and Vector2(shot["velocity"]).x < 0.0, "shot": shot}


func _probe_spite() -> void:
    var near: Dictionary = _foe(Vector2(130, 192))
    _give(["itm_spite_battery"])
    game.combat.apply_damage(game.player, 1, {"source": "rat_scavenger"})
    check(int(near["hp"]) == 497, "spite battery: getting hit zaps enemies within 48 px")


func _probe_streak_heal() -> void:
    _give(["itm_vampire_straw"])
    var heals: Array = []
    for i in range(4):
        rs.hp = 3
        var hp_before: int = rs.hp
        _kill(_foe(Vector2(130 + 10 * i, 192), 1))
        heals.append(rs.hp - hp_before)
    check(heals == [0, 0, 1, 1], "vampire straw: +1 HP from the 3rd kill of a streak (%s)" % [heals])
    _strike_player(_foe(Vector2(300, 100)))
    check(int(rs.build["kill_streak"]) == 0, "taking damage ends the streak")


func _probe_last_gasp() -> void:
    _give(["itm_last_gasp_adrenaline"])
    var calm: float = game.items.cooldown("melee")
    rs.hp = 2
    events.player_damaged.emit(0, "test")
    game.items.recompute()
    check(game.items.cooldown("melee") < calm, "last gasp: faster swings below 35% HP")


func _probe_stopwatch() -> void:
    _give(["itm_sponsor_stopwatch"])
    var before: float = rs.clock
    for _i in range(30):
        rs.inventory["effect_cooldowns"] = {}
        load("res://scripts/effect_runner.gd").fire(game.combat, "on_room_clear")
    check(rs.clock > before, "stopwatch: room clears sometimes add time")


func _probe_trophy() -> void:
    _give(["itm_golden_trophy"])
    check(int(Loadout.attack_profile("melee")["damage_bonus"]) >= 1, "trophy: +1 damage")
    load("res://scripts/effect_runner.gd").fire(game.combat, "on_room_enter")
    check(rs.statuses.has("shielded"), "trophy: a shield on room entry")


func _probe_pierce() -> void:
    _give(["itm_drill_bit_tips"])
    check(int(Loadout.attack_profile("ranged")["pierce"]) == 1, "drill bits: +1 pierce")


func _probe_shards() -> void:
    _give(["itm_shrapnel_coupons"])
    _kill(_foe(Vector2(160, 192), 1))
    var shards: Array = game.combat.projectiles.filter(func(p): return bool(p.get("shard", false)))
    check(shards.size() == 3, "shrapnel coupons: a kill throws 3 shards (%d)" % shards.size())
    check(shards.all(func(p): return not bool(p.get("triggers", true))), "shards never chain item triggers")


func _probe_kill_blast() -> void:
    _give(["itm_volatile_name_tags"])
    var near: Dictionary = _foe(Vector2(175, 192))
    _kill(_foe(Vector2(160, 192), 1))
    check(int(near["hp"]) == 497, "name tags: a kill blasts 3 around the body (%d)" % near["hp"])
    check(game.combat.perk_fx.any(func(e): return String(e["kind"]) == "blast"), "the blast is drawn")


func _probe_fire_trail() -> void:
    _give(["itm_hot_soles"])
    game.combat.on_player_dodged(Vector2.RIGHT)
    var fire: Array = game.combat.hazards.filter(func(h): return String(h.get("source", "")).begins_with("effect:"))
    check(fire.size() == 3, "hot soles: a dodge leaves 3 fire patches (%d)" % fire.size())
    check(fire.all(func(h): return not bool(h.get("hits_player", true))), "your own fire never burns you")
    var foe: Dictionary = _foe(Vector2(fire[0]["pos"]) if not fire.is_empty() else Vector2(100, 192))
    for _i in range(40):
        game.combat.update_hazards(FRAME)
    check(int(foe["hp"]) < 500, "the trail burns enemies standing in it")


func _probe_decoy() -> void:
    _give(["itm_cardboard_cutout"])
    game.combat.on_player_dodged(Vector2.RIGHT)
    check(rs.statuses.has("concealed"), "cardboard cutout: a dodge leaves a decoy (concealed)")


func _probe_reflect() -> void:
    _give(["itm_return_policy"])
    game.combat.projectiles.append({"pos": Vector2(116, 192), "velocity": Vector2(-200, 0), "ttl": 2.0,
        "owner": "enemy", "die": 4, "bonus": 0, "attack_bonus": 3, "source": "rat_scavenger"})
    game.combat.player_melee()
    var bullet: Dictionary = game.combat.projectiles[game.combat.projectiles.size() - 1]
    check(String(bullet["owner"]) == "player" and Vector2(bullet["velocity"]).x > 0.0,
        "return policy: a swing bats the bullet back as yours")


func _probe_orbitals() -> void:
    _give(["itm_ceiling_fan_blades"])
    var foe: Dictionary = _foe(Vector2(122, 192))
    for _i in range(40):
        game.builds.update(FRAME)
    check(game.combat.orbitals.size() == 2, "fan blades: 2 orbitals (%d)" % game.combat.orbitals.size())
    check(int(foe["hp"]) < 500 and (500 - int(foe["hp"])) % 3 == 0, "blades cut for 3 (%d)" % foe["hp"])
    game.combat.projectiles.append({"pos": game.combat.orbitals[0], "velocity": Vector2(10, 0), "ttl": 2.0,
        "owner": "enemy", "die": 4, "bonus": 0, "attack_bonus": 3, "source": "rat_scavenger"})
    game.builds.update(0.0)
    check(game.combat.projectiles.filter(func(p): return String(p["owner"]) == "enemy").is_empty(),
        "blades eat enemy bullets")


func _probe_chain() -> void:
    _give(["itm_static_buildup"])
    var first: Dictionary = _foe(Vector2(150, 192))
    var second: Dictionary = _foe(Vector2(190, 192))
    var third: Dictionary = _foe(Vector2(230, 192))
    _crit(first)
    check(int(second["hp"]) == 497 and int(third["hp"]) == 497, "static buildup: a crit chains 3 to 2 more")
    check(game.combat.perk_fx.any(func(e): return String(e["kind"]) == "bolt"), "the bolt is drawn")


func _probe_homing() -> void:
    _give(["itm_heat_seeking_glue"])
    _foe(Vector2(220, 150))["dormant"] = 0.0
    game.combat.player_fire()
    var shot: Dictionary = _shots()[0]
    for _i in range(24):
        game.combat.update_projectiles(FRAME)
    check(float(shot["homing"]) > 0.0 and Vector2(shot["velocity"]).y < -1.0,
        "glue: after 0.2 s the shot turns toward the enemy")


func _probe_growth() -> void:
    _give(["itm_snowball_rounds"])
    game.combat.player_fire()
    var shot: Dictionary = _shots()[0]
    var small: float = Combat.shot_scale(shot)
    for _i in range(30):
        game.combat.update_projectiles(FRAME)
    check(Combat.shot_scale(shot) > small and Combat.growth_bonus(shot) >= 1,
        "snowball: shots grow and hit harder with distance")


func _probe_bowling() -> void:
    _give(["itm_bowling_ball_rounds"])
    var profile: Dictionary = Loadout.attack_profile("ranged")
    check(is_equal_approx(float(profile["projectile_size"]), 1.8)
        and is_equal_approx(float(profile["projectile_speed"]), 380.0 * 0.7), "bowling: big and slow")


func _probe_needle() -> void:
    _give(["itm_sewing_needle_rounds"])
    var profile: Dictionary = Loadout.attack_profile("ranged")
    check(is_equal_approx(float(profile["projectile_size"]), 0.6)
        and float(profile["projectile_speed"]) > 380.0 and game.items.cooldown("ranged") < 0.2,
        "needle: small, fast, quicker trigger")


func _probe_calm_shield() -> void:
    _give(["itm_commercial_break_shield"])
    rs.build["calm"] = 0.0
    for _i in range(90):
        game.items.update(FRAME)
    check(not rs.statuses.has("shielded"), "no shield during a fight (1.5 s calm)")
    for _i in range(260):
        game.builds.update(FRAME)
        game.items.update(FRAME)
    check(rs.statuses.has("shielded"), "commercial break: 3 s out of combat recharge the shield")


func _probe_magnet() -> void:
    _give(["itm_shop_vac"])
    var coin: Dictionary = Pickups.spawn(Pickups.CREDITS, Vector2(150, 192), rs.current_room_id, {"count": 1})
    var far: float = Vector2(coin["pos"]).distance_to(game.player.world_position)
    game.builds.update(0.1)
    check(Vector2(coin["pos"]).distance_to(game.player.world_position) < far, "shop-vac: loot drifts to you")


func _probe_crit_per_tier() -> void:
    _give(["itm_hype_glasses"])
    var base: int = int(Loadout.attack_profile("ranged")["crit_range"])
    rs.show["tier"] = 2
    game.items.recompute()
    check(int(Loadout.attack_profile("ranged")["crit_range"]) == base + 2, "hype glasses: +1 crit face per tier")


func _probe_ratings_floor() -> void:
    _give(["itm_syndication_deal"])
    _foe(Vector2(400, 100))
    rs.show["rating"] = 0.0
    game.show_director.update(FRAME)
    check(float(rs.show["rating"]) >= 20.0, "syndication: the meter never drops below WATCHABLE")


func _probe_drop_rate() -> void:
    _foe(Vector2(400, 100))
    var room: Dictionary = game.show_director.state()["room"]
    room["drops"] = 2
    room["last_drop"] = -100.0
    check(not game.show_director._try_drop("threshold", 20.0), "two crates per room without the hotline")
    _give(["itm_sponsor_hotline"])
    check(game.show_director._try_drop("threshold", 40.0), "sponsor hotline: a third crate falls")


func _probe_combo_blast() -> void:
    _give(["itm_live_studio_audience"])
    var near: Dictionary = _foe(Vector2(175, 192))
    _kill(_foe(Vector2(160, 192), 1))
    check(int(near["hp"]) == 500, "studio audience: no blast below a 5x combo")
    rs.show["combo"] = 6
    _kill(_foe(Vector2(162, 192), 1))
    check(int(near["hp"]) == 496, "studio audience: at 5x combo kills blast for 4 (%d)" % near["hp"])


func _probe_crit_time() -> void:
    _give(["itm_overtime_clause"])
    # Perk time counts against the floor's earned cap (PR 8); earlier probes
    # may have spent it, so give this one a fresh cap.
    rs.floor_capped_earned = 0.0
    var before: float = rs.clock
    _crit(_foe(Vector2(160, 192)))
    check(rs.clock >= before + 0.99, "overtime clause: a crit adds a second")


func _probe_hazmat() -> void:
    var foe: Dictionary = _foe(Vector2(160, 176))
    var cell := Vector2i(9, 11)
    var hp: int = int(Props.rules(rs.config)["hp"]["explosive"])
    var prop := {"id": "p_barrel", "kind": "explosive", "cell": cell, "pos": Contents.cell_center(cell),
        "hp": hp, "max_hp": hp, "fuse": -1.0, "chained": false}
    rs.current_room()["destructibles"].append(prop)
    game.player.world_position = Contents.cell_center(cell) + Vector2(-14, 0)
    _give(["itm_hazmat_permit"])
    var base: int = int(Props.blast_damage(Props.rules(rs.config), rs.depth)["enemy"])
    var hp_before: int = rs.hp
    game.props.explode(prop)
    check(500 - int(foe["hp"]) == base * 2, "hazmat: barrels hit enemies twice as hard (%d)" % (500 - int(foe["hp"])))
    check(rs.hp == hp_before, "hazmat: your own barrels never hurt you")


func _probe_combo_rate() -> void:
    _give(["itm_crowd_pleaser_trigger"])
    var calm: float = game.items.cooldown("ranged")
    rs.show["combo"] = 5
    events.combo_changed.emit(5, 1.5)
    check(is_equal_approx(game.items.cooldown("ranged"), calm * (1.0 - 0.04 * 5.0)),
        "crowd pleaser: -4%% trigger time per combo step (%.3f vs %.3f)" % [game.items.cooldown("ranged"), calm])


func _probe_closer() -> void:
    _give(["itm_closing_argument"])
    var flags: Array = []
    for _i in range(3):
        game.combat.player_fire()
        flags.append(bool(_shots()[_shots().size() - 1].get("force_crit", false)))
    check(flags == [false, false, true], "closing argument: every 3rd shot crits (%s)" % [flags])
    var foe: Dictionary = _foe(Vector2(130, 192))
    var crits: Array = []
    events.critical_hit.connect(func(_d, _a, _k): crits.append(true), CONNECT_ONE_SHOT)
    var closing: Dictionary = _shots()[_shots().size() - 1]
    game.combat.projectiles.clear()
    game.combat.projectiles.append(closing)
    closing["pos"] = Vector2(124, 192)
    game.combat.update_projectiles(FRAME)
    check(not crits.is_empty() or int(foe["hp"]) < 500, "the closing shot lands as a crit")


func _probe_dash() -> void:
    _give(["itm_shoulder_pads"])
    var foe: Dictionary = _foe(Vector2(106, 192))
    game.player.start_dodge(Vector2.RIGHT)
    events.dodged.emit(Vector2.RIGHT)
    game.builds.update(FRAME)
    game.builds.update(FRAME)
    check(int(foe["hp"]) == 496, "shoulder pads: dodging through an enemy deals 4 once (%d)" % foe["hp"])


func _probe_melee_blast() -> void:
    _give(["itm_party_favors"])
    var target: Dictionary = _foe(Vector2(150, 192))
    var near: Dictionary = _foe(Vector2(160, 192))
    for _i in range(30):
        target["pos"] = Vector2(150, 192)
        _hit(target, "melee")
    check(int(near["hp"]) < 500, "party favors: melee hits sometimes pop for 2 around the target")


func _probe_tip_jar() -> void:
    _give(["itm_tip_jar"])
    var before: int = Inventory.credits()
    _kill(_foe(Vector2(160, 192), 1))
    check(Inventory.credits() == before + 1, "tip jar: +1 credit per kill (a 0 XP foe pays nothing else)")


func _probe_coupon() -> void:
    var full: int = game.items.price_of("itm_ricochet_wax")
    _give(["itm_coupon_book"])
    check(game.items.price_of("itm_ricochet_wax") < full, "coupon book: shop prices drop")


func _probe_crit_stun() -> void:
    _give(["itm_second_opinion"])
    var foe: Dictionary = _foe(Vector2(160, 192))
    for _i in range(20):
        _crit(foe)
    check(StatusSystem.statuses_of(foe).has("stunned"), "second opinion: crits can stun")


func _probe_dodge_reload() -> void:
    _give(["itm_rabbit_reflexes"])
    game.player.fire_cooldown = 0.8
    game.combat.on_player_dodged(Vector2.RIGHT)
    check(game.player.fire_cooldown <= 0.0, "energy-drink reflexes: a dodge reloads the gun")


# --- Stacking -----------------------------------------------------------------------

func _test_stacking() -> void:
    _arena()
    var foe: Dictionary = _foe(Vector2(112, 192))
    _give([["itm_hazard_vest", 2]])
    _strike_player(foe)
    check(int(foe["hp"]) == 494, "two vests: thorns 6 (%d)" % foe["hp"])
    _give([["itm_ricochet_wax", 2]])
    check(int(Loadout.attack_profile("ranged")["bounces"]) == 2, "two waxes: 2 bounces")
    _give([["itm_ricochet_wax", 3]])
    check(int(Loadout.attack_profile("ranged")["bounces"]) == 2, "stack_count:2 caps a third wax")
    _give([["itm_drill_bit_tips", 2]])
    check(int(Loadout.attack_profile("ranged")["pierce"]) == 2, "two drill bits: pierce 2")
    _give([["itm_ceiling_fan_blades", 2]])
    check(int(_stat("orbitals")) == 4 and int(_stat("orbital_damage")) == 3,
        "two fans: 4 blades, damage does not stack (ignore)")
    _arena()
    _give([["itm_vampire_straw", 2]])
    for i in range(3):
        rs.hp = 3
        _kill(_foe(Vector2(130 + 10 * i, 192), 1))
    check(rs.hp == 5, "two straws: +2 per streak kill (%d)" % rs.hp)
    check(Inventory.can_accept("itm_vampire_straw")["ok"] == false, "a perk at stack_max is refused")


# --- Synergies ----------------------------------------------------------------------

func _test_synergies() -> void:
    _arena()
    activated.clear()
    deactivated.clear()
    var db: Dictionary = ContentDB.default_db()
    check(db["synergies"].size() >= 8, "at least 8 synergies (%d)" % db["synergies"].size())
    for record in db["synergies"]:
        var requires: Array = record["requires"]
        check(requires.size() >= 2 and requires.size() <= 3, "%s needs 2-3 tags" % record["id"])
        var reachable: bool = Synergies.covers(requires, _all_tag_sets())
        check(reachable, "%s can be completed with lootable perks" % record["id"])
    _give(["itm_shrapnel_coupons"])
    check(Synergies.active(rs.inventory["passives"]).is_empty(),
        "one perk tagged kill + projectile completes nothing on its own")
    _give(["itm_drill_bit_tips", "itm_volatile_name_tags"])
    check(activated.has("syn_powder_keg"), "projectile + explosive perks switch Powder Keg on")
    check(game.hud.banner_text.contains("POWDER KEG") or game.hud.banner_queue.any(
        func(b): return String(b["text"]).contains("POWDER KEG")), "a banner names the synergy")
    var ids: Array = Loadout.owned().map(func(e): return String(e.get("id", "")) if e is Dictionary else String(e))
    check(ids.has("syn_powder_keg"), "an active synergy joins the loadout")
    var foe: Dictionary = _foe(Vector2(150, 192))
    var near: Dictionary = _foe(Vector2(160, 192))
    for _i in range(20):
        _hit(foe, "ranged")
    check(int(near["hp"]) < 500, "Powder Keg: shots burst around the target")
    _give(["itm_drill_bit_tips"])
    check(deactivated.has("syn_powder_keg"), "losing a perk switches it off")
    activated.clear()
    _give(["itm_ceiling_fan_blades", "itm_serrated_lanyard"])
    check(activated.has("syn_blender") and int(_stat("orbitals")) == 3 and int(_stat("orbital_damage")) == 5,
        "Blender: +1 blade and +2 blade damage")
    _give(["itm_static_buildup", "itm_hype_glasses"])
    check(activated.has("syn_storm_front") and int(_stat("chain_jumps")) == 2, "Storm Front: +2 chain jumps")
    var describe: Array = Synergies.describe(rs.inventory["passives"])
    check(describe.size() == db["synergies"].size()
        and describe.any(func(e): return String(e["id"]) == "syn_storm_front" and bool(e["active"])),
        "the inventory page lists every synergy with its state")
    var context: Dictionary = game._character_context()
    check(context.get("synergies", []).size() == db["synergies"].size(), "the pause menu gets the synergy list")


func _all_tag_sets() -> Array:
    var passives: Array = []
    for id in PROBES.keys():
        passives.append({"id": id, "count": 1})
    return Synergies.tag_sets(passives)


# --- Level-up -------------------------------------------------------------------------

func _test_level_up() -> void:
    game.start_run(SEED)
    var ui = game.character_menu
    var dex: int = int(rs.ability_scores["DEX"])
    var con: int = int(rs.ability_scores["CON"])
    rs.award_xp(300)
    check(rs.level == 2 and rs.pending_perk_picks == 1 and not ("pending_stat_points" in rs)
        and rs.skill_points == 0, "a level-up banks one pick, no stat or skill points")
    check(int(rs.ability_scores["DEX"]) == dex + 1 and int(rs.ability_scores["CON"]) == con + 1,
        "level 2 raises DEX and CON by 1 by itself")
    check(ui.mode == "level_up" and ui.cards.size() == 3 and game.state == game.State.LEVEL_UP,
        "the pick 1 of 3 opens and freezes the run")
    var first: Array = game.current_perk_offer()
    var rng_state: int = rs.rng.state
    var again: Array = game.current_perk_offer()
    check(first == again and rs.rng.state == rng_state, "offers are stable and never touch RunState.rng")
    var card: Dictionary = first[0]
    rs.inventory["credits"] = 100
    var cost: int = PerkOffers.reroll_cost(PerkOffers.rules_of(rs.config), rs.depth)
    check(game._on_perk_reroll() and Inventory.credits() == 100 - cost and rs.perk_rerolls_used == 1,
        "a reroll costs %d credits" % cost)
    check(game.current_perk_offer() != first, "the reroll deals new cards")
    check(not game._on_perk_reroll() and Inventory.credits() == 100 - cost, "one reroll per level-up")
    var offer: Array = game.current_perk_offer()
    var pick: Dictionary = offer[0]
    ui.pick_card(0)
    check(rs.pending_perk_picks == 0 and ui.mode == "closed" and game.state == game.State.RUNNING,
        "a pick closes the overlay")
    match String(pick["kind"]):
        "perk":
            check(PerkOffers.owned_count(rs.inventory["passives"], String(pick["id"])) == 1, "the perk is owned")
        "skill":
            check(SkillSystem.rank_of(String(pick["id"])) >= 1, "the skill rank is learned")
    check(rs.perk_rerolls_used == 0, "the reroll resets for the next level")
    rs.award_xp(6500)
    check(rs.pending_perk_picks >= 2 and ui.mode == "level_up", "a multi-level award queues picks")
    var levels: Array = []
    while rs.pending_perk_picks > 0:
        levels.append(game.perk_offer_level())
        ui.pick_card(1)
    check(levels.size() >= 2 and levels[0] < levels[levels.size() - 1] and ui.mode == "closed",
        "queued picks come one level at a time (%s)" % [levels])
    # Card kinds apply.
    var scores: Dictionary = rs.ability_scores.duplicate()
    check(game.apply_perk_card({"kind": "stats", "id": "stats:0", "package": {"STR": 2, "CON": 1}})
        and int(rs.ability_scores["STR"]) == mini(20, int(scores["STR"]) + 2), "a stat package applies")
    check(game.apply_perk_card({"kind": "skill", "id": "skl_brawler"}) and SkillSystem.rank_of("skl_brawler") >= 1,
        "a skill card learns a free rank")
    check(rs.skill_points == 0, "free ranks leave no points behind")


# --- Offers (pure) --------------------------------------------------------------------

func _test_offers() -> void:
    var db: Dictionary = ContentDB.default_db()
    var rules: Dictionary = PerkOffers.rules_of(rs.config)
    var base := {"run_seed": 77, "level": 3, "depth": 2, "reroll": 0, "passives": [], "skills": [],
        "scores": {"STR": 12, "DEX": 12, "CON": 12, "INT": 10, "WIS": 10, "CHA": 10}, "score_cap": 20}
    var a: Array = PerkOffers.offer(db, rules, base)
    check(a == PerkOffers.offer(db, rules, base), "same seed, level and reroll: same cards")
    var other: Dictionary = base.duplicate()
    other["reroll"] = 1
    check(a != PerkOffers.offer(db, rules, other), "a reroll index changes the cards")
    var ids: Dictionary = {}
    for card in a:
        ids[String(card["id"])] = true
    check(ids.size() == a.size(), "no duplicate cards in one offer")
    # Weighting: owned tags and synergy completion raise a perk's weight.
    var plain: float = PerkOffers.weight(db, rules, [], "itm_volatile_name_tags")
    var tagged: float = PerkOffers.weight(db, rules, [{"id": "itm_tip_jar", "count": 1}], "itm_volatile_name_tags")
    var completes: float = PerkOffers.weight(db, rules, [{"id": "itm_drill_bit_tips", "count": 1}],
        "itm_volatile_name_tags")
    check(tagged > plain and completes > plain, "weights: tag match and synergy completion (%.2f %.2f %.2f)" % [
        plain, tagged, completes])
    var flat_rules: Dictionary = rules.duplicate(true)
    flat_rules["synergy_complete"] = 1.0
    flat_rules["synergy_advance"] = 1.0
    var lone: float = PerkOffers.weight(db, flat_rules, [{"id": "itm_coupon_book", "count": 1}], "itm_drill_bit_tips")
    var matched: float = PerkOffers.weight(db, flat_rules, [{"id": "itm_heat_seeking_glue", "count": 1}],
        "itm_drill_bit_tips")
    check(is_equal_approx(matched, lone * (1.0 + float(rules["tag_match"]))),
        "one shared build tag multiplies the weight by 1 + tag_match (%.2f vs %.2f)" % [matched, lone])
    check(PerkOffers.perk_card(db, [{"id": "itm_drill_bit_tips", "count": 1}], "itm_volatile_name_tags")
        ["completes"].has("Powder Keg"), "the card says what it completes")
    # Over many seeds, a projectile build sees projectile perks more often.
    var built := base.duplicate()
    built["passives"] = [{"id": "itm_drill_bit_tips", "count": 1}, {"id": "itm_heat_seeking_glue", "count": 1}]
    var hits_built := 0
    var hits_plain := 0
    var stat_cards := 0
    var sponsored := 0
    for seed_value in range(400):
        built["run_seed"] = seed_value
        base["run_seed"] = seed_value
        for card in PerkOffers.offer(db, rules, built):
            if Array(card.get("tags", [])).has("projectile"):
                hits_built += 1
        for card in PerkOffers.offer(db, rules, base):
            if Array(card.get("tags", [])).has("projectile"):
                hits_plain += 1
            if String(card["kind"]) == "stats":
                stat_cards += 1
            if String(card.get("rarity", "")) == "sponsored":
                sponsored += 1
    check(hits_built > hits_plain * 1.15, "a projectile build is offered more projectile perks (%d vs %d)" % [
        hits_built, hits_plain])
    check(stat_cards > 40 and stat_cards < 250, "stat packages turn up now and then (%d / 1200)" % stat_cards)
    check(sponsored > 0 and sponsored < 120, "sponsored perks are rare on level-ups (%d / 1200)" % sponsored)
    # Stack_max and min_depth.
    var maxed := base.duplicate()
    maxed["passives"] = [{"id": "itm_return_policy", "count": 1}]
    check(not PerkOffers.candidates(db, maxed["passives"], 2).has("itm_return_policy"), "maxed perks are never offered")
    check(not PerkOffers.candidates(db, [], 2).has("itm_golden_trophy"), "min_depth holds")
    # A skill card only when one is learnable.
    var skilled := base.duplicate()
    skilled["skills"] = [{"id": "skl_brawler", "name": "Brawler", "rank": 0, "next": ["x"]}]
    var skill_cards := 0
    for seed_value in range(200):
        skilled["run_seed"] = seed_value
        for card in PerkOffers.offer(db, rules, skilled):
            if String(card["kind"]) == "skill":
                skill_cards += 1
    check(skill_cards > 10, "skill rank cards appear when a skill is learnable (%d)" % skill_cards)
    check(PerkOffers.reroll_cost(rules, 1) == 10 and PerkOffers.reroll_cost(rules, 3) == 20,
        "reroll cost 10 + 5 per floor below the first")


# --- Rarity tables ----------------------------------------------------------------------

func _test_rarity_tables() -> void:
    var db: Dictionary = ContentDB.default_db()
    var counts: Dictionary = {}
    for table in ["floor_start", "room_normal_clear", "treasure_room", "boss_kill", "challenge_room",
            "secret_room", "sponsor_perk", "ratings_bonus"]:
        if not db["loot"]["tables"].has(table):
            continue
        counts[table] = {"sponsored": 0, "rare_plus": 0, "total": 0}
        for seed_value in range(300):
            for id in LootRules.roll(db, table, seed_value, 3, 2, 0):
                var rarity: String = String(ContentDB.record(String(id)).get("rarity", "common"))
                counts[table]["total"] += 1
                if rarity == "sponsored":
                    counts[table]["sponsored"] += 1
                if ["rare", "epic", "legendary", "sponsored"].has(rarity):
                    counts[table]["rare_plus"] += 1
    check(counts.has("sponsor_perk") and counts["sponsor_perk"]["sponsored"] > counts["sponsor_perk"]["total"] / 4,
        "the sponsor perk table is mostly sponsored (%s)" % [counts.get("sponsor_perk")])
    if counts.has("floor_start"):
        check(counts["floor_start"]["sponsored"] == 0, "floor-start packages never hold sponsored perks")
    for table in ["boss_kill", "challenge_room", "secret_room", "ratings_bonus"]:
        check(counts[table]["sponsored"] > 0, "%s can hold a sponsored perk" % table)
    for table in ["room_normal_clear", "treasure_room"]:
        check(counts[table]["sponsored"] == 0, "%s never holds a sponsored perk" % table)
    check(float(counts["boss_kill"]["rare_plus"]) / maxf(1.0, counts["boss_kill"]["total"])
        > float(counts["room_normal_clear"]["rare_plus"]) / maxf(1.0, counts["room_normal_clear"]["total"]),
        "boss chests lean rarer than room clears")
    for record in db["items"]:
        if String(record["rarity"]) == "sponsored":
            check(String(record["kind"]) == "passive", "only perks are sponsored (%s)" % record["id"])
    var contents: Dictionary = SponsorDrops.roll_contents(1, 4, 3, 2, 50, game.show_director.config, db, true)
    var perks := 0
    for seed_value in range(200):
        var roll: Dictionary = SponsorDrops.roll_contents(seed_value, 4, 3, 2, 50, game.show_director.config, db)
        if String(roll["kind"]) == "perk":
            perks += 1
            check(String(ContentDB.record(String(roll["id"])).get("kind", "")) == "passive", "perk crates hold perks")
    check(perks > 0 and not contents.is_empty(), "sponsor crates at LEGENDARY can hold a perk (%d / 200)" % perks)


# --- Consumable slot ------------------------------------------------------------------

func _test_consumable_slot() -> void:
    _arena()
    rs.inventory["consumables"] = []
    check(Inventory.belt_size() == 1, "one consumable slot")
    check(Inventory.acquire("itm_bandage_roll", Vector2.INF, 3)["ok"], "a stack fits the slot")
    check(not Inventory.acquire("itm_sketchy_antidote")["ok"], "a second kind is refused on contact")
    var swap: Dictionary = Inventory.swap_consumable("itm_sketchy_antidote", Vector2(140, 192))
    check(swap["ok"] and Inventory.consumable_at() == "itm_sketchy_antidote"
        and Pickups.current().any(func(p): return String(p["id"]) == "itm_bandage_roll"),
        "interact swaps the kind and drops the old stack")
    rs.hp = 50
    check(game.items.use_consumable() and Inventory.consumable_at() == "", "use_consumable uses it up")


# --- Ability slots ----------------------------------------------------------------------

func _test_ability_slots() -> void:
    game.start_run(SEED)
    check(SkillSystem.SLOT_ACTIONS == ["ability_1", "ability_2"] and SkillSystem.slots().size() == 2,
        "exactly two ability slots")
    rs.level = 3
    check(SkillSystem.learn_free("skl_sidestep")["ok"] and SkillSystem.slots()[0] == "skl_sidestep",
        "a new active skill takes the first free slot")
    var active_id: String = ""
    for record in ContentDB.default_db()["items"]:
        if String(record["kind"]) == "active":
            active_id = String(record["id"])
            break
    Inventory.acquire(active_id)
    check(SkillSystem.slots()[1] == active_id and SkillSystem.item_slot() == 1, "the active item takes ability 2")
    var view: Array = SkillSystem.describe_slots()
    check(String(view[1]["kind"]) == "item" and bool(view[1]["ready"]), "the slot view shows the item, ready")
    var charges: int = int(rs.inventory["active_state"]["charges"])
    check(game.skills.use_slot(1)["ok"] and int(rs.inventory["active_state"]["charges"]) == charges - 1,
        "ability 2 uses the active item")
    check(SkillSystem.assign_slot("skl_sidestep", 1) and SkillSystem.slots() == [active_id, "skl_sidestep"],
        "a skill moved onto the item's slot swaps places with it")
    rs.inventory["active"] = ""
    check(not SkillSystem.slots().has(active_id), "a lost item leaves its slot")
    var hud_slots: Array = game.hud.slot_entries()
    check(hud_slots.size() == 5 and hud_slots.map(func(e): return String(e["kind"])) == [
        "weapon", "weapon", "skill", "skill", "consumable"], "the HUD column has five slots")


# --- Input ------------------------------------------------------------------------------

func _test_input() -> void:
    var listed: Array = InputBindings.action_ids()
    check(listed == ["move_up", "move_down", "move_left", "move_right", "aim_up", "aim_down", "aim_left",
        "aim_right", "fire", "melee", "dodge", "ability_1", "ability_2", "interact", "use_consumable",
        "map", "toggle_log", "pause"], "the controls screen lists the trimmed set (%s)" % [listed])
    for action in listed:
        check(InputMap.has_action(action) and not InputMap.action_get_events(action).is_empty(),
            "%s exists and is bound" % action)
    for removed in ["use_item", "swap_weapon", "next_consumable", "use_skill_1", "use_skill_2"]:
        check(not InputMap.has_action(removed), "%s is gone from the Input Map" % removed)
    check(InputBindings.conflicts().is_empty(), "defaults do not conflict")
    var migrated: Dictionary = InputBindings.migrate({"use_skill_1": PackedStringArray(["key:90"]),
        "use_item": PackedStringArray(["key:81"]), "next_consumable": PackedStringArray(["key:86"]),
        "fire": PackedStringArray(["mouse:1", "joy_axis:5:+"])})
    check(migrated.has("ability_1") and not migrated.has("use_skill_1") and not migrated.has("use_item")
        and not migrated.has("next_consumable") and migrated.has("fire"), "old saves migrate (%s)" % [migrated.keys()])
    check(InputBindings.apply_overrides({"use_skill_1": PackedStringArray(["key:90", "joy_button:9"])})
        and InputBindings.column_strings("ability_1", "kbm") == PackedStringArray(["key:90"]),
        "a migrated skill key lands on ability_1")
    var conflicting: bool = InputBindings.apply_overrides({"use_skill_2": PackedStringArray(["key:88", "joy_button:2"])})
    check(not conflicting and InputBindings.conflicts().is_empty(), "a migrated binding that collides falls back to defaults")
    InputBindings.reset_defaults()


# --- Layout -----------------------------------------------------------------------------

func _test_layout() -> void:
    var view := Vector2(640, 360)
    var card: Rect2 = ItemCard.card_rect(view)
    check(card.position.x < 120.0 and card.end.x < 320.0 and card.position.y >= 40.0,
        "the item card sits top-left in the room (%s)" % [card])
    var long_text := "After 0.2s in the air your shots steer toward the nearest enemy (180 degrees per second)."
    var lines: PackedStringArray = ItemCard.wrap_lines(long_text, ItemCard.WIDTH - 12.0,
        ItemCard.SUMMARY_SIZE, ItemCard.SUMMARY_LINES)
    var fits := true
    for line in lines:
        fits = fits and ThemeDB.fallback_font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1,
            ItemCard.SUMMARY_SIZE).x <= ItemCard.WIDTH - 12.0
    check(lines.size() == ItemCard.SUMMARY_LINES and lines[lines.size() - 1].ends_with("…") and fits,
        "a long pickup summary wraps to two lines inside the card and ends in an ellipsis: %s" % [lines])
    check(ItemCard.wrap_lines("Every kill pays 1 extra credit.", ItemCard.WIDTH - 12.0,
        ItemCard.SUMMARY_SIZE, ItemCard.SUMMARY_LINES) == PackedStringArray(["Every kill pays 1 extra credit."]),
        "a short summary stays one line without an ellipsis")
    for count in range(1, 9):
        var sizes: Array = []
        for i in range(count):
            sizes.append(Vector2(120 + 20 * (i % 3), 14 + 10 * (i % 2)))
        var rects: Array = Announcer.toast_rects(sizes, view, false, Announcer.TOAST_TOP)
        var ok := true
        for i in range(rects.size()):
            var a: Rect2 = rects[i]
            if a.end.y > Announcer.TOAST_BOTTOM or a.end.x > view.x or a.intersects(card):
                ok = false
            for j in range(i + 1, rects.size()):
                if a.intersects(rects[j]):
                    ok = false
        check(ok and rects.size() >= 1, "%d toasts never overlap each other, the item card or the room below" % count)
