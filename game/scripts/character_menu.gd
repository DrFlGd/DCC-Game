extends CanvasLayer
## Modal UI; gameplay is frozen by Game (LEVEL_UP / PAUSED states) while this
## overlay is visible. Scores and context come from RunState via game.gd.
## Esc toggles pause; a level-up card must be picked before combat resumes.
## Gameplay rework PR 6: the level-up overlay (mode "level_up") is a pick 1 of
## 3 (show_perk_pick: cards from PerkOffers via Game). Each card shows its
## kind and rarity colour, name, build tags, effect lines, the stack it
## brings and a synergy hint ("COMPLETES: Powder Keg" / "TOWARD: ..."). A
## pick emits perk_picked(index); the reroll button emits
## perk_reroll_requested (Game spends the credits and re-offers). The stat
## allocation screen is gone: stats rise by themselves (RunState
## auto_stat_growth). The pause menu's Skills page lists learned skills and
## binds actives to the two ability slots (the active item lives there too);
## banked skill points (none by default any more) are spent there.
## Wave 3C: fully gamepad / keyboard operable. Every page focuses a control
## when it opens; B (ui_cancel that is not `pause`) goes back to the overview
## or resumes from it; a focused list (achievements, inventory) scrolls with
## up / down before focus moves on. Text follows text_scale, the panel turns
## black and white in high contrast, and key names come from the live bindings
## for the last-used device (InputBindings).
signal resume_requested
## PR 6 level-up: card `index` of the current offer was picked.
signal perk_picked(index: int)
## PR 6 level-up: the reroll button (Game checks the cost and the limit).
signal perk_reroll_requested
signal resolution_requested(size: Vector2i)
## Pause -> Settings: Game opens the shared settings screen above this menu.
signal settings_requested
## Pause -> Abandon run -> confirm: Game ends the run as "abandoned".
signal abandon_requested
## Level-up overlay or Skills page: learn one rank of `skill_id` (Game calls
## SkillSystem.learn and then update_context).
signal skill_learn_requested(skill_id: String)
## Skills page: bind learned active skill `skill_id` to `slot` (0-based).
signal skill_slot_requested(skill_id: String, slot: int)

