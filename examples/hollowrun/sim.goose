namespace hollowrun;

import .world;
import termcade;
import math;
import std;

// Hollowrun rules. `core_step` is a pure function of the core and one button mask
// (A = thrust, B = dash), so a seed plus a mask stream always replays identically.

const GRAV:          i64 = 70;
const THRUST:        i64 = 200;
const THR_UP:        i64 = 30;
const THR_DOWN:      i64 = 44;
const VMAX_UP:       i64 = 1750;
const VMAX_DOWN:     i64 = 1900;
const HALF_H:        i64 = 1126;
const FUEL_MAX:      i64 = 12000;
const CELL_FUEL:     i64 = 5000;
const DASH_TICKS:    i64 = 20;
const DASH_COOLDOWN: i64 = 150;
const GRAZE_D:       i64 = 1536;
const REARM_D:       i64 = 3584;
const GRAZE_CD:      i64 = 18;
const CHAIN_TICKS:   i64 = 200;
const RING:          i64 = 32;
const FAR:           i64 = 1000000000;

struct Events {
    gems:       i64  = 0,
    cell:       bool = false,
    item_x:     i64  = 0,
    item_y:     i64  = 0,
    graze:      i64  = 0,
    grazing:    i64  = 0,
    dash:       bool = false,
    phased:     bool = false,
    crashed:    bool = false,
    biome:      i64  = -1,
    chain_lost: bool = false,
    mult_up:    bool = false,
}

struct Core {
    seed:        u64,
    tick:        i64     = 0,
    x:           i64     = 0,
    y:           i64     = 0,
    vy:          i64     = 0,
    thr:         i64     = 0,
    fuel:        i64     = FUEL_MAX,
    dash:        i64     = 0,
    dash_cd:     i64     = 0,
    dash_hit:    bool    = false,
    prev:        u32     = 0,
    gems:        i64     = 0,
    cells:       i64     = 0,
    chain:       i64     = 0,
    best_chain:  i64     = 0,
    best_mult:   i64     = 1,
    chain_timer: i64     = 0,
    graze_cd:    i64     = 0,
    armed:       bool    = true,
    bonus:       i64     = 0,
    alive:       bool    = true,
    cause:       i64     = 0,
    biome:       i64     = 0,
    wind:        i64     = 0,
    taken:       i64[32] = [-1; 32],
    taken_at:    i64     = 0,
    events:      Events  = Events { .. },
}

fn core_new(seed: u64, start_m: i64 = 0) -> Core {
    var core = Core { seed: seed, .. };
    core.x = (START_PX + start_m * PX_PER_M) * U;
    let cv = cave_at(seed, core.x);
    core.y = (cv.ceil + cv.floor) / 2;
    core.biome = biome_index(core.x);
    return core;
}

fn meters(core: const Core&) -> i64 { return meters_at(core.x) - meters_at((START_PX) * U); }
fn mult_of(core: const Core&) -> i64 { return min(8, 1 + core.chain / 2); }
fn core_score(core: const Core&) -> i64 { return meters_at(core.x) + core.bonus; }
fn core_speed(core: const Core&) -> i64 {
    return speed_at(core.x) * (if core.dash > 0 { 17 } else { 10 }) / 10;
}

fn was_taken(core: const Core&, id: i64) -> bool {
    for i in RING { if core.taken[i] == id { return true; } }
    return false;
}

fn take(core: Core&, id: i64) {
    core.taken[core.taken_at] = id;
    core.taken_at = (core.taken_at + 1) % RING;
}

// Free space between the hull and terrain, negative when touching. `side` reports
// -1 when the ceiling is nearer, 1 for the floor.
fn terrain_clear(seed: u64, x: i64, y: i64) -> i64, i64 {
    var best = FAR;
    var side: i64 = 0;
    for dx in [-2 * U, 0, 5 * U / 2] {
        let cv = cave_at(seed, x + dx);
        let up = y - HALF_H - cv.ceil;
        let down = cv.floor - (y + HALF_H);
        if up < best { best = up; side = -1; }
        if down < best { best = down; side = 1; }
    }
    return best, side;
}

fn isqrt_px(d2: i64) -> i64 { return sqrt(d2 as f64) as! i64; }

