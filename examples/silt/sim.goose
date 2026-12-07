namespace silt;

import std;

// The falling-sand world. Every cell of the playfield is one packed u32:
//   bits 0-7   material
//   bits 8-15  aux (life, charge, bloom flag, what a spout emits)
//   bits 16-23 tint (a fixed random number that colours the cell, never changes)
//   bits 24-31 stamp (the low byte of the tick that last moved the cell, so it moves once a tick)
// The grid is as big as the playfield's device pixels, so it follows the terminal and the Pixel
// detail setting. It is cut into 16x16 chunks that sleep when nothing in them changed.
// Everything is integers and a private xorshift generator, so a seed and a script replay exactly.

const AIR:       i32 = 0;
const WALL:      i32 = 1;
const STONE:     i32 = 2;
const SAND:      i32 = 3;
const WATER:     i32 = 4;
const OIL:       i32 = 5;
const FIRE:      i32 = 6;
const SMOKE:     i32 = 7;
const STEAM:     i32 = 8;
const WOOD:      i32 = 9;
const PLANT:     i32 = 10;
const ACID:      i32 = 11;
const LAVA:      i32 = 12;
const ICE:       i32 = 13;
const SEED:      i32 = 14;
const SPOUT:     i32 = 15;
const DRAIN:     i32 = 16;
const BUD:       i32 = 17;
const GLASS:     i32 = 18;
const ASH:       i32 = 19;
const MATERIALS: i32 = 20;

// 0 static, 1 powder, 2 liquid, 3 gas.
let KIND:    i32[20] = [0, 0, 0, 1, 2, 2, 3, 3, 3, 0, 0, 2, 2, 0, 1, 0, 0, 0, 0, 1];
let DENSITY: i32[20] = [0, 99, 99, 8, 4, 2, 0, 0, 0, 99, 99, 5, 9, 99, 6, 99, 99, 99, 99, 3];
let NAMES: const u8[:][20] = ["Air", "Bedrock", "Stone", "Sand", "Water", "Oil", "Fire", "Smoke", "Steam", "Wood", "Plant",
    "Acid", "Lava", "Ice", "Seed", "Spout", "Drain", "Bud", "Glass", "Ash"];

let ACTIVE: i32[20] = [0, 0, 0, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1, 1, 0, 1];

const FUEL: i32 = 100;

const CH:         i32 = 16;
const MAX_W:      i32 = 640;
const MAX_H:      i32 = 400;
const CAP:        i32 = 256000;
const MAX_CHUNKS: i32 = 1024;

struct Sim {
    w:    i32 = 0,
    h:    i32 = 0,
    cw:   i32 = 0,
    ch:   i32 = 0,
    tick: i32 = 0,
    rng:  u32 = 2463534242,
    // Resolution scale in sixteenths of a design unit per cell: 16 is one cell per unit. Speeds,
    // fall steps and reaction chances follow it so a finer grid plays like a coarser one.
    k:     i32 = 16,
    fall:  i32 = 1,
    awake: i32 = 0,
    stamp: u32 = 0,
    // Reactions seen during the last step, for sound: steam, quench, dissolve, ignite. Output only.
    react: i32[4]   = [0; 4],
    wake:  u8[1024] = [0; 1024],
    // The grid, row by row. Capacity is for the largest terminal the arcade draws.
    cells: u32[..],
}

fn sim_new() -> Sim { return Sim { cells: [..CAP], .. }; }

fn sim_resize(s: Sim&, w: i32, h: i32) {
    s.w = clamp(w, 8, MAX_W);
    s.h = clamp(h, 8, MAX_H);
    s.cw = (s.w + CH - 1) / CH;
    s.ch = (s.h + CH - 1) / CH;
    s.cells.resize((s.w * s.h) as i64, 0);
    for i in s.cells.len { s.cells[i] = 0; }
    sim_wake_all(s);
}

fn sim_wake_all(s: Sim&) {
    for i in MAX_CHUNKS { s.wake[i] = if i < s.cw * s.ch { 3 } else { 0 }; }
}

fn set_scale(s: Sim&, k: i32) {
    s.k = clamp(k, 6, 64);
    s.fall = clamp((s.k + 8) / 16, 1, 3);
}

// Chance in 256 scaled by the resolution so a reaction crosses the same distance per second.
inline fn scaled(s: Sim&, p: i32) -> i32 { return min(255, p * s.k / 16); }

