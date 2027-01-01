#!/usr/bin/env python3
"""Renders the concrete room behind the main window.

    python3 scripts/render-room.py            # writes Sources/RecordCallCore/Resources/room.jpg
    python3 scripts/render-room.py --light    # writes .../room-light.jpg, the same room in daylight

A small ray caster: a box room seen from a low camera, lit by one soft ceiling light,
with procedural formwork concrete on the walls and a polished floor that reflects them.
Needs numpy and Pillow. The script prints the height of the floor line, as a fraction of
the image: ConcreteRoom.floorLine in Theme.swift must match it.
"""
import sys
import numpy as np
from PIL import Image

LIGHT = "--light" in sys.argv
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = ARGS[0] if ARGS else f"Sources/RecordCallCore/Resources/room{'-light' if LIGHT else ''}.jpg"
# Dark: a dim studio. Light: the same room flooded with daylight, for the light appearance.
EXPOSURE, FLOOR_ALBEDO, VIGNETTE = (1.25, 0.34, 0.12) if LIGHT else (0.15, 0.17, 0.34)
# Resources/ is flat once built: the name must not collide with a .lproj file.
WIDTH, HEIGHT, SS = 2400, 1560, 2          # final size, supersampling
ROOM_W, ROOM_H, ROOM_D = 9.0, 4.5, 6.5     # metres; the camera stands at z = 0
CAM_Y, HALF_FOV_TAN, HORIZON = 0.9, 0.81, 0.35
PANEL_W, PANEL_H = 1.8, 0.9
PPM = 300                                   # texture pixels per metre


def fbm(h, w, octaves, seed, base=3, squash=1.0):
    rng = np.random.default_rng(seed)
    out = np.zeros((h, w), np.float32)
    amp, total = 1.0, 0.0
    for o in range(octaves):
        gh = max(2, int(base * 2 ** o))
        gw = max(2, int(base * 2 ** o * w / h * squash))
        grid = rng.random((gh, gw), dtype=np.float32)
        out += amp * np.asarray(Image.fromarray(grid, mode="F").resize((w, h), Image.BICUBIC))
        total += amp
        amp *= 0.55
    return out / total - 0.5


def wall_texture(width_m, height_m, seed):
    w, h = int(width_m * PPM), int(height_m * PPM)
    rng = np.random.default_rng(seed)
    x = (np.arange(w, dtype=np.float32) + 0.5) / PPM
    y = (np.arange(h, dtype=np.float32) + 0.5) / PPM          # up from the floor
    X, Y = np.meshgrid(x, y)
    t = np.full((h, w), 0.5, np.float32)
    t += 0.20 * fbm(h, w, 6, seed)                             # clouds
    t += 0.10 * fbm(h, w, 4, seed + 1, base=24)                # mottling
    # Water streaks run down from the top of the wall.
    streaks = fbm(h, w, 3, seed + 2, base=2, squash=40)
    t += 0.09 * streaks * (0.35 + 0.65 * (Y / height_m))
    t += rng.normal(0, 0.012, (h, w)).astype(np.float32)      # sand grain
    # Each pour has its own tone.
    col = np.floor(X / PANEL_W).astype(int)
    row = np.floor(Y / PANEL_H).astype(int)
    tones = rng.normal(0, 0.022, (row.max() + 1, col.max() + 1)).astype(np.float32)
    t += tones[row, col]
    # Seams between formwork panels: a dark groove, a lighter lip beside it.
    dx = np.abs((X + PANEL_W / 2) % PANEL_W - PANEL_W / 2)
    dy = np.abs((Y + PANEL_H / 2) % PANEL_H - PANEL_H / 2)
    d = np.minimum(dx, dy)
    t -= 0.20 * np.exp(-(d / 0.0035) ** 2)
    t += 0.030 * np.exp(-((d - 0.012) / 0.007) ** 2)
    # Tie holes: six per panel, recessed, with a lit lower rim.
    px, py = X % PANEL_W, Y % PANEL_H
    for fx in (1 / 6, 0.5, 5 / 6):
        for fy in (0.25, 0.75):
            ddx, ddy = px - fx * PANEL_W, py - fy * PANEL_H
            r = np.sqrt(ddx ** 2 + ddy ** 2)
            t -= 0.30 * np.clip(1 - r / 0.020, 0, 1) ** 0.5
            t += 0.05 * np.exp(-((r - 0.026) / 0.006) ** 2) * np.clip(-ddy / 0.026, 0, 1)
    # Air pockets.
    for _ in range(int(width_m * height_m * 90)):
        cx, cy = rng.integers(2, w - 2), rng.integers(2, h - 2)
        t[cy - 1:cy + 1, cx - 1:cx + 1] -= rng.uniform(0.04, 0.12)
    return np.clip(t, 0.05, 1).astype(np.float32)


def floor_texture(width_m, depth_m, seed):
    w, h = int(width_m * PPM), int(depth_m * PPM)
    rng = np.random.default_rng(seed)
    t = np.full((h, w), 0.5, np.float32)
    t += 0.16 * fbm(h, w, 6, seed)
    t += 0.06 * fbm(h, w, 3, seed + 1, base=30)
    t += rng.normal(0, 0.008, (h, w)).astype(np.float32)
    return np.clip(t, 0.05, 1)


BACK = wall_texture(ROOM_W, ROOM_H, 1)
SIDE_L = wall_texture(ROOM_D + 1.5, ROOM_H, 2)
SIDE_R = wall_texture(ROOM_D + 1.5, ROOM_H, 3)
FLOOR = floor_texture(ROOM_W, ROOM_D + 1.5, 4)

