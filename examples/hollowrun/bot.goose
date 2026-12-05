namespace hollowrun;

import .world;
import .sim;
import termcade;
import std;

// An autopilot that plans by rolling copies of the real rules forward. It powers the
// replay fixture and the attract screen behind the title.

const HORIZON: i64 = 60;
const REPLAN:  i64 = 3;

struct Pilot { mask: u32 = 0, wait: i64 = 0 }

fn pattern_thrust(kind: i64, t: i64) -> bool {
    return match kind {
        0 => false,
        1 => true,
        2 => t % 6 < 1,
        3 => t % 6 < 2,
        4 => t % 6 < 3,
        5 => t % 6 < 4,
        6 => t % 6 < 5,
        7 => t % 10 < 3,
        8 => t % 10 < 7,
        9 => t < 4,
        10 => t < 8,
        11 => t < 14,
        12 => t < 22,
        13 => t >= 5,
        14 => t >= 10,
        15 => t >= 16,
        _ => t >= 24,
    };
}

const PATTERNS: i64 = 17;

// The next uncollected fuel cell or gem within reach ahead, or a missing item.
fn next_item(core: const Core&, kind: i64) -> Item {
    let blk = block_of(core.x);
    for bb in blk..blk + 3 {
        for k in 6 {
            let item = item_at(core.seed, bb, k);
            if item.present && item.kind == kind && item.x > core.x && !was_taken(core, item.id) { return item; }
        }
    }
    return Item { .. };
}

fn rollout(core: const Core&, kind: i64, dash: bool) -> i64 {
    var trial = core;
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    let start_bonus = trial.bonus;
    var low = FAR;
    let cell = next_item(core, CELL);
    let gem = next_item(core, GEM);
    for t in HORIZON {
        var mask: u32 = if pattern_thrust(kind, if t < REPLAN { 0 } else { t - REPLAN + 1 }) { a } else { 0 };
        if t < REPLAN && pattern_thrust(kind, 0) { mask = a; }
        if dash && t == 0 { mask |= b; }
        core_step(trial, mask);
        if !trial.alive { return t * 50 - 100000; }
        let clear, _ = terrain_clear(trial.seed, trial.x, trial.y);
        low = min(low, clear);
    }
    let cv = cave_at(trial.seed, trial.x);
    var centre = abs(trial.y - (cv.ceil + cv.floor) / 2);
    if cell.present && cell.x - core.x < 130 * U && core.fuel < FUEL_MAX * 7 / 10 { centre = abs(trial.y - cell.y) * 3; }
    else if gem.present && gem.x - core.x < 60 * U { centre = abs(trial.y - gem.y); }
    return HORIZON * 50 + (trial.bonus - start_bonus) * 8 + trial.cells * 4000 - centre / 8 - abs(trial.vy) / 6 - (if low < 1500 { 1500 - low } else { 0 }) / 2
        + trial.fuel / 40 - (if dash { 600 } else { 0 });
}

// Choose the held mask for the next few ticks.
fn plan(core: const Core&) -> u32 {
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    var best = -1000000000;
    var mask: u32 = 0;
    for kind in PATTERNS {
        let v = rollout(core, kind, false);
        if v > best { best = v; mask = if pattern_thrust(kind, 0) { a } else { 0 }; }
        if core.dash_cd == 0 {
            let w = rollout(core, kind, true);
            if w > best { best = w; mask = (if pattern_thrust(kind, 0) { a } else { 0 }) | b; }
        }
    }
    return mask;
}

// One pilot decision per tick: replans every few ticks and drops the dash press after a tick.
fn pilot(p: Pilot&, core: const Core&) -> u32 {
    let b = termcade::bit(termcade::Button.B);
    if p.wait > 0 { p.wait--; return p.mask & ~b; }
    p.mask = plan(core);
    p.wait = REPLAN - 1;
    return p.mask;
}