const RPG = preload("res://scripts/rpg_rules.gd")
const Achievements = preload("res://scripts/core/achievements.gd")
const Profile = preload("res://scripts/core/profile.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Accessibility = preload("res://scripts/core/accessibility.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")
## Ability slot actions (SkillSystem.SLOT_ACTIONS), for live key names.
const SLOT_ACTIONS := ["ability_1", "ability_2"]
## Pixels one up / down press scrolls a focused list.
const SCROLL_STEP := 48
## Kept as an alias so callers and tests can keep using CharacterMenu's name;
## the list itself lives in settings.gd.
const RESOLUTION_PRESETS = Settings.RESOLUTION_PRESETS
const SLOT_KEYS := ["Q", "F"]
## PR 6 card colours by rarity (Inventory.RARITY_COLORS) and by card kind.
const RARITY_COLORS := {"common": Color("#d4d4d4"), "uncommon": Color("#6fd36f"),
    "rare": Color("#5aa8ff"), "epic": Color("#c77dff"), "legendary": Color("#ffb347"),
    "sponsored": Color("#ff7ad9")}
const KIND_LABELS := {"perk": "PERK", "stats": "STAT PACKAGE", "skill": "SKILL RANK"}
const SYNERGY_HINT := Color("#7dffd4")
const CARD_WIDTH := 172.0
const CARD_HEIGHT := 206.0
const ABILITY_NAMES := {
    "STR": "Strength", "DEX": "Dexterity", "CON": "Constitution",
    "INT": "Intelligence", "WIS": "Wisdom", "CHA": "Charisma"
}

var mode := "closed"
var page := "overview"
var scores: Dictionary = {}
var context: Dictionary = {}
## PR 6 level-up offer: the cards and {level, growth, picks_left,
## reroll_cost, can_reroll, rerolls_left, credits}.
var cards: Array = []
var offer_info: Dictionary = {}
var selected_resolution := Settings.DEFAULT_RESOLUTION
var current_resolution := Settings.DEFAULT_RESOLUTION
var resolution_feedback := ""
var overlay: Control
var center: CenterContainer


func _ready() -> void:
    layer = 10
    overlay = Control.new()
    overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    overlay.mouse_filter = Control.MOUSE_FILTER_STOP
    add_child(overlay)
    var dim := ColorRect.new()
    dim.color = Color(0.015, 0.025, 0.045, 0.86)
    dim.mouse_filter = Control.MOUSE_FILTER_STOP
    dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    overlay.add_child(dim)
    center = CenterContainer.new()
    center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    center.mouse_filter = Control.MOUSE_FILTER_IGNORE
    overlay.add_child(center)
    overlay.visible = false


func is_open() -> bool:
    return mode != "closed"


## Wave 3C: list scrolling and B on the pause pages (see the class comment).
func _input(event: InputEvent) -> void:
    if mode == "closed" or overlay == null or not overlay.visible:
        return
    var focused: Control = get_viewport().gui_get_focus_owner()
    if focused is ScrollContainer and center.is_ancestor_of(focused):
        var scroll := focused as ScrollContainer
        var limit: float = maxf(0.0, scroll.get_v_scroll_bar().max_value - scroll.size.y)
        if event.is_action_pressed("ui_down", true) and scroll.scroll_vertical < int(limit):
            scroll.scroll_vertical = mini(int(limit), scroll.scroll_vertical + SCROLL_STEP)
            get_viewport().set_input_as_handled()
            return
        if event.is_action_pressed("ui_up", true) and scroll.scroll_vertical > 0:
            scroll.scroll_vertical = maxi(0, scroll.scroll_vertical - SCROLL_STEP)
            get_viewport().set_input_as_handled()
            return
    if event.is_action_pressed("ui_cancel") and not event.is_action_pressed("pause"):
        if go_back():
            get_viewport().set_input_as_handled()


## B: a pause sub-page returns to the overview; the overview resumes the game.
## The level-up overlay ignores it. Returns true when something happened.
func go_back() -> bool:
    if mode != "pause":
        return false
    if page != "overview":
        _open_overview_page()
    else:
        _resume()
    return true


## Live key name of `action` for the last-used device.
static func key_name(action: String) -> String:
    return InputBindings.hint(action)


## Explicit left / right neighbours along a row of buttons (wrapping), so the
## D-pad walks the row instead of jumping to a wider control below it.
static func link_row(row: Container) -> void:
    var buttons: Array = []
    for child in row.get_children():
        if child is Control and (child as Control).focus_mode != Control.FOCUS_NONE:
            buttons.append(child)
    for i in range(buttons.size()):
        var here: Control = buttons[i]
        here.focus_neighbor_left = here.get_path_to(buttons[(i - 1 + buttons.size()) % buttons.size()])
        here.focus_neighbor_right = here.get_path_to(buttons[(i + 1) % buttons.size()])


## Focusable list wrapper so a gamepad can scroll it (see _input).
func _focus_scroll(scroll: ScrollContainer) -> void:
    scroll.name = "scroll"
    scroll.focus_mode = Control.FOCUS_ALL


func close_menu() -> void:
    mode = "closed"
    overlay.visible = false


func show_pause(new_scores: Dictionary, new_context: Dictionary) -> void:
    scores = new_scores.duplicate(true)
    context = new_context.duplicate(true)
    mode = "pause"
    page = "overview"
    current_resolution = Vector2i(new_context.get("window_size", Settings.DEFAULT_RESOLUTION))
    selected_resolution = current_resolution if RESOLUTION_PRESETS.has(current_resolution) else Settings.DEFAULT_RESOLUTION
    resolution_feedback = ""
    _refresh()


## PR 6: opens (or refreshes) the level-up pick with `new_cards` (see the
## class comment) and `info`.
func show_perk_pick(new_cards: Array, info: Dictionary, new_context: Dictionary = {}) -> void:
    cards = new_cards.duplicate(true)
    offer_info = info.duplicate(true)
    if not new_context.is_empty():
        context = new_context.duplicate(true)
    mode = "level_up"
    _refresh()


## Picks card `index` of the open offer. Returns false when there is none.
func pick_card(index: int) -> bool:
    if mode != "level_up" or index < 0 or index >= cards.size():
        return false
    perk_picked.emit(index)
    return true


## Asks Game for a reroll. Returns false when the offer cannot reroll.
func request_reroll() -> bool:
    if mode != "level_up" or not bool(offer_info.get("can_reroll", false)):
        return false
    perk_reroll_requested.emit()
    return true


## Replaces the context (Game calls it after a skill pick or slot change)
## (the level-up cards stay). The page is rebuilt next frame,
## because the request usually comes from one of its own buttons.
func update_context(new_context: Dictionary) -> void:
    context = new_context.duplicate(true)
    if is_inside_tree() and mode != "closed":
        call_deferred("_refresh")


## SkillSystem.describe() from the context ({} when Game passed none).
func skill_view() -> Dictionary:
    return context.get("skills", {})


## Banked skill points.
func skill_points() -> int:
    return int(skill_view().get("points", 0))


## Ids of the skills that can take a rank now.
func learnable_skills() -> Array:
    var result: Array = []
    for entry in skill_view().get("skills", []):
        if bool(entry.get("learnable", false)):
            result.append(String(entry["id"]))
    return result


## Asks Game to learn one rank of `skill_id` (level-up overlay or Skills page).
## Returns false when the skill is not learnable now.
func pick_skill(skill_id: String) -> bool:
    if mode == "closed" or not learnable_skills().has(skill_id):
        return false
    skill_learn_requested.emit(skill_id)
    return true


## Skills page: asks Game to bind `skill_id` to `slot`.
func assign_skill_slot(skill_id: String, slot: int) -> void:
    if mode == "pause":
        skill_slot_requested.emit(skill_id, slot)


func _resume() -> void:
    if mode != "pause":
        return
    close_menu()
    resume_requested.emit()


func _select_resolution(index: int) -> void:
    if mode != "pause" or index < 0 or index >= RESOLUTION_PRESETS.size():
        return
    selected_resolution = RESOLUTION_PRESETS[index]


func _apply_resolution() -> void:
    if mode != "pause" or not RESOLUTION_PRESETS.has(selected_resolution):
        return
    resolution_requested.emit(selected_resolution)
    resolution_feedback = "Requested %d × %d (windowed)" % [
        selected_resolution.x, selected_resolution.y
    ]
    _refresh()


func _open_character_page() -> void:
    if mode == "pause":
        page = "character"
        _refresh()


func _open_overview_page() -> void:
    if mode == "pause":
        page = "overview"
        _refresh()


func _open_abandon_page() -> void:
    if mode == "pause":
        page = "abandon"
        _refresh()


func _confirm_abandon() -> void:
    if mode == "pause" and page == "abandon":
        close_menu()
        abandon_requested.emit()


## Rebuilds the current page (Game calls it when the settings screen closes so
## focus returns here).
func refresh() -> void:
    _refresh()


func _refresh() -> void:
    if not is_inside_tree() or mode == "closed":
        return
    overlay.visible = true
    # Keyboard / gamepad focus survives a rebuild when the same control exists.
    var focused: Control = get_viewport().gui_get_focus_owner()
    var focus_name: String = String(focused.name) if focused != null \
        and center.is_ancestor_of(focused) else ""
    for node in center.get_children():
        center.remove_child(node)
        node.queue_free()
    var panel := PanelContainer.new()
    panel.custom_minimum_size = Vector2(560, 0)
    var style := StyleBoxFlat.new()
    style.bg_color = Color("#000000") if Accessibility.high_contrast() else Color("#172333")
    style.border_color = Color.WHITE if Accessibility.high_contrast() else Color("#d5b978")
    style.set_border_width_all(1)
    style.set_corner_radius_all(4)
    panel.add_theme_stylebox_override("panel", style)
    center.add_child(panel)

    var padding := MarginContainer.new()
    padding.add_theme_constant_override("margin_left", 12)
    padding.add_theme_constant_override("margin_right", 12)
    padding.add_theme_constant_override("margin_top", 7)
    padding.add_theme_constant_override("margin_bottom", 7)
    panel.add_child(padding)
    var content := VBoxContainer.new()
    content.add_theme_constant_override("separation", 3)
    # D-16: at 125 % / 150 % text a page can outgrow the 360 px canvas, so the
    # whole page scrolls inside a panel as tall as the screen allows.
    if Accessibility.text_scale() > 1.0:
        var page_scroll := ScrollContainer.new()
        page_scroll.name = "page_scroll"
        page_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
        page_scroll.follow_focus = true
        page_scroll.custom_minimum_size = Vector2(0, get_viewport().get_visible_rect().size.y - 32.0)
        content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        padding.add_child(page_scroll)
        page_scroll.add_child(content)
    else:
        padding.add_child(content)

    if mode == "level_up":
        _level_up_content(content)
    elif page == "character":
        _character_content(content)
    elif page == "abandon":
        _abandon_content(content)
    elif page == "achievements":
        _achievements_content(content)
    elif page == "inventory":
        _inventory_content(content)
    elif page == "skills":
        _skills_content(content)
    else:
        _pause_content(content)
    if focus_name != "":
        var again: Node = panel.find_child(focus_name, true, false)
        if again is Control and (again as Control).focus_mode != Control.FOCUS_NONE \
                and not (again is BaseButton and (again as BaseButton).disabled):
            (again as Control).grab_focus()


func _level_up_content(content: VBoxContainer) -> void:
    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", 10)
    content.add_child(head)
    head.add_child(_text("LEVEL UP!  Level %d" % int(offer_info.get("level", context.get("level", 1))),
        16, Color("#f6d48d")))
    var growth: String = String(offer_info.get("growth", ""))
    if growth != "":
        var grew := _text(growth, 9, Color("#a9e7c5"))
        grew.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        head.add_child(grew)
    var picks: int = int(offer_info.get("picks_left", 1))
    content.add_child(_text("Pick one%s. Combat and the collapse clock are frozen." % (
        "  (%d picks waiting)" % picks if picks > 1 else ""), 8, Color("#c5dee4")))
    var row := HBoxContainer.new()
    row.name = "cards"
    row.add_theme_constant_override("separation", 6)
    content.add_child(row)
    var first: Button = null
    for i in range(cards.size()):
        var button: Button = _card_button(cards[i], i)
        row.add_child(button)
        if first == null:
            first = button
    link_row(row)
    var footer := HBoxContainer.new()
    footer.add_theme_constant_override("separation", 8)
    content.add_child(footer)
    var cost: int = int(offer_info.get("reroll_cost", 0))
    var reroll := _button("Reroll  (%d cr, %d left)" % [cost, int(offer_info.get("rerolls_left", 0))],
        Callable(self, "request_reroll"))
    reroll.name = "reroll"
    reroll.disabled = not bool(offer_info.get("can_reroll", false))
    footer.add_child(reroll)
    var hint: String = "%d credits" % int(offer_info.get("credits", 0))
    if int(offer_info.get("rerolls_left", 0)) <= 0:
        hint += "  •  reroll used"
    elif int(offer_info.get("credits", 0)) < cost:
        hint += "  •  not enough credits to reroll"
    var label := _text(hint, 8, Color("#9eb8c4"))
    label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    footer.add_child(label)
    for i in range(cards.size()):
        var card: Node = row.get_child(i)
        if card is Control:
            (card as Control).focus_neighbor_bottom = (card as Control).get_path_to(reroll)
    reroll.focus_neighbor_top = reroll.get_path_to(first) if first != null else NodePath("")
    if first != null:
        first.grab_focus()


## One level-up card: a focusable button framed in the rarity colour.
func _card_button(card: Dictionary, index: int) -> Button:
    var rarity: String = String(card.get("rarity", "common"))
    var tint: Color = RARITY_COLORS.get(rarity, Color.WHITE)
    var button := Button.new()
    button.name = "card_%d" % index
    # Grows at most 12 % with larger text (which drops the flavour line), so
    # the cards and the reroll still fit the 640x360 canvas.
    button.custom_minimum_size = Vector2(CARD_WIDTH,
        CARD_HEIGHT * minf(Accessibility.text_scale(), 1.12))
    button.pressed.connect(Callable(self, "pick_card").bind(index))
    for state in ["normal", "hover", "pressed", "focus", "disabled"]:
        var box := StyleBoxFlat.new()
        box.bg_color = Color("#000000") if Accessibility.high_contrast() else Color("#0f1a27")
        if state == "hover" or state == "focus":
            box.bg_color = Color("#1c2b3e") if not Accessibility.high_contrast() else Color("#202020")
        box.border_color = tint if state != "focus" else Color.WHITE
        box.set_border_width_all(1 if state == "normal" or state == "disabled" else 2)
        box.set_corner_radius_all(3)
        if state == "focus":
            box.draw_center = false
        button.add_theme_stylebox_override(state, box)
    var margin := MarginContainer.new()
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    for side in ["left", "right", "top", "bottom"]:
        margin.add_theme_constant_override("margin_" + side, 6)
    button.add_child(margin)
    var body := VBoxContainer.new()
    body.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_theme_constant_override("separation", 2)
    margin.add_child(body)
    var kind: String = String(card.get("kind", "perk"))
    # A rarity strip across the top of the card.
    var strip := ColorRect.new()
    strip.color = tint
    strip.custom_minimum_size = Vector2(CARD_WIDTH - 12.0, 3)
    strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.add_child(strip)
    var banner := "%s %s" % [rarity.to_upper(), KIND_LABELS.get(kind, kind.to_upper())]
    if kind != "perk":
        banner = String(KIND_LABELS.get(kind, kind.to_upper()))
    body.add_child(_card_text(banner, 7, tint))
    var title := _card_text(String(card.get("name", "")), 11, Color.WHITE)
    body.add_child(title)
    var tags: Array = card.get("tags", [])
    if not tags.is_empty():
        body.add_child(_card_text(" • ".join(PackedStringArray(tags)).to_upper(), 7, Color("#b9c8d6")))
    var detail: PackedStringArray = []
    match kind:
        "stats":
            detail.append(String(card.get("description", "")))
            for line in card.get("lines", []):
                detail.append(String(line))
        "skill":
            detail.append("Rank %d. %s" % [int(card.get("rank", 1)), String(card.get("description", ""))])
            for line in card.get("lines", []):
                detail.append(String(line))
        _:
            for line in card.get("lines", []):
                detail.append(String(line))
    body.add_child(_card_text("\n".join(detail), 8, Color("#dfe8ef")))
    # The perk's flavour line, muted, fills the middle of the card (left out
    # with larger text, so the three cards and the reroll still fit 640x360).
    var show_flavour: bool = kind == "perk" and Accessibility.text_scale() <= 1.0
    var flavour := _card_text(String(card.get("description", "")) if show_flavour else "", 7,
        Color("#7f93a6"))
    flavour.size_flags_vertical = Control.SIZE_EXPAND_FILL
    body.add_child(flavour)
    var completes: Array = card.get("completes", [])
    var advances: Array = card.get("advances", [])
    if not completes.is_empty():
        body.add_child(_card_text("COMPLETES: " + ", ".join(PackedStringArray(completes)), 8,
            SYNERGY_HINT))
    elif not advances.is_empty():
        body.add_child(_card_text("TOWARD: " + ", ".join(PackedStringArray(advances)), 7,
            Color(SYNERGY_HINT, 0.7)))
    if kind == "perk" and int(card.get("stack_max", 1)) > 1:
        body.add_child(_card_text("stack %d/%d" % [int(card.get("stack", 1)), int(card.get("stack_max", 1))],
            7, Color("#8ea3b3")))
    return button


## Sort key of a synergy row: active ones first (0), then by missing tags.
static func _synergy_rank(entry: Dictionary) -> int:
    if bool(entry.get("active", false)):
        return 0
    var missing := 0
    for tag in entry.get("requires", []):
        if not Array(entry.get("have", [])).has(tag):
            missing += 1
    return missing


func _card_text(value: String, font_size: int, color: Color) -> Label:
    var label := _text(value, font_size, color)
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.custom_minimum_size.x = CARD_WIDTH - 12.0
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return label


## One row per skill (name, rank X/Y, kind, cost, description, next rank or
## the locked reason; unlearnable rows greyed). `with_slots` adds slot buttons
## for learned actives (Skills page). Returns the first enabled pick button.
func _skill_list(content: VBoxContainer, height: float, with_slots: bool) -> Button:
    var first: Button = null
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2(536, height)
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    scroll.follow_focus = true
    content.add_child(scroll)
    var rows := VBoxContainer.new()
    rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rows.add_theme_constant_override("separation", 2)
    scroll.add_child(rows)
    var entries: Array = skill_view().get("skills", [])
    if entries.is_empty():
        rows.add_child(_text("No skills on file. The System is still drafting the paperwork.", 8,
            Color("#8ea3b3")))
    for entry in entries:
        var id: String = String(entry["id"])
        var rank: int = int(entry.get("rank", 0))
        var max_rank: int = int(entry.get("max_rank", 1))
        var learnable: bool = bool(entry.get("learnable", false))
        var reason: String = String(entry.get("reason", ""))
        var row := HBoxContainer.new()
        row.add_theme_constant_override("separation", 5)
        rows.add_child(row)
        var label := "Learn" if rank == 0 else "Rank up"
        if rank >= max_rank:
            label = "Maxed"
        elif not learnable and reason != "points":
            label = "Locked"
        var pick := _button(label, Callable(self, "pick_skill").bind(id))
        pick.name = "learn_" + id
        pick.custom_minimum_size.x = 52
        pick.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
        pick.disabled = not learnable
        row.add_child(pick)
        if learnable and first == null:
            first = pick
        var info := VBoxContainer.new()
        info.add_theme_constant_override("separation", 0)
        info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        row.add_child(info)
        var kind: String = String(entry.get("kind", "passive"))
        var heading := "%s   rank %d/%d   %s   cost %d" % [String(entry.get("name", id)), rank,
            max_rank, kind, int(entry.get("cost", 1))]
        if kind == "active":
            heading += "   %d stamina, %.1fs" % [int(entry.get("stamina_cost", 0)),
                float(entry.get("cooldown", 0.0))]
            if int(entry.get("slot", -1)) >= 0:
                heading += "   [%s]" % key_name(SLOT_ACTIONS[int(entry["slot"])]) \
                    if int(entry["slot"]) < SLOT_ACTIONS.size() else SLOT_KEYS[int(entry["slot"])]
        var color := Color("#a9e7c5") if rank > 0 else (Color.WHITE if learnable else Color("#7d8b99"))
        info.add_child(_text(heading, 9, color))
        var lines: PackedStringArray = [String(entry.get("description", ""))]
        if rank >= max_rank:
            lines.append("Now: " + ", ".join(PackedStringArray(entry.get("effects", []))))
        elif not entry.get("next", []).is_empty():
            lines.append(("Next: " if rank > 0 else "Rank 1: ") + ", ".join(PackedStringArray(entry["next"])))
        if not learnable and String(entry.get("detail", "")) != "" and rank < max_rank:
            lines.append("Locked: " + String(entry["detail"]) if reason != "points"
                else String(entry["detail"]))
        var detail := _text("\n".join(lines), 8, Color("#8ea3b3") if learnable or rank > 0
            else Color("#66737f"))
        detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        detail.custom_minimum_size.x = 460
        info.add_child(detail)
        if with_slots and kind == "active" and rank > 0:
            var slot_row := HBoxContainer.new()
            slot_row.add_theme_constant_override("separation", 4)
            info.add_child(slot_row)
            for slot in range(skill_view().get("slots", []).size()):
                var bind := _button("Ability %d [%s]" % [slot + 1, key_name(SLOT_ACTIONS[slot]) if slot < SLOT_ACTIONS.size()
                    else str(slot + 1)], Callable(self, "assign_skill_slot").bind(id, slot))
                bind.name = "slot_%d_%s" % [slot, id]
                bind.custom_minimum_size.y = roundf(17.0 * Accessibility.text_scale())
                bind.disabled = int(entry.get("slot", -1)) == slot
                slot_row.add_child(bind)
    return first


func _pause_content(content: VBoxContainer) -> void:
    content.add_child(_text("PAUSED", 17, Color("#f6d48d")))
    content.add_child(_text("Floor %d/%d  •  Room %d  •  Collapse %s (%s)" % [
        int(context.get("depth", 1)), int(context.get("target_depth", 6)),
        int(context.get("room_id", 0)),
        preload("res://scripts/collapse_policy.gd").format(float(context.get("clock", 0.0))),
        "per room" if String(context.get("clock_mode", "")) == "per_room" else "paused"],
        10, Color("#d2e0e8")))
    content.add_child(_text("Level %d    XP %d    HP %d/%d    AC %d" % [
        int(context.get("level", 1)), int(context.get("xp", 0)),
        int(context.get("hp", 1)), int(context.get("max_hp", 1)),
        int(context.get("ac", 10))], 12, Color.WHITE))
    content.add_child(_button("View character stats", Callable(self, "_open_character_page")))
    # The browser build fills the page; window resolution does not apply there.
    var resolution_row: HBoxContainer = null
    if not OS.has_feature("web"):
        content.add_child(_text("DISPLAY RESOLUTION (windowed)", 9, Color("#f6d48d")))
        resolution_row = HBoxContainer.new()
        resolution_row.add_theme_constant_override("separation", 6)
        content.add_child(resolution_row)
        var selector := OptionButton.new()
        selector.custom_minimum_size = Vector2(150, 20)
        selector.add_theme_font_size_override("font_size", Accessibility.px(9))
        for resolution in RESOLUTION_PRESETS:
            selector.add_item("%d × %d" % [resolution.x, resolution.y])
        selector.select(RESOLUTION_PRESETS.find(selected_resolution))
        selector.item_selected.connect(_select_resolution)
        resolution_row.add_child(selector)
        var apply := _button("Apply resolution", Callable(self, "_apply_resolution"))
        resolution_row.add_child(apply)
        content.add_child(_text("Current: %d × %d  |  640 × 360 canvas, rooms stay 36 × 20 tiles" % [
            current_resolution.x, current_resolution.y
        ], 8, Color("#9eb8c4")))
        if not resolution_feedback.is_empty():
            content.add_child(_text(resolution_feedback, 8, Color("#a9e7c5")))
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    content.add_child(row)
    row.add_child(_button("Inventory", Callable(self, "_open_inventory_page")))
    var banked: int = skill_points()
    row.add_child(_button("Skills (%d)" % banked if banked > 0 else "Skills",
        Callable(self, "_open_skills_page")))
    row.add_child(_button("Settings", func(): settings_requested.emit()))
    row.add_child(_button("Achievements", Callable(self, "_open_achievements_page")))
    row.add_child(_button("Abandon run", Callable(self, "_open_abandon_page")))
    var resume := _button("Resume game  (%s)" % key_name("pause"), Callable(self, "_resume"))
    resume.name = "resume"
    content.add_child(resume)
    link_row(row)
    if resolution_row != null:
        link_row(resolution_row)
    content.add_child(_text("%s: move   %s: aim   %s: shoot   %s: melee   %s: dodge   %s / %s: abilities   %s: consumable   %s" % [
        InputBindings.move_hint(), InputBindings.aim_hint(), key_name("fire"), key_name("melee"),
        key_name("dodge"), key_name("ability_1"), key_name("ability_2"), key_name("use_consumable"),
        "B: back" if InputBindings.is_gamepad() else "Esc: back"], 8, Color("#9eb8c4")))
    resume.grab_focus()


func _abandon_content(content: VBoxContainer) -> void:
    content.add_child(_text("ABANDON RUN?", 16, Color("#f6d48d")))
    content.add_child(_text("The run ends here and counts as a failure. The dungeon keeps the floor.",
        9, Color("#c5dee4")))
    var back := _button("No, keep crawling", Callable(self, "_open_overview_page"))
    content.add_child(back)
    content.add_child(_button("Yes, abandon this run", Callable(self, "_confirm_abandon")))
    back.grab_focus()


func _character_content(content: VBoxContainer) -> void:
    content.add_child(_text("CHARACTER STATS", 16, Color("#f6d48d")))
    content.add_child(_text("Level %d  •  XP %d/%s  •  Proficiency +%d" % [
        int(context.get("level", 1)), int(context.get("xp", 0)),
        str(context.get("next_xp", "?")), int(context.get("proficiency", 2))],
        9, Color("#c5dee4")))
    content.add_child(_text("HP %d/%d    AC %d    STR melee %+d    DEX ranged %+d" % [
        int(context.get("hp", 1)), int(context.get("max_hp", 1)),
        int(context.get("ac", 10)), int(context.get("melee_bonus", 0)),
        int(context.get("ranged_bonus", 0))], 9, Color("#dae3e9")))
    var grid := GridContainer.new()
    grid.columns = 2
    grid.add_theme_constant_override("h_separation", 18)
    grid.add_theme_constant_override("v_separation", 3)
    content.add_child(grid)
    for ability in RPG.ABILITIES:
        var score: int = int(scores.get(ability, 10))
        grid.add_child(_text("%s   %s" % [ability, ABILITY_NAMES[ability]], 10,
            Color.WHITE))
        grid.add_child(_text("%d    modifier %+d" % [score, RPG.modifier(score)],
            10, Color("#a9e7c5")))
    var back := _button("Back to pause menu", Callable(self, "_open_overview_page"))
    content.add_child(back)
    content.add_child(_button("Resume game  (%s)" % key_name("pause"), Callable(self, "_resume")))
    back.grab_focus()


## Achievements page (Wave 2G): every definition, unlocked ones from the profile.
func _open_achievements_page() -> void:
    if mode == "pause":
        page = "achievements"
        _refresh()


func _achievements_content(content: VBoxContainer) -> void:
    var definitions: Array = Achievements.default_definitions()
    var unlocked: Dictionary = Profile.unlocked()
    var earned := 0
    for definition in definitions:
        if unlocked.has(String(definition.get("id", ""))):
            earned += 1
    content.add_child(_text("ACHIEVEMENTS   %d / %d" % [earned, definitions.size()], 16,
        Color("#f6d48d")))
    var scroll := ScrollContainer.new()
    _focus_scroll(scroll)
    scroll.custom_minimum_size = Vector2(536, 214)
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    content.add_child(scroll)
    var rows := VBoxContainer.new()
    rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rows.add_theme_constant_override("separation", 1)
    scroll.add_child(rows)
    for definition in definitions:
        var got: bool = unlocked.has(String(definition.get("id", "")))
        var hidden: bool = not got and bool(definition.get("secret", false))
        rows.add_child(_text("%s  %s" % ["[x]" if got else "[  ]",
            "???" if hidden else String(definition.get("title", ""))], 10,
            Color("#a9e7c5") if got else Color("#b4c4d2")))
        var detail := _text("Classified until earned." if hidden else String(
            definition.get("quip" if got else "description", "")), 8,
            Color("#e2c78e") if got else Color("#8ea3b3"))
        detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        detail.custom_minimum_size.x = 520
        rows.add_child(detail)
    content.add_child(_button("Back to pause menu", Callable(self, "_open_overview_page")))
    content.add_child(_button("Resume game  (%s)" % key_name("pause"), Callable(self, "_resume")))
    scroll.grab_focus()


## Inventory page (Wave 2B): weapons, active item, passives with stack counts,
## the consumable belt and credits, from context["inventory"]
## (Inventory.describe(), passed in by Game so this script stays autoload-free).
func _open_inventory_page() -> void:
    if mode == "pause":
        page = "inventory"
        _refresh()


func _inventory_content(content: VBoxContainer) -> void:
    var view: Dictionary = context.get("inventory", {})
    var synergies: Array = context.get("synergies", [])
    var live := 0
    for entry in synergies:
        if bool(entry.get("active", false)):
            live += 1
    content.add_child(_text("INVENTORY   %d credits   •   %d perks   •   %d/%d synergies" % [
        int(view.get("credits", 0)), view.get("passives", []).size(), live, synergies.size()], 14,
        Color("#f6d48d")))
    var scroll := ScrollContainer.new()
    _focus_scroll(scroll)
    scroll.custom_minimum_size = Vector2(536, 226)
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    content.add_child(scroll)
    var rows := VBoxContainer.new()
    rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    rows.add_theme_constant_override("separation", 1)
    scroll.add_child(rows)
    for slot in [["melee", "Melee [%s]" % key_name("melee")], ["ranged", "Ranged [%s]" % key_name("fire")]]:
        var entry: Dictionary = view.get(slot[0], {})
        _inventory_row(rows, "%s: %s" % [slot[1], String(entry.get("name", "(empty)"))], entry)
    # PR 6: the two ability slots (skills or the active item) and one consumable.
    var slots: Array = skill_view().get("slots", [])
    for i in range(slots.size()):
        var entry: Dictionary = slots[i]
        var name: String = String(entry.get("name", "")) if String(entry.get("id", "")) != "" else "(empty)"
        var suffix := ""
        if String(entry.get("kind", "")) == "item":
            suffix = "   item, %d/%d charges" % [int(entry.get("charges", 0)), int(entry.get("max_charges", 1))]
        elif String(entry.get("kind", "")) == "skill":
            suffix = "   skill, %d stamina" % int(entry.get("stamina_cost", 0))
        rows.add_child(_text("Ability %d [%s]: %s%s" % [i + 1, key_name(SLOT_ACTIONS[i])
            if i < SLOT_ACTIONS.size() else str(i + 1), name, suffix], 10, Color.WHITE))
    var belt: Array = view.get("consumables", [])
    if belt.is_empty():
        rows.add_child(_text("Consumable [%s]: (empty)" % key_name("use_consumable"), 10, Color.WHITE))
    for entry in belt:
        _inventory_row(rows, "Consumable [%s]: %s  x%d/%d" % [key_name("use_consumable"),
            String(entry["name"]), int(entry["count"]), int(entry.get("stack_max", 1))], entry)
    rows.add_child(_text("SYNERGIES  (each tag from a different perk)", 9, Color("#f6d48d")))
    # Active synergies first, then the ones closest to switching on.
    var ordered: Array = synergies.duplicate()
    ordered.sort_custom(func(a, b): return _synergy_rank(a) < _synergy_rank(b))
    for entry in ordered:
        var on: bool = bool(entry.get("active", false))
        var need: PackedStringArray = []
        for tag in entry.get("requires", []):
            need.append(("+" if Array(entry.get("have", [])).has(tag) else "-") + String(tag))
        rows.add_child(_text("%s %s   %s" % ["[ON]" if on else "[  ]", String(entry.get("name", "")),
            "  ".join(need)], 9, SYNERGY_HINT if on else Color("#b4c4d2")))
        var detail := _text(String(entry.get("description", "")), 8,
            Color("#a9d8c8") if on else Color("#7d8b99"))
        detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        detail.custom_minimum_size.x = 520
        rows.add_child(detail)
    rows.add_child(_text("PERKS", 9, Color("#f6d48d")))
    var passives: Array = view.get("passives", [])
    if passives.is_empty():
        rows.add_child(_text("None yet. Level up or loot a perk. The sponsors are watching.", 8,
            Color("#8ea3b3")))
    for entry in passives:
        var tags: Array = entry.get("tags", [])
        _inventory_row(rows, "%s  x%d/%d   %s" % [String(entry["name"]), int(entry["count"]),
            int(entry.get("stack_max", 1)), ("[" + ", ".join(PackedStringArray(tags)) + "]")
            if not tags.is_empty() else ""], entry)
    content.add_child(_button("Back to pause menu", Callable(self, "_open_overview_page")))
    content.add_child(_button("Resume game  (%s)" % key_name("pause"), Callable(self, "_resume")))
    scroll.grab_focus()


## Skills page (Wave 2F): banked points, slot bindings, then every skill with
## its rank; banked points are spent here exactly as on the level-up overlay.
func _open_skills_page() -> void:
    if mode == "pause":
        page = "skills"
        _refresh()


func _skills_content(content: VBoxContainer) -> void:
    var view: Dictionary = skill_view()
    var points: int = skill_points()
    content.add_child(_text("SKILLS   %d point%s banked" % [points, "" if points == 1 else "s"], 16,
        Color("#f6d48d")))
    var parts: PackedStringArray = []
    for entry in view.get("slots", []):
        parts.append("[%s] %s" % [String(entry.get("key", "?")),
            String(entry["name"]) if String(entry.get("id", "")) != "" else "empty"])
    content.add_child(_text("Ability slots:  " + "    ".join(parts) if not parts.is_empty()
        else "Ability slots: none", 9, Color("#c5dee4")))
    content.add_child(_text("Skill ranks come from level-up cards. An active item always keeps one slot.",
        8, Color("#8ea3b3")))
    var first: Button = _skill_list(content, 196.0, true)
    var back := _button("Back to pause menu", Callable(self, "_open_overview_page"))
    content.add_child(back)
    content.add_child(_button("Resume game  (%s)" % key_name("pause"), Callable(self, "_resume")))
    if first != null:
        first.grab_focus()
    else:
        back.grab_focus()


func _inventory_row(rows: VBoxContainer, heading: String, entry: Dictionary) -> void:
    rows.add_child(_text(heading, 10, entry.get("color", Color.WHITE)))
    if String(entry.get("description", "")) != "":
        var detail := _text(String(entry["description"]), 8, Color("#8ea3b3"))
        detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        detail.custom_minimum_size.x = 520
        rows.add_child(detail)


func _button(label: String, callback: Callable) -> Button:
    var button := Button.new()
    button.text = label
    button.custom_minimum_size.y = roundf(20.0 * Accessibility.text_scale())
    button.add_theme_font_size_override("font_size", Accessibility.px(9))
    button.pressed.connect(callback)
    return button


func _text(value: String, font_size: int, color: Color) -> Label:
    var label := Label.new()
    label.text = value
    label.add_theme_font_size_override("font_size", Accessibility.px(font_size))
    label.add_theme_color_override("font_color", color)
    if Accessibility.high_contrast():
        label.add_theme_constant_override("outline_size", Accessibility.OUTLINE)
        label.add_theme_color_override("font_outline_color", Accessibility.OUTLINE_COLOR)
    return label
