extends Node
## BossDirector: the boss fight as a show (gameplay rework PR 7). Child of
## Game (created in Game._ready).
##
## - Intro card: walking into a boss room with the boss alive opens a
##   `intro_seconds` (1.5 s) name card with the boss's title, epithet and
##   sponsor gag. Game sits in State.BOSS_INTRO meanwhile, so the clock, the
##   boss and the crawler are frozen; Game calls update_intro() each frame.
##   PR 8: the first walk-in also heals `touch_up_ratio` of the missing HP.
## - Phase transitions (Events.boss_phase_changed from BossRuntime): a
##   screen flash (faint with reduced_flash), a heavy shake, a phase banner
##   and the script's announcer line; the show scores a no-hit phase
##   (boss_no_hit_phase) and a fast phase (boss_phase_speed).
## - Patterns (Events.boss_pattern_ended): a dangerous pattern that never
##   touched the crawler is a clean dodge (challenge progress); with a close
##   call it is a perfect dodge (boss_perfect_dodge, announcer line).
## - Boss down (enemy_killed_by with flavour.boss): `down.slowmo` s of slow
##   motion, the boss_down ratings payout (bigger for every no-hit phase),
##   the clock bonus, a BOSS DOWN banner and Events.boss_down. The loot box
##   is ItemSystem's (boss_defeated).
## - Mini-bosses: a banner when one lands, MINI-BOSS DOWN when it falls.
## Determinism: no RNG at all.
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const Fx = preload("res://scripts/fx.gd")

const PHASE_FLASH := Color(1.0, 0.92, 0.82, 0.6)
const DOWN_FLASH := Color(1.0, 0.85, 0.4, 0.5)
const BANNER_BOSS := Color("#ff6b5a")
const BANNER_DOWN := Color("#ffd86b")
const BANNER_MINI := Color("#ffb347")

var game
## The intro card while it shows: {definition, title, epithet, sponsor, left,
## total}; {} otherwise.
var intro: Dictionary = {}
## False skips the card (tests and tools that drive fights directly).
var intro_enabled := true
## RUNNING seconds since the current boss fight started.
var fight_time := 0.0
var fighting := false
## The last boss-down payout {seconds, time_bonus, ratings, clean_phases}.
var last_down: Dictionary = {}
## True from a boss-down until the HUD's room-clear moment takes it (the
## BOSS DOWN banner replaces ROOM CLEAR in the boss room).
var down_moment := false
var _clean_phases := 0


func setup(game_node) -> void:
    game = game_node
    for pair in [[Events.room_entered, _on_room_entered],
            [Events.boss_phase_changed, _on_phase_changed],
            [Events.boss_pattern_ended, _on_pattern_ended],
            [Events.enemy_killed_by, _on_enemy_killed_by],
            [Events.miniboss_spotted, _on_miniboss_spotted],
            [Events.run_started, func(_seed): _reset()]]:
        var event: Signal = pair[0]
        if not event.is_connected(pair[1]):
            event.connect(pair[1])


func defaults() -> Dictionary:
    return BossBrain.defaults(game.catalogue) if game != null else {}


func _reset() -> void:
    intro = {}
    down_moment = false
    fighting = false
    fight_time = 0.0
    _clean_phases = 0


## The live boss of the current room ({} when none).
static func live_boss() -> Dictionary:
    for foe in RunState.current_room().get("enemies", []):
        if bool(foe.get("boss", false)) and int(foe.get("hp", 0)) > 0:
            return foe
    return {}


## The card for `foe` (title, epithet and sponsor from its script).
func card_for(foe: Dictionary) -> Dictionary:
    var definition: Dictionary = game.catalogue.get("enemies", {}).get(String(foe["definition"]), {})
    var script: Dictionary = BossBrain.script_for(game.catalogue, definition)
    var seconds: float = float(defaults().get("intro_seconds", 1.5))
    return {"definition": String(foe["definition"]),
        "title": String(script.get("title", String(definition.get("name", "Boss")).to_upper())),
        "epithet": String(script.get("epithet", "")), "sponsor": String(script.get("sponsor", "")),
        "phases": Array(script.get("phases", [])).size(), "seconds": seconds,
        "left": seconds, "total": seconds}


