namespace hollowrun;

import math;
import std;

// Hollowrun world: a cave that is a pure function of a seed and a world x coordinate, so
// nothing is stored and any two runs with the same seed see the same cave. All numbers are
// integers in 1/1024 pixel (`U`), which keeps replays, ghosts and fixtures exact everywhere.
// The world is 100 pixels tall, much taller than the smallest view, and scrolls right.

const U:           i64 = 1024;
const PH:          i64 = 100;
const START_PX:    i64 = 360;
const PX_PER_M:    i64 = 3;
const ZONE_PX:     i64 = 1200;
const ZONE_M:      i64 = 400;
const SLOT_PX:     i64 = 56;
const BLOCK_PX:    i64 = 100;
const HAZARD_FROM: i64 = 300;
const PIECE_START: i64 = 420;
const PIECE_SLOTS: i64 = 9;
const JAW_W:       i64 = 8;
const JAW_LANE:    i64 = 8 * U;
const GATE_W:      i64 = 4;
const PILLAR_W:    i64 = 6;
const MINE_R:      i64 = 2900;
const SWAY:        i64 = 3 * U;
const WIND_LEN:    i64 = 72;
// A falling rock starts to drop this far ahead of the ship (pixels) and has landed by the second.
const DROP_FAR:  i64 = 56;
const DROP_NEAR: i64 = 30;

// Hazard kinds.
const NONE:   i64 = 0;
const MINE:   i64 = 1;
const JAWS:   i64 = 2;
const WIND:   i64 = 3;
const GATE:   i64 = 4;
const PILLAR: i64 = 5;

// Palette fields: sky top, sky bottom, far silhouettes, rock, deep rock, rim light, glow, accent.
let palettes: u32[8][5] = [
    [0x06182b, 0x0b2f3d, 0x15546a, 0x1d4457, 0x0f2634, 0x56f0d4, 0x7ff5e0, 0xffd166],
    [0x1c0f0a, 0x321a0e, 0x6a3a1c, 0x56301c, 0x2c170d, 0xff9b45, 0xffb066, 0xffe27a],
    [0x140a2b, 0x25104a, 0x4a2a8c, 0x3a2468, 0x1c0f38, 0xe08cff, 0xd070ff, 0x7ff0ff],
    [0x0b1a2e, 0x163654, 0x335f8e, 0x2c4a70, 0x172840, 0xd2ecff, 0x9cd4ff, 0xffffff],
    [0x2a0a0c, 0x45140a, 0x8a2a14, 0x55201a, 0x2a0e0c, 0xff6a3c, 0xff8a4a, 0xffe08a],
];
let biome_names:   const u8[:][5] = ["GLOW CAVERNS", "RUST MINES", "CRYSTAL VEINS", "GALE TUNNELS", "MAGMA DEPTHS"];
let piece_names:   const u8[:][5] = ["LANTERN RUN", "CAVE-IN", "CRYSTAL FIELD", "GALE", "GATE CHICANE"];
let spike_top:     i64[5]         = [3, 3, 5, 2, 5];
let spike_bottom:  i64[5]         = [3, 3, 3, 2, 5];
let spike_density: i64[5]         = [50, 46, 58, 36, 60];
// How much wider the cave gets inside each zone's set piece, in pixels.
let piece_room: i64[5] = [0, 2, 6, 3, 1];

fn hash(seed: u64, salt: i64, n: i64) -> i64 {
    var z = seed + ((n + 1000000) as u64) * 0x9E3779B97F4A7C15 + (salt as u64) * 0xD1B54A32D192ED03;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return ((z ^ (z >> 31)) >> 40) as i64;
}

// Smooth value noise in 0..1023 with lattice spacing `period` pixels. `x` must be nonnegative.
fn noise(seed: u64, salt: i64, x: i64, period: i64) -> i64 {
    let p = period * U;
    let i = x / p;
    let t = (x % p) * 256 / p;
    let s = t * t * (768 - 2 * t) / 65536;
    let a = hash(seed, salt, i) % 1024;
    let b = hash(seed, salt, i + 1) % 1024;
    return a + (b - a) * s / 256;
}

// A sine-like wave over a phase of 0..1023 (a full turn), returning -1024..1024.
fn wave(phase: i64) -> i64 {
    let q = ((phase % 1024) + 1024) % 1024;
    let u = q % 512;
    let v = u * (512 - u) * 8 / 512;
    return if q < 512 { v } else { -v };
}

fn phase_of(tick: i64, period: i64, offset: i64) -> i64 { return ((tick + offset) % period) * 1024 / period; }

