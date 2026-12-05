namespace hollowrun;

import .world;
import termcade;
import math;
import std;

// Hollowrun rules. `core_step` is a pure function of the core and one button mask: A is a hop
// on this tick (the game turns key presses and OS auto-repeat into one A per hop) and B is dash.
// Flying is an impulse model. A hop sets the climb speed at once, gravity pulls down, falling
// speed is capped, so every terminal feels the same. A seed plus a mask stream replays exactly.

const GRAV:          i64 = 40;
const FLAP_V:        i64 = 700;
const FLAP_DRY:      i64 = 45;
const VMAX_DOWN:     i64 = 880;
const HALF_W:        i64 = 2560;
const HALF_H:        i64 = 2048;
const FUEL_MAX:      i64 = 60000;
const FUEL_IDLE:     i64 = 4;
const FLAP_COST:     i64 = 140;
const CELL_FUEL:     i64 = 24000;
const HULL_MAX:      i64 = 3;
const INVULN:        i64 = 60;
const SHIELD_INVULN: i64 = 40;
const START_INVULN:  i64 = 90;
const KNOCK:         i64 = 560;
const DASH_TICKS:    i64 = 20;
const DASH_COOLDOWN: i64 = 150;
const GRAZE_D:       i64 = 1536;
const REARM_D:       i64 = 3584;
const GRAZE_CD:      i64 = 18;
const CHAIN_TICKS:   i64 = 220;
const MAGNET_TICKS:  i64 = 600;
const SLOW_TICKS:    i64 = 270;
const SLOW_RATE:     i64 = 640;
const PICK_R:        i64 = 3600;
const MAGNET_R:      i64 = 26 * U;
const NEAR:          i64 = 7;
const ITEMS:         i64 = 21;
const TAKEN:         i64 = 48;
const FAR:           i64 = 1000000000;

struct Events {
    gems:       i64  = 0,
    item:       i64  = 0,
    item_x:     i64  = 0,
    item_y:     i64  = 0,
    flap:       bool = false,
    graze:      i64  = 0,
    grazing:    i64  = 0,
    dash:       bool = false,
    phased:     bool = false,
    crashed:    bool = false,
    zone:       i64  = -1,
    chain_lost: bool = false,
    mult_up:    bool = false,
    // 0 none, 1 scraped the rock, 2 hit a hazard. `shield` means the bubble took it.
    hit:    i64  = 0,
    shield: bool = false,
    side:   i64  = 0,
    boom_x: i64  = 0,
    boom_y: i64  = 0,
    clean:  bool = false,
}

struct Core {
    seed:        u64,
    tick:        i64       = 0,
    wt:          i64       = 0,
    wacc:        i64       = 0,
    x:           i64       = 0,
    y:           i64       = 0,
    vy:          i64       = 0,
    fuel:        i64       = FUEL_MAX,
    dash:        i64       = 0,
    dash_cd:     i64       = 0,
    dash_hit:    bool      = false,
    prev:        u32       = 0,
    hull:        i64       = HULL_MAX,
    invuln:      i64       = START_INVULN,
    shield:      bool      = false,
    magnet:      i64       = 0,
    slow:        i64       = 0,
    gems:        i64       = 0,
    cells:       i64       = 0,
    powerups:    i64       = 0,
    flaps:       i64       = 0,
    hits:        i64       = 0,
    zone_hits:   i64       = 0,
    clean_zones: i64       = 0,
    chain:       i64       = 0,
    best_chain:  i64       = 0,
    best_mult:   i64       = 1,
    chain_timer: i64       = 0,
    graze_cd:    i64       = 0,
    armed:       bool      = true,
    bonus:       i64       = 0,
    alive:       bool      = true,
    cause:       i64       = 0,
    zone:        i64       = 0,
    wind:        i64       = 0,
    taken:       i64[48]   = [-1000000; 48],
    taken_at:    i64       = 0,
    near:        Hazard[7] = [Hazard { .. }; 7],
    near_slot:   i64       = -1000000,
    items:       Item[21]  = [Item { .. }; 21],
    items_blk:   i64       = -1000000,
    events:      Events    = Events { .. },
}

fn core_new(seed: u64, start_m: i64 = 0) -> Core {
    var core = Core { seed: seed, .. };
    core.x = (START_PX + start_m * PX_PER_M) * U;
    let cv = cave_at(seed, core.x);
    core.y = cv.mid;
    core.vy = -FLAP_V / 2;
    core.zone = zone_of(core.x);
    return core;
}

fn meters(core: const Core&) -> i64 { return meters_at(core.x) - meters_at(START_PX * U); }
fn mult_of(core: const Core&) -> i64 { return min(8, 1 + core.chain / 2); }
fn core_score(core: const Core&) -> i64 { return meters_at(core.x) + core.bonus; }
fn core_speed(core: const Core&) -> i64 {
    return speed_at(core.x) * (if core.dash > 0 { 17 } else { 10 }) / 10 * (if core.slow > 0 { SLOW_RATE } else { 1024 }) / 1024;
}