# --- Intro -------------------------------------------------------------------------

func _on_room_entered(_room_id: int, kind: String, _entry: Dictionary, first: bool) -> void:
    intro = {}
    down_moment = false
    fighting = false
    if kind != "boss" or RunState.boss_defeated:
        return
    var boss: Dictionary = live_boss()
    if boss.is_empty():
        return
    fight_time = 0.0
    _clean_phases = 0
    fighting = true
    if first:
        touch_up()
    start_intro(boss)


## PR 8: the first walk into a boss room heals `touch_up_ratio` of the missing
## HP ("the sponsors want a fair fight"), so a fight starts from a known floor
## of HP instead of whatever the last room left. Returns the HP healed.
func touch_up() -> int:
    var ratio: float = clampf(float(defaults().get("touch_up_ratio", 0.0)), 0.0, 1.0)
    var healed: int = RunState.heal_player(int(ceil(float(RunState.max_hp - RunState.hp) * ratio)))
    if healed > 0:
        Events.say("Pre-show touch-up: the sponsors want a fair fight. +%d HP" % healed, "progression")
    return healed


## Opens the intro card for `foe` (Game freezes in BOSS_INTRO while it shows).
func start_intro(foe: Dictionary) -> void:
    var card: Dictionary = card_for(foe)
    Events.boss_intro_started.emit(String(card["definition"]), card.duplicate())
    Events.announcement_requested.emit("boss_intro", {"enemy": String(foe["name"]),
        "sponsor": String(card["sponsor"]).get_slice(":", 0)})
    if not intro_enabled or float(card["seconds"]) <= 0.0:
        Events.boss_intro_ended.emit(String(card["definition"]))
        return
    intro = card
    if game.has_method("begin_boss_intro"):
        game.begin_boss_intro()


## One frame of the card (Game calls it while in BOSS_INTRO).
func update_intro(delta: float) -> void:
    if intro.is_empty():
        end_intro()
        return
    intro["left"] = float(intro["left"]) - delta
    if float(intro["left"]) <= 0.0:
        end_intro()


## Closes the card now (also tests, captures and the confirm button).
func end_intro() -> void:
    var definition: String = String(intro.get("definition", ""))
    intro = {}
    if game != null and game.has_method("end_boss_intro"):
        game.end_boss_intro()
    if definition != "":
        Events.boss_intro_ended.emit(definition)


func intro_ratio() -> float:
    if intro.is_empty():
        return 1.0
    return clampf(1.0 - float(intro["left"]) / maxf(0.01, float(intro["total"])), 0.0, 1.0)


## RUNNING frames: the fight clock.
func update(delta: float) -> void:
    if fighting and not live_boss().is_empty():
        fight_time += delta


# --- Phases and patterns ---------------------------------------------------------

func _on_phase_changed(_instance_id: String, definition_id: String, phase: int, info: Dictionary) -> void:
    var boss: bool = bool(info.get("boss", true))
    var combat = game.combat
    combat.fx.screen_flash(PHASE_FLASH if boss else Color(PHASE_FLASH, 0.35), 0.32 if boss else 0.2)
    combat.fx.shake(Fx.SHAKE_HEAVY)
    combat.fx.hitstop_for("phase")
    var name: String = String(info.get("name", ""))
    var title: String = ("FINAL PHASE" if bool(info.get("final", false)) else "PHASE %d" % (phase + 1)) \
        if boss else "MINI-BOSS ENRAGED"
    if game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner(title, BANNER_BOSS if boss else BANNER_MINI, name.to_upper())
    var line: String = String(info.get("announce", ""))
    if line == "":
        line = "%s changes tactics." % _name_of(definition_id)
    Events.say(line, "combat")
    Events.announcement_requested.emit("boss_phase", {"text": line, "priority": 4,
        "category": "warning", "enemy": _name_of(definition_id), "phase": phase + 1})
    _rate_phase(info, definition_id)


