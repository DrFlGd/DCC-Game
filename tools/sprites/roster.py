"""The generated roster: one builder per sprite (all original designs).

Silhouette per role (STYLE_GUIDE.md section 5): chaser = low and long, ranged
= hunched with a visible launcher, tank = wide and armoured, charger = wedge
with a ram, zoner = round and spiked, summoner = fat with riders, support =
robed with a raised prop. Broadcast flavour: headsets, microphones, cue cards,
sponsor patches and red tally lights.
"""
import math
import os

import numpy as np
from PIL import Image, ImageDraw

from palette import ramp, rgb, rgba
from raster import box, ell, limb, rot_x, rot_y, rot_z
from rigs import (Model, biped, confetti, cue_card, eyes, headset, microphone, patch,
                  quadruped, tally)

V = np.array


def _death_fx(m, pose, spread, height, salt=0):
    confetti(m, pose, spread, height, salt)
    return m


# --- The crawler and the companion ----------------------------------------------------

# Half-width of the crawler's hips (px); the boxers' leg tubes start there.
HIP = 2.1


def crawler(pose):
    """The crawler (main-character restyle, after the owner's reference
    render): a muscular brawler with short dark hair and a patterned black
    bandana mask, a black leather zip vest with padded shoulders and a small
    Earth patch, a long black cape with a scarf collar, bare arms (a dark
    armoured gauntlet on the right hand, a tattoo on the left forearm),
    pink-white boxer shorts with red hearts, black knee pads and combat boots.
    At 16-20 px the read is: black cape and vest, skin arms, the pink boxers,
    the dark gauntlet, the dark mask, black boots."""
    m, j = biped(pose, {
        "leg": 5.6, "hip": HIP, "torso": (2.5, 3.5, 3.3), "head": 3.4, "arm": 5.0,
        "limb": 1.3, "skin": "skin", "top": "leather_black", "sleeve": "skin",
        "bottom": "boxers", "shin": "skin", "boots": "black",
    })
    chest, (trx, try_, trz) = j["chest"], j["torso"]
    leg, lr = j["leg"], j["limb"]
    hc, r = j["head"], j["head_r"]
    sway = abs(pose.walk) * 0.6 + 0.5 * pose.hurt
    # Long black cape behind the body, flaring toward the calves; it trails
    # a little further back while walking.
    shoulder_z = j["shoulder_z"]
    m.add(ell(V([-trx * 0.9 - 0.4 - sway * 0.5, 0, shoulder_z - 2.6]), (0.9, try_ * 1.18, 3.4),
              ramp("cloth_dark"), part="cape"))
    m.add(ell(V([-trx * 0.9 - 1.1 - sway, 0, 3.2]), (1.1, try_ * 1.42, 2.6),
              ramp("cloth_dark"), part="cape"))
    # Scarf collar of the cape and padded vest shoulders.
    m.add(ell(chest + V([0.0, 0, trz * 0.86]), (2.3, try_ * 0.92, 1.0), ramp("cloth_dark"),
              part="collar"))
    for side in (-1, 1):
        m.add(ell(V([0.0, side * try_ * 0.92, shoulder_z + 0.3]), (1.5, 1.3, 0.9),
                  ramp("leather_black"), part="pad%d" % side, gloss=True))
    # The zip and the small blue-green Earth patch on the left chest.
    for k in range(2):
        m.mark(chest + V([trx * 0.98, 0.0, 1.2 - k * 1.6]), "slate")
    m.mark(chest + V([trx * 0.9, -try_ * 0.45, 1.4]), "azure")
    m.mark(chest + V([trx * 0.9, -try_ * 0.45 - 0.9, 1.4]), "lime")
    # Boxers: a loose pink-white band from the waist to mid-thigh, with hearts.
    m.add(ell(V([0.1, 0, leg + 0.4]), (trx * 1.04, try_ * 1.04, 1.9), ramp("boxers"), part="boxers"))
    for side in (-1, 1):
        knee = j["knee_r"] if side == 1 else j["knee_l"]
        hip = V([0.0, side * HIP * 0.9, leg])
        m.add(limb(hip, hip + (knee - hip) * 0.72, lr * 1.5, ramp("boxers"), part="boxers"))
        m.mark(hip + (knee - hip) * 0.35 + V([lr * 1.3, side * 0.2, 0]), "scarlet")
        # Black armoured knee pads and boot shafts.
        m.add(ell(knee + V([0.55, 0, 0]), (0.95, 1.1, 1.15), ramp("leather_black"), part="kneepad%d" % side,
                  gloss=True))
    m.mark(V([trx * 1.0, 0.6, leg + 0.6]), "scarlet")
    m.mark(V([trx * 1.0, -1.4, leg - 0.2]), "scarlet")
    # Short dark hair (a cap over the crown, visible from the front too) and a
    # patterned black bandana over the lower face, below the eyes.
    m.add(ell(hc + V([-0.45, 0, 1.45]), (r * 0.94, r * 0.88, r * 0.6), ramp("hair_dark"), part="hair"))
    mask_c = hc + V([r * 0.32, 0, -r * 0.3])
    m.add(ell(mask_c, (r * 0.85, r * 0.98, r * 0.62), ramp("bandana"), part="mask"))
    m.mark(mask_c + V([r * 0.8, -0.9, 0.1]), "mist")
    m.mark(mask_c + V([r * 0.8, 1.0, -0.6]), "mist")
    eyes(m, hc, r, 0.94, "ink", gap=0.34, z_shift=0.24)
    # Dark armoured gauntlet on the right forearm and fist; a tattoo on the left.
    hand, elbow = j["hand_r"], j["elbow_r"]
    m.add(limb(elbow + (hand - elbow) * 0.15, hand, lr * 1.3, ramp("black_steel"), part="gauntlet"))
    m.add(ell(hand, (lr * 1.4, lr * 1.35, lr * 1.35), ramp("black_steel"), part="gauntlet", gloss=True))
    left_mid = (j["elbow_l"] + j["hand_l"]) * 0.5
    m.mark(left_mid + V([lr * 0.7, -lr * 0.5, 0]), "umber")
    if pose.strike:
        m.mark(hand + V([lr * 1.6, 0, 0.4]), "gold", 2)
    return _death_fx(m, pose, 9, 18, 1)