fn px_of(x: i64) -> i64 { return max(0, x / U - START_PX); }
fn meters_at(x: i64) -> i64 { return px_of(x) / PX_PER_M; }
fn zone_of(x: i64) -> i64 { return px_of(x) / ZONE_PX; }
fn biome_index(x: i64) -> i64 { return zone_of(x); }
fn biome_kind(index: i64) -> i64 { return index % 5; }
fn biome_tier(index: i64) -> i64 { return index / 5; }

// Biome colors blend over the last 60 pixels before a boundary.
struct Blend { a: i64, b: i64, t: i64 }

fn blend_at(x: i64) -> Blend {
    let p = px_of(x);
    let index = p / ZONE_PX;
    let r = p % ZONE_PX;
    let t = if r < ZONE_PX - 60 { 0 } else { (r - (ZONE_PX - 60)) * 256 / 60 };
    return Blend { biome_kind(index), biome_kind(index + 1), t };
}

// Scroll speed in 1/1024 px per tick: each zone is a faster tier, eased in over its first 60 px.
fn zone_speed(zone: i64) -> i64 { return 560 + 42 * min(zone, 9); }

fn speed_at(x: i64) -> i64 {
    let p = px_of(x);
    let z = p / ZONE_PX;
    let r = p % ZONE_PX;
    let now = zone_speed(z);
    if z == 0 || r >= 60 { return now; }
    let before = zone_speed(z - 1);
    return before + (now - before) * r / 60;
}

// The set piece of each zone runs for PIECE_SLOTS slots from PIECE_START pixels into the zone.
// 0 means outside it, up to 1024 inside, easing over 40 pixels at both ends.
fn piece_ramp(x: i64) -> i64 {
    let rel = px_of(x) % ZONE_PX;
    let edge = min(rel - (PIECE_START - 40), (PIECE_START + PIECE_SLOTS * SLOT_PX + 40) - rel);
    return clamp(edge * 1024 / 40, 0, 1024);
}

// The passage the generator keeps open beside every obstacle, in world units: 13 pixels early
// (ship 4 tall, so 9 to spare) easing to 10 later.
fn pass_min(zone: i64) -> i64 { return 13 * U - min(zone, 9) * U / 3; }

fn gap_at(seed: u64, x: i64) -> i64 {
    let p = min(px_of(x), 9 * ZONE_PX);
    let kind = biome_kind(zone_of(x));
    var g = 34 * U - p * 10 * U / 10 / ZONE_PX;
    g += piece_room[kind] * U * piece_ramp(x) / 1024;
    g += (noise(seed, 5, x, 90) - 512) * 5 * U / 1024;
    return max(24 * U, g);
}

fn spike(seed: u64, salt: i64, x: i64, period: i64, height: i64, density: i64) -> i64 {
    let p = period * U;
    let cell = x / p;
    let u = (x % p) * 1024 / p;
    let tri = 1024 - abs(2 * u - 1024);
    if hash(seed, salt + 100, cell) % 100 >= density { return 0; }
    let h = hash(seed, salt, cell) % 1024;
    return (h * h / 1024) * height * U / 1024 * tri / 1024;
}

struct Cave { ceil: i64, floor: i64, gap: i64, mid: i64 }

// The corridor at world x. `mid` wanders at most 19 pixels from the world centre with slopes
// the ship can climb, the rock never closes in beyond 22 per cent of the gap per side, so the
// open height never drops under 13 pixels.
fn cave_at(seed: u64, x: i64) -> Cave {
    let b = blend_at(x);
    let g = gap_at(seed, x);
    let ramp = clamp(px_of(x) * 1000 / 220, 0, 1000);
    let amount = (560 + min(px_of(x), 3 * ZONE_PX) * 330 / (3 * ZONE_PX)) * ramp / 1000;
    // Spike sizes follow the zone's rock, blended over the last 60 px so nothing jumps at a boundary.
    let top = spike_top[b.a] + (spike_top[b.b] - spike_top[b.a]) * b.t / 256;
    let bottom = spike_bottom[b.a] + (spike_bottom[b.b] - spike_bottom[b.a]) * b.t / 256;
    let density = spike_density[b.a] + (spike_density[b.b] - spike_density[b.a]) * b.t / 256;
    let big = (noise(seed, 6, x, 170) - 512) * 15 * U / 512;
    let small = (noise(seed, 7, x, 64) - 512) * 4 * U / 512;
    let mid = PH * U / 2 + (big + small) * amount / 1000;
    let nc = noise(seed, 8, x, 26);
    let nf = noise(seed, 9, x, 29);
    let ec = nc * nc / 1024 * 3 * U / 1024;
    let ef = nf * nf / 1024 * 3 * U / 1024;
    let sc = max(spike(seed, 20, x, 13, top, density), spike(seed, 22, x, 19, top * 2 / 3, density));
    let sf = max(spike(seed, 21, x, 14, bottom, density), spike(seed, 23, x, 21, bottom * 2 / 3, density));
    let cap = g * 22 / 100;
    return Cave { mid - g / 2 + min(ec + sc, cap), mid + g / 2 - min(ef + sf, cap), g, mid };
}