inline fn roll(s: Sim&) -> u32 {
    var x = s.rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    s.rng = x;
    return x;
}

// True with chance p in 256.
inline fn chance(s: Sim&, p: i32) -> bool { return ((roll(s) >> 11) & 255) < p as u32; }
inline fn below_n(s: Sim&, n: i32) -> i32 { return ((roll(s) >> 9) % n as u32) as i32; }
inline fn coin(s: Sim&) -> bool { return (roll(s) & 0x100) != 0; }

inline fn cell(m: i32, aux: i32, tint: i32) -> u32 { return (m as u32) | ((aux as u32) << 8) | ((tint as u32) << 16); }
inline fn mat_of(c: u32) -> i32 { return (c & 255) as i32; }
inline fn aux_of(c: u32) -> i32 { return ((c >> 8) & 255) as i32; }
inline fn tint_of(c: u32) -> i32 { return ((c >> 16) & 255) as i32; }

inline fn inside(s: Sim&, x: i32, y: i32) -> bool { return x >= 0 && y >= 0 && x < s.w && y < s.h; }

// The material at (x, y); outside the grid is bedrock.
inline fn mat_at(s: Sim&, x: i32, y: i32) -> i32 {
    if x < 0 || y < 0 || x >= s.w || y >= s.h { return WALL; }
    return (s.cells[(y * s.w + x) as i64] & 255) as i32;
}

fn cell_at(s: Sim&, x: i32, y: i32) -> u32 {
    if x < 0 || y < 0 || x >= s.w || y >= s.h { return cell(WALL, 0, 0); }
    return s.cells[(y * s.w + x) as i64];
}

// Keep the chunk holding (x, y), and a neighbouring chunk when it sits on the edge, awake.
fn touch(s: Sim&, x: i32, y: i32) {
    let cx = x / CH;
    let cy = y / CH;
    let at = cy * s.cw + cx;
    s.wake[at] = 2;
    let lx = x - cx * CH;
    let ly = y - cy * CH;
    let left = lx == 0 && cx > 0;
    let right = lx == CH - 1 && cx + 1 < s.cw;
    let up = ly == 0 && cy > 0;
    let down = ly == CH - 1 && cy + 1 < s.ch;
    if left { s.wake[at - 1] = 2; }
    if right { s.wake[at + 1] = 2; }
    if up { s.wake[at - s.cw] = 2; }
    if down { s.wake[at + s.cw] = 2; }
    if left && up { s.wake[at - s.cw - 1] = 2; }
    if right && up { s.wake[at - s.cw + 1] = 2; }
    if left && down { s.wake[at + s.cw - 1] = 2; }
    if right && down { s.wake[at + s.cw + 1] = 2; }
}

fn put(s: Sim&, x: i32, y: i32, v: u32) {
    if x < 0 || y < 0 || x >= s.w || y >= s.h { return; }
    s.cells[(y * s.w + x) as i64] = v;
    touch(s, x, y);
}

// A fresh cell of material `m` with its natural aux and a random tint.
fn make(s: Sim&, m: i32) -> u32 {
    let tint = ((roll(s) >> 8) & 255) as i32;
    var aux: i32 = 0;
    if m == FIRE { aux = 40 + below_n(s, 40); }
    else if m == SMOKE { aux = 90 + below_n(s, 90); }
    else if m == STEAM { aux = 140 + below_n(s, 100); }
    else if m == ACID { aux = 3; }
    return cell(m, aux, tint);
}

fn spawn(s: Sim&, x: i32, y: i32, m: i32) { put(s, x, y, make(s, m)); }

// ---- movement ----

inline fn can_sink(m: i32, target: i32) -> bool {
    if target == AIR { return true; }
    let kind = KIND[target];
    if kind == 3 { return target != FIRE; }
    if kind == 0 { return false; }
    return DENSITY[m] > DENSITY[target];
}

inline fn passable(m: i32) -> bool { return m == AIR || KIND[m] != 0; }

// Move the cell at i to j (swapping with what is there), stamping both so neither moves again.
fn swap_cells(s: Sim&, x: i32, y: i32, nx: i32, ny: i32, stamp: u32) {
    let i = (y * s.w + x) as i64;
    let j = (ny * s.w + nx) as i64;
    let mine = s.cells[i];
    let theirs = s.cells[j];
    s.cells[j] = (mine & 0x00FFFFFF) | (stamp << 24);
    s.cells[i] = if (theirs & 255) == 0 { 0 } else { (theirs & 0x00FFFFFF) | (stamp << 24) };
    touch(s, x, y);
    touch(s, nx, ny);
}