def companion(pose):
    m, j = quadruped(pose, {
        "fur": "fur_tan", "belly": "fur_tan", "skin": "fur_brown", "body": (5.2, 2.9, 2.7),
        "head": 2.7, "snout": 1.8, "leg": 2.6, "tail": 3, "tail_r": 0.8, "eye": "ink",
        "nose": "ink",
    })
    bz = j["body_z"]
    m.add(box(V([-0.4, 0, bz + 2.3]), (2.6, 2.2, 0.7), ramp("steel"), part="plate"))
    for x, y in ((-2.2, -1.5), (1.4, -1.5), (-2.2, 1.5), (1.4, 1.5)):
        m.mark(V([x, y, bz + 3.1]), "bone")
    tally(m, j["head"] + V([-1.6, 0, -1.6]))
    return _death_fx(m, pose, 7, 10, 2)


def royal_cat(pose):
    """The royal cat companion: a small, round, fluffy orange-brown tabby in
    black sunglasses, a little purple crown and a pink collar tag (about
    11 px tall). Big head, stubby legs, a tail curling up behind. windup and
    strike are its cast pose: the crown flares, the head tips up, a forepaw
    rises and a magenta spark leaves it."""
    m = Model()
    fur, light = ramp("tabby"), ramp("fur_tan")
    swing = pose.walk
    cast = max(pose.wind, pose.strike)
    bob = 0.25 * pose.breath
    # Body and chest ruff (the fluff).
    m.add(ell(V([-0.4, 0, 2.6]), (2.7, 2.4, 2.0), fur, part="body"))
    m.add(ell(V([1.1, 0, 3.0]), (1.5, 2.0, 1.7), light, part="ruff"))
    # Stubby legs (diagonal pairs swing together) and paws.
    for fx, side, ph in ((1, -1, 1), (1, 1, -1), (-1, -1, -1), (-1, 1, 1)):
        hip = V([1.3 if fx > 0 else -1.7, side * 1.1, 1.6])
        foot = V([hip[0] + swing * ph * 1.0, side * 1.2, 0.5 + max(0.0, swing * ph) * 0.6])
        if fx > 0 and side == 1 and cast:  # the casting paw goes up and forward
            foot = V([hip[0] + 1.4 + 1.2 * pose.strike, 1.3, 2.2 + 1.6 * cast])
        m.add(limb(hip, foot, 0.75, fur, part="leg"))
        m.add(ell(foot + V([0.25, 0, -0.05]), (0.75, 0.65, 0.45), light, part="paw"))
    # Tail curling up behind; it sways at idle and walk.
    sway = math.sin(pose.t * math.tau + 0.6) * (0.8 if pose.anim in ("idle", "walk") else 0.2)
    pts = [V([-2.7, 0, 2.6]), V([-3.9, 0.2 * sway, 3.4]), V([-4.3, 0.6 * sway, 4.8]),
           V([-3.9, 1.0 * sway, 5.9])]
    for k in range(3):
        m.add(limb(pts[k], pts[k + 1], 0.75 - 0.1 * k, fur, part="tail"))
    m.mark(pts[2] + V([0, 0, 0.6]), "leather")
    # Big head, tipped up while casting.
    hc = V([1.7 + 0.2 * swing * 0.0, 0, 5.3 + bob + 0.5 * cast])
    r = 2.3
    m.add(ell(hc, (r, r * 1.18, r * 0.95), fur, part="head"))
    m.add(ell(hc + V([r * 0.62, 0, -r * 0.42]), (0.9, 1.2, 0.75), light, part="muzzle"))
    for side in (-1, 1):
        m.add(ell(hc + V([-0.3, side * r * 0.62, r * 0.82]), (0.55, 0.65, 0.95), fur, part="ear%d" % side))
    # Tabby stripes on the back and the brow.
    for k in range(3):
        m.mark(V([-2.0 + k * 1.3, 0, 4.5]), "leather")
    m.mark(hc + V([0.2, 0, r * 0.95]), "leather")
    # Black sunglasses with a glint; pink nose under them.
    m.add(box(hc + V([r * 0.98, 0, r * 0.12]), (0.45, r * 0.9, 0.6), ramp("black"), part="shades",
              gloss=True))
    m.mark(hc + V([r * 1.2, -r * 0.45, r * 0.3]), "sky")
    m.mark(hc + V([r * 1.18, 0, -r * 0.42]), "pink")
    # Pink collar tag under the chin.
    m.mark(hc + V([r * 0.7, 0, -r * 1.0]), "pink", 2)
    # Small purple crown with three points; it flares while casting.
    top = hc + V([-0.1, 0, r * 0.95])
    m.add(box(top, (0.9, 0.95, 0.4), ramp("crown"), part="crown"))
    for y in (-0.8, 0.0, 0.8):
        m.mark(top + V([0.3, y, 0.85]), "pink" if cast else "magenta")
    m.mark(top + V([0.92, 0, 0.0]), "gold")
    if pose.strike:
        spark = hc + V([r + 1.6 + 1.0 * pose.strike, 1.2, -0.6])
        m.add(ell(spark, (0.9, 0.9, 0.9), emit=rgb("magenta"), part="spark"))
        m.mark(spark, "pink")
    return _death_fx(m, pose, 6, 8, 18)


