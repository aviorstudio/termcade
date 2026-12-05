namespace hollowrun;

import .world;
import .sim;
import termcade;
import std;

// An autopilot that plans by rolling copies of the real rules forward over a menu of hop
// schedules. It powers the replay fixture, the generator fairness checks and the attract
// screens. It never hops on two ticks in a row, so a held-button replay reproduces it.

const HORIZON:  i64 = 80;
const REPLAN:   i64 = 6;
const PATTERNS: i64 = 136;

struct Pilot { kind: i64 = -1, t: i64 = 0, dash: bool = false, last_flap: bool = false }

let periods: i64[3] = [0, 30, 44];

// A hop schedule is a first hop delay of 0 to 44 ticks and a period (0 hops only once, 30 is a
// steady hover). The last kind never hops. With a delay for every tick, the rest of a plan is
// still on the menu when the pilot plans again a few ticks later, so it can stick to it.
fn pattern_flap(kind: i64, t: i64) -> bool {
    if kind >= PATTERNS - 1 { return false; }
    let d = kind / 3;
    let p = periods[kind % 3];
    return if p == 0 { t == d } else { t >= d && (t - d) % p == 0 };
}

// The pickup worth steering for within reach ahead, or a missing item.
fn wanted(core: const Core&) -> Item {
    var best = Item { .. };
    var best_x = FAR;
    for i in ITEMS {
        let item = core.items[i];
        if !item.present || was_taken(core, item.id) || item.x <= core.x || item.x - core.x > 70 * U { continue; }
        // Gems pressed against the rock are not worth a scrape.
        let cv = cave_at(core.seed, item.x);
        if abs(item.y - cv.mid) > 8 * U { continue; }
        let useful = item.kind == GEM || item.kind == SHIELD || item.kind == MAGNET || item.kind == SLOW
            || (item.kind == CELL && core.fuel < FUEL_MAX * 7 / 10) || (item.kind == REPAIR && core.hull < HULL_MAX);
        if useful && item.x < best_x { best = item; best_x = item.x; }
    }
    return best;
}

fn rollout(core: const Core&, kind: i64, dash: bool, prior_flap: bool, goal: const Item&) -> i64 {
    var trial = core;
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    let start_bonus = trial.bonus;
    var scrapes: i64 = 0;
    var squeeze: i64 = 0;
    var last = prior_flap;
    for t in HORIZON {
        let flap = pattern_flap(kind, t) && !last;
        last = flap;
        var mask: u32 = if flap { a } else { 0 };
        if dash && t == 0 { mask |= b; }
        let hull = trial.hull;
        core_step(trial, mask);
        if trial.hull < hull || !trial.alive { return t * 40 - 50000 * (hull - trial.hull) - (if trial.alive { 0 } else { 100000 }); }
        if trial.events.side != 0 { scrapes++; }
        if t % 2 == 1 {
            let lo, hi = terrain_limits(trial.seed, trial.x);
            let room = min(trial.y - lo, hi - trial.y);
            if room < U { return t * 40 - 40000; }
            squeeze += max(0, 8 * U - room);
        }
    }
    let cv = cave_at(trial.seed, trial.x);
    var aim = abs(trial.y - cv.mid);
    if goal.present { aim = abs(trial.y - goal.y) * 3 / 2; }
    return HORIZON * 50 + (trial.bonus - start_bonus) * 8 - scrapes * 400 - squeeze / 10 - aim / 8 - abs(trial.vy) / 8 + trial.hull * 3000
        + (if trial.shield { 800 } else { 0 }) - (if dash { 900 } else { 0 });
}

// Choose the hop schedule (and whether to dash) for the next few ticks.
fn plan(core: const Core&, prior_flap: bool, dash: bool&) -> i64 {
    let goal = wanted(core);
    var best = -1000000000;
    var kind: i64 = 0;
    dash = false;
    for k in PATTERNS {
        let v = rollout(core, k, false, prior_flap, goal);
        if v > best { best = v; kind = k; }
    }
    if core.dash_cd == 0 && best < HORIZON * 50 - 20000 {
        for k in PATTERNS {
            let v = rollout(core, k, true, prior_flap, goal);
            if v > best { best = v; kind = k; dash = true; }
        }
    }
    return kind;
}

// One pilot decision per tick: replans every few ticks and presses dash for a single tick.
fn pilot(p: Pilot&, core: const Core&) -> u32 {
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    if p.kind < 0 || p.t >= REPLAN {
        var dash = false;
        p.kind = plan(core, p.last_flap, dash);
        p.dash = dash;
        p.t = 0;
    }
    let flap = pattern_flap(p.kind, p.t) && !p.last_flap;
    var mask: u32 = if flap { a } else { 0 };
    if p.dash && p.t == 0 { mask |= b; }
    p.last_flap = flap;
    p.t++;
    return mask;
}
