namespace hollowrun;

import math;
import std;

// Hollowrun world: a cave that is a pure function of a seed and a world x coordinate, so
// nothing is stored and any two runs with the same seed see the same cave. All numbers are
// integers in 1/1024 pixel (`U`), which keeps replays, ghosts and fixtures exact everywhere.

const U:        i64 = 1024;
const PH:       i64 = 36;
const START_PX: i64 = 400;
const PX_PER_M: i64 = 3;
const BIOME_M:  i64 = 300;
const BIOME_PX: i64 = 900;
const SLOT_PX:  i64 = 36;
const BLOCK_PX: i64 = 100;
const MARGIN:   i64 = 3;
const JAW_W:    i64 = 7;
const GATE_W:   i64 = 3;
const MINE_R:   i64 = 2560;
const SWAY:     i64 = 3072;
const WIND_LEN: i64 = 64;

// Hazard kinds.
const NONE: i64 = 0;
const MINE: i64 = 1;
const JAWS: i64 = 2;
const WIND: i64 = 3;
const GATE: i64 = 4;

// Palette fields: sky top, sky bottom, far silhouettes, rock, deep rock, rim light, glow, accent.
let palettes: u32[8][5] = [
    [0x06182b, 0x0b2f3d, 0x15546a, 0x1d4457, 0x0f2634, 0x56f0d4, 0x7ff5e0, 0xffd166],
    [0x1c0f0a, 0x321a0e, 0x6a3a1c, 0x56301c, 0x2c170d, 0xff9b45, 0xffb066, 0xffe27a],
    [0x140a2b, 0x25104a, 0x4a2a8c, 0x3a2468, 0x1c0f38, 0xe08cff, 0xd070ff, 0x7ff0ff],
    [0x0b1a2e, 0x163654, 0x335f8e, 0x2c4a70, 0x172840, 0xd2ecff, 0x9cd4ff, 0xffffff],
    [0x2a0a0c, 0x45140a, 0x8a2a14, 0x55201a, 0x2a0e0c, 0xff6a3c, 0xff8a4a, 0xffe08a],
];
let biome_names:   const u8[:][5] = ["GLOW CAVERNS", "RUST MINES", "CRYSTAL VEINS", "GALE TUNNELS", "MAGMA DEPTHS"];
let spike_top:     i64[5]         = [7, 3, 5, 2, 5];
let spike_bottom:  i64[5]         = [5, 3, 3, 2, 6];
let spike_density: i64[5]         = [72, 50, 62, 40, 66];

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

fn meters_at(x: i64) -> i64 { return max(0, (x / U - START_PX) / PX_PER_M); }
fn biome_index(x: i64) -> i64 { return meters_at(x) / BIOME_M; }
fn biome_kind(index: i64) -> i64 { return index % 5; }
fn biome_tier(index: i64) -> i64 { return index / 5; }

// Biome colors blend over the last 60 pixels before a boundary.
struct Blend { a: i64, b: i64, t: i64 }

fn blend_at(x: i64) -> Blend {
    let p = max(0, x / U - START_PX);
    let index = p / BIOME_PX;
    let r = p % BIOME_PX;
    let t = if r < BIOME_PX - 60 { 0 } else { (r - (BIOME_PX - 60)) * 256 / 60 };
    return Blend { biome_kind(index), biome_kind(index + 1), t };
}

fn speed_at(x: i64) -> i64 { return 640 + min(meters_at(x), 3000) * 25 / 100; }

struct Cave { ceil: i64, floor: i64, gap: i64, mid: i64 }