def drone(pose):
    """Camera drone: hovers, its rotors blur, its tally light blinks."""
    m = Model()
    bob = math.sin(pose.t * math.tau) * 0.8
    c = V([0, 0, 9.0 + bob])
    m.add(ell(c, (2.8, 2.6, 2.3), ramp("steel"), part="body"))
    m.add(ell(c + V([2.3, 0, -0.2]), (1.2, 1.7, 1.7), ramp("navy"), part="lens", gloss=True))
    m.mark(c + V([3.4, 0, 0.2]), "sky")
    for side in (-1, 1):
        arm_tip = c + V([-0.5, side * 4.6, 0.9])
        m.add(limb(c + V([0, side * 1.5, 0.5]), arm_tip, 0.45, ramp("black"), part="arm"))
        spin = (pose.i % 2) * 0.8
        m.add(ell(arm_tip + V([0, 0, 0.7]), (2.6 - spin, 1.0 + spin, 0.25), ramp("white"), part="rotor"))
    if pose.i % 2 == 0:
        m.add(ell(c + V([-1.2, 0, 2.2]), (0.7, 0.7, 0.7), emit=rgb("scarlet"), part="tally"))
    else:
        m.add(ell(c + V([-1.2, 0, 2.2]), (0.7, 0.7, 0.7), ramp("red"), part="tally"))
    return m


# --- Rat family (chaser, ranged, tank, summoner) --------------------------------------

def rat(pose, fur="fur_brown", belly="fur_tan", skin="red", scale=1.0, eye="scarlet",
        body=(6.4, 3.4, 3.0), head=2.9):
    m, j = quadruped(pose, {
        "fur": fur, "belly": belly, "skin": skin, "eye": eye,
        "body": tuple(b * scale for b in body), "head": head * scale, "snout": 2.3 * scale,
        "leg": 2.4 * scale, "tail": 5, "tail_r": 0.85 * scale, "leg_r": 0.9 * scale,
    })
    return m, j


def rat_scavenger(pose):
    m, j = rat(pose)
    # Sponsor ear tag: a gold clip on the left ear.
    m.mark(j["head"] + V([-0.6, -2.1, 2.4]), "gold")
    return _death_fx(m, pose, 9, 8, 3)


def spitting_rat(pose):
    m, j = rat(pose, fur="violet", belly="fur_grey", skin="magenta", eye="gold")
    hc, r = j["head"], j["head_r"]
    swell = 1.0 + 0.35 * pose.wind + 0.15 * pose.breath
    for side in (-1, 1):
        m.add(ell(hc + V([0.6, side * r * 0.85, -r * 0.35]), (1.3 * swell, 1.2 * swell, 1.2 * swell),
                  ramp("green"), part="gland%d" % side))
    if pose.strike:
        m.add(ell(hc + V([r + 4.5, 0, -0.5]), (1.4, 1.2, 1.2), emit=rgb("lime"), part="spit"))
    return _death_fx(m, pose, 9, 8, 4)


def hulking_rat(pose):
    m, j = rat(pose, fur="fur_dark", belly="fur_brown", skin="red", scale=1.25, eye="gold",
               body=(6.6, 3.9, 3.8))
    bz, (brx, bry, brz) = j["body_z"], j["body"]
    for side in (-1, 1):
        m.add(ell(V([brx * 0.35, side * bry * 0.75, bz + brz * 0.55]), (2.6, 1.9, 1.7), ramp("steel"),
                  part="pad%d" % side, gloss=True))
    # Spiked collar.
    hc = j["head"]
    m.add(ell(hc + V([-2.6, 0, -0.6]), (1.0, 3.2, 2.6), ramp("black"), part="collar"))
    for k in range(5):
        a = -1.1 + k * 0.55
        m.mark(hc + V([-2.4, math.sin(a) * 3.3, -0.6 + math.cos(a) * 2.6]), "bone")
    patch(m, V([-1.0, -bry * 1.0, bz + 0.4]), "magenta")
    return _death_fx(m, pose, 11, 10, 5)


def rat_pup(pose):
    m, j = rat(pose, fur="fur_tan", belly="fur_tan", skin="red", scale=0.68, head=3.6,
               body=(5.6, 3.2, 2.8))
    return _death_fx(m, pose, 6, 5, 6)