fn was_taken(core: const Core&, id: i64) -> bool {
    for i in TAKEN { if core.taken[i] == id { return true; } }
    return false;
}

fn take(core: Core&, id: i64) {
    core.taken[core.taken_at] = id;
    core.taken_at = (core.taken_at + 1) % TAKEN;
}

// Keep the hazards and pickups around the ship at hand so a step never recomputes them.
fn refresh(core: Core&) {
    let slot = slot_of(core.x);
    if slot != core.near_slot {
        core.near_slot = slot;
        for i in NEAR {
            core.near[i] = hazard_slot(core.seed, slot - 3 + i);
            if core.near[i].kind == MINE && was_taken(core, 1000000000 + core.near[i].id) { core.near[i].kind = NONE; }
        }
    }
    let blk = block_of(core.x);
    if blk != core.items_blk {
        core.items_blk = blk;
        for b in 3 {
            for k in 7 {
                core.items[b * 7 + k] = item_at(core.seed, blk - 1 + b, k);
                if was_taken(core, core.items[b * 7 + k].id) { core.items[b * 7 + k].present = false; }
            }
        }
    }
}

fn wind_now(core: const Core&) -> i64 {
    var total: i64 = 0;
    for i in NEAR { total += wind_of(core.near[i], core.x); }
    return total;
}

// Signed clearance between the ship box and a box: negative when they overlap.
fn box_clear(px: i64, py: i64, x0: i64, x1: i64, y0: i64, y1: i64) -> i64 {
    let dx = max(x0 - (px + HALF_W), (px - HALF_W) - x1);
    let dy = max(y0 - (py + HALF_H), (py - HALF_H) - y1);
    return max(dx, dy);
}

fn isqrt_px(d2: i64) -> i64 { return sqrt(d2 as f64) as! i64; }

// Corridor limits for the ship centre, from three columns across its width.
fn terrain_limits(seed: u64, x: i64) -> i64, i64 {
    var lo: i64 = 0;
    var hi: i64 = PH * U;
    for dx in [-HALF_W, 0, HALF_W] {
        let cv = cave_at(seed, x + dx);
        lo = max(lo, cv.ceil + HALF_H);
        hi = min(hi, cv.floor - HALF_H);
    }
    return lo, hi;
}

// Nearest hazard clearance (negative is a hit), its kind and its index in `near`.
fn hazard_clear(core: const Core&) -> i64, i64, i64 {
    var best = FAR;
    var kind = NONE;
    var which: i64 = -1;
    for i in NEAR {
        let h = core.near[i];
        var clear = FAR;
        if h.kind == MINE {
            let mx, my = mine_at(h, core.wt);
            let dx = mx - core.x;
            let dy = my - core.y;
            clear = isqrt_px(dx * dx + dy * dy) - MINE_R - 2300;
        } else if h.kind == JAWS {
            if core.x > h.x - 8 * U && core.x < h.x + (JAW_W + 8) * U {
                let top, bottom = jaw_tips(h, jaw_close(h, core.wt));
                clear = min(box_clear(core.x, core.y, h.x, h.x + JAW_W * U, h.top - 3 * U, top),
                    box_clear(core.x, core.y, h.x, h.x + JAW_W * U, bottom, h.bot + 3 * U));
            }
        } else if h.kind == GATE {
            if core.x > h.x - 8 * U && core.x < h.x + (GATE_W + 8) * U {
                clear = min(box_clear(core.x, core.y, h.x, h.x + GATE_W * U, h.top - 3 * U, h.y - h.a),
                    box_clear(core.x, core.y, h.x, h.x + GATE_W * U, h.y + h.a, h.bot + 3 * U));
            }
        } else if h.kind == PILLAR {
            if core.x > h.x - 8 * U && core.x < h.x + (PILLAR_W + 8) * U {
                let x0, x1, y0, y1 = pillar_box(h, core.x);
                clear = box_clear(core.x, core.y, x0, x1, y0, y1);
            }
        }
        if clear < best { best = clear; kind = h.kind; which = i; }
    }
    return best, kind, which;
}

fn lose_chain(core: Core&) {
    if core.chain > 0 { core.events.chain_lost = true; }
    core.chain = 0;
    core.chain_timer = 0;
}