// ---- hazards ----

struct Hazard {
    kind: i64 = 0,
    x:    i64 = 0,
    y:    i64 = 0,
    a:    i64 = 0,
    b:    i64 = 0,
    c:    i64 = 0,
    id:   i64 = 0,
    // The corridor over the hazard (ceiling and floor), kept so a step never recomputes it.
    top: i64 = 0,
    bot: i64 = 0,
}

fn slot_of(x: i64) -> i64 { return x / U / SLOT_PX; }

// The set piece slot (0 up to PIECE_SLOTS - 1) a slot belongs to, or -1, and its zone.
fn piece_slot(slot: i64) -> i64, i64 {
    let nominal = slot * SLOT_PX - START_PX;
    if nominal < 0 { return -1, 0; }
    let z = nominal / ZONE_PX;
    let r = nominal % ZONE_PX;
    if r >= PIECE_START && r < PIECE_START + PIECE_SLOTS * SLOT_PX { return (r - PIECE_START) / SLOT_PX, z; }
    return -1, z;
}

// The open corridor over a span of world x, as (ceiling, floor), the tightest of three samples.
fn span_room(seed: u64, x0: i64, x1: i64) -> i64, i64 {
    var top:    i64 = 0;
    var bottom: i64 = PH * U;
    for k in 3 {
        let cv = cave_at(seed, x0 + (x1 - x0) * k / 2);
        top = max(top, cv.ceil);
        bottom = min(bottom, cv.floor);
    }
    return top, bottom;
}

// One possible hazard per slot of SLOT_PX pixels. Set pieces own the middle of their zone.
fn hazard_slot(seed: u64, slot: i64) -> Hazard {
    var h = Hazard { .. };
    let pi, z = piece_slot(slot);
    let kind = biome_kind(z);
    let tier = biome_tier(z);
    let jitter = hash(seed, 1, slot);
    let x0 = (slot * SLOT_PX + (if pi >= 0 { 14 + jitter % 10 } else { 4 + jitter % 24 })) * U;
    if x0 / U - START_PX < HAZARD_FROM { return h; }
    let r = hash(seed, 3, slot);
    var pick = NONE;
    if pi >= 0 {
        if kind == 1 || kind == 2 { pick = PILLAR; }
        else if kind == 3 { pick = if pi % 2 == 0 { WIND } else { NONE }; }
        else if kind == 4 { pick = GATE; }
    } else {
        var mine = 0;
        var jaws = 0;
        var wind = 0;
        var gate = 0;
        if kind == 0 { mine = 10; }
        if kind == 1 { mine = 30; }
        if kind == 2 { mine = 6; jaws = 22; gate = 6; }
        if kind == 3 { mine = 8; wind = 24; }
        if kind == 4 { mine = 10; jaws = 10; gate = 26; }
        let up = 4 * min(tier, 4);
        if tier > 0 { mine += up; jaws += if kind == 0 { 0 } else { up }; gate += if kind == 0 { 0 } else { up }; }
        let roll = hash(seed, 2, slot) % 100;
        var edge = 0;
        for option in [MINE, JAWS, WIND, GATE] {
            let chance = match option { MINE => mine, JAWS => jaws, WIND => wind, _ => gate };
            if pick == NONE && roll >= edge && roll < edge + chance { pick = option; }
            edge += chance;
        }
    }
    if pick == NONE { return h; }
    let span = if pick == WIND { WIND_LEN } else if pick == JAWS { JAW_W } else if pick == PILLAR { PILLAR_W } else if pick == GATE { GATE_W } else { 8 };
    let top, bottom = span_room(seed, x0 - 3 * U, x0 + (span + 3) * U);
    let free = bottom - top;
    let mid = (top + bottom) / 2;
    h.kind = pick;
    h.x = x0;
    h.id = slot;
    h.top = top;
    h.bot = bottom;
    if pick == MINE {
        let amp = (3 * U / 2 + (r % 4) * U / 2) + (if free > 28 * U { (r / 5) % 3 * U } else { 0 });
        let ext = 2 * (amp + MINE_R);
        let slack = free - ext - pass_min(z);
        if slack < 0 { h.kind = NONE; return h; }
        let wall = slack * ((r / 13) % 100) / 100;
        let above = (r / 7) % 2 == 0;
        h.a = amp;
        h.y = if above { top + wall + ext / 2 } else { bottom - wall - ext / 2 };
        h.b = 100 + (r / 11) % 60;
        h.c = (r / 17) % 150;
    } else if pick == JAWS {
        if free < 24 * U { h.kind = NONE; return h; }
        let reach = free / 2 - JAW_LANE - 2 * U;
        h.y = mid + (((r / 5) % 2001) - 1000) * min(reach, 5 * U) / 1000;
        h.a = 150 + (r / 7) % 50;
        h.c = (r / 19) % 160;
    } else if pick == WIND {
        let dir: i64 = if (r / 5) % 2 == 0 { -1 } else { 1 };
        h.a = (28 + (r / 3) % 10) * dir;
        h.b = WIND_LEN;
    } else if pick == PILLAR {
        let side: i64 = if kind == 2 { (if pi % 2 == 0 { -1 } else { 1 }) } else { (if (r / 3) % 2 == 0 { -1 } else { 1 }) };
        let share = 42 + (r / 11) % 16;
        h.b = side;
        h.a = min(free * share / 100, free - pass_min(z));
        h.c = if kind == 1 { 1 } else { 0 };
        h.y = if side < 0 { top } else { bottom };
    } else {
        if free < 22 * U { h.kind = NONE; return h; }
        let half = max(8 * U, free * 34 / 100);
        let reach = max(0, free / 2 - half - 2 * U);
        let swing: i64 = if pi >= 0 { (if pi % 2 == 0 { -1 } else { 1 }) } else { 0 };
        let off = if pi >= 0 { swing * reach * 8 / 10 } else { (((r / 5) % 2001) - 1000) * reach / 1000 };
        h.a = half;
        h.y = mid + off;
    }
    return h;
}

