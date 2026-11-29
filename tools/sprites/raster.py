"""Tiny orthographic ray-caster for generated pixel-art sprites (numpy).

A model is a list of primitives (oriented ellipsoids and boxes) in model space:
x = forward, y = the model's right, z = up; the origin is the ground point under
the actor. `render()` turns it towards a facing, views it from the 3/4 camera
(elevation CAMERA_ELEVATION), shades every pixel with the top-left key light
into the part's 4-step palette ramp, then adds the 1 px ink outline and
selective inner lines where a part overlaps a farther one.

Nothing here is random: the same model and pose always give the same pixels.
"""
import math

import numpy as np

np.seterr(all="ignore")

from palette import rgb

CAMERA_ELEVATION = math.radians(32.0)
# Direction *towards* the key light: from the west (screen left), slightly
# from the viewer's side and from above, so it reads as the screen's top-left.
LIGHT = np.array([-0.62, 0.30, 0.74])
LIGHT = LIGHT / np.linalg.norm(LIGHT)
INK = rgb("ink")
# Ramp thresholds on the light value (0..1): shadow, mid, light, highlight.
BANDS = (0.30, 0.56, 0.84)
INNER_LINE_DEPTH = 1.6


def rot_x(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]], dtype=float)


def rot_y(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], dtype=float)


def rot_z(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]], dtype=float)


def align_x(direction):
    """Rotation whose local +x points along `direction`."""
    d = np.asarray(direction, dtype=float)
    n = np.linalg.norm(d)
    if n < 1e-9:
        return np.eye(3)
    x = d / n
    helper = np.array([0.0, 0.0, 1.0]) if abs(x[2]) < 0.9 else np.array([0.0, 1.0, 0.0])
    y = np.cross(helper, x)
    y /= np.linalg.norm(y)
    z = np.cross(x, y)
    return np.stack([x, y, z], axis=1)


class Prim:
    """One solid: `kind` 'ell' (unit sphere) or 'box' (unit cube) mapped by
    `A` (3x3) and moved to `c`. `ramp` is four RGB tuples (dark -> light);
    `emit` (RGB) paints it flat and unlit; `part` groups pixels for inner lines."""

    __slots__ = ("kind", "A", "c", "ramp", "emit", "part", "gloss", "lift")

    def __init__(self, kind, c, A, ramp=None, emit=None, part=None, gloss=False, lift=0.0):
        self.kind = kind
        self.c = np.asarray(c, dtype=float)
        self.A = np.asarray(A, dtype=float)
        self.ramp = ramp
        self.emit = emit
        self.part = part
        self.gloss = gloss
        self.lift = lift

    def moved(self, M, t):
        return Prim(self.kind, M @ self.c + t, M @ self.A, self.ramp, self.emit, self.part,
                    self.gloss, self.lift)


def ell(c, r, ramp=None, rot=None, emit=None, part=None, gloss=False, lift=0.0):
    R = np.eye(3) if rot is None else np.asarray(rot, dtype=float)
    return Prim("ell", c, R @ np.diag(r), ramp, emit, part, gloss, lift)


def box(c, half, ramp=None, rot=None, emit=None, part=None, gloss=False, lift=0.0):
    R = np.eye(3) if rot is None else np.asarray(rot, dtype=float)
    return Prim("box", c, R @ np.diag(half), ramp, emit, part, gloss, lift)


def limb(a, b, r, ramp=None, emit=None, part=None, r2=None, lift=0.0):
    """An ellipsoid from point a to point b, `r` thick (r2: second axis)."""
    a = np.asarray(a, dtype=float)
    b = np.asarray(b, dtype=float)
    half = max(np.linalg.norm(b - a) * 0.5, 0.01) + r * 0.45
    return ell((a + b) * 0.5, (half, r, r if r2 is None else r2), ramp, align_x(b - a), emit,
               part, lift=lift)