def nest_mother(pose):
    m, j = rat(pose, fur="fur_rose", belly="fur_tan", skin="red", scale=1.18, eye="gold",
               body=(6.8, 4.4, 3.8))
    bz, (brx, bry, brz) = j["body_z"], j["body"]
    # Two pups riding on her back, bobbing out of phase.
    for k, side in enumerate((-1, 1)):
        bob = math.sin(pose.t * math.tau + k * 1.7) * 0.5
        p = V([-1.5 + 3.2 * k, side * 1.4, bz + brz * 0.95 + bob])
        m.add(ell(p, (1.9, 1.5, 1.3), ramp("fur_tan"), part="pup%d" % k))
        m.add(ell(p + V([1.7, 0, 0.4]), (1.2, 1.1, 1.0), ramp("fur_tan"), part="pup%d" % k))
        m.mark(p + V([2.7, 0, 0.6]), "ink")
    headset(m, j, mic="scarlet")
    return _death_fx(m, pose, 11, 10, 7)


# --- Role silhouettes ---------------------------------------------------------------------

def shellback_charger(pose):
    """Charger: a wedge-shaped shelled beetle with a ram horn, sponsor stripes."""
    m = Model()
    swing = pose.walk
    shell_c = V([0, 0, 5.0])
    m.add(ell(shell_c, (7.0, 5.0, 4.0), ramp("red"), part="shell", gloss=True))
    m.add(ell(shell_c + V([0.2, 0, -2.4]), (6.4, 4.4, 1.8), ramp("fur_dark"), part="belly"))
    # Sponsor stripe and rivets down the shell's spine.
    for k in range(4):
        m.mark(shell_c + V([-4.5 + k * 2.6, 0, 3.95]), "gold", 2)
    head = V([6.6 + 1.6 * pose.strike, 0, 3.6])
    m.add(ell(head, (2.4, 2.6, 2.1), ramp("fur_dark"), part="head"))
    horn_tip = head + V([4.6, 0, 1.6 + 1.2 * pose.wind])
    m.add(limb(head + V([1.4, 0, 0.6]), horn_tip, 1.1, ramp("bone"), part="horn"))
    eyes(m, head, 2.4, 0.8, "gold", gap=0.6, z_shift=0.35)
    for k, fx in enumerate((-3.5, 0.0, 3.5)):
        for side in (-1, 1):
            ph = (1 if (k + (side > 0)) % 2 else -1) * swing
            hip = V([fx, side * 3.8, 3.6])
            foot = V([fx + ph * 1.3, side * 6.2, 0.6 + max(0, ph) * 0.8])
            m.add(limb(hip, foot, 0.7, ramp("black"), part="leg"))
    if pose.wind:  # steam from the nostrils before the charge
        m.mark(head + V([2.8, -1.4, 2.0 + pose.wind]), "mist")
        m.mark(head + V([2.8, 1.4, 2.0 + pose.wind]), "mist")
    return _death_fx(m, pose, 11, 9, 8)


def spore_puffer(pose):
    """Zoner: a spiked puffball on stubby feet; it swells before it vents."""
    m = Model()
    swell = 1.0 + 0.04 * pose.breath + 0.18 * pose.wind - 0.12 * pose.strike
    c = V([0, 0, 6.0])
    r = 5.6 * swell
    m.add(ell(c, (r, r, r * 0.92), ramp("green"), part="ball"))
    for k in range(10):
        a = k * 2.399
        zz = -0.3 + 0.9 * ((k * 5) % 7) / 6.0
        d = V([math.cos(a) * math.sqrt(1 - zz * zz), math.sin(a) * math.sqrt(1 - zz * zz), zz])
        m.add(limb(c + d * r * 0.85, c + d * (r + 2.4), 0.7, ramp("bone"), part="spike"))
    for k in range(6):
        a = k * 1.7 + 0.4
        m.mark(c + V([math.cos(a) * r * 0.75, math.sin(a) * r * 0.75, r * 0.55]), "gold")
    eyes(m, c, r, 0.96, "ink", gap=0.32, z_shift=0.12, size=2)
    m.mark(c + V([r * 0.97, 0, -r * 0.22]), "wine", 2)
    for side in (-1, 1):
        ph = pose.walk * side
        m.add(ell(V([ph * 1.2, side * 2.6, 0.9]), (1.6, 1.2, 1.0), ramp("moss"), part="foot"))
    if pose.strike:
        for k in range(6):
            a = k * 1.05
            m.add(ell(c + V([math.cos(a) * (r + 4), math.sin(a) * (r + 4), 2.0]), (1.3, 1.3, 1.0),
                      ramp("green"), part="puff%d" % k))
    return _death_fx(m, pose, 11, 10, 9)


def bell_acolyte(pose):
    """Support: a robed floor manager ringing a hand bell, headset on."""
    m = Model()
    sway = pose.walk
    robe = ramp("violet")
    m.add(ell(V([0, 0, 4.2]), (4.0, 4.4, 4.6), robe, part="robe"))
    m.add(ell(V([0.2, 0, 9.6]), (2.8, 3.3, 3.2), robe, part="chest"))
    hood_c = V([0.4, 0, 14.0])
    m.add(ell(hood_c, (3.3, 3.2, 3.2), ramp("cloth_dark"), part="hood"))
    m.add(ell(hood_c + V([1.6, 0, -0.2]), (1.9, 2.3, 2.4), ramp("black"), part="face"))
    eyes(m, hood_c, 3.3, 0.95, "sky", gap=0.3, z_shift=0.0)
    j = {"head": hood_c, "head_r": 3.3}
    headset(m, j, mic="scarlet")
    sash_c = V([2.6, 0, 8.4])
    m.add(box(sash_c, (0.4, 1.0, 3.4), ramp("gold"), rot=rot_x(0.5), part="sash"))
    ring = pose.wind + pose.strike
    hand = V([2.4, 4.2, 9.0 + 3.0 * ring + 0.6 * sway])
    m.add(limb(V([0, 3.3, 11.0]), hand, 1.2, robe, part="arm"))
    bell_c = hand + V([0.6 * math.sin(pose.t * math.tau * 2) * (1 + ring), 0, 2.4])
    m.add(ell(bell_c, (1.9, 1.9, 2.1), ramp("brass"), part="bell", gloss=True))
    m.add(limb(hand, bell_c, 0.45, ramp("wood"), part="handle"))
    m.add(limb(V([0, -3.3, 11.0]), V([2.6, -3.0, 8.0]), 1.2, robe, part="arm"))
    cue_card(m, V([2.6, -3.0, 7.0]))
    return _death_fx(m, pose, 10, 14, 10)