// Mines bob and sway on parabolic waves of world time `wt`.
fn mine_at(h: const Hazard&, wt: i64) -> i64, i64 {
    let by = h.y + wave(phase_of(wt, h.b, h.c)) * h.a / 1024;
    let bx = h.x + wave(phase_of(wt, h.b * 3 / 2, h.c * 2)) * SWAY / 1024;
    return bx, by;
}

// Jaw closure 0..1024 over time: open, warn, snap shut on the lit lane, hold, open again.
fn jaw_close(h: const Hazard&, wt: i64) -> i64 {
    let t = phase_of(wt, h.a, h.c);
    if t < 440 { return 0; }
    if t < 540 { return (t - 440) * 36 / 100; }
    if t < 640 { return 36 + (t - 540) * (1024 - 36) / 100; }
    if t < 780 { return 1024; }
    return 1024 - (t - 780) * 1024 / 244;
}

// The glow starts about 0.8 seconds before the snap and stays until the jaws open.
fn jaw_warning(h: const Hazard&, wt: i64) -> bool {
    let t = phase_of(wt, h.a, h.c);
    return t >= 330 && t < 700;
}

// Jaw tips (top tip, bottom tip) for closure `close`. The lane around `h.y` stays open.
fn jaw_tips(h: const Hazard&, close: i64) -> i64, i64 {
    return h.top + (h.y - JAW_LANE - h.top) * close / 1024, h.bot - (h.bot - (h.y + JAW_LANE)) * close / 1024;
}

// A rock hangs still until the ship is DROP_FAR pixels away, then falls and has landed at DROP_NEAR.
fn rock_fall(h: const Hazard&, ship_x: i64) -> i64 {
    if h.c == 0 { return 1024; }
    let ahead = (h.x - ship_x) / U;
    return clamp((DROP_FAR - ahead) * 1024 / (DROP_FAR - DROP_NEAR), 0, 1024);
}

// Pillar rectangle (x0, x1, y0, y1) for the ship at `ship_x`: a rock from the ceiling or floor.
fn pillar_box(h: const Hazard&, ship_x: i64) -> i64, i64, i64, i64 {
    let len = 3 * U + (h.a - 3 * U) * rock_fall(h, ship_x) / 1024;
    return h.x, h.x + PILLAR_W * U, if h.b < 0 { h.y - 3 * U } else { h.y - len }, if h.b < 0 { h.y + len } else { h.y + 3 * U };
}

// Vertical wind in 1/1024 px per tick squared at world x (positive pushes down).
fn wind_of(h: const Hazard&, x: i64) -> i64 {
    if h.kind != WIND { return 0; }
    let into = x - h.x;
    let out = h.x + h.b * U - x;
    if into < 0 || out < 0 { return 0; }
    return h.a * min(min(into, out), 8 * U) / (8 * U);
}