// A powder or a liquid falls up to `fall` cells, slides diagonally, and a liquid then spreads sideways.
// Returns the cell it ended on as x, y.
fn fall_move(s: Sim&, x: i32, y: i32, m: i32, reach: i32, stamp: u32) -> bool {
    var cx = x;
    var cy = y;
    var moved = false;
    for _ in s.fall {
        if can_sink(m, mat_at(s, cx, cy + 1)) {
            swap_cells(s, cx, cy, cx, cy + 1, stamp);
            cy++;
            moved = true;
            continue;
        }
        let dir: i32 = if coin(s) { 1 } else { -1 };
        if can_sink(m, mat_at(s, cx + dir, cy + 1)) && passable(mat_at(s, cx + dir, cy)) {
            swap_cells(s, cx, cy, cx + dir, cy + 1, stamp);
            cx += dir;
            cy++;
            moved = true;
            continue;
        }
        if can_sink(m, mat_at(s, cx - dir, cy + 1)) && passable(mat_at(s, cx - dir, cy)) {
            swap_cells(s, cx, cy, cx - dir, cy + 1, stamp);
            cx -= dir;
            cy++;
            moved = true;
            continue;
        }
        break;
    }
    if moved || reach == 0 { return moved; }
    // Spread over a surface: slide toward the nearest edge it can drop off, else to the farthest free cell.
    let dir: i32 = if coin(s) { 1 } else { -1 };
    for side in 2 {
        let d = if side == 0 { dir } else { -dir };
        var far: i32 = 0;
        for step in 1..reach + 1 {
            if mat_at(s, cx + d * step, cy) != AIR { break; }
            far = step;
            if can_sink(m, mat_at(s, cx + d * step, cy + 1)) { break; }
        }
        if far > 0 {
            swap_cells(s, cx, cy, cx + d * far, cy, stamp);
            return true;
        }
    }
    return false;
}

// A gas drifts upward, with sideways wander.
fn rise(s: Sim&, x: i32, y: i32, stamp: u32, eager: i32) -> bool {
    if !chance(s, eager) { return false; }
    let dir: i32 = if coin(s) { 1 } else { -1 };
    if mat_at(s, x, y - 1) == AIR { swap_cells(s, x, y, x, y - 1, stamp); return true; }
    if mat_at(s, x + dir, y - 1) == AIR { swap_cells(s, x, y, x + dir, y - 1, stamp); return true; }
    if mat_at(s, x - dir, y - 1) == AIR { swap_cells(s, x, y, x - dir, y - 1, stamp); return true; }
    if mat_at(s, x + dir, y) == AIR && chance(s, 140) { swap_cells(s, x, y, x + dir, y, stamp); return true; }
    return false;
}

// ---- reactions ----

inline fn flammable(m: i32) -> bool { return m == WOOD || m == PLANT || m == OIL || m == BUD || m == SEED; }

fn set_fire(s: Sim&, x: i32, y: i32, life: i32) {
    s.react[3]++;
    let tint = ((roll(s) >> 8) & 255) as i32;
    put(s, x, y, cell(FIRE, life, tint) | (s.stamp << 24));
}