def lobber(pose):
    """Ranged artillery: a hunched stagehand with a sack of bombs and a headset."""
    m, j = biped(pose, {
        "leg": 4.6, "hip": 1.9, "torso": (2.8, 3.3, 3.6), "head": 3.4, "arm": 4.6, "limb": 1.15,
        "skin": "green", "top": "cloth_dark", "sleeve": "cloth_dark", "bottom": "fur_brown",
        "boots": "black", "eye_color": "gold", "hands": "green",
    })
    headset(m, j, mic="scarlet")
    m.add(ell(j["chest"] + V([-3.4, 0, 1.0]), (2.8, 3.0, 3.4), ramp("wood"), part="sack"))
    for k in range(3):
        m.mark(j["chest"] + V([-3.4 + k * 0.6, -1.2 + k * 1.2, 4.4]), "ink", 2)
    patch(m, j["chest"] + V([2.7, 0.0, 0.8]), "magenta")
    hand = j["hand_r"]
    if not pose.strike:
        bomb = hand + V([0.6, 0, 1.6])
        m.add(ell(bomb, (1.9, 1.9, 1.9), ramp("black"), part="bomb", gloss=True))
        m.mark(bomb + V([0, 0, 2.2]), "amber" if pose.i % 2 == 0 else "ember")
    return _death_fx(m, pose, 10, 14, 11)


def rubble_golem(pose):
    """Tank: a sandstone boulder body with ember cracks and huge fists."""
    m = Model()
    stone = ramp("sandstone")
    c = V([0, 0, 11.0])
    m.add(ell(c, (8.0, 9.0, 8.0), stone, part="body"))
    m.add(ell(c + V([-0.5, 0, 6.5]), (6.0, 6.6, 3.0), ramp("moss"), part="moss"))
    m.add(ell(c + V([3.2, 0, 8.4]), (4.2, 4.6, 3.6), stone, part="head"))
    eyes(m, c + V([3.2, 0, 8.4]), 4.2, 1.0, "amber", gap=0.4, z_shift=0.0, size=2)
    for k in range(7):  # ember cracks
        a = k * 2.1
        m.mark(c + V([math.cos(a) * 7.6, math.sin(a) * 8.2, 2.0 - k * 0.9]), "ember")
    m.add(box(c + V([7.4, -3.0, 2.0]), (0.4, 2.0, 1.6), ramp("magenta"), part="sticker"))
    m.mark(c + V([7.9, -3.0, 2.4]), "gold")
    swing = pose.walk
    for side in (-1, 1):
        sh = c + V([0.0, side * 8.0, 3.0])
        punch = side == 1 and pose.strike
        raise_ = side == 1 and pose.wind
        fist = sh + V([2.0 - swing * side * 2.0 + (6.0 if punch else 0.0) - (2.0 if raise_ else 0.0),
                       side * 2.0, -6.5 + (8.0 * pose.wind if raise_ else 0.0) + (3.0 if punch else 0.0)])
        m.add(limb(sh, fist, 2.4, stone, part="arm%d" % side))
        m.add(ell(fist, (3.3, 3.0, 3.0), stone, part="fist%d" % side))
    for side in (-1, 1):
        ph = swing * side
        m.add(ell(V([ph * 2.0, side * 4.4, 2.2]), (3.0, 2.6, 2.4), stone, part="leg%d" % side))
    return _death_fx(m, pose, 16, 20, 12)


# --- Bosses and mini-bosses --------------------------------------------------------------

