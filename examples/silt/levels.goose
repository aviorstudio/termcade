namespace silt;

import .sim;
import std;
import math;

// The challenges. Each is drawn in a 160x80 design space that is fitted, centred and scaled to
// whatever grid the terminal gives (a finer grid keeps the same picture with more detail). Budgets
// are in design units squared, so they scale with the grid too. Features are at least 4 units wide.

const DESIGN_W:  i32 = 160;
const DESIGN_H:  i32 = 80;
const LEVELS:    i32 = 12;
const MAX_CONDS: i32 = 3;
const MAX_MATS:  i32 = 6;

// A goal condition: how many cells of `mat` sit in a rectangle (design units).
//   COUNT_MIN_START: at least `pct` percent of what the rectangle held at the start.
//   COUNT_MAX_START: at most `pct` percent of what it held at the start.
//   COUNT_MIN_AREA:  at least `pct` percent of the rectangle's area.
const COUNT_MIN_START: i32 = 0;
const COUNT_MAX_START: i32 = 1;
const COUNT_MIN_AREA:  i32 = 2;

struct Cond { mat: i32, x: i32, y: i32, w: i32, h: i32, op: i32, pct: i32 }

struct Level {
    name:  const u8[:],
    hint:  const u8[:],
    mats:  i32[6] = [0; 6],
    units: i32[6] = [0; 6],
    n:     i32    = 0,
    conds: Cond[3],
    nc:    i32 = 0,
    // Ticks (at scale 16) every condition must hold before the level is cleared.
    hold: i32 = 30,
    // Par time in seconds and par material use in percent of the whole budget, for three stars.
    par_time: i32 = 30,
    par_mat:  i32 = 60,
    // Losing a bud ends the attempt.
    protect: bool = false,
}

fn cond(mat: i32, x: i32, y: i32, w: i32, h: i32, op: i32, pct: i32) -> Cond { return Cond { mat, x, y, w, h, op, pct }; }
fn no_cond() -> Cond { return Cond { -1, 0, 0, 0, 0, 0, 0 }; }

fn level(i: i32) -> Level {
    return match i {
        0 => Level { name: "First Pour", hint: "Hold Space to pour sand. Fill the cup up to the line.",
            mats:  [SAND, 0, 0, 0, 0, 0], units: [1400, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(SAND, 105, 62, 30, 15, COUNT_MIN_AREA, 80), no_cond(), no_cond()], nc: 1,
            hold: 40, par_time: 15, par_mat: 80, protect: false },
        1 => Level { name: "Fill It Up", hint: "Water runs downhill. Fill the glass to the line and no more is needed.",
            mats:  [WATER, 0, 0, 0, 0, 0], units: [1150, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(WATER, 71, 45, 18, 32, COUNT_MIN_AREA, 90), no_cond(), no_cond()], nc: 1,
            hold: 60, par_time: 14, par_mat: 85, protect: false },
        2 => Level { name: "Bridge Out", hint: "Burn the bridge. Spare the hut: water stops flames.",
            mats:  [FIRE, WATER, 0, 0, 0, 0], units: [260, 900, 0, 0, 0, 0], n: 2,
            conds: [cond(WOOD, 45, 44, 70, 6, COUNT_MAX_START, 6), cond(WOOD, 137, 28, 17, 20, COUNT_MIN_START, 85), no_cond()], nc: 2,
            hold: 60, par_time: 28, par_mat: 30, protect: false },
        3 => Level { name: "Thirsty Bud", hint: "The drain steals the water. Dam it with sand so the pool climbs over the wall.",
            mats:  [SAND, 0, 0, 0, 0, 0], units: [900, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(BLOOM, 120, 60, 37, 17, COUNT_MIN_START, 100), no_cond(), no_cond()], nc: 1,
            hold: 20, par_time: 25, par_mat: 85, protect: false },
        4 => Level { name: "Fire Drill", hint: "The house is burning. Put every flame out and save the timber.",
            mats:  [WATER, 0, 0, 0, 0, 0], units: [700, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(FIRE, 0, 0, 160, 80, COUNT_MAX_START, 0), cond(WOOD, 50, 36, 60, 44, COUNT_MIN_START, 30), no_cond()], nc: 2,
            hold: 90, par_time: 18, par_mat: 85, protect: false },
        5 => Level { name: "Open Sesame", hint: "Acid eats stone. Let the lake out to the bud.",
            mats:  [ACID, 0, 0, 0, 0, 0], units: [170, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(BLOOM, 118, 60, 40, 17, COUNT_MIN_START, 100), no_cond(), no_cond()], nc: 1,
            hold: 20, par_time: 20, par_mat: 85, protect: true },
        6 => Level { name: "Thaw", hint: "Ice melts near flame. A wood fire burns long.",
            mats:  [WOOD, FIRE, 0, 0, 0, 0], units: [420, 200, 0, 0, 0, 0], n: 2,
            conds: [cond(BLOOM, 118, 60, 40, 17, COUNT_MIN_START, 100), no_cond(), no_cond()], nc: 1,
            hold: 20, par_time: 25, par_mat: 40, protect: false },
        7 => Level { name: "Magma Moat", hint: "Water cools lava into stone. Get a drop to the bud across the moat.",
            mats:  [WATER, 0, 0, 0, 0, 0], units: [800, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(BLOOM, 136, 50, 14, 12, COUNT_MIN_START, 100), no_cond(), no_cond()], nc: 1,
            hold: 20, par_time: 15, par_mat: 60, protect: false },
        8 => Level { name: "Climb", hint: "Seeds grow into water. Carry the stream to the tube and plant a seed.",
            mats:  [STONE, SEED, 0, 0, 0, 0], units: [520, 40, 0, 0, 0, 0], n: 2,
            conds: [cond(PLANT, 84, 31, 8, 8, COUNT_MIN_AREA, 40), no_cond(), no_cond()], nc: 1,
            hold: 30, par_time: 60, par_mat: 50, protect: false },
        9 => Level { name: "Slick", hint: "Oil floats. Burn the dock, keep the grove: a stone slab holds a slick back.",
            mats:  [OIL, FIRE, STONE, 0, 0, 0], units: [520, 130, 140, 0, 0, 0], n: 3,
            conds: [cond(WOOD, 100, 44, 56, 20, COUNT_MAX_START, 10), cond(PLANT, 4, 40, 18, 22, COUNT_MIN_START, 70), no_cond()], nc: 2,
            hold: 60, par_time: 40, par_mat: 80, protect: false },
        10 => Level { name: "Chasm", hint: "The stream falls into a drain. Stone stays where you put it.",
            mats:  [STONE, 0, 0, 0, 0, 0], units: [320, 0, 0, 0, 0, 0], n: 1,
            conds: [cond(BLOOM, 126, 20, 14, 10, COUNT_MIN_START, 100), no_cond(), no_cond()], nc: 1,
            hold: 20, par_time: 20, par_mat: 55, protect: false },
        _ => Level { name: "Wildfire", hint: "The forest burns toward the village. Cut the fuse. Acid eats plants.",
            mats:  [ACID, WATER, SAND, 0, 0, 0], units: [90, 350, 350, 0, 0, 0], n: 3,
            conds: [cond(BUD, 120, 60, 37, 17, COUNT_MIN_START, 100), cond(FIRE, 0, 0, 160, 80, COUNT_MAX_START, 0), no_cond()], nc: 2,
            hold: 120, par_time: 30, par_mat: 30, protect: true },
    };
}