fn gap_at(seed: u64, x: i64) -> i64 {
    let m = meters_at(x);
    let kind = biome_kind(biome_index(x));
    var g = 24 * U - min(m, 2400) * 10 * U / 2400;
    if kind == 2 || kind == 4 { g -= U; }
    if kind == 3 { g += 2 * U; }
    g += (noise(seed, 5, x, 70) - 512) * 3 * U / 512;
    return max(13 * U, g);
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

fn cave_at(seed: u64, x: i64) -> Cave {
    let m = meters_at(x);
    let kind = biome_kind(biome_index(x));
    let g = gap_at(seed, x);
    let n = (noise(seed, 6, x, 95) * 2 + noise(seed, 7, x, 33)) / 3;
    let half = PH * U / 2 - MARGIN * U - g / 2;
    let scale = 400 + min(m, 1500) * 600 / 1500;
    let mid = PH * U / 2 + (n - 512) * half / 512 * scale / 1000;
    let nc = noise(seed, 8, x, 26);
    let nf = noise(seed, 9, x, 29);
    let ec = nc * nc / 1024 * 6 * U / 1024;
    let ef = nf * nf / 1024 * 6 * U / 1024;
    let cap = g / 4;
    let sc = max(spike(seed, 20, x, 11, spike_top[kind], spike_density[kind]),
        spike(seed, 22, x, 17, spike_top[kind] * 2 / 3, spike_density[kind]));
    let sf = max(spike(seed, 21, x, 12, spike_bottom[kind], spike_density[kind]),
        spike(seed, 23, x, 19, spike_bottom[kind] * 2 / 3, spike_density[kind]));
    let ceil_open = max(MARGIN * U, mid - g / 2 - ec);
    let floor_open = min((PH - MARGIN) * U, mid + g / 2 + ef);
    return Cave { ceil_open + min(sc, ec + cap), floor_open - min(sf, ef + cap), g, mid };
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
}

// One possible hazard per slot of SLOT_PX pixels, chosen by biome and tier.
fn hazard_slot(seed: u64, slot: i64) -> Hazard {
    var h = Hazard { .. };
    let x0 = (slot * SLOT_PX + hash(seed, 1, slot) % 14) * U;
    let m = meters_at(x0);
    if m < 90 { return h; }
    let index = biome_index(x0);
    let kind = biome_kind(index);
    let tier = biome_tier(index);
    var mine = 0;
    var jaws = 0;
    var wind = 0;
    var gate = 0;
    if kind == 0 { mine = 6 * tier * 3; }
    if kind == 1 { mine = 48; }
    if kind == 2 { mine = 8; jaws = 42; gate = 8; }
    if kind == 3 { mine = 8; wind = 46; }
    if kind == 4 { mine = 18; jaws = 8; gate = 40; }
    if tier > 0 && kind != 0 {
        mine += 5 * min(tier, 4);
        jaws += 5 * min(tier, 4);
        gate += 4 * min(tier, 4);
    }
    if kind == 3 && slot % 2 != 0 { wind = 0; }
    let roll = hash(seed, 2, slot) % 100;
    var pick = NONE;
    var edge = 0;
    for option in [MINE, JAWS, WIND, GATE] {
        let chance = match option { MINE => mine, JAWS => jaws, WIND => wind, _ => gate };
        if pick == NONE && roll >= edge && roll < edge + chance { pick = option; }
        edge += chance;
    }
    if pick == NONE { return h; }
    let cv = cave_at(seed, x0 + 3 * U);
    let cw = cave_at(seed, x0 + 12 * U);
    let free = min(cv.floor - cv.ceil, cw.floor - cw.ceil);
    let r = hash(seed, 3, slot);
    h.kind = pick;
    h.x = x0;
    h.id = slot;
    if pick == MINE {
        if free < 12 * U { h.kind = NONE; return h; }
        let amp = min(2 * U + (r % 5) * U, free / 2 - 3 * U + 200);
        let reach = max(0, free / 2 - 3 * U - amp);
        h.a = max(U, amp);
        h.y = (cv.ceil + cv.floor) / 2 + (((r / 5) % 2001) - 1000) * reach / 1000;
        h.b = 96 + (r / 11) % 56;
        h.c = (r / 13) % 150;
    } else if pick == JAWS {
        if free < 9 * U { h.kind = NONE; return h; }
        h.a = 100 + (r / 7) % 40;
        h.c = (r / 17) % 140;
    } else if pick == WIND {
        let dir: i64 = if (r / 5) % 2 == 0 { -1 } else { 1 };
        h.a = (30 + (r / 3) % 24) * dir;
        h.b = WIND_LEN;
    } else {
        if free < 13 * U { h.kind = NONE; return h; }
        let half = max(3 * U + 600, (free - 8 * U) / 3 + 3 * U);
        let reach = max(0, free / 2 - half - U);
        h.a = half;
        h.y = (cv.ceil + cv.floor) / 2 + (((r / 5) % 2001) - 1000) * reach / 1000;
    }
    return h;
}

fn slot_of(x: i64) -> i64 { return x / U / SLOT_PX; }

// Mines bob and sway on parabolic waves.
fn mine_at(h: const Hazard&, tick: i64) -> i64, i64 {
    let by = h.y + wave(phase_of(tick, h.b, h.c)) * h.a / 1024;
    let bx = h.x + wave(phase_of(tick, h.b * 3 / 2, h.c * 2)) * SWAY / 1024;
    return bx, by;
}

// Jaw closure 0..1024 over time: open, warn, snap shut, hold, open again.
fn jaw_close(h: const Hazard&, tick: i64) -> i64 {
    let t = phase_of(tick, h.a, h.c);
    if t < 440 { return 0; }
    if t < 520 { return (t - 440) * 36 / 80; }
    if t < 640 { return 36 + (t - 520) * (1024 - 36) / 120; }
    if t < 780 { return 1024; }
    return 1024 - (t - 780) * 1024 / 244;
}

fn jaw_warning(h: const Hazard&, tick: i64) -> bool {
    let t = phase_of(tick, h.a, h.c);
    return t >= 380 && t < 640;
}

// Jaw tips (top tip, bottom tip) at the jaw center for closure `close`.
fn jaw_tips(seed: u64, h: const Hazard&, close: i64) -> i64, i64 {
    let cv = cave_at(seed, h.x + JAW_W * U / 2);
    let mid = (cv.ceil + cv.floor) / 2;
    return cv.ceil + (mid - U / 2 - cv.ceil) * close / 1024, cv.floor - (cv.floor - mid - U / 2) * close / 1024;
}

// Vertical wind in 1/1024 px per tick squared at world x (positive pushes down).
fn wind_at(seed: u64, x: i64) -> i64 {
    var total: i64 = 0;
    let slot = slot_of(x);
    for s in slot - 2..slot + 1 {
        let h = hazard_slot(seed, s);
        if h.kind != WIND { continue; }
        let into = x - h.x;
        let out = h.x + h.b * U - x;
        if into < 0 || out < 0 { continue; }
        total += h.a * min(min(into, out), 8 * U) / (8 * U);
    }
    return total;
}

// ---- items ----

struct Item { present: bool = false, kind: i64 = 0, x: i64 = 0, y: i64 = 0, id: i64 = 0 }

const GEM:  i64 = 1;
const CELL: i64 = 2;

// Each blk of BLOCK_PX has a string of five gems (k 0..4) and maybe a fuel cell (k 5).
fn item_at(seed: u64, blk: i64, k: i64) -> Item {
    var item = Item { .. };
    let bx = (START_PX + 60 + blk * BLOCK_PX) * U;
    let r = hash(seed, 12, blk);
    if k < 5 {
        if hash(seed, 11, blk) % 100 >= 66 { return item; }
        let x = bx + (8 + k * 7) * U;
        let cv = cave_at(seed, x);
        let room = (cv.floor - cv.ceil) / 2 - 2 * U - 500;
        if room <= 0 { return item; }
        let risky = r % 100 < 50;
        let side: i64 = if (r / 100) % 2 == 0 { -1 } else { 1 };
        let off = if risky { side * room } else { ((r / 7) % 2001 - 1000) * room / 1000 };
        item = Item { true, GEM, x, (cv.ceil + cv.floor) / 2 + off + wave(k * 205) / 2, blk * 8 + k };
    } else {
        if hash(seed, 13, blk) % 100 >= 65 && blk >= 2 { return item; }
        let x = bx + (62 + hash(seed, 14, blk) % 24) * U;
        let cv = cave_at(seed, x);
        let room = (cv.floor - cv.ceil) / 2 - 2 * U - 500;
        if room <= 0 { return item; }
        let off = ((r / 11) % 2001 - 1000) * room / 1000 * 8 / 10;
        item = Item { true, CELL, x, (cv.ceil + cv.floor) / 2 + off, blk * 8 + k };
    }
    return item;
}

fn block_of(x: i64) -> i64 { return (x / U - START_PX - 60) / BLOCK_PX; }
