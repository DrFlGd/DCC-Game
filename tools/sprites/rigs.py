"""Parametric rigs and animation poses for the generated roster.

Every builder takes a Pose and returns a Model (primitives + marks) in model
space: x forward, y the actor's right, z up, origin on the ground under the
actor, 1 unit = 1 output pixel. The same builder renders every facing and every
frame, so silhouettes, palette and shading stay consistent across the sheet.
"""
import math

import numpy as np

from palette import ramp, rgb
from raster import Mark, box, ell, limb, rot_x, rot_y, rot_z

# Animation table: name -> (frames, fps, loop). The order is the column order
# in every sheet; sheet.json repeats it so the game reads timing from data.
ANIMS = [
    ("idle", 4, 5.0, True),
    ("walk", 4, 10.0, True),
    ("windup", 2, 8.0, False),
    ("strike", 2, 12.0, False),
    ("hurt", 1, 10.0, False),
    ("death", 6, 12.0, False),
]
FRAME_COUNT = sum(a[1] for a in ANIMS)
CONFETTI = [rgb(c) for c in ("gold", "pink", "mint", "sky", "amber", "magenta")]


class Pose:
    def __init__(self, anim, i, n, phase=1):
        self.anim = anim
        self.i = i
        self.n = n
        self.phase = phase
        self.t = i / float(n)

    @property
    def walk(self):
        return math.sin(self.t * math.tau) if self.anim == "walk" else 0.0

    @property
    def breath(self):
        return math.sin(self.t * math.tau) if self.anim == "idle" else 0.0

    @property
    def wind(self):
        return (self.i + 1) / float(self.n) if self.anim == "windup" else 0.0

    @property
    def strike(self):
        return (self.i + 1) / float(self.n) if self.anim == "strike" else 0.0

    @property
    def hurt(self):
        return 1.0 if self.anim == "hurt" else 0.0

    @property
    def death(self):
        return self.i / float(max(1, self.n - 1)) if self.anim == "death" else 0.0

    @property
    def dying(self):
        return self.anim == "death"


class Model:
    def __init__(self):
        self.prims = []
        self.marks = []

    def add(self, *prims):
        self.prims.extend(prims)
        return self

    def mark(self, p, color, size=1):
        self.marks.append(Mark(p, rgb(color) if isinstance(color, str) else color, size))
        return self


def pose_transform(pose, height):
    """Whole-body lean, squash and lunge for the pose: (3x3 matrix, offset)."""
    M = np.eye(3)
    off = np.zeros(3)
    if pose.anim == "idle":
        s = 0.025 * pose.breath
        M = np.diag([1 - s * 0.5, 1 - s * 0.5, 1 + s])
    elif pose.anim == "walk":
        off[2] = abs(pose.walk) * max(0.6, height * 0.04)
        M = rot_y(0.07)
    elif pose.anim == "windup":
        k = pose.wind
        M = rot_y(-0.16 * k) @ np.diag([1.04, 1.04, 1 - 0.07 * k])
        off[0] = -0.8 * k
    elif pose.anim == "strike":
        k = pose.strike
        M = rot_y(0.2 * k) @ np.diag([1.06, 1.0, 1 - 0.04 * k])
        off[0] = 1.0 + 2.2 * k
    elif pose.anim == "hurt":
        M = rot_y(-0.28) @ np.diag([0.94, 1.06, 0.92])
        off[0] = -1.6
    elif pose.anim == "death":
        k = pose.death
        fall = min(1.0, k * 1.6)
        M = rot_y(-1.35 * fall) @ np.diag([1.0, 1.0 + 0.15 * fall, 1.0])
        off[0] = -height * 0.18 * fall
        off[2] = -height * 0.04 * fall
        if k > 0.55:
            shrink = 1.0 - (k - 0.55) * 1.4
            M = np.diag([shrink, shrink, shrink]) @ M
    return M, off


def confetti(model, pose, spread, height, salt=0):
    """Blood-free kill flourish: show-coloured confetti specks on the last
    death frames."""
    k = pose.death
    if k < 0.55:
        return
    count = 9 if k < 0.9 else 6
    for j in range(count):
        a = (j * 2.399 + salt) % math.tau
        r = spread * (0.45 + 0.55 * k) * (0.5 + 0.5 * ((j * 7 + salt) % 5) / 4.0)
        z = height * (0.15 + 0.5 * ((j * 3 + salt) % 4) / 3.0) * (1.4 - k)
        model.mark((math.cos(a) * r, math.sin(a) * r, max(0.5, z)), CONFETTI[(j + salt) % len(CONFETTI)])


def eyes(model, center, r, forward, color, gap=0.38, z_shift=0.1, size=1):
    cx, cy, cz = center
    for side in (-1, 1):
        model.mark((cx + r * forward, cy + side * r * gap, cz + r * z_shift), color, size)


# --- Biped ------------------------------------------------------------------------------