# One soft light in the ceiling, sampled as a grid of points.
LIGHTS = [(x, ROOM_H, z) for x in np.linspace(-2.6, 2.6, 7) for z in np.linspace(3.0, 5.4, 4)]


def sample(tex, u, v):
    h, w = tex.shape
    return tex[np.clip((v * PPM).astype(int), 0, h - 1), np.clip((u * PPM).astype(int), 0, w - 1)]


def trace(ox, oy, oz, dx, dy, dz):
    """Diffuse radiance seen along each ray, and what was hit (0 back, 1 floor, 2 left, 3 right, 4 ceiling)."""
    inf = np.float32(1e9)
    with np.errstate(divide="ignore", invalid="ignore"):
        t_back = np.where(dz > 0, (ROOM_D - oz) / dz, inf)
        t_floor = np.where(dy < 0, -oy / dy, inf)
        t_left = np.where(dx < 0, (-ROOM_W / 2 - ox) / dx, inf)
        t_right = np.where(dx > 0, (ROOM_W / 2 - ox) / dx, inf)
        t_ceil = np.where(dy > 0, (ROOM_H - oy) / dy, inf)
    ts = np.stack([t_back, t_floor, t_left, t_right, t_ceil])
    ts = np.where(ts > 1e-4, ts, inf)
    hit = np.argmin(ts, axis=0)
    t = np.min(ts, axis=0)
    px, py, pz = ox + dx * t, oy + dy * t, oz + dz * t
    albedo = np.select(
        [hit == 0, hit == 1, hit == 2, hit == 3],
        [0.56 * sample(BACK, px + ROOM_W / 2, py),
         FLOOR_ALBEDO * sample(FLOOR, px + ROOM_W / 2, pz + 1.5),
         0.56 * sample(SIDE_L, pz + 1.5, py),
         0.56 * sample(SIDE_R, pz + 1.5, py)],
        default=0.4,
    ).astype(np.float32)
    nx = np.select([hit == 2, hit == 3], [1.0, -1.0], default=0.0)
    ny = np.select([hit == 1, hit == 4], [1.0, -1.0], default=0.0)
    nz = np.where(hit == 0, -1.0, 0.0)
    light = np.full(px.shape, 0.05, np.float32)                # bounce light
    for lx, ly, lz in LIGHTS:
        vx, vy, vz = lx - px, ly - py, lz - pz
        d2 = vx * vx + vy * vy + vz * vz + 0.05
        d = np.sqrt(d2)
        cos_surface = np.clip((nx * vx + ny * vy + nz * vz) / d, 0, 1)
        cos_light = np.clip(vy / d, 0, 1)
        light += (9.0 / len(LIGHTS)) * cos_surface * cos_light / d2
    # Corners gather shadow.
    ao = np.ones(px.shape, np.float32)
    for dist, mask in (
        (py, hit != 1), (ROOM_H - py, hit != 4), (px + ROOM_W / 2, hit != 2),
        (ROOM_W / 2 - px, hit != 3), (ROOM_D - pz, hit != 0),
    ):
        ao *= np.where(mask, 1 - 0.42 * np.exp(-np.clip(dist, 0, None) / 0.45), 1)
    return albedo * light * ao, hit, (px, py, pz)


w, h = WIDTH * SS, HEIGHT * SS
u = (np.arange(w, dtype=np.float32) + 0.5) / w
v = (np.arange(h, dtype=np.float32) + 0.5) / h
U, V = np.meshgrid(u, v)
half_h = HALF_FOV_TAN * HEIGHT / WIDTH
dx = (U - 0.5) * 2 * HALF_FOV_TAN
dy = (HORIZON - V) * 2 * half_h
dz = np.ones_like(dx)
zero = np.zeros_like(dx)
color, hit, (px, py, pz) = trace(zero, zero + CAM_Y, zero, dx, dy, dz)

# The polished floor mirrors the room, more at grazing angles.
floor = hit == 1
mirror, _, _ = trace(px, py + 1e-3, pz, dx, -dy, dz)
norm = np.sqrt(dx * dx + dy * dy + 1)
fresnel = 0.06 + 0.94 * (1 - np.clip(-dy / norm, 0, 1)) ** 5
# Blurred by shrinking and enlarging: Pillow's Gaussian blur does not take float images.
reflection = Image.fromarray(mirror.astype(np.float32), mode="F")
reflection = np.asarray(reflection.resize((w // 5, h // 10), Image.BOX).resize((w, h), Image.BICUBIC))
color = np.where(floor, color * (1 - 0.5 * fresnel) + 0.9 * fresnel * reflection, color)

# Exposure, a soft shoulder, gamma.
back = hit == 0
color *= EXPOSURE / np.median(color[back])
color = color / (1 + 0.6 * color)
image = np.clip(color, 0, 1) ** (1 / 2.2)
# Lens: darker corners.
r2 = ((U - 0.5) * 2) ** 2 + ((V - 0.45) * 2 * HEIGHT / WIDTH) ** 2
image *= 1 - VIGNETTE * np.clip(r2, 0, 1.6) ** 1.2

final = Image.fromarray((np.clip(image, 0, 1) * 255).astype(np.uint8), mode="L").resize((WIDTH, HEIGHT), Image.LANCZOS)
grain = np.random.default_rng(9).normal(0, 2.2, (HEIGHT, WIDTH))
final = Image.fromarray(np.clip(np.asarray(final, np.float32) + grain, 0, 255).astype(np.uint8), mode="L")
final.save(OUT, quality=88)
print(f"{OUT}: {WIDTH}x{HEIGHT}, floor line at {HORIZON + (CAM_Y / ROOM_D) / (2 * half_h):.4f} of the height")
