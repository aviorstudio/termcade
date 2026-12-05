namespace wardline;

import .model;
import .field;
import .waves;
import .sim;
import .commands;
import .game;
import termcade;
import emden;
import std;

// A builder bot for tuning, tests and the replay fixture. Every half second it decides what to
// do: build the next tower of a rotating order on the open tile that covers the most of the
// current route, lengthen the route with a few walls, upgrade the cheapest tower, or call the
// next wave early. `skill` 0 builds towers only, 1 also mazes with walls.

struct Plan { action: i32, kind: i32, tx: i32, ty: i32 }

// 0 nothing, 1 build, 2 upgrade, 3 call wave.
const A_NONE:    i32 = 0;
const A_BUILD:   i32 = 1;
const A_UPGRADE: i32 = 2;
const A_CALL:    i32 = 3;

let ORDER: i32[12] = [BOLT, FROST, MORTAR, BOLT, LANCE, ARC, BOLT, MORTAR, LANCE, FROST, ARC, BOLT];

fn tower_total(g: const Game&) -> i32 { return emden::count(g.world.stores.tower) as i32; }

// How many route tiles a tower of `kind` standing on (tx, ty) would reach.
fn coverage(g: const Game&, kind: i32, tx: i32, ty: i32) -> i32 {
    let range = tower_range(kind, 1) / U + 1;
    var n: i32 = 0;
    for y: i32 in max(0, ty - range)..min(FH, ty + range + 1) {
        for x: i32 in max(0, tx - range)..min(FW, tx + range + 1) {
            if g.run.field.route[idx(x, y)] && (x - tx) * (x - tx) + (y - ty) * (y - ty) <= range * range { n++; }
        }
    }
    return n;
}

fn buildable(g: const Game&, tx: i32, ty: i32) -> bool {
    let i = idx(tx, ty);
    return g.run.terrain[i] == OPEN && !g.run.field.blocked[i];
}

// The best open tile beside the route for a tower, or found = false.
fn best_site(g: const Game&, kind: i32) -> i32, i32, bool {
    var scores: i32[480] = [0; 480];
    for y: i32 in FH { for x: i32 in FW {
        if !buildable(g, x, y) || g.run.field.route[idx(x, y)] { continue; }
        scores[idx(x, y)] = coverage(g, kind, x, y) * 8 - (x % 3);
    } }
    for _ in 14 {
        var best: i32 = -1;
        for i: i32 in TILES { if scores[i] > 0 && (best < 0 || scores[i] > scores[best]) { best = i; } }
        if best < 0 { break; }
        scores[best] = 0;
        if check_place(g, kind, best % FW, best / FW) == N_NONE { return best % FW, best / FW, true; }
    }
    return 0, 0, false;
}

// The wall that lengthens the route the most (at least 1.5 tiles), found = false when none helps.
fn best_wall(g: const Game&) -> i32, i32, bool {
    let base = g.run.field.length;
    var gain: i32 = 14;
    var bx:   i32 = 0;
    var by:   i32 = 0;
    var found = false;
    for y: i32 in FH { for x: i32 in FW {
        if !buildable(g, x, y) || !near_route(g, x, y) { continue; }
        var trial = g.run.field;
        trial.blocked[idx(x, y)] = true;
        compute_field(g.run.terrain, trial);
        if !gate_open(trial) || trial.length - base <= gain { continue; }
        if check_place(g, WALL, x, y) != N_NONE { continue; }
        gain = trial.length - base;
        bx = x;
        by = y;
        found = true;
    } }
    return bx, by, found;
}

fn near_route(g: const Game&, x: i32, y: i32) -> bool {
    for dy: i32 in -1..2 { for dx: i32 in -1..2 {
        if in_field(x + dx, y + dy) && g.run.field.route[idx(x + dx, y + dy)] { return true; }
    } }
    return false;
}