def biped(pose, spec):
    """Generic upright humanoid. spec keys (px): leg (length), hip (half width),
    torso (rx, ry, rz), head (radius), arm (length), limb (radius), plus ramps
    skin, top, bottom, boots, hair and optional `hands` ('skin'/'glove' ramp),
    `shin` (lower-leg ramp, default `bottom`: bare legs under shorts) and
    `forearm` (lower-arm ramp, default the sleeve). Returns (model, joints) so
    gear can attach to hands, elbows, knees, shoulders, head and chest."""
    m = Model()
    sk = ramp(spec.get("skin", "skin"))
    top = ramp(spec.get("top", "teal"))
    bottom = ramp(spec.get("bottom", "cloth_dark"))
    boots = ramp(spec.get("boots", "black"))
    leg = spec.get("leg", 6.0)
    hip = spec.get("hip", 2.2)
    trx, try_, trz = spec.get("torso", (2.6, 3.4, 4.2))
    head_r = spec.get("head", 3.4)
    arm = spec.get("arm", 5.5)
    lr = spec.get("limb", 1.25)
    swing = pose.walk
    shin = ramp(spec["shin"]) if spec.get("shin") else bottom
    knees = {}
    # Legs: feet swing along x, the forward foot lifts.
    for side in (-1, 1):
        phase = swing * side
        foot = np.array([phase * leg * 0.42, side * hip, max(0.0, phase) * 1.2 + 0.8])
        hip_j = np.array([0.0, side * hip * 0.9, leg])
        knee = (foot + hip_j) * 0.5 + np.array([0.6, 0.0, 0.0])
        m.add(limb(hip_j, knee, lr * 1.08, bottom, part="leg%d" % side))
        m.add(limb(knee, foot + np.array([0, 0, 0.6]), lr, shin, part="leg%d" % side))
        knees[side] = knee
        m.add(ell(foot + np.array([0.7, 0.0, 0.0]), (lr * 1.5, lr * 1.05, lr * 0.85), boots,
                  part="foot%d" % side))
    chest_z = leg + trz * 0.85
    torso_c = np.array([0.0, 0.0, chest_z])
    m.add(ell(torso_c, (trx, try_, trz), top, part="torso"))
    if spec.get("belt"):
        m.add(ell((0, 0, leg + 0.9), (trx * 0.98, try_ * 0.96, 1.0), ramp(spec["belt"]), part="belt"))
    head_c = np.array([0.25, 0.0, chest_z + trz * 0.8 + head_r * 0.75])
    m.add(ell(head_c, (head_r, head_r * 0.95, head_r), sk, part="head"))
    if spec.get("hair"):
        m.add(ell(head_c + np.array([-1.0, 0.0, 0.95]), (head_r * 0.86, head_r * 0.97, head_r * 0.66),
                  ramp(spec["hair"]), part="hair"))
    # Arms: shoulders at the torso's top edge; hands follow the pose.
    shoulder_z = chest_z + trz * 0.45
    hands = {}
    elbows = {}
    shoulders = {}
    for side in (-1, 1):
        sh = np.array([0.0, side * (try_ + lr * 0.4), shoulder_z])
        hand = sh + np.array([0.8 - swing * side * 1.8, side * 0.5, -arm])
        if side == 1:  # the right hand does the work
            if pose.wind:
                hand = sh + np.array([-1.5 * pose.wind, 0.8, 1.5 * pose.wind - arm * (1 - pose.wind)])
            if pose.strike:
                hand = sh + np.array([arm * 0.95, -0.4, -1.0])
        if pose.hurt:
            hand = sh + np.array([-1.0, side * 1.5, -arm * 0.4])
        elbow = (sh + hand) * 0.5 + np.array([-0.5, side * 0.6, 0.0])
        sleeve = ramp(spec.get("sleeve", spec.get("top", "teal")))
        forearm = ramp(spec["forearm"]) if spec.get("forearm") else sleeve
        m.add(limb(sh, elbow, lr, sleeve, part="arm%d" % side))
        m.add(limb(elbow, hand, lr * 0.92, forearm, part="arm%d" % side))
        m.add(ell(hand, (lr * 1.05, lr * 1.05, lr * 1.05), ramp(spec.get("hands", spec.get("skin", "skin"))),
                  part="hand%d" % side))
        hands[side] = hand
        elbows[side] = elbow
        shoulders[side] = sh
    joints = {"head": head_c, "head_r": head_r, "chest": torso_c, "torso": (trx, try_, trz),
              "hand_r": hands[1], "hand_l": hands[-1], "shoulder_z": shoulder_z, "leg": leg,
              "elbow_r": elbows[1], "elbow_l": elbows[-1], "shoulder_r": shoulders[1],
              "shoulder_l": shoulders[-1], "knee_r": knees[1], "knee_l": knees[-1], "limb": lr}
    if spec.get("eyes", True):
        eyes(m, head_c, head_r, 0.92, spec.get("eye_color", "ink"), gap=0.36, z_shift=0.08)
    return m, joints


# --- Quadruped --------------------------------------------------------------------------