// ---- design space to grid ----

struct Map { k: i32, ox: i32, oy: i32 }

fn map_for(w: i32, h: i32) -> Map {
    let k = clamp(min(w * 16 / DESIGN_W, h * 16 / DESIGN_H), 6, 64);
    return Map { k, (w - DESIGN_W * k / 16) / 2, (h - DESIGN_H * k / 16) / 2 };
}

inline fn mx(m: Map, u: i32) -> i32 { return m.ox + u * m.k / 16; }
inline fn my(m: Map, u: i32) -> i32 { return m.oy + u * m.k / 16; }

// Cells in a design area of `units` square units.
fn cells_for(m: Map, units: i32) -> i32 { return units * m.k * m.k / 256; }

fn box(s: Sim&, m: Map, mat: i32, x: i32, y: i32, w: i32, h: i32, aux: i32 = 0) {
    var x1 = mx(m, x + w);
    var y1 = my(m, y + h);
    let x0 = mx(m, x);
    let y0 = my(m, y);
    if x1 <= x0 { x1 = x0 + 1; }
    if y1 <= y0 { y1 = y0 + 1; }
    fill_cells(s, x0, y0, x1, y1, mat, aux);
}

// A thick straight beam of material.
fn beam(s: Sim&, m: Map, mat: i32, x0: i32, y0: i32, x1: i32, y1: i32, thick: i32) {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let steps = max(abs(dx), abs(dy)) * m.k / 16 * 2 + 1;
    let r = max(1, thick * m.k / 32);
    for i in steps + 1 {
        let cx = mx(m, x0) + (dx * m.k / 16) * i / steps;
        let cy = my(m, y0) + (dy * m.k / 16) * i / steps;
        fill_cells(s, cx - r, cy - r, cx + r + 1, cy + r + 1, mat);
    }
}

fn spout(s: Sim&, m: Map, x: i32, y: i32, w: i32, h: i32, emits: i32) {
    box(s, m, SPOUT, x, y, w, h, emits);
}

// Set every wood cell in a design rectangle burning with a long fuse.
fn ignite(s: Sim&, m: Map, x: i32, y: i32, w: i32, h: i32) {
    for cy in my(m, y)..my(m, y + h) {
        for cx in mx(m, x)..mx(m, x + w) {
            if mat_at(s, cx, cy) == WOOD || mat_at(s, cx, cy) == PLANT { put(s, cx, cy, cell(FIRE, 180 + below_n(s, 60), tint_of(cell_at(s, cx, cy)))); }
        }
    }
}