def armored_brute(pose):
    """The champion wrestler of the hallway circuit: steel plates, red trunks,
    a championship belt; phase 2 loses a pauldron, phase 3 the helmet."""
    ph = pose.phase
    m, j = biped(pose, {
        "leg": 13.0, "hip": 4.6, "torso": (6.0, 8.4, 9.0), "head": 5.0, "arm": 12.0, "limb": 2.9,
        "skin": "skin", "top": "steel", "sleeve": "steel", "bottom": "red", "boots": "black",
        "hands": "iron", "belt": "gold", "eyes": False,
    })
    hc, r = j["head"], j["head_r"]
    chest = j["chest"]
    if ph < 3:
        m.add(ell(hc + V([0.2, 0, 0.4]), (r * 1.12, r * 1.1, r * 1.12), ramp("iron"), part="helm",
                  gloss=True))
        m.add(box(hc + V([r * 1.05, 0, 0.3]), (0.4, r * 0.72, 0.55), emit=rgb("scarlet"), part="visor"))
        m.add(ell(hc + V([-0.8, 0, r * 1.05]), (r * 0.9, 0.9, 1.3), ramp("red"), part="crest"))
    else:
        m.add(ell(hc + V([-0.7, 0, 1.0]), (r * 0.9, r * 0.95, r * 0.75), ramp("fur_dark"), part="hair"))
        eyes(m, hc, r, 0.93, "amber", gap=0.34, z_shift=0.1, size=2)
        m.mark(hc + V([r * 0.92, 0, -r * 0.45]), "wine", 2)
    for side in (-1, 1):
        if ph >= 2 and side == -1:
            m.mark(V([0, side * 9.0, j["shoulder_z"] + 1.0]), "ember", 2)
            continue
        m.add(ell(V([0, side * 9.0, j["shoulder_z"] + 1.0]), (4.4, 3.6, 3.0), ramp("steel"),
                  part="pauldron%d" % side, gloss=True))
    # Championship belt plate and sponsor patch.
    m.add(box(V([5.8, 0, j["leg"] + 1.0]), (0.6, 3.4, 2.0), ramp("gold"), part="plate", gloss=True))
    m.mark(V([6.5, 0, j["leg"] + 1.0]), "scarlet", 2)
    if ph >= 2:  # cracks across the chest plate
        for k in range(5):
            m.mark(chest + V([5.6, -3.0 + k * 1.4, 3.0 - (k % 2) * 1.6]), "ink")
    if ph >= 3:
        for k in range(4):
            m.mark(chest + V([5.7, -2.0 + k * 1.5, -1.0 - (k % 2)]), "ember")
    return _death_fx(m, pose, 26, 44, 13)


def sump_warden(pose):
    """A drowned warden in sodden robes with a lantern on a pole."""
    ph = pose.phase
    m = Model()
    robe = ramp("navy")
    sway = pose.walk
    m.add(ell(V([0, 0, 9.0]), (8.0, 9.0, 9.0), robe, part="robe"))
    m.add(ell(V([0.4, 0, 19.0]), (5.6, 7.0, 6.0), robe, part="chest"))
    m.add(ell(V([0.2, 0, 3.0]), (8.6, 9.6, 3.0), ramp("teal"), part="hem"))
    hood_c = V([1.0, 0, 27.0])
    if ph < 3:
        m.add(ell(hood_c, (5.4, 5.4, 5.6), ramp("deep_hood"), part="hood"))
        m.add(ell(hood_c + V([2.6, 0, -0.4]), (3.0, 3.8, 4.0), ramp("bone"), part="mask"))
        for k in range(3):
            m.mark(hood_c + V([5.5, -1.6 + k * 1.6, 1.6 - (k % 2) * 0.6]), "moss", 2)
        eyes(m, hood_c + V([1.0, 0, 0]), 4.6, 0.98, "sky", gap=0.32, z_shift=0.05, size=2)
    else:
        m.add(ell(hood_c + V([0.4, 0, 0]), (4.6, 4.8, 5.2), ramp("bone"), part="skull"))
        eyes(m, hood_c + V([0.4, 0, 0]), 4.6, 0.96, "mint", gap=0.34, z_shift=0.12, size=3)
        m.mark(hood_c + V([4.8, 0, -2.0]), "ink", 2)
    # Chains across the chest.
    for k in range(6):
        m.mark(V([5.8, -5 + k * 2, 21 - k * 1.2]), "slate")
    # Lantern pole in the right hand.
    lift = 4.0 * pose.wind - 2.0 * pose.strike
    hand = V([5.0 + 3.0 * pose.strike, 8.0, 16.0 + lift + sway * 0.8])
    m.add(limb(V([0, 6.6, 22.0]), hand, 2.2, robe, part="arm"))
    m.add(limb(hand + V([0, 0, -12]), hand + V([0, 0, 12]), 0.9, ramp("wood"), part="pole"))
    lamp = hand + V([1.6, 0, 13.0])
    m.add(box(lamp, (2.1, 2.1, 2.6), ramp("brass"), part="lamp"))
    glow = rgb("gold") if ph >= 2 else rgb("amber")
    m.add(ell(lamp + V([0.4, 0, 0]), (1.9, 1.9, 2.1), emit=glow, part="flame"))
    m.add(limb(V([0, -6.6, 22.0]), V([4.0, -8.0, 13.0]), 2.2, robe, part="arm"))
    if ph >= 2:
        for k in range(4):
            m.mark(V([7.8, -6 + k * 3.5, 6 + (k % 2) * 3]), "ink", 2)
    return _death_fx(m, pose, 24, 44, 14)