def quadruped(pose, spec):
    """Low four-legged critter (rats, the hound). spec: body (rx, ry, rz),
    head (radius), snout, leg, tail (segments), ramps fur, belly, skin (ears,
    tail, paws), eye colour."""
    m = Model()
    fur = ramp(spec.get("fur", "fur_brown"))
    belly = ramp(spec.get("belly", spec.get("fur", "fur_brown")))
    skin = ramp(spec.get("skin", "red"))
    brx, bry, brz = spec.get("body", (6.5, 3.6, 3.2))
    leg = spec.get("leg", 2.6)
    head_r = spec.get("head", 3.0)
    swing = pose.walk
    body_z = leg + brz * 0.8
    lunge = 1.5 * pose.strike
    m.add(ell((0, 0, body_z), (brx, bry, brz), fur, part="body"))
    m.add(ell((0.5, 0, body_z - brz * 0.35), (brx * 0.8, bry * 0.85, brz * 0.6), belly, part="body"))
    head_c = np.array([brx * 0.95 + head_r * 0.55 + lunge, 0.0, body_z + brz * 0.35 + 0.6 * pose.wind])
    m.add(ell(head_c, (head_r * 1.05, head_r * 0.92, head_r * 0.86), fur, part="head"))
    snout = spec.get("snout", 2.4)
    m.add(ell(head_c + np.array([head_r * 0.85, 0, -head_r * 0.25]),
              (snout, head_r * 0.48, head_r * 0.45), fur, part="snout"))
    m.mark(head_c + np.array([head_r * 0.85 + snout, 0, -head_r * 0.2]), spec.get("nose", "pink"))
    if pose.strike or pose.wind:  # open mouth
        m.mark(head_c + np.array([head_r * 0.9 + snout * 0.7, 0, -head_r * 0.65]), "ink", 2)
    for side in (-1, 1):
        ear = head_c + np.array([-head_r * 0.25, side * head_r * 0.62, head_r * 0.75])
        m.add(ell(ear, (0.8, head_r * 0.42, head_r * 0.52), skin, part="ear%d" % side))
    eyes(m, head_c, head_r, 0.78, spec.get("eye", "scarlet"), gap=0.48, z_shift=0.2)
    # Legs: diagonal pairs move together.
    for fx, side, ph in ((1, -1, 1), (1, 1, -1), (-1, -1, -1), (-1, 1, 1)):
        hip = np.array([fx * brx * 0.55, side * bry * 0.6, body_z - brz * 0.4])
        foot = np.array([fx * brx * 0.6 + swing * ph * 1.6, side * bry * 0.75,
                         max(0.0, swing * ph) * 0.9 + 0.6])
        m.add(limb(hip, foot, spec.get("leg_r", 0.95), belly, part="leg"))
        m.add(ell(foot + np.array([0.4, 0, -0.1]), (1.0, 0.8, 0.55), skin, part="paw"))
    # Tail: a curling chain behind.
    segs = spec.get("tail", 5)
    p0 = np.array([-brx * 0.95, 0.0, body_z - brz * 0.2])
    sway = math.sin(pose.t * math.tau + 0.6) * (1.4 if pose.anim in ("idle", "walk") else 0.4)
    for k in range(segs):
        a = k / float(max(1, segs - 1))
        p1 = p0 + np.array([-1.8, sway * a * 0.9, -0.55 + 0.25 * a])
        m.add(limb(p0, p1, max(0.45, spec.get("tail_r", 0.9) * (1 - a * 0.6)), skin, part="tail"))
        p0 = p1
    joints = {"head": head_c, "head_r": head_r, "body_z": body_z, "body": (brx, bry, brz)}
    return m, joints


# --- Gear (the broadcast flavour) --------------------------------------------------------

def headset(m, j, color="ink", mic="scarlet"):
    hc, r = j["head"], j["head_r"]
    band = ramp("black")
    m.add(ell(hc + np.array([-0.2, 0, r * 0.82]), (r * 0.45, r * 1.02, 0.6), band, part="headset"))
    for side in (-1, 1):
        m.add(ell(hc + np.array([0, side * r * 0.98, 0.0]), (0.9, 0.6, 1.1), band, part="headset"))
    boom = hc + np.array([r * 0.95, r * 0.75, -r * 0.55])
    m.add(limb(hc + np.array([0, r * 1.0, -0.2]), boom, 0.35, band, part="headset"))
    m.mark(boom + np.array([0.3, 0, 0]), mic)


def microphone(m, hand, direction=(0.6, 0, 0.8)):
    d = np.array(direction, dtype=float)
    d /= np.linalg.norm(d)
    tip = hand + d * 3.2
    m.add(limb(hand, tip, 0.55, ramp("black"), part="mic"))
    m.add(ell(tip + d * 0.6, (1.15, 1.15, 1.15), ramp("steel"), part="mic", gloss=True))


def cue_card(m, hand):
    m.add(box(hand + np.array([0.6, 0, 1.4]), (0.3, 1.7, 2.2), ramp("white"), part="card", lift=0.3))
    m.mark(hand + np.array([1.0, -0.6, 2.2]), "magenta")
    m.mark(hand + np.array([1.0, 0.4, 1.4]), "magenta")


def patch(m, p, color="gold"):
    m.mark(p, color, 2)


def tally(m, p):
    """The red 'on air' light every piece of show kit carries."""
    m.add(ell(p, (0.8, 0.8, 0.8), emit=rgb("scarlet"), part="tally"))