// A hit from the rock (`source` 1) or a hazard (2). The shield bubble, then the hull, takes it.
fn take_hit(core: Core&, source: i64, cause: i64) {
    core.events.hit = source;
    core.events.boom_x = core.x;
    core.events.boom_y = core.y;
    if core.shield {
        core.shield = false;
        core.invuln = SHIELD_INVULN;
        core.events.shield = true;
        return;
    }
    core.hull--;
    core.hits++;
    core.zone_hits++;
    core.invuln = INVULN;
    lose_chain(core);
    if core.hull <= 0 {
        core.alive = false;
        core.cause = cause;
        core.events.crashed = true;
    }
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

fn collect(core: Core&, index: i64) {
    let item = core.items[index];
    take(core, item.id);
    core.items[index].present = false;
    core.events.item = item.kind;
    core.events.item_x = item.x;
    core.events.item_y = item.y;
    if item.kind == GEM { core.gems++; core.events.gems++; core.bonus += 15 * mult_of(core); return; }
    if item.kind == CELL { core.cells++; core.fuel = min(FUEL_MAX, core.fuel + CELL_FUEL); core.bonus += 10; return; }
    core.powerups++;
    if item.kind == SHIELD { core.shield = true; }
    else if item.kind == MAGNET { core.magnet = MAGNET_TICKS; }
    else if item.kind == SLOW { core.slow = SLOW_TICKS; }
    else if core.hull < HULL_MAX { core.hull++; }
    else { core.bonus += 100; }
}

fn core_step(core: Core&, mask: u32) {
    core.events = Events { .. };
    if !core.alive { return; }
    core.tick++;
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    if (mask & b) != 0 && (core.prev & b) == 0 && core.dash_cd == 0 {
        core.dash = DASH_TICKS;
        core.dash_cd = DASH_COOLDOWN;
        core.dash_hit = false;
        core.events.dash = true;
    }
    core.prev = mask;
    if core.dash > 0 { core.dash--; }
    if core.dash_cd > 0 { core.dash_cd--; }
    if core.invuln > 0 { core.invuln--; }
    if core.slow > 0 { core.slow--; }
    if core.magnet > 0 { core.magnet--; }
    refresh(core);

    // Hop: the climb speed is set, not built up, so a tap always draws the same arc.
    core.fuel = max(0, core.fuel - FUEL_IDLE);
    if (mask & a) != 0 {
        core.vy = -(if core.fuel > 0 { FLAP_V } else { FLAP_V * FLAP_DRY / 100 });
        core.fuel = max(0, core.fuel - FLAP_COST);
        core.flaps++;
        core.events.flap = true;
    }
    core.wind = wind_now(core);
    core.vy = min(core.vy + GRAV + core.wind, VMAX_DOWN);
    core.y += core.vy;
    core.x += core_speed(core);
    core.wacc += if core.slow > 0 { SLOW_RATE } else { 1024 };
    core.wt += core.wacc / 1024;
    core.wacc = core.wacc % 1024;
    refresh(core);

    let zone = zone_of(core.x);
    if zone != core.zone {
        core.zone = zone;
        core.events.zone = zone;
        core.bonus += 100 * zone;
        if core.zone_hits == 0 { core.clean_zones++; core.bonus += 150; core.events.clean = true; }
        core.zone_hits = 0;
    }

    // Rock: the ship never passes through it. A scrape costs a hit and knocks the ship back
    // toward the middle of the corridor; touching it while invulnerable just slides along.
    var lo, hi = terrain_limits(core.seed, core.x);
    if lo > hi { let mid = (lo + hi) / 2; lo = mid; hi = mid; }
    var contact: i64 = 0;
    if core.y < lo { contact = -1; core.y = lo; }
    else if core.y > hi { contact = 1; core.y = hi; }
    if contact != 0 {
        core.events.side = contact;
        if core.invuln == 0 {
            take_hit(core, 1, 0);
            core.y = clamp(core.y - contact * 2 * U, lo, hi);
            core.vy = if contact < 0 { KNOCK } else { -KNOCK * 11 / 10 };
        } else if (contact < 0 && core.vy < 0) || (contact > 0 && core.vy > 0) {
            core.vy = 0;
        }
        if !core.alive { return; }
    }
    let rock_clear = min(core.y - lo, hi - core.y);

    // Hazards. Dashing phases through them; invulnerability lets them pass too.
    let hz, kind, which = hazard_clear(core);
    if hz < 0 && core.alive {
        if core.dash > 0 {
            if !core.dash_hit {
                core.dash_hit = true;
                core.bonus += 30 * mult_of(core);
                core.events.phased = true;
            }
        } else if core.invuln == 0 {
            take_hit(core, 2, kind);
            if kind == MINE && which >= 0 { take(core, 1000000000 + core.near[which].id); core.near[which].kind = NONE; }
            if !core.alive { return; }
        }
    }

    // Graze: a near miss with rock or a hazard builds the chain. Hits break it.
    if core.graze_cd > 0 { core.graze_cd--; }
    let near = min(rock_clear, hz);
    if near >= REARM_D { core.armed = true; }
    if near >= 0 && near < GRAZE_D && core.dash == 0 && core.invuln == 0 {
        core.events.grazing = if hz < rock_clear { 2 } else if rock_clear == core.y - lo { -1 } else { 1 };
        if core.armed && core.graze_cd == 0 { award_graze(core, if hz < rock_clear { 2 } else { 1 }); }
    }
    if core.chain_timer > 0 {
        core.chain_timer--;
        if core.chain_timer == 0 && core.chain > 0 { core.chain = 0; core.events.chain_lost = true; }
    }

    // Pickups. A magnet reaches far for gems and fuel.
    for i in ITEMS {
        let item = core.items[i];
        if !item.present { continue; }
        let pulled = core.magnet > 0 && (item.kind == GEM || item.kind == CELL);
        let reach = if pulled { MAGNET_R } else { PICK_R };
        if abs(item.x - core.x) < reach && abs(item.y - core.y) < reach { collect(core, i); }
    }
}