// The lowest-level tower we can afford to improve, preferring the damage dealers.
fn upgrade_target(g: const Game&) -> i32, i32, bool {
    var cursor = emden::select<TowerRow>(g.world);
    var row = TowerRow { .. };
    var best: i32 = 99;
    var bx:   i32 = 0;
    var by:   i32 = 0;
    var found = false;
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        let t = row.tower;
        if t.kind == WALL || t.level >= MAX_LEVEL || g.run.gold < upgrade_cost(t.kind, t.level) { continue; }
        let rank = t.level * 10 + (if t.kind == BOLT { 0 } else { 1 });
        if rank < best { best = rank; bx = t.tx; by = t.ty; found = true; }
    }
    return bx, by, found;
}

// The serpentine: full-height wall lines at these columns, each leaving a gap alternately at
// the bottom and the top, so the route snakes through them. Returns the next missing wall tile.
let LINES: i32[4] = [6, 11, 16, 21];

fn next_maze_tile(g: const Game&, lines: i32) -> i32, i32, bool {
    for line: i32 in lines {
        let x = LINES[line];
        let gap_bottom = line % 2 == 0;
        for step: i32 in FH {
            // Build away from the gap, so the last tile placed is the one beside the opening.
            let y = if gap_bottom { step } else { FH - 1 - step };
            if (gap_bottom && y >= FH - 3) || (!gap_bottom && y <= 2) { continue; }
            if buildable(g, x, y) && check_place(g, WALL, x, y) == N_NONE { return x, y, true; }
        }
    }
    return 0, 0, false;
}

fn walls_built(g: const Game&) -> i32 {
    var cursor = emden::select<TowerRow>(g.world);
    var row = TowerRow { .. };
    var n: i32 = 0;
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if row.tower.kind == WALL { n++; }
    }
    return n;
}

fn plan(g: const Game&, skill: i32, brave: bool) -> Plan {
    let r .= g.run;
    let towers = tower_total(g) - walls_built(g);
    // Early calls: when the field is quiet and the build is solid, take the time bonus.
    if brave && r.countdown > 120 && foes_alive(g) == 0 && r.wave > 0 && towers >= 4 + r.wave && r.lives >= START_LIVES - 2 { return Plan { A_CALL, 0, 0, 0 }; }
    let want_towers = 3 + 3 * r.wave;
    if skill >= 2 && towers >= 2 * (walls_built(g) / 14) && r.gold >= 4 {
        let x, y, found = next_maze_tile(g, min(4, 1 + r.wave / 4));
        if found { return Plan { A_BUILD, WALL, x, y }; }
    }
    if skill == 1 && walls_built(g) < 12 && towers >= 3 && r.gold >= 4 && towers >= walls_built(g) / 2 {
        let x, y, found = best_wall(g);
        if found { return Plan { A_BUILD, WALL, x, y }; }
    }
    let next = ORDER[towers % 12];
    let ready = r.gold >= build_cost(next);
    if towers < want_towers && ready {
        let x, y, found = best_site(g, next);
        if found { return Plan { A_BUILD, next, x, y }; }
    }
    if towers >= min(want_towers, 4) && (towers >= want_towers || r.gold > 60 + 4 * r.wave) {
        let x, y, found = upgrade_target(g);
        if found { return Plan { A_UPGRADE, 0, x, y }; }
    }
    if towers < want_towers && !ready { return Plan { A_NONE, 0, 0, 0 }; }
    return Plan { A_NONE, 0, 0, 0 };
}

fn run_plan(g: Game&, p: Plan) {
    if p.action == A_BUILD { build(g, p.kind, p.tx, p.ty); }
    else if p.action == A_UPGRADE { upgrade(g, p.tx, p.ty); }
    else if p.action == A_CALL { call_wave(g); }
}

struct Report { ticks: i32, wave: i32, lives: i32, gold: i32, kills: i32, peak: i32, towers: i32, won: bool, lost: bool, walls: i32 }

