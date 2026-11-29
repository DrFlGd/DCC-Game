extends Node
## RoomServices: interactables and trap plates of the current room (Wave 2E).
##
## Child of Game (created by Game._ready). Each frame Game calls update(),
## which arms/fires trap plates and picks the interactable in reach so the HUD
## can show its prompt; the `interact` action calls try_interact().
##
## PR 4: also runs trap gauntlets (gauntlet.gd: spike lines, rolling debris,
## timed plates), the challenge altar (arms the room's waves; a reward chest
## appears when the room is cleared) and shrine trade-offs.
##
## Interaction registry: behaviour is keyed by the entry `kind`
## (interactables.gd). Built-ins: chest, shrine, altar, rest, shop_sign (the Wave 2E
## placeholder; guild halls now place a "shop", registered by ItemSystem). Other teams
## add their own without editing this file:
##
##   services.register_interaction("shop", prompt_fn, action_fn)
##   services.add_interactable(room_id, Interactables.make("shop", cell, room_id))
##
## `prompt_fn(entry) -> String` is the HUD text ("" hides the prompt);
## `action_fn(entry) -> void` runs on `interact`. Set entry["used"] = true for
## one-shot features. An action may open a modal with open_choice().
const Interactables = preload("res://scripts/interactables.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Contents = preload("res://scripts/room_contents.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const LootRules = preload("res://scripts/content/loot_rules.gd")
const ChoiceDialog = preload("res://scripts/ui/choice_dialog.gd")
const Gauntlet = preload("res://scripts/gauntlet.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Inventory = preload("res://scripts/inventory.gd")
const Player = preload("res://scripts/player.gd")
const Fx = preload("res://scripts/fx.gd")

## Emitted when a choice modal opens/closes; Game freezes the world in between.
signal modal_opened
signal modal_closed

const CHEST_TABLE := "treasure_room"
## PR 4 shrine trade-offs, in offer order (prototype_rules.json `shrine`).
const SHRINE_OFFERS := ["blood_pact", "borrowed_time", "tithe", "cursed_gift"]

var game
## kind -> {prompt: Callable, action: Callable}
var handlers: Dictionary = {}
var dialog: ChoiceDialog
## HUD prompt for the interactable in reach ("" when none).
var prompt := ""
var _choice_callback: Callable = Callable()


func setup(game_node) -> void:
    game = game_node
    if dialog == null:
        dialog = ChoiceDialog.new()
        dialog.name = "ChoiceDialog"
        add_child(dialog)
        dialog.chosen.connect(_on_dialog_chosen)
        dialog.cancelled.connect(_on_dialog_cancelled)
    register_interaction("chest", func(_entry): return "[E] Open the chest", open_chest)
    register_interaction("shrine", func(_entry): return "[E] Approach the shrine", use_shrine)
    register_interaction("altar", func(_entry): return "[E] Ring the challenge bell: 3 hard waves, guaranteed loot",
        use_altar)
    if not Events.room_cleared.is_connected(_on_room_cleared):
        Events.room_cleared.connect(_on_room_cleared)
    register_interaction("rest", func(_entry): return "[E] Rest (full heal, once per floor)",
        rest)
    register_interaction("shop_sign", func(_entry): return "[E] Read the shop sign", read_sign)


## Registers (or replaces) the behaviour of interactable `kind`.
func register_interaction(kind: String, prompt_fn: Callable, action_fn: Callable) -> void:
    handlers[kind] = {"prompt": prompt_fn, "action": action_fn}


## Adds an interactable entry to room `room_id` (persisted with the room).
func add_interactable(room_id: int, entry: Dictionary) -> void:
    if not RunState.room_states.has(room_id):
        return
    var state: Dictionary = RunState.room_states[room_id]
    if not state.has("interactables"):
        state["interactables"] = []
    state["interactables"].append(entry)


func interactables() -> Array:
    return RunState.current_room().get("interactables", [])


func plates() -> Array:
    return RunState.current_room().get("plates", [])


## The registered, available interactable in reach of the crawler, or {}.
func focus() -> Dictionary:
    var usable: Array = []
    for entry in interactables():
        if handlers.has(String(entry["kind"])):
            usable.append(entry)
    return Interactables.nearest(usable, game.player.world_position)


## Per-frame step while RUNNING: trap plates, then the HUD prompt.
func update(delta: float) -> void:
    _update_plates(delta)
    _update_patches(delta)
    _update_gauntlet(delta)
    refresh_prompt()


func refresh_prompt() -> void:
    var entry: Dictionary = focus()
    prompt = "" if entry.is_empty() else String(handlers[String(entry["kind"])]["prompt"].call(entry))


## Uses the focused interactable. Returns true if something happened.
func try_interact() -> bool:
    var entry: Dictionary = focus()
    if entry.is_empty():
        return false
    handlers[String(entry["kind"])]["action"].call(entry)
    refresh_prompt()
    return true


## Opens the choice modal. `callback(option_id)` runs on a pick; nothing runs
## on cancel. options: [{id, label}].
func open_choice(title: String, body: String, options: Array, callback: Callable) -> void:
    _choice_callback = callback
    dialog.open(title, body, options)
    modal_opened.emit()


func is_modal_open() -> bool:
    return dialog != null and dialog.is_open()


# --- Built-in interactions -----------------------------------------------------

## Treasure chest: opens once and rolls the treasure_room table
## deterministically from (floor seed, depth, room id, chest salt).
func open_chest(entry: Dictionary) -> void:
    entry["used"] = true
    var db: Dictionary = ContentDB.default_db()
    var room_id: int = int(entry.get("room_id", RunState.current_room_id))
    var table: String = String(entry.get("table", CHEST_TABLE))
    var loot: Array[String] = LootRules.roll(db, table, RunState.floor_seed(),
        RunState.depth, room_id, int(entry.get("salt", 0)))
    entry["loot"] = loot
    # PR 4: a secret room's chest also spills credits (secret.credits).
    if bool(entry.get("bonus_credits", false)):
        var span: Array = RunState.config.get("secret", {}).get("credits", [10, 18])
        var rng := RandomNumberGenerator.new()
        rng.seed = LootRules.seed_for("chest_credits", RunState.floor_seed(), RunState.depth, room_id, 0)
        Pickups.spawn(Pickups.CREDITS, Vector2(entry["pos"]) + Vector2(0, 18), room_id,
            {"count": rng.randi_range(int(span[0]), int(span[1]))})
    var names: PackedStringArray = []
    for id in loot:
        names.append(String(ContentDB.record(id, db).get("name", id)))
    Events.chest_opened.emit(room_id, Array(loot))
    if names.is_empty():
        Events.say("The chest is empty. Someone got here first, or never did.", "progression")
    else:
        Events.say("Chest opened: %s. The sponsors pretend to be impressed." % ", ".join(names),
            "progression")


## Shrine (PR 4): a one-time trade-off. Offers `shrine.offers` of
## SHRINE_OFFERS (seeded per shrine; tithe only with enough credits), each a
## boon with a price:
##   blood_pact     +2 weapon damage, -3 max HP (hidden passive itm_pact_blood)
##   borrowed_time  +30 s on the clock now, pay 30 % of current HP
##   tithe          half your credits for a full heal and +10 s
##   cursed_gift    a treasure_room item now, damage taken x1.2 (itm_pact_curse)
func use_shrine(entry: Dictionary) -> void:
    var options: Array = []
    for offer in shrine_offers(entry):
        options.append({"id": offer, "label": shrine_label(offer)})
    open_choice("SHRINE OF QUESTIONABLE WARRANTY",
        "It hums. A plaque reads: EVERY GIFT HAS A PRICE. ONE DEAL PER CUSTOMER. NO REFUNDS.",
        options, func(choice: String): apply_shrine(entry, choice))


func _shrine_rules() -> Dictionary:
    return RunState.config.get("shrine", {})


## The offers of `entry` (stable per shrine: seeded by floor seed and room,
## then filtered by what the crawler can pay right now).
func shrine_offers(entry: Dictionary) -> Array:
    var rules: Dictionary = _shrine_rules()
    var pool: Array = []
    for offer in SHRINE_OFFERS:
        if offer == "tithe" and Inventory.credits() < int(rules.get("tithe", {}).get("min_credits", 8)):
            continue
        pool.append(offer)
    var rng := RandomNumberGenerator.new()
    rng.seed = LootRules.seed_for("shrine", RunState.floor_seed(), RunState.depth,
        int(entry.get("room_id", RunState.current_room_id)), 0)
    for i in range(pool.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var temp = pool[i]
        pool[i] = pool[j]
        pool[j] = temp
    return pool.slice(0, maxi(1, int(rules.get("offers", 2))))


func shrine_label(offer: String) -> String:
    var rules: Dictionary = _shrine_rules()
    match offer:
        "blood_pact":
            return "Blood Pact: +2 damage, -3 max HP"
        "borrowed_time":
            var spec: Dictionary = rules.get("borrowed_time", {})
            return "Borrowed Time: +%ds on the clock, lose %d%% of your HP" % [int(spec.get("seconds", 30)),
                int(round(float(spec.get("hp_cost_ratio", 0.3)) * 100.0))]
        "tithe":
            var spec: Dictionary = rules.get("tithe", {})
            return "Tithe: pay %d credits, full heal, +%ds" % [_tithe_price(), int(spec.get("seconds", 10))]
        "cursed_gift":
            return "Cursed Gift: a treasure now, take +20% damage"
    return offer


func _tithe_price() -> int:
    var ratio: float = float(_shrine_rules().get("tithe", {}).get("credit_ratio", 0.5))
    return maxi(1, int(ceil(float(Inventory.credits()) * ratio)))


## Applies shrine trade-off `choice` to `entry`. Ignored if used or unknown.
func apply_shrine(entry: Dictionary, choice: String) -> void:
    if bool(entry.get("used", false)) or not SHRINE_OFFERS.has(choice):
        return
    var rules: Dictionary = _shrine_rules()
    entry["used"] = true
    entry["choice"] = choice
    match choice:
        "blood_pact":
            Inventory.acquire(String(rules.get("blood_pact", {}).get("item", "itm_pact_blood")),
                game.player.world_position)
            Events.say("Blood Pact signed. Your swings bite harder; your veins feel smaller.", "progression")
        "borrowed_time":
            var spec: Dictionary = rules.get("borrowed_time", {})
            RunState.add_time(float(spec.get("seconds", 30)), "shrine")
            var cost: int = mini(RunState.hp - 1, int(ceil(float(RunState.hp) * float(spec.get("hp_cost_ratio", 0.3)))))
            if cost > 0:
                RunState.apply_damage_to_player(cost, "shrine")
                game.combat.fx.number("player", game.player.world_position, cost, "player")
            Events.say("The shrine props up the ceiling with something that used to be yours.", "collapse")
        "tithe":
            var spec: Dictionary = rules.get("tithe", {})
            Inventory.add_credits(-_tithe_price())
            RunState.heal_player(RunState.max_hp - RunState.hp)
            RunState.add_time(float(spec.get("seconds", 10)), "shrine")
            Events.say("Tithe accepted. Fully mended. The shrine pockets the change.", "progression")
        "cursed_gift":
            var spec: Dictionary = rules.get("cursed_gift", {})
            var room_id: int = int(entry.get("room_id", RunState.current_room_id))
            var gift: Array[String] = LootRules.roll(ContentDB.default_db(), String(spec.get("table", CHEST_TABLE)),
                RunState.floor_seed(), RunState.depth, room_id, 11)
            Pickups.spawn_ring(Array(gift.slice(0, 1)), Vector2(entry["pos"]) + Vector2(0, 20), room_id, 0.0)
            Inventory.acquire(String(spec.get("item", "itm_pact_curse")), game.player.world_position)
            Events.say("A gift! The curse is free, too. Everything will hurt a bit more.", "progression")
    game.combat.fx.burst(Vector2(entry["pos"]), Color("#b9d2ff"), 14, String(entry["id"]).hash())
    Events.shrine_used.emit(choice)


## Challenge altar (PR 4): arms the room (wave 1 comes in with telegraphs and
## the doors seal); the reward chest appears when the last wave dies.
func use_altar(entry: Dictionary) -> void:
    if bool(entry.get("used", false)) or game.waves == null:
        return
    entry["used"] = true
    game.waves.arm_room()
    game.combat.fx.burst(Vector2(entry["pos"]), Color("#ff6b8a"), 18, String(entry["id"]).hash())
    game.combat.fx.shake(Fx.SHAKE_MEDIUM)
    Events.challenge_started.emit(int(entry.get("room_id", RunState.current_room_id)))
    if game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner("CHALLENGE: SURVIVE 3 WAVES")
    Events.say("CHALLENGE ACCEPTED. The doors seal. The sponsors lean forward.", "combat")


## A cleared challenge room leaves its reward chest where the altar stood.
func _on_room_cleared(room_id: int) -> void:
    if RunState.floor.is_empty() or String(RunState.floor["rooms"][room_id]["kind"]) != "challenge":
        return
    var state: Dictionary = RunState.room_states.get(room_id, {})
    for feature in state.get("interactables", []):
        if String(feature["kind"]) == "chest":
            return
    var cell: Vector2i = Contents.ALTAR_CELL
    for feature in state.get("interactables", []):
        if String(feature["kind"]) == "altar":
            cell = feature["cell"]
    add_interactable(room_id, Interactables.make("chest", cell + Vector2i(0, 1), room_id,
        {"table": String(RunState.config.get("challenge", {}).get("table", "challenge_room")), "salt": 9}))
    Events.say("Challenge cleared: the altar coughs up a chest.", "progression")


## Guild rest station: full heal, once per floor (room state resets per floor).
func rest(entry: Dictionary) -> void:
    entry["used"] = true
    var healed: int = RunState.heal_player(RunState.max_hp - RunState.hp)
    Events.guild_rested.emit()
    Events.say("You nap on a guild cot (+%d HP). It smells of other people's victories." % healed,
        "progression")


## Shop placeholder until the items team (2B) ships the guild shop.
func read_sign(_entry: Dictionary) -> void:
    Events.say("SHOP: CLOSED FOR INVENTORY. The inventory is also closed.", "info")


# --- Trap plates ---------------------------------------------------------------

## Arms, rearms and fires the current room's pressure plates. A spike plate
## spawns a telegraphed spike hazard and rearms after `hazards.spike_plate.rearm`
## seconds; a drain plate is one-shot and drains `seconds` of clock if the crawler is
## still on it when the telegraph ends.
func _update_plates(delta: float) -> void:
    var list: Array = plates()
    if list.is_empty():
        return
    var cell: Vector2i = Contents.cell_of(game.player.world_position)
    var hazard_rules: Dictionary = RunState.config.get("hazards", {})
    for plate in list:
        if not bool(plate["armed"]):
            if String(plate["kind"]) == "spike" and float(plate["rearm"]) > 0.0:
                plate["rearm"] = float(plate["rearm"]) - delta
                if float(plate["rearm"]) <= 0.0:
                    plate["armed"] = true
            continue
        if Vector2i(plate["cell"]) != cell:
            continue
        plate["armed"] = false
        var center: Vector2 = Contents.cell_center(plate["cell"])
        if String(plate["kind"]) == "drain":
            var drain: Dictionary = hazard_rules.get("drain_plate", {})
            var seconds: float = float(drain.get("seconds", 8))
            plate["rearm"] = 0.0
            game.combat.spawn_hazard(Hazards.make("drain", center,
                float(drain.get("radius", 9.0)), float(drain.get("telegraph", 0.6)), 0,
                float(drain.get("duration", 0.2)), "hazard:drain_plate",
                {"seconds": seconds, "label": "-%ds" % int(seconds), "color": Color("#c46bff"),
                    "plate": String(plate["id"])}))
        else:
            var spike: Dictionary = hazard_rules.get("spike_plate", {})
            plate["rearm"] = float(spike.get("rearm", 2.0))
            game.combat.spawn_hazard(Hazards.make("spike", center,
                float(spike.get("radius", 9.0)), float(spike.get("telegraph", 0.5)),
                int(spike.get("damage", 3)), float(spike.get("duration", 0.2)),
                "hazard:spike_plate", {"color": Color("#e8e8e8"), "plate": String(plate["id"])}))


## Wave 3B: biome floor patches (spore clouds, luminous puddles) of the
## current room. Hazards.step_patches re-arms them and fires the one the
## crawler stands on; the spawned entry carries the biome's status.
func _update_patches(delta: float) -> void:
    var list: Array = RunState.current_room().get("patches", [])
    if list.is_empty():
        return
    for entry in Hazards.step_patches(list, delta, Contents.cell_of(game.player.world_position)):
        game.combat.spawn_hazard(entry)


## PR 4: trap gauntlet devices (gauntlet.gd) of the current room. Spike lines
## and timed plates strike the crawler once per cycle while active; rollers
## hit and shove on contact (then rest `cooldown` s). Sources are "trap:<kind>".
func _update_gauntlet(delta: float) -> void:
    var gauntlet: Dictionary = RunState.current_room().get("gauntlet", {})
    if gauntlet.is_empty():
        return
    gauntlet["clock"] = float(gauntlet.get("clock", 0.0)) + delta
    var clock: float = float(gauntlet["clock"])
    var player = game.player
    var at: Vector2 = player.world_position
    var blocked: Dictionary = RunState.current_room().get("blocked", {})
    for device in gauntlet.get("devices", []):
        var kind: String = String(device["kind"])
        if kind == "roller":
            Gauntlet.step_roller(device, delta, blocked)
            device["cooldown_left"] = maxf(0.0, float(device.get("cooldown_left", 0.0)) - delta)
            if float(device["cooldown_left"]) <= 0.0 and RunState.hp > 0 and not player.is_invulnerable() \
                    and Vector2(device["pos"]).distance_to(at) <= float(device["radius"]) + Player.RADIUS:
                device["cooldown_left"] = float(device.get("cooldown", 0.8))
                game.combat.apply_damage(player, int(device["damage"]), {"source": "trap:roller",
                    "knockback": float(device.get("knockback", 34.0)),
                    "direction": Vector2(device["velocity"]).normalized()})
            continue
        if Gauntlet.cycle_state(device, clock) != "active":
            continue
        var cycle: int = Gauntlet.cycle_index(device, clock)
        if int(device.get("hit_cycle", -1)) == cycle or RunState.hp <= 0 or player.is_invulnerable():
            continue
        if Gauntlet.touches(device, at, Player.RADIUS):
            device["hit_cycle"] = cycle
            game.combat.apply_damage(player, int(device["damage"]), {"source": "trap:" + kind})


func _on_dialog_chosen(option_id: String) -> void:
    var callback: Callable = _choice_callback
    _choice_callback = Callable()
    modal_closed.emit()
    if callback.is_valid():
        callback.call(option_id)


func _on_dialog_cancelled() -> void:
    _choice_callback = Callable()
    modal_closed.emit()