fn frame(s: Sim&, m: Map) {
    fill_cells(s, 0, 0, s.w, s.h, WALL);
    fill_cells(s, mx(m, 3), my(m, 3), mx(m, 157), my(m, 77), AIR);
}

// Build challenge `i` into an empty grid sized for map `m`.
fn build(s: Sim&, m: Map, i: i32) {
    frame(s, m);
    if i == 0 {
        // A cup on the right under an awning, so the sand has to be aimed.
        box(s, m, STONE, 100, 50, 5, 27);
        box(s, m, STONE, 135, 50, 5, 27);
        box(s, m, STONE, 93, 40, 24, 4);
        box(s, m, STONE, 62, 34, 8, 43);
    } else if i == 1 {
        box(s, m, STONE, 66, 25, 5, 52);
        box(s, m, STONE, 89, 25, 5, 52);
        beam(s, m, STONE, 44, 14, 69, 24, 4);
        beam(s, m, STONE, 116, 14, 91, 24, 4);
        box(s, m, DRAIN, 8, 74, 14, 3);
        box(s, m, DRAIN, 138, 74, 14, 3);
    } else if i == 2 {
        box(s, m, STONE, 3, 46, 42, 31);
        box(s, m, STONE, 115, 46, 42, 31);
        box(s, m, WOOD, 45, 46, 70, 4);
        box(s, m, WOOD, 115, 44, 22, 4);
        box(s, m, WOOD, 137, 30, 17, 16);
    } else if i == 3 {
        spout(s, m, 56, 6, 8, 3, WATER);
        box(s, m, DRAIN, 6, 74, 12, 3);
        box(s, m, STONE, 118, 62, 5, 15);
        box(s, m, BUD, 132, 71, 6, 6);
    } else if i == 4 {
        // A timber house with a doorway, burning at the left wall.
        box(s, m, WOOD, 55, 40, 50, 37);
        box(s, m, AIR, 60, 45, 40, 32);
        box(s, m, AIR, 100, 62, 5, 15);
        ignite(s, m, 55, 58, 7, 19);
    } else if i == 5 {
        box(s, m, WATER, 5, 46, 45, 31);
        box(s, m, STONE, 50, 38, 12, 39);
        box(s, m, BUD, 128, 71, 6, 6);
    } else if i == 6 {
        box(s, m, WATER, 5, 46, 45, 31);
        box(s, m, ICE, 50, 38, 18, 39);
        box(s, m, BUD, 128, 71, 6, 6);
    } else if i == 7 {
        box(s, m, STONE, 3, 62, 55, 15);
        box(s, m, STONE, 110, 62, 47, 15);
        box(s, m, LAVA, 58, 62, 52, 15);
        box(s, m, BUD, 140, 56, 6, 6);
    } else if i == 8 {
        // A tall stone tube; the spout feeds a shelf that ends short of its mouth.
        spout(s, m, 40, 6, 8, 3, WATER);
        box(s, m, STONE, 8, 20, 54, 4);
        box(s, m, STONE, 8, 10, 4, 10);
        box(s, m, STONE, 78, 30, 5, 47);
        box(s, m, STONE, 93, 30, 5, 47);
    } else if i == 9 {
        // A lake with a dock on the right and a grove on the left bank.
        box(s, m, STONE, 3, 62, 17, 15);
        box(s, m, STONE, 20, 70, 100, 7);
        box(s, m, WATER, 20, 62, 100, 8);
        box(s, m, STONE, 120, 62, 37, 15);
        box(s, m, WOOD, 104, 58, 48, 4);
        box(s, m, WOOD, 138, 46, 8, 12);
        box(s, m, PLANT, 6, 46, 6, 16);
        box(s, m, PLANT, 14, 52, 5, 10);
    } else if i == 10 {
        spout(s, m, 20, 8, 8, 3, WATER);
        box(s, m, STONE, 3, 30, 75, 47);
        box(s, m, STONE, 104, 30, 53, 47);
        box(s, m, DRAIN, 82, 74, 18, 3);
        box(s, m, BUD, 130, 24, 6, 6);
    } else {
        // Forest on the left, a hedge fuse along the ground, a village of three buds.
        box(s, m, PLANT, 8, 54, 50, 23);
        box(s, m, WOOD, 20, 44, 5, 10);
        box(s, m, WOOD, 36, 40, 5, 14);
        box(s, m, WOOD, 48, 46, 5, 8);
        box(s, m, PLANT, 58, 71, 62, 6);
        box(s, m, BUD, 120, 71, 6, 6);
        box(s, m, BUD, 132, 71, 6, 6);
        box(s, m, BUD, 144, 71, 6, 6);
        ignite(s, m, 8, 54, 6, 23);
    }
}