fn step_fire(s: Sim&, x: i32, y: i32, c: u32, stamp: u32) {
    var aux = aux_of(c);
    let tint = tint_of(c);
    touch(s, x, y);
    var clinging = false;
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        let nm = mat_at(s, nx, ny);
        if nm == AIR { continue; }
        if nm == WATER {
            s.react[0]++;
            put(s, x, y, cell(STEAM, 120 + below_n(s, 60), tint));
            if chance(s, 60) { spawn(s, nx, ny, STEAM); }
            return;
        }
        if nm == WOOD { clinging = true; if chance(s, scaled(s, 14)) { set_fire(s, nx, ny, 150 + below_n(s, 80)); } }
        else if nm == PLANT { clinging = true; if chance(s, scaled(s, 22)) { set_fire(s, nx, ny, 110 + below_n(s, 40)); } }
        else if nm == BUD { clinging = true; if chance(s, scaled(s, 26)) { set_fire(s, nx, ny, 60 + below_n(s, 30)); } }
        else if nm == SEED { clinging = true; if chance(s, scaled(s, 26)) { set_fire(s, nx, ny, 50); } }
        else if nm == OIL { clinging = true; if chance(s, scaled(s, 70)) { set_fire(s, nx, ny, 60 + below_n(s, 35)); } }
        else if nm == ICE { if chance(s, scaled(s, 10)) { spawn(s, nx, ny, WATER); } }
    }
    aux--;
    if aux >= FUEL {
        // A burning solid holds its place and throws flames upward.
        put(s, x, y, cell(FIRE, aux, tint) | (stamp << 24));
        if mat_at(s, x, y - 1) == AIR && chance(s, 14) { set_fire(s, x, y - 1, 18 + below_n(s, 22)); }
        if mat_at(s, x, y - 2) == AIR && chance(s, 3) { spawn(s, x, y - 2, SMOKE); }
        return;
    }
    if aux <= 2 {
        if chance(s, 80) { put(s, x, y, make(s, SMOKE)); } else { put(s, x, y, 0); }
        return;
    }
    if aux == FUEL - 1 && chance(s, 90) { put(s, x, y, cell(ASH, 0, tint)); return; }
    put(s, x, y, cell(FIRE, aux, tint) | (stamp << 24));
    if clinging && chance(s, 192) { return; }
    if !rise(s, x, y, stamp, 200) {
        let dir: i32 = if coin(s) { 1 } else { -1 };
        if mat_at(s, x + dir, y) == AIR && chance(s, 100) { swap_cells(s, x, y, x + dir, y, stamp); }
    }
    if mat_at(s, x, y - 1) == AIR && chance(s, 5) { spawn(s, x, y - 1, SMOKE); }
}

fn step_lava(s: Sim&, x: i32, y: i32, c: u32, stamp: u32) {
    touch(s, x, y);
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        let nm = mat_at(s, nx, ny);
        if nm == AIR || nm == LAVA { continue; }
        if nm == WATER {
            s.react[1]++;
            put(s, x, y, cell(STONE, 0, tint_of(c)));
            put(s, nx, ny, cell(STEAM, 120 + below_n(s, 100), tint_of(c)));
            return;
        }
        if nm == ICE { if chance(s, scaled(s, 30)) { spawn(s, nx, ny, WATER); } }
        else if nm == WOOD { if chance(s, scaled(s, 14)) { set_fire(s, nx, ny, 160 + below_n(s, 60)); } }
        else if nm == PLANT { if chance(s, scaled(s, 30)) { set_fire(s, nx, ny, 100); } }
        else if nm == BUD || nm == SEED { if chance(s, scaled(s, 40)) { set_fire(s, nx, ny, 60); } }
        else if nm == OIL { if chance(s, scaled(s, 90)) { set_fire(s, nx, ny, 80); } }
        else if nm == SAND { if chance(s, scaled(s, 5)) { spawn(s, nx, ny, GLASS); } }
    }
    if mat_at(s, x, y - 1) == AIR && chance(s, 3) { set_fire(s, x, y - 1, 12 + below_n(s, 10)); }
    // Lava crawls: it only moves on every third tick.
    if (s.tick + x) % 3 == 0 {
        fall_move(s, x, y, LAVA, 1, stamp);
    }
}

fn dissolve_chance(m: i32) -> i32 {
    return match m {
        SAND => 50,
        STONE => 16,
        WOOD => 40,
        PLANT => 50,
        ICE => 60,
        SEED => 60,
        BUD => 80,
        ASH => 60,
        _ => 0,
    };
}

fn step_acid(s: Sim&, x: i32, y: i32, c: u32, stamp: u32) {
    touch(s, x, y);
    var aux = aux_of(c);
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        let nm = mat_at(s, nx, ny);
        if nm == AIR { continue; }
        if nm == WATER {
            if chance(s, 14) { put(s, x, y, cell(WATER, 0, tint_of(c))); return; }
            continue;
        }
        let p = dissolve_chance(nm);
        if p > 0 && chance(s, scaled(s, p)) {
            put(s, nx, ny, 0);
            s.react[2]++;
            aux--;
            if aux <= 0 {
                if chance(s, 100) { put(s, x, y, make(s, SMOKE)); } else { put(s, x, y, 0); }
                return;
            }
            s.cells[(y * s.w + x) as i64] = cell(ACID, aux, tint_of(c));
        }
    }
    if ((s.tick + x + y) & 1) == 0 { fall_move(s, x, y, ACID, 1, stamp); }
}