// Nearest hazard clearance for the ship (negative is a hit) and the hazard kind.
fn hazard_clear(core: const Core&) -> i64, i64 {
    var best = FAR;
    var kind = NONE;
    let slot = slot_of(core.x);
    for s in slot - 2..slot + 2 {
        let h = hazard_slot(core.seed, s);
        var clear = FAR;
        if h.kind == MINE {
            let mx, my = mine_at(h, core.tick);
            let dx = mx - core.x;
            let dy = my - core.y;
            clear = isqrt_px(dx * dx + dy * dy) - MINE_R - 1300;
        } else if h.kind == JAWS {
            let left = h.x - 2 * U;
            let right = h.x + JAW_W * U + 2 * U;
            if core.x > left && core.x < right {
                let top, bottom = jaw_tips(core.seed, h, jaw_close(h, core.tick));
                clear = min(core.y - HALF_H - top, bottom - (core.y + HALF_H));
            }
        } else if h.kind == GATE {
            if core.x > h.x - 2 * U && core.x < h.x + GATE_W * U + 2 * U {
                clear = min(core.y - HALF_H - (h.y - h.a), (h.y + h.a) - (core.y + HALF_H));
            }
        }
        if clear < best { best = clear; kind = h.kind; }
    }
    return best, kind;
}

fn crash(core: Core&, cause: i64) {
    core.alive = false;
    core.cause = cause;
    core.events.crashed = true;
}

fn award_graze(core: Core&, kind: i64) {
    let before = mult_of(core);
    core.chain++;
    core.chain_timer = CHAIN_TICKS;
    core.graze_cd = GRAZE_CD;
    core.armed = false;
    core.bonus += (if kind == 2 { 20 } else { 6 }) * mult_of(core);
    core.events.graze = kind;
    core.best_chain = max(core.best_chain, core.chain);
    core.best_mult = max(core.best_mult, mult_of(core));
    if mult_of(core) > before { core.events.mult_up = true; }
}

fn core_step(core: Core&, mask: u32) {
    core.events = Events { .. };
    if !core.alive { return; }
    core.tick++;
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    let thrust = (mask & a) != 0 && core.fuel > 0;
    if (mask & b) != 0 && (core.prev & b) == 0 && core.dash_cd == 0 {
        core.dash = DASH_TICKS;
        core.dash_cd = DASH_COOLDOWN;
        core.dash_hit = false;
        core.events.dash = true;
    }
    core.prev = mask;
    if core.dash > 0 { core.dash--; }
    if core.dash_cd > 0 { core.dash_cd--; }

    core.thr = if thrust { min(256, core.thr + THR_UP) } else { max(0, core.thr - THR_DOWN) };
    core.fuel = max(0, core.fuel - (4 + 14 * core.thr / 256));
    core.wind = wind_at(core.seed, core.x);
    let accel = GRAV - THRUST * core.thr * core.thr / 65536 + core.wind;
    core.vy = clamp(core.vy + accel - core.vy / 96, -VMAX_UP, VMAX_DOWN);
    core.y += core.vy;
    core.x += core_speed(core);

    let index = biome_index(core.x);
    if index != core.biome { core.biome = index; core.events.biome = index; }

    // Terrain and bounds.
    let clear, side = terrain_clear(core.seed, core.x, core.y);
    if clear < 0 || core.y < 0 || core.y > PH * U { crash(core, 0); return; }

    // Hazards. Dashing phases through them.
    let hz, kind = hazard_clear(core);
    if hz < 0 {
        if core.dash > 0 {
            if !core.dash_hit {
                core.dash_hit = true;
                core.bonus += 30 * mult_of(core);
                core.events.phased = true;
            }
        } else { crash(core, kind); return; }
    }

    // Graze: a near miss with terrain or a hazard builds the chain.
    if core.graze_cd > 0 { core.graze_cd--; }
    let near = min(clear, hz);
    if near >= REARM_D { core.armed = true; }
    if near < GRAZE_D && core.dash == 0 {
        core.events.grazing = if hz < clear { 2 } else { side };
        if core.armed && core.graze_cd == 0 { award_graze(core, if hz < clear { 2 } else { 1 }); }
    }
    if core.chain_timer > 0 {
        core.chain_timer--;
        if core.chain_timer == 0 && core.chain > 0 { core.chain = 0; core.events.chain_lost = true; }
    }

    // Pickups.
    let blk = block_of(core.x);
    for bb in blk - 1..blk + 2 {
        for k in 6 {
            let item = item_at(core.seed, bb, k);
            if !item.present || was_taken(core, item.id) { continue; }
            if abs(item.x - core.x) < 3 * U + 200 && abs(item.y - core.y) < 3 * U + 200 {
                take(core, item.id);
                core.events.item_x = item.x;
                core.events.item_y = item.y;
                if item.kind == GEM { core.gems++; core.events.gems++; core.bonus += 15 * mult_of(core); }
                else { core.cells++; core.events.cell = true; core.fuel = min(FUEL_MAX, core.fuel + CELL_FUEL); core.bonus += 10; }
            }
        }
    }
}