class Mark:
    """A pixel stamped after shading when not hidden: eyes, rivets, bulbs."""

    __slots__ = ("p", "color", "size")

    def __init__(self, p, color, size=1):
        self.p = np.asarray(p, dtype=float)
        self.color = color
        self.size = size


def camera_axes():
    e = CAMERA_ELEVATION
    view = np.array([0.0, -math.cos(e), -math.sin(e)])
    up = np.array([0.0, -math.sin(e), math.cos(e)])
    right = np.array([1.0, 0.0, 0.0])
    return right, up, view


def render(prims, marks, size, anchor, facing_angle, pose_matrix=None, pose_offset=(0, 0, 0),
           outline=True, tint=None):
    """Rasterises one frame. `size` (w, h) px; `anchor` (x, y) px is where the
    model origin lands. `facing_angle`: radians, 0 = east, pi/2 = south (the
    screen's y grows south). `pose_matrix` / `pose_offset` transform the model
    before it is turned (lean, squash, lunge). Returns an RGBA uint8 array."""
    w, h = size
    P = np.eye(3) if pose_matrix is None else np.asarray(pose_matrix, dtype=float)
    M = rot_z(facing_angle) @ P
    T = rot_z(facing_angle) @ np.asarray(pose_offset, dtype=float)
    world = [p.moved(M, T) for p in prims]
    right, up, view = camera_axes()
    jj, ii = np.mgrid[0:h, 0:w]
    sx = (ii + 0.5 - anchor[0]).ravel()
    sy = (anchor[1] - (jj + 0.5)).ravel()
    origins = sx[:, None] * right[None, :] + sy[:, None] * up[None, :] - 80.0 * view[None, :]
    n_px = origins.shape[0]
    depth = np.full(n_px, np.inf)
    owner = np.full(n_px, -1, dtype=int)
    normals = np.zeros((n_px, 3))
    for index, prim in enumerate(world):
        try:
            Ainv = np.linalg.inv(prim.A)
        except np.linalg.LinAlgError:
            continue
        o = (origins - prim.c) @ Ainv.T
        d = Ainv @ view
        if prim.kind == "ell":
            a = float(d @ d)
            b = 2.0 * (o @ d)
            cc = np.einsum("ij,ij->i", o, o) - 1.0
            disc = b * b - 4.0 * a * cc
            hit = disc >= 0.0
            t = np.full(n_px, np.inf)
            t[hit] = (-b[hit] - np.sqrt(disc[hit])) / (2.0 * a)
            local = o + t[:, None] * d[None, :]
            n_local = local
        else:
            with np.errstate(divide="ignore", invalid="ignore"):
                inv = np.where(np.abs(d) > 1e-9, 1.0 / d, 1e9)
                t1 = (-1.0 - o) * inv
                t2 = (1.0 - o) * inv
            tmin = np.minimum(t1, t2)
            tmax = np.maximum(t1, t2)
            tnear = tmin.max(axis=1)
            tfar = tmax.min(axis=1)
            axis = tmin.argmax(axis=1)
            hit = (tnear <= tfar) & (tfar > 0.0)
            t = np.where(hit, tnear, np.inf)
            n_local = np.zeros_like(o)
            n_local[np.arange(n_px), axis] = -np.sign(d[axis])
        t = t - prim.lift
        closer = hit & (t < depth)
        if not closer.any():
            continue
        depth[closer] = t[closer]
        owner[closer] = index
        nw = n_local[closer] @ Ainv  # A^-T applied to row vectors
        nw /= np.maximum(np.linalg.norm(nw, axis=1, keepdims=True), 1e-9)
        normals[closer] = nw
    img = np.zeros((n_px, 4), dtype=np.uint8)
    covered = owner >= 0
    if covered.any():
        lam = np.clip(normals @ LIGHT, 0.0, 1.0)
        # A little wrap so the shadow side is not flat black.
        value = 0.2 + 0.85 * lam
        for index, prim in enumerate(world):
            sel = owner == index
            if not sel.any():
                continue
            if prim.emit is not None:
                img[sel, :3] = prim.emit
                img[sel, 3] = 255
                continue
            v = value[sel]
            step = np.digitize(v, BANDS)
            colors = np.array(prim.ramp, dtype=np.uint8)
            img[sel, :3] = colors[step]
            if prim.gloss:
                half = LIGHT - view
                half /= np.linalg.norm(half)
                spec = normals[sel] @ half
                shine = spec > 0.93
                if shine.any():
                    sub = img[sel]
                    sub[shine, :3] = (246, 242, 234)
                    img[sel] = sub
            img[sel, 3] = 255
    img = img.reshape(h, w, 4)
    depth2 = depth.reshape(h, w)
    owner2 = owner.reshape(h, w)
    parts = np.full((h, w), -1, dtype=int)
    part_ids = {}
    for index, prim in enumerate(world):
        key = prim.part if prim.part is not None else ("prim", index)
        part_ids.setdefault(key, len(part_ids))
        parts[owner2 == index] = part_ids[key]
    # Selective inner lines: a pixel whose 4-neighbour belongs to another part
    # that is clearly nearer gets its part's darkest ramp step.
    inner = np.zeros((h, w), dtype=bool)
    for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
        nb_part = np.full((h, w), -1, dtype=int)
        nb_depth = np.full((h, w), np.inf)
        ys = slice(max(dy, 0), h + min(dy, 0))
        yd = slice(max(-dy, 0), h + min(-dy, 0))
        xs = slice(max(dx, 0), w + min(dx, 0))
        xd = slice(max(-dx, 0), w + min(-dx, 0))
        nb_part[yd, xd] = parts[ys, xs]
        nb_depth[yd, xd] = depth2[ys, xs]
        inner |= (parts >= 0) & (nb_part >= 0) & (nb_part != parts) \
            & (depth2 - nb_depth > INNER_LINE_DEPTH)
    for index, prim in enumerate(world):
        if prim.emit is not None or prim.ramp is None:
            continue
        sel = inner & (owner2 == index)
        if sel.any():
            img[sel, :3] = prim.ramp[0] if prim.ramp[0] != INK else prim.ramp[1]
    # Marks (eyes, rivets): drawn where nothing nearer hides them.
    for mark in marks:
        p = M @ mark.p + T
        px = p @ right + anchor[0]
        py = anchor[1] - p @ up
        x0, y0 = int(math.floor(px)), int(math.floor(py))
        cells = [(x0, y0)]
        if mark.size >= 2:
            cells += [(x0 + 1, y0)]
        if mark.size >= 3:
            cells += [(x0, y0 + 1), (x0 + 1, y0 + 1)]
        for x, y in cells:
            if 0 <= x < w and 0 <= y < h:
                origin = (x + 0.5 - anchor[0]) * right + (anchor[1] - (y + 0.5)) * up - 80.0 * view
                t_mark = float((p - origin) @ view)
                if img[y, x, 3] == 0 or t_mark <= depth2[y, x] + 1.2:
                    img[y, x, :3] = mark.color
                    img[y, x, 3] = 255
    if tint is not None:
        img = tint(img)
    if outline:
        img = add_outline(img)
    return img


def add_outline(img, color=INK):
    alpha = img[:, :, 3] > 0
    h, w = alpha.shape
    edge = np.zeros_like(alpha)
    for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
        shifted = np.zeros_like(alpha)
        ys = slice(max(dy, 0), h + min(dy, 0))
        yd = slice(max(-dy, 0), h + min(-dy, 0))
        xs = slice(max(dx, 0), w + min(dx, 0))
        xd = slice(max(-dx, 0), w + min(-dx, 0))
        shifted[yd, xd] = alpha[ys, xs]
        edge |= shifted
    edge &= ~alpha
    out = img.copy()
    out[edge, :3] = color
    out[edge, 3] = 255
    return out