def grand_marquee(pose):
    """A stage that walks: a gilt proscenium arch with red curtains, a marquee
    sign of chasing bulbs, footlights and two spotlight arms."""
    ph = pose.phase
    m = Model()
    gold = ramp("brass")
    for side in (-1, 1):
        m.add(box(V([0, side * 12.0, 17.0]), (3.0, 2.6, 15.0), gold, part="pillar%d" % side))
    m.add(box(V([0, 0, 33.0]), (3.4, 14.6, 3.0), gold, part="lintel"))
    m.add(box(V([-1.4, 0, 17.0]), (1.0, 10.0, 14.0), ramp("black"), part="stage"))
    open_ = 0.25 + 0.4 * pose.wind + 0.6 * pose.strike
    if ph >= 2:
        open_ += 0.35
    for side in (-1, 1):
        width = 4.8 * (1.0 - min(0.6, open_ * 0.6))
        m.add(box(V([0.8, side * (9.8 - width), 17.0]), (0.8, width, 13.6), ramp("red"),
                  part="curtain%d" % side))
        for k in range(3):
            m.mark(V([1.7, side * (9.8 - width * (0.3 + 0.6 * k / 2.0)), 27.0 - k * 2.0]), "wine")
    # Eyes peer out of the dark between the curtains.
    eye_c = "gold" if ph < 3 else "scarlet"
    for side in (-1, 1):
        m.mark(V([0.6, side * 1.8, 19.0]), eye_c, 3)
    # Marquee sign with chasing bulbs.
    m.add(box(V([0.6, 0, 38.0]), (1.4, 11.0, 2.6), ramp("red"), part="sign"))
    for k in range(11):
        lit = (k + pose.i) % 3 != 0
        if ph >= 3 and k % 4 == 1:
            lit = False
        m.mark(V([2.2, -10.0 + k * 2.0, 40.4]), "gold" if lit else "umber")
        m.mark(V([2.2, -10.0 + k * 2.0, 35.6]), "gold" if not lit else "umber")
    # Footlights glow along the base.
    for k in range(5):
        m.add(ell(V([3.0, -8.0 + k * 4.0, 2.4]), (1.0, 1.4, 0.9), emit=rgb("amber"), part="foot%d" % k))
    m.add(box(V([0.6, 0, 1.4]), (3.6, 15.0, 1.4), ramp("wood"), part="base"))
    # Spotlight arms.
    for side in (-1, 1):
        aim = 1.0 if side == 1 else 0.6
        sh = V([0, side * 14.0, 26.0])
        tip = sh + V([4.0 + 4.0 * pose.strike, side * 4.0, -2.0 + 6.0 * pose.wind * aim])
        m.add(limb(sh, tip, 1.3, ramp("black"), part="arm%d" % side))
        m.add(ell(tip + V([1.4, 0, 0]), (2.0, 1.8, 1.8), ramp("steel"), part="spot%d" % side))
        m.add(ell(tip + V([3.0, 0, 0]), (0.6, 1.4, 1.4), emit=rgb("gold"), part="lens%d" % side))
    if ph >= 2:
        for k in range(4):
            m.mark(V([3.6, -12.0 + k * 1.6, 30.0 - k * 1.2]), "ink", 2)
    return _death_fx(m, pose, 26, 44, 15)


def spore_matriarch(pose):
    ph = pose.phase
    m = Model()
    swell = 1.0 + 0.04 * pose.breath + 0.1 * pose.wind
    m.add(ell(V([0, 0, 8.0]), (5.6, 6.0, 8.0), ramp("bone"), part="stalk"))
    cap_c = V([0, 0, 20.0])
    m.add(ell(cap_c, (11.0 * swell, 11.6 * swell, 5.8), ramp("magenta"), part="cap"))
    m.add(ell(cap_c + V([0, 0, -3.0]), (9.6, 10.0, 2.2), ramp("fur_tan"), part="gills"))
    for k in range(7):
        a = k * 2.2
        m.mark(cap_c + V([math.cos(a) * 7.0, math.sin(a) * 7.4, 4.6]), "bone", 3)
    eyes(m, V([0, 0, 11.0]), 5.6, 0.98, "ink", gap=0.32, z_shift=0.1, size=2)
    m.mark(V([5.6, 0, 8.5]), "wine", 2)
    for k, a in enumerate((0.9, 2.3, 3.9, 5.3)):
        sac = V([math.cos(a) * 9.0, math.sin(a) * 9.4, 13.0 - (k % 2) * 1.5])
        m.add(limb(cap_c + V([math.cos(a) * 7, math.sin(a) * 7, -3]), sac, 0.45, ramp("bone"), part="thread"))
        m.add(ell(sac, (1.9, 1.9, 2.3), ramp("green"), part="sac%d" % k))
    for side in (-1, 1):
        hand = V([4.0 + 2.0 * pose.strike, side * 7.0, 8.0 + 3.0 * pose.wind])
        m.add(limb(V([0, side * 5.0, 10.0]), hand, 1.3, ramp("bone"), part="arm"))
    if ph >= 2:
        for k in range(5):
            m.mark(cap_c + V([2.0 + k, -6.0 + k * 2.4, 5.2]), "ink", 2)
    return _death_fx(m, pose, 18, 26, 16)