// Play with the bot, deciding every 30 ticks, until the run ends or `limit` ticks pass.
fn autoplay(g: Game&, skill: i32, brave: bool, limit: i32, trace: bool = false) -> Report {
    let idle = termcade::Input { .. };
    for t: i32 in limit {
        if g.run.phase != Phase.Playing { break; }
        if t % 30 == 0 {
            for _ in 6 {
                let p = plan(g, skill, brave);
                if p.action == A_NONE { break; }
                run_plan(g, p);
            }
        }
        let before = g.run.cleared;
        step(g, idle);
        if trace && g.run.cleared != before {
            print("wave ", g.run.wave, " t ", g.run.ticks / 60, "s lives ", g.run.lives, " gold ", g.run.gold, " towers ", tower_total(g) - walls_built(g),
                " walls ", walls_built(g), " route ", g.run.field.length / 10, " peak ", g.run.peak, " kills ", g.run.kills);
        }
    }
    let r .= g.run;
    return Report { r.ticks, r.wave, r.lives, r.gold, r.kills, r.peak, tower_total(g), r.phase == Phase.Won, r.phase == Phase.Lost, walls_built(g) };
}

// ---- The same bot on the keyboard ----
//
// `keyboard_play` sends only what a player could: it types a digit to pick a tower, taps the arrow
// keys to walk the cursor (one tile per two ticks), presses Space to build and types U or N. Its
// ticks are recorded so `termcade::replay` plays them back (the replay fixture).

const FIXTURE_HEADER = "# Run played by examples/wardline/bot.goose: builds a tower line by keyboard through the first waves.\n";

struct Key { mask: u32, typed: u8 }

fn keyboard_play(g: Game&, limit: i32, out: Key[>..]&) {
    var plan_now = Plan { A_NONE, 0, 0, 0 };
    var stage: i32 = 0;
    var wait:  i32 = 0;
    var flip = false;
    var previous: u32 = 0;
    for t: i32 in limit {
        if g.run.phase != Phase.Playing { break; }
        var key = Key { 0, 0 };
        if wait > 0 { wait--; }
        else if plan_now.action == A_NONE {
            if t % 30 == 0 { plan_now = plan(g, 0, false); stage = 0; }
        } else {
            let want_pick = plan_now.kind + 1;
            if plan_now.action == A_BUILD && g.run.pick != want_pick && stage == 0 {
                key.typed = '0' + want_pick as u8;
                stage = 1;
            } else if g.run.cx != plan_now.tx || g.run.cy != plan_now.ty {
                flip = !flip;
                if flip {
                    if g.run.cx < plan_now.tx { key.mask = termcade::bit(termcade::Button.Right); }
                    else if g.run.cx > plan_now.tx { key.mask = termcade::bit(termcade::Button.Left); }
                    else if g.run.cy < plan_now.ty { key.mask = termcade::bit(termcade::Button.Down); }
                    else { key.mask = termcade::bit(termcade::Button.Up); }
                }
            } else {
                if plan_now.action == A_BUILD { key.mask = termcade::bit(termcade::Button.A); }
                else if plan_now.action == A_UPGRADE { key.typed = 'u'; }
                else { key.typed = 'n'; }
                plan_now = Plan { A_NONE, 0, 0, 0 };
                wait = 3;
            }
        }
        var input = termcade::Input { .. };
        if key.typed != 0 { termcade::type_char(input, key.typed); }
        input = termcade::tick_input(key.mask, previous, input);
        previous = key.mask;
        out.push(key);
        step(g, input);
    }
}

fn encode_keys(keys: const Key[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    for key in keys {
        if key.typed != 0 {
            if count > 0 { termcade::format_run(count, held, "", out); count = 0; }
            let one = [key.typed];
            termcade::format_run(1, key.mask, one, out);
            continue;
        }
        if count > 0 && key.mask == held { count++; continue; }
        if count > 0 { termcade::format_run(count, held, "", out); }
        count = 1;
        held = key.mask;
    }
    if count > 0 { termcade::format_run(count, held, "", out); }
}