## Ratings for the phase that just ended (also the final phase at the kill).
func _rate_phase(info: Dictionary, definition_id: String) -> void:
    var show = game.show_director
    if show == null:
        return
    var seconds: float = float(info.get("seconds", 999.0))
    var no_hit: bool = bool(info.get("no_hit", false))
    if no_hit:
        _clean_phases += 1
        show.score("boss_no_hit_phase", {"enemy": definition_id, "phase": int(info.get("from", 0))})
    if seconds <= float(defaults().get("speed_phase_seconds", 18.0)):
        show.score("boss_phase_speed", {"enemy": definition_id, "seconds": seconds}, 1.0, no_hit)
    show.observe({"type": "boss_phase_end", "phase": int(info.get("from", 0)), "no_hit": no_hit,
        "seconds": seconds})


func _on_pattern_ended(_instance_id: String, definition_id: String, pattern_id: String, result: Dictionary) -> void:
    if not bool(result.get("danger", false)) or bool(result.get("damaged", false)):
        return
    var perfect: bool = bool(result.get("close", false))
    var show = game.show_director
    if show != null:
        show.observe({"type": "boss_pattern", "clean": true, "perfect": perfect, "pattern": pattern_id})
        if perfect:
            show.score("boss_perfect_dodge", {"enemy": definition_id, "pattern": pattern_id})
    if perfect:
        Events.announcement_requested.emit("boss_pattern_dodged", {"enemy": _name_of(definition_id),
            "pattern": String(result.get("name", pattern_id))})


# --- Boss down ---------------------------------------------------------------------

func _on_enemy_killed_by(definition_id: String, flavour: Dictionary) -> void:
    if bool(flavour.get("miniboss", false)):
        if game.hud != null and game.hud.has_method("show_banner"):
            game.hud.show_banner("MINI-BOSS DOWN", BANNER_MINI, _name_of(definition_id).to_upper())
        return
    if not bool(flavour.get("boss", false)):
        return
    boss_down(definition_id, flavour)


## The boss-down sequence: slow motion, the final phase's rating, the payout
## (ratings and clock), the banner and Events.boss_down.
func boss_down(definition_id: String, flavour: Dictionary = {}) -> Dictionary:
    var cfg: Dictionary = defaults().get("boss_down", {})
    var combat = game.combat
    combat.fx.slowmo(float(cfg.get("slowmo_seconds", 0.5)), float(cfg.get("slowmo_scale", 0.3)))
    combat.fx.screen_flash(DOWN_FLASH, 0.4)
    combat.fx.shake(Fx.SHAKE_HEAVY, 0.4)
    var final_info := {"from": int(flavour.get("phase", 0)), "seconds": float(flavour.get("phase_time", 999.0)),
        "no_hit": not bool(flavour.get("phase_hurt", true))}
    _rate_phase(final_info, definition_id)
    var seconds: Array = cfg.get("clock_seconds", [20, 5])
    var bonus: float = float(seconds[0]) + float(seconds[1]) * float(maxi(0, RunState.depth - 1))
    var earned: float = RunState.add_time(bonus, "boss_down") if RunState.outcome == "running" else 0.0
    var ratings := 0.0
    var show = game.show_director
    if show != null:
        var result: Dictionary = show.score("boss_down", {"enemy": definition_id},
            1.0 + float(cfg.get("per_clean_phase", 0.5)) * float(_clean_phases), true)
        ratings = float(result.get("points", 0.0))
    last_down = {"seconds": fight_time, "time_bonus": earned, "ratings": ratings,
        "clean_phases": _clean_phases, "melee": String(flavour.get("slot", "")) == "melee"}
    fighting = false
    down_moment = true
    if game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner("BOSS DOWN", BANNER_DOWN, "+%ds ON THE CLOCK  |  LOOT BOX DROPPED" % int(round(earned)))
    Events.boss_down.emit(definition_id, last_down.duplicate())
    return last_down


func _on_miniboss_spotted(_instance_id: String, definition_id: String) -> void:
    var name: String = _name_of(definition_id)
    if game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner("MINI-BOSS", BANNER_MINI, name.to_upper())
    Events.announcement_requested.emit("miniboss_spotted", {"enemy": name})


func _name_of(definition_id: String) -> String:
    return String(game.catalogue.get("enemies", {}).get(definition_id, {}).get("name", definition_id))