def brass_usher(pose):
    ph = pose.phase
    m, j = biped(pose, {
        "leg": 10.0, "hip": 2.8, "torso": (3.6, 4.6, 6.0), "head": 4.0, "arm": 9.0, "limb": 1.7,
        "skin": "skin", "top": "red", "sleeve": "red", "bottom": "black", "boots": "black",
        "hands": "white", "eye_color": "ink",
    })
    chest = j["chest"]
    for k in range(4):
        m.mark(chest + V([3.7, -1.2, 3.0 - k * 1.8]), "gold")
        m.mark(chest + V([3.7, 1.2, 3.0 - k * 1.8]), "gold")
    hc, r = j["head"], j["head_r"]
    if ph < 2:
        m.add(ell(hc + V([-0.2, 0, r * 0.95]), (r * 0.85, r * 0.85, 1.6), ramp("red"), part="hat"))
        m.add(ell(hc + V([-0.2, 0, r * 1.0 - 0.8]), (r * 0.9, r * 0.9, 0.6), ramp("gold"), part="band"))
    else:
        m.add(ell(hc + V([-0.7, 0, 1.0]), (r * 0.9, r * 0.95, r * 0.7), ramp("fur_dark"), part="hair"))
        for k in range(3):
            m.mark(chest + V([3.8, -2.0 + k * 2.0, -2.0]), "ink", 2)
    m.add(box(chest + V([3.6, 0, 4.8]), (0.4, 1.6, 0.6), ramp("black"), part="bowtie"))
    hand = j["hand_r"]
    m.add(box(hand + V([1.8, 0, 0.6]), (2.2, 0.9, 0.9), ramp("iron"), part="torch"))
    m.add(ell(hand + V([4.2, 0, 0.6]), (0.6, 1.0, 1.0), emit=rgb("gold"), part="beam"))
    patch(m, chest + V([0.6, -4.6, 2.0]), "mint")
    return _death_fx(m, pose, 16, 30, 17)


# --- The table -------------------------------------------------------------------------------

def _e(sprite_id, build, cell, pivot, height, role, legacy_frame, phases=(1,), folder=None, scale=1.0):
    """One roster row. `scale` enlarges the whole model about its ground point
    (gameplay size: enemies.json `render`), `cell` must hold every frame."""
    return {"id": sprite_id, "build": build, "cell": cell, "pivot": pivot, "height": height,
            "role": role, "phases": list(phases), "scale": scale,
            "folder": folder or os.path.join("assets", "enemies", sprite_id),
            "legacy": ("facing_8.png", legacy_frame)}


ROSTER = [
    _e("crawler", crawler, 32, (16, 27), 18, "player", 48,
       folder=os.path.join("assets", "characters", "crawler")),
    dict(_e("companion", companion, 32, (16, 26), 10, "companion", 24,
            folder=os.path.join("assets", "characters", "companion")), legacy=None),
    dict(_e("royal_cat", royal_cat, 24, (12, 19), 9, "companion", 24, scale=1.1,
            folder=os.path.join("assets", "characters", "royal_cat")), legacy=None),
    dict(_e("camera_drone", drone, 24, (12, 21), 12, "show", 24,
            folder=os.path.join("assets", "characters", "camera_drone")), legacy=None),
    _e("rat", rat_scavenger, 40, (20, 30), 8, "chaser", 32, scale=1.25),
    _e("spitting_rat", spitting_rat, 40, (20, 30), 8, "ranged", 32, scale=1.25),
    _e("hulking_rat", hulking_rat, 44, (21, 34), 11, "tank", 32, scale=1.2),
    _e("rat_pup", rat_pup, 32, (16, 22), 6, "chaser", 32),
    _e("nest_mother", nest_mother, 40, (19, 31), 11, "summoner", 32, scale=1.15),
    _e("shellback_charger", shellback_charger, 32, (15, 25), 9, "charger", 32, scale=1.2),
    _e("spore_puffer", spore_puffer, 32, (16, 26), 12, "zoner", 32, scale=1.2),
    _e("bell_acolyte", bell_acolyte, 32, (16, 29), 17, "support", 32, scale=1.2),
    _e("lobber", lobber, 32, (16, 29), 15, "ranged", 32, scale=1.2),
    _e("rubble_golem", rubble_golem, 48, (24, 42), 24, "tank", 48, scale=1.15),
    _e("brute_boss", armored_brute, 64, (32, 59), 46, "boss", 96, phases=(1, 2, 3), scale=1.4),
    _e("sump_warden", sump_warden, 64, (32, 59), 44, "boss", 96, phases=(1, 2, 3), scale=1.45),
    dict(_e("grand_marquee", grand_marquee, 64, (32, 59), 44, "boss", 96, phases=(1, 2, 3), scale=1.35),
         fixed_angle=90.0),
    _e("spore_matriarch", spore_matriarch, 64, (32, 56), 28, "miniboss", 64, phases=(1, 2), scale=1.3),
    _e("brass_usher", brass_usher, 64, (32, 56), 30, "miniboss", 64, phases=(1, 2), scale=1.3),
]


# --- Extras: elite aura, sponsor posters (drawn with Pillow, palette only) -----------------

def elite_aura(path):
    """4 frames (32x16) of a dashed spotlight ring drawn under elites; white
    so the game tints it with the modifier colour."""
    img = Image.new("RGBA", (32 * 4, 16), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for f in range(4):
        ox = f * 32
        for k in range(12):
            a0 = (k / 12.0 + f / 48.0) * math.tau
            if k % 2:
                continue
            pts = []
            for s in range(5):
                a = a0 + s * (math.tau / 12.0) / 4.0
                pts.append((ox + 16 + math.cos(a) * 13.5, 8 + math.sin(a) * 5.5))
            d.line(pts, fill=rgba("paper"), width=1)
        for k in range(3):
            a = (k / 3.0 + f / 12.0) * math.tau
            d.point((ox + 16 + math.cos(a) * 15, 8 + math.sin(a) * 6.5), fill=rgba("gold"))
    img.save(path, optimize=True)
    return path


def extras(game_root):
    out = []
    aura_dir = os.path.join(game_root, "assets", "enemies", "_elite")
    os.makedirs(aura_dir, exist_ok=True)
    out.append(elite_aura(os.path.join(aura_dir, "aura.png")))
    return out