// The loose world rectangle a hazard occupies, for keeping pickups out of its way.
fn hazard_box(h: const Hazard&) -> i64, i64, i64, i64 {
    if h.kind == MINE { return h.x - 4 * U, h.x + 4 * U, h.y - h.a - 5 * U, h.y + h.a + 5 * U; }
    if h.kind == PILLAR { return h.x - 3 * U, h.x + (PILLAR_W + 3) * U, h.y - 200 * U, h.y + 200 * U; }
    if h.kind == JAWS { return h.x - 3 * U, h.x + (JAW_W + 3) * U, 0, PH * U; }
    if h.kind == GATE { return h.x - 3 * U, h.x + (GATE_W + 3) * U, 0, PH * U; }
    return 0, 0, 0, 0;
}

// ---- items ----

struct Item { present: bool = false, kind: i64 = 0, x: i64 = 0, y: i64 = 0, id: i64 = 0 }

const GEM:    i64 = 1;
const CELL:   i64 = 2;
const SHIELD: i64 = 3;
const MAGNET: i64 = 4;
const SLOW:   i64 = 5;
const REPAIR: i64 = 6;

fn blocked(seed: u64, x: i64, y: i64) -> bool {
    let slot = slot_of(x);
    for s in slot - 2..slot + 3 {
        let h = hazard_slot(seed, s);
        if h.kind == NONE || h.kind == WIND { continue; }
        let x0, x1, y0, y1 = hazard_box(h);
        if x >= x0 && x <= x1 && y >= y0 && y <= y1 { return true; }
    }
    return false;
}

fn block_of(x: i64) -> i64 { return (x / U - START_PX - 60 + 1000 * BLOCK_PX) / BLOCK_PX - 1000; }

// Each block of BLOCK_PX has a string of five gems (k 0..4), maybe a fuel cell (k 5) and maybe a
// power-up or hull repair (k 6). Zone 0's set piece is a lantern run: full ribbons of gems.
fn item_at(seed: u64, blk: i64, k: i64) -> Item {
    var item = Item { .. };
    let bx = (START_PX + 60 + blk * BLOCK_PX) * U;
    let r = hash(seed, 12, blk);
    let id = blk * 8 + k;
    if k < 5 {
        let spacing = 7;
        let x = bx + (8 + k * spacing) * U;
        let lantern = biome_kind(zone_of(x)) == 0 && piece_ramp(x) > 512;
        if !lantern && hash(seed, 11, blk) % 100 >= 66 { return item; }
        let cv = cave_at(seed, x);
        let room = (cv.floor - cv.ceil) / 2 - 3 * U;
        if room <= 0 { return item; }
        var y: i64 = 0;
        if lantern {
            y = cv.mid + wave((x / U) * 1024 / 60) * min(room, 9 * U) / 1024;
        } else {
            let risky = r % 100 < 40;
            let side: i64 = if (r / 100) % 2 == 0 { -1 } else { 1 };
            let off = if risky { side * room } else { ((r / 7) % 2001 - 1000) * room / 1000 };
            y = cv.mid + off + wave(k * 205) / 2;
        }
        y = clamp(y, cv.ceil + 3 * U, cv.floor - 3 * U);
        if blocked(seed, x, y) { return item; }
        item = Item { true, GEM, x, y, id };
    } else if k == 5 {
        if hash(seed, 13, blk) % 100 >= 24 && blk >= 2 { return item; }
        let x = bx + (62 + hash(seed, 14, blk) % 24) * U;
        let cv = cave_at(seed, x);
        let room = (cv.floor - cv.ceil) / 2 - 3 * U;
        if room <= 0 { return item; }
        let y = cv.mid + ((r / 11) % 2001 - 1000) * room / 1000 * 8 / 10;
        if blocked(seed, x, y) { return item; }
        item = Item { true, CELL, x, y, id };
    } else {
        if hash(seed, 15, blk) % 100 >= 34 || blk < 1 { return item; }
        let x = bx + (28 + hash(seed, 16, blk) % 24) * U;
        let cv = cave_at(seed, x);
        let room = (cv.floor - cv.ceil) / 2 - 3 * U;
        if room <= 0 { return item; }
        let pick = hash(seed, 17, blk) % 100;
        let kind = if pick < 28 { REPAIR } else if pick < 56 { SHIELD } else if pick < 78 { MAGNET } else { SLOW };
        let y = cv.mid + ((r / 3) % 2001 - 1000) * room / 1000 * 6 / 10;
        if blocked(seed, x, y) { return item; }
        item = Item { true, kind, x, y, id };
    }
    return item;
}