fn step_plant(s: Sim&, x: i32, y: i32, c: u32) {
    touch(s, x, y);
    if !chance(s, scaled(s, 12)) { return; }
    let k = below_n(s, 4);
    let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
    let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
    // Plants drink from still, deep water, not from the skin of a stream.
    if mat_at(s, nx, ny) == WATER && mat_at(s, nx, ny - 1) != AIR {
        let tint = ((roll(s) >> 8) & 255) as i32;
        put(s, nx, ny, cell(PLANT, 0, tint));
    }
}

fn step_seed(s: Sim&, x: i32, y: i32, c: u32, stamp: u32) {
    if fall_move(s, x, y, SEED, 0, stamp) { return; }
    touch(s, x, y);
    if !chance(s, scaled(s, 6)) { return; }
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        if mat_at(s, nx, ny) == WATER {
            put(s, x, y, cell(PLANT, 0, tint_of(c)));
            return;
        }
    }
}

fn step_bud(s: Sim&, x: i32, y: i32, c: u32) {
    if aux_of(c) != 0 { return; }
    touch(s, x, y);
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        let nm = mat_at(s, nx, ny);
        // Water blooms a bud, and a bloom spreads through the rest of it.
        if nm == WATER || (nm == BUD && aux_of(cell_at(s, nx, ny)) != 0 && chance(s, 160)) {
            s.cells[(y * s.w + x) as i64] = cell(BUD, 1, tint_of(c));
            return;
        }
    }
}

// Spout flow in chances of 256 per tick: heavy things trickle.
fn emit_rate(m: i32) -> i32 {
    return match m { WATER => 80, SAND => 70, OIL => 70, LAVA => 24, ACID => 50, FIRE => 60, _ => 60 };
}

fn step_spout(s: Sim&, x: i32, y: i32, c: u32) {
    touch(s, x, y);
    let m = aux_of(c);
    if m <= 0 || m >= MATERIALS || !chance(s, emit_rate(m)) { return; }
    // Prefer the cell below, then the sides, then above.
    let order = below_n(s, 3);
    for t in 4 {
        let k = if t == 0 { 3 } else if t == 3 { 2 } else { (t + order) % 2 };
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        if mat_at(s, nx, ny) == AIR {
            spawn(s, nx, ny, m);
            return;
        }
    }
}

fn step_drain(s: Sim&, x: i32, y: i32) {
    touch(s, x, y);
    for k in 4 {
        let nx = x + (if k == 0 { -1 } else if k == 1 { 1 } else { 0 });
        let ny = y + (if k == 2 { -1 } else if k == 3 { 1 } else { 0 });
        let nm = mat_at(s, nx, ny);
        if nm != AIR && KIND[nm] != 0 { put(s, nx, ny, 0); }
    }
}

fn step_gas(s: Sim&, x: i32, y: i32, c: u32, m: i32, stamp: u32) {
    let aux = aux_of(c) - 1;
    if aux <= 0 {
        if m == STEAM && chance(s, 120) { put(s, x, y, cell(WATER, 0, tint_of(c))); } else { put(s, x, y, 0); }
        return;
    }
    touch(s, x, y);
    s.cells[(y * s.w + x) as i64] = (c & 0xFFFF00FF) | ((aux as u32) << 8);
    if !rise(s, x, y, stamp, 210) && m == STEAM && chance(s, 3) {
        put(s, x, y, cell(WATER, 0, tint_of(c)));
    }
}

fn step_cell(s: Sim&, x: i32, y: i32, c: u32, m: i32, stamp: u32) {
    let kind = KIND[m];
    if kind == 1 {
        if m == SEED { step_seed(s, x, y, c, stamp); return; }
        fall_move(s, x, y, m, 0, stamp);
        return;
    }
    if kind == 2 {
        if m == WATER { fall_move(s, x, y, m, 3 + 2 * s.fall, stamp); }
        else if m == OIL { fall_move(s, x, y, m, 2 + s.fall, stamp); }
        else if m == ACID { step_acid(s, x, y, c, stamp); }
        else { step_lava(s, x, y, c, stamp); }
        return;
    }
    if kind == 3 {
        if m == FIRE { step_fire(s, x, y, c, stamp); } else { step_gas(s, x, y, c, m, stamp); }
        return;
    }
    if m == PLANT { step_plant(s, x, y, c); }
    else if m == BUD { step_bud(s, x, y, c); }
    else if m == SPOUT { step_spout(s, x, y, c); }
    else if m == DRAIN { step_drain(s, x, y); }
}

// One simulation tick: sweep the rows from the bottom up so falling things do not skip,
// alternate the sweep direction each row and tick, and skip chunks that are asleep.
fn sim_step(s: Sim&) {
    s.tick++;
    s.react = [0; 4];
    let stamp = (s.tick & 255) as u32;
    s.stamp = stamp;
    var awake: i32 = 0;
    var y = s.h - 1;
    while y >= 0 {
        let cy = y / CH;
        let forward = ((s.tick + y) & 1) == 0;
        for n in s.cw {
            let cx = if forward { n } else { s.cw - 1 - n };
            if s.wake[cy * s.cw + cx] == 0 { continue; }
            let x0 = cx * CH;
            let x1 = min(s.w, x0 + CH);
            let row = (y * s.w) as i64;
            for t in x1 - x0 {
                let x = if forward { x0 + t } else { x1 - 1 - t };
                let c = s.cells[row + x];
                let m = (c & 255) as i32;
                if ACTIVE[m] == 0 { continue; }
                if (c >> 24) == stamp { continue; }
                step_cell(s, x, y, c, m, stamp);
            }
        }
        y--;
    }
    for i in s.cw * s.ch {
        if s.wake[i] > 0 { s.wake[i]--; awake++; }
    }
    s.awake = awake;
}

// ---- editing ----

fn fill_cells(s: Sim&, x0: i32, y0: i32, x1: i32, y1: i32, m: i32, aux: i32 = 0) {
    for y in max(0, y0)..min(s.h, y1) {
        for x in max(0, x0)..min(s.w, x1) {
            var v = make(s, m);
            if aux != 0 { v = (v & 0xFFFF00FF) | ((aux as u32) << 8); }
            put(s, x, y, if m == AIR { 0 } else { v });
        }
    }
}

// Paint a disc of material `m` and return how many cells it changed. Powders and liquids pour
// as a loose spray, solids fill. Only empty cells are filled (the eraser clears anything but bedrock).
fn brush(s: Sim&, cx: i32, cy: i32, r: i32, m: i32, emit: i32, limit: i32 = 1000000) -> i32 {
    var placed: i32 = 0;
    let loose = KIND[m] == 1 || KIND[m] == 2 || m == FIRE;
    for y in cy - r..cy + r + 1 {
        for x in cx - r..cx + r + 1 {
            if !inside(s, x, y) { continue; }
            let dx = x - cx;
            let dy = y - cy;
            if dx * dx + dy * dy > r * r + r / 2 { continue; }
            let there = mat_at(s, x, y);
            if m == AIR {
                if there != AIR && there != WALL { put(s, x, y, 0); placed++; }
                continue;
            }
            if there != AIR { continue; }
            if placed >= limit { return placed; }
            if loose && r > 1 && !chance(s, 80) { continue; }
            var v = make(s, m);
            if m == SPOUT { v = (v & 0xFFFF00FF) | ((emit as u32) << 8); }
            put(s, x, y, v);
            placed++;
        }
    }
    return placed;
}

// Cells of material `m` (or any kind with `m` < 0 meaning "not air") in a rectangle. Bloomed buds
// count as BLOOM.
const BLOOM: i32 = 20;

fn count_in(s: Sim&, x0: i32, y0: i32, x1: i32, y1: i32, m: i32) -> i32 {
    var n: i32 = 0;
    for y in max(0, y0)..min(s.h, y1) {
        let row = (y * s.w) as i64;
        for x in max(0, x0)..min(s.w, x1) {
            let c = s.cells[row + x];
            let cm = (c & 255) as i32;
            if cm == m { n++; }
            else if m == BLOOM && cm == BUD && aux_of(c) != 0 { n++; }
        }
    }
    return n;
}

fn digest(s: Sim&) -> u64 {
    var h: u64 = 1469598103934665603;
    for i in s.cells.len { h = (h ^ s.cells[i]) * 1099511628211; }
    return h;
}
