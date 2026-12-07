namespace hollowrun;

import .world;
import .sim;
import .bot;
import .ghost;
import termcade;
import loon;
import math;
import os;
import std;

// Hollowrun: a cave flyer. Tap A (Space, Z or Up) to hop, hold it to climb with the key repeat,
// tap B (X) to dash through hazards. You have a hull of three hits, pickups repair and shield it,
// and every run is a fresh cave unless you pick the Daily one. The smallest view is 80x44: an
// 8 pixel HUD above 36 pixels of a 100 pixel tall cave that a smooth camera follows. Bigger
// terminals show more of the cave at the same pixel size; the simulation never reads the view.

const WIDTH:       i32 = 80;
const HEIGHT:      i32 = 44;
const TOP:         i64 = 8;
const CRASH_TICKS: i64 = 80;
const POPUPS:      i64 = 6;
const SYNTH_AFTER: i64 = 45;
const SYNTH_EVERY: i64 = 2;
const MODES:       i64 = 2;
const DAILY_DAY:   i64 = 20700;

// Sound cues the game reports each step (see `termcade::cue`). `arg` is noted where used.
const CUE_HOP = 1;
const CUE_DASH = 2;
// arg: 1 scraped the rock, 2 hit a hazard.
const CUE_HIT = 3;
// The shield bubble absorbed a hit.
const CUE_SHIELD = 4;
// arg: the item kind (1 gem, 2 fuel cell, 3 shield, 4 magnet, 5 slow, 6 repair).
const CUE_PICKUP = 5;
// arg: 1 or 2 for a close pass, 2 a near miss that is worth more.
const CUE_GRAZE = 6;
// arg: the new multiplier.
const CUE_MULT = 7;
const CUE_CRASH = 8;
// A whole zone flown without a hit.
const CUE_CLEAN = 9;
// Dashed through a hazard.
const CUE_PHASE = 10;

enum Phase { Title, Flying, Crashing, Results }

// Popups live in world pixels; `kind` picks the text.
struct Popup { life: i64 = 0, x: i64 = 0, y: i64 = 0, kind: i64 = 0, value: i64 = 0 }
struct Goal { kind: i64 = 0, target: i64 = 1 }

struct Game {
    seed:         u64,
    run_seed:     u64,
    mode:         i64 = 0,
    daily_day:    i64 = DAILY_DAY,
    entropy:      u64 = 0,
    runs:         i64 = 0,
    core:         Core,
    demo:         Core,
    pilot:        Pilot = Pilot { .. },
    demo_runs:    i64   = 0,
    demo_dead:    i64   = 0,
    demo_cam:     i64   = 0,
    cam_y:        i64   = 0,
    lead:         i64   = 0,
    ghost:        Core,
    ghost_masks:  u8[36000] = [0; 36000],
    ghost_len:    i64       = 0,
    ghost_score:  i64       = 0,
    ghost_on:     bool      = false,
    ghost_gone:   i64       = 0,
    rec:          u8[36000] = [0; 36000],
    rec_len:      i64       = 0,
    persist:      bool      = false,
    records:      i64[2]    = [0; 2],
    start_record: i64       = 0,
    phase:        Phase     = Phase.Title,
    fx:           termcade::Fx,
    owner:        u64  = 1,
    quiet:        i64  = 0,
    crash_t:      i64  = 0,
    shown:        i64  = 0,
    new_best:     bool = false,
    banner:       termcade::Tween,
    banner_zone:  i64 = 0,
    piece:        termcade::Tween,
    piece_zone:   i64 = -1,
    launch:       termcade::Tween,
    ended:        termcade::Tween,
    flash_mult:   termcade::Tween,
    hurt:         i64      = 0,
    low_fuel:     i64      = 0,
    popups:       Popup[6] = [Popup { .. }; 6],
    popup_at:     i64      = 0,
    ghost_saved:  bool     = false,
    goals:        Goal[3]  = [Goal { .. }; 3],
    age:          i64      = 0,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Hollowrun",
        controls: "Tap Space/Z/↑ hop, hold to climb · X dash · ←/→ mode · Enter retry",
        width:    WIDTH, height: HEIGHT, id: "hollowrun", layer_count: 2,
        // The cave, ship and HUD stay exact HalfBlock (soft gradients and anti-aliased edges). Sparks
        // and debris are single Braille dots on top.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. }, termcade::LayerSpec { .. }, termcade::LayerSpec { .. }] };
}

// Demo flights start at a zone's calm stretch so each loop shows a different set piece.
fn demo_core(seed: u64, runs: i64) -> Core {
    return core_new(seed, ((runs + 1) % 5) * ZONE_M + 90);
}

fn create(seed: u64, owner: u64) -> Game {
    return Game { seed: seed, run_seed: seed, core: core_new(seed), demo: demo_core(seed, 0), ghost: core_new(seed),
        fx: termcade::fx_create(seed, owner), owner: owner, banner: termcade::Tween { .. }, piece: termcade::Tween { .. },
        launch: termcade::Tween { .. }, ended: termcade::Tween { .. }, flash_mult: termcade::Tween { .. }, .. };
}

// The playable entry point: also draws fresh seeds, reads the date for the Daily cave and loads
// the stored bests and ghost.
fn create_live(seed: u64, owner: u64) -> Game {
    var game = create(seed, owner);
    game.persist = true;
    live_state(game);
    return game;
}

fn live_state(game: Game&) {
    game.entropy = random_seed();
    game.daily_day = time_ns() / 86400000000000;
    for mode in MODES { game.records[mode] = termcade::high_score("hollowrun", mode as i32).value; }
    load_stored(game);
}

// The Daily course is the same for everyone on a UTC day.
fn daily_seed(day: i64) -> u64 { return (day as u64) * 2654435761 + 977; }

// Year, month and day of days since 1970-01-01.
fn civil(days: i64) -> i64, i64, i64 {
    let z = days + 719468;
    let era = z / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    return yoe + era * 400 + (if month <= 2 { 1 } else { 0 }), month, day;
}

fn daily_label(day: i64) -> u8[>..] {
    let y, m, d = civil(day);
    return str(y, "-", if m < 10 { "0" } else { "" }, m, "-", if d < 10 { "0" } else { "" }, d);
}

fn course_seed(game: const Game&) -> u64 { return if game.mode == 1 { daily_seed(game.daily_day) } else { game.run_seed }; }

fn load_stored(game: Game&) {
    game.ghost_on = false;
    game.ghost_len = 0;
    game.ghost_score = 0;
    if !game.persist || game.mode != 1 { return; }
    var score: i64 = 0;
    game.ghost_len = load_ghost(daily_seed(game.daily_day), game.ghost_masks, score);
    game.ghost_on = game.ghost_len > 0;
    game.ghost_score = if game.ghost_on { score } else { 0 };
}

fn reset(game: Game&, seed: u64, owner: u64) {
    game.seed = seed;
    game.run_seed = seed;
    game.owner = owner;
    game.core = core_new(seed);
    game.demo = demo_core(seed, 0);
    game.demo_runs = 0;
    game.demo_dead = 0;
    game.pilot = Pilot { .. };
    game.phase = Phase.Title;
    game.rec_len = 0;
    game.quiet = 0;
    game.lead = 0;
    game.crash_t = 0;
    game.shown = 0;
    game.new_best = false;
    game.banner = termcade::Tween { .. };
    game.piece = termcade::Tween { .. };
    game.piece_zone = -1;
    game.launch = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.popups = [Popup { .. }; 6];
    game.age = 0;
    game.hurt = 0;
    termcade::fx_reset(game.fx, seed, owner);
    if game.persist { live_state(game); }
}

// Run goals: three of six, chosen by the course seed, shown on the launch and results screens.
let GOAL_KINDS: const u8[:][6] = ["Reach zone", "Collect gems", "Graze chain", "Grab power-ups", "Clear a zone unscathed", "Score"];

fn pick_goals(seed: u64) -> Goal[3] {
    var goals = [Goal { .. }; 3];
    var chosen = [-1; 3];
    var count = 0;
    var i: i64 = 0;
    while count < 3 {
        let kind = hash(seed, 90, i) % 6;
        i++;
        var seen = false;
        for k in count { if chosen[k] == kind { seen = true; } }
        if seen { continue; }
        chosen[count] = kind;
        let r = hash(seed, 91, kind);
        let target = match kind {
            0 => 3 + r % 2,
            1 => 25 + 10 * (r % 2),
            2 => 6 + 3 * (r % 2),
            3 => 3,
            4 => 1,
            _ => 2500 + 1500 * (r % 2),
        };
        goals[count] = Goal { kind, target };
        count++;
    }
    return goals;
}

fn goal_value(core: const Core&, goal: Goal) -> i64 {
    return match goal.kind {
        0 => core.zone + 1,
        1 => core.gems,
        2 => core.best_chain,
        3 => core.powerups,
        4 => core.clean_zones,
        _ => core_score(core),
    };
}

fn goal_met(core: const Core&, goal: Goal) -> bool { return goal_value(core, goal) >= goal.target; }

fn goal_text(goal: Goal) -> u8[>..] {
    if goal.kind == 4 { return str(GOAL_KINDS[goal.kind]); }
    return str(GOAL_KINDS[goal.kind], " ", goal.target);
}

fn start_run(game: Game&) {
    game.runs++;
    if game.persist && game.mode == 0 { game.run_seed = (game.entropy ^ ((game.runs as u64) * 0x9E3779B97F4A7C15)) * 2654435761 + 1; }
    let seed = course_seed(game);
    game.core = core_new(seed);
    game.ghost = core_new(seed);
    game.ghost_gone = 0;
    game.goals = pick_goals(seed);
    game.rec_len = 0;
    game.quiet = 0;
    game.lead = 0;
    game.crash_t = 0;
    game.shown = 0;
    game.new_best = false;
    game.ghost_saved = false;
    game.start_record = game.records[game.mode];
    game.phase = Phase.Flying;
    game.hurt = 0;
    game.piece_zone = -1;
    game.cam_y = cam_target(game.core);
    termcade::tween_start(game.banner, 55);
    game.banner_zone = 0;
    termcade::tween_start(game.launch, 50);
    game.piece = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.popups = [Popup { .. }; 6];
    termcade::fx_flash(game.fx, 0x7ff5e0, 70, 14);
}

fn toggle_mode(game: Game&) {
    game.mode = (game.mode + 1) % MODES;
    load_stored(game);
}

// The camera follows the corridor ahead as much as the ship, smoothed so a hop never jerks it.
fn cam_target(core: const Core&) -> i64 {
    let cv = cave_at(core.seed, core.x + 48 * U);
    return (core.y * 2 + cv.mid * 3) / 5;
}

fn px_f(v: i64) -> f64 { return v as f64 / U; }

fn popup(game: Game&, kind: i64, value: i64, core: const Core&, dy: i64) {
    game.popups[game.popup_at] = Popup { 46, core.x / U + 3, core.y / U - 5 + dy - (game.popup_at % 3) * 5, kind, value };
    game.popup_at = (game.popup_at + 1) % POPUPS;
}

let item_colors: u32[7] = [0, 0xffd166, 0x4ee1a0, 0x59c8ff, 0xe0405a, 0x7ff0ff, 0x7dffb0];

fn react(game: Game&) {
    let core = game.core;
    let e = core.events;
    let sx = px_f(core.x);
    let sy = px_f(core.y);
    let spd = px_f(core_speed(core));
    if e.flap { termcade::cue(CUE_HOP); }
    if e.dash { termcade::cue(CUE_DASH); }
    if e.phased { termcade::cue(CUE_PHASE); }
    if e.hit != 0 { termcade::cue(if e.shield { CUE_SHIELD } else { CUE_HIT }, e.hit as i32); }
    if e.item != 0 { termcade::cue(CUE_PICKUP, e.item as i32); }
    if e.graze != 0 { termcade::cue(CUE_GRAZE, e.graze as i32); }
    if e.mult_up { termcade::cue(CUE_MULT, mult_of(core) as i32); }
    if e.clean { termcade::cue(CUE_CLEAN); }
    if e.crashed { termcade::cue(CUE_CRASH); }
    if core.alive {
        if e.flap {
            termcade::fx_emit(game.fx, sx - 3.0, sy + 1.0, termcade::Burst { count: 5, color: 0xffb347, color2: 0xff5a3c, speed: 0.55,
                scatter: 0.4, life: 16, drag: 0.93, angle: 1.9, arc: 0.9, size: 1.0 });
        } else if core.tick % 4 == 0 {
            termcade::fx_emit(game.fx, sx - 3.0, sy, termcade::Burst { count: 1, color: 0x7ff5e0, color2: 0x2a6a80, speed: 0.1,
                scatter: 0.5, life: 20, drag: 0.97, angle: 3.14159, arc: 1.2, size: 1.0 });
        }
        if core.dash > 0 {
            termcade::fx_emit_rect(game.fx, sx - 5.0, sy - 2.0, 3.0, 4.0, termcade::Burst { count: 3, color: 0xffffff, color2: 0x7ff5e0,
                speed: 0.2, scatter: 0.3, life: 18, drag: 0.96, angle: 3.14159, arc: 0.6, size: 1.0 });
        }
    }
    if e.grazing != 0 {
        let side = if e.grazing == 2 { 0.0 } else { e.grazing as f64 };
        termcade::fx_emit(game.fx, sx + 1.0, sy + side * 2.5, termcade::Burst { count: 2, color: 0xfff2b0, color2: 0xff9b45, speed: 0.6,
            scatter: 0.5, life: 14, gravity: 0.03, drag: 0.96, angle: 3.14159 - side * 0.7, arc: 0.8, size: 1.0 });
    }
    if e.graze != 0 {
        popup(game, 1, 6 * mult_of(core), core, 0);
        if e.mult_up { termcade::tween_start(game.flash_mult, 30); termcade::fx_flash(game.fx, 0xffd166, 40, 8); }
    }
    if e.chain_lost && e.hit == 0 { popup(game, 3, 0, core, -3); }
    if e.item != 0 {
        let ix = px_f(e.item_x);
        let iy = px_f(e.item_y);
        let color = item_colors[e.item];
        let big = e.item >= 2;
        termcade::fx_emit(game.fx, ix, iy, termcade::Burst { count: if big { 18 } else { 9 }, color: color, color2: 0xffffff,
            speed: 0.8, life: 26, gravity: 0.02, drag: 0.95, size: 1.0 });
        if e.item == 1 { popup(game, 2, 15 * mult_of(core), core, 4); }
        else { popup(game, 4 + e.item, 0, core, 4); }
        if big { termcade::fx_flash(game.fx, color, 36, 8); }
    }
    if e.dash {
        termcade::fx_flash(game.fx, 0x7ff5e0, 50, 10);
        termcade::fx_shake(game.fx, 0.8, 6);
    }
    if e.phased { popup(game, 5, 30 * mult_of(core), core, -4); termcade::fx_flash(game.fx, 0xffffff, 60, 8); }
    if e.zone >= 0 && e.zone > 0 {
        game.banner_zone = e.zone;
        termcade::tween_start(game.banner, 130);
        termcade::fx_flash(game.fx, 0xffffff, 50, 14);
        if e.clean { popup(game, 11, 150, core, -8); }
    }
    if piece_ramp(core.x) > 600 && game.piece_zone != core.zone {
        game.piece_zone = core.zone;
        termcade::tween_start(game.piece, 110);
    }
    if e.hit != 0 { hurt(game); }
    // Rocks shake loose as the ship nears and thud down on the way.
    for i in NEAR {
        let h = core.near[i];
        if h.kind != PILLAR || h.c == 0 { continue; }
        let was = (h.x - (core.x - core_speed(core))) / U;
        let now = (h.x - core.x) / U;
        let wx = px_f(h.x) + 3.0;
        let wy = px_f(h.y);
        if was >= DROP_FAR && now < DROP_FAR {
            termcade::fx_emit(game.fx, wx, wy + (if h.b < 0 { 2.0 } else { -2.0 }), termcade::Burst { count: 9, color: 0xc89a6a, color2: 0x6a4a32, speed: 0.25,
                scatter: 0.6, life: 28, gravity: 0.01, drag: 0.96, size: 1.0, angle: if h.b < 0 { 1.57 } else { -1.57 }, arc: 1.4 });
        }
        if was >= DROP_NEAR && now < DROP_NEAR {
            let tip = if h.b < 0 { px_f(h.y + h.a) } else { px_f(h.y - h.a) };
            termcade::fx_shake(game.fx, 1.2, 14);
            termcade::fx_emit(game.fx, wx, tip, termcade::Burst { count: 16, color: 0xe8c89a, color2: 0x8a6a4a, speed: 0.8, scatter: 0.6,
                life: 34, gravity: 0.02, drag: 0.95, size: 1.0, angle: if h.b < 0 { 1.57 } else { -1.57 }, arc: 3.0 });
        }
    }
    if core.alive && core.fuel < FUEL_MAX / 6 { game.low_fuel++; } else { game.low_fuel = 0; }
    if e.crashed { explode(game); }
}

// A hit that did not end the run: sparks, shake and a red flash. The shield bubble pops instead.
fn hurt(game: Game&) {
    let core = game.core;
    let e = core.events;
    let sx = px_f(core.x);
    let sy = px_f(core.y);
    game.hurt = 24;
    if e.shield {
        termcade::fx_shake(game.fx, 1.0, 10);
        termcade::fx_flash(game.fx, 0x59c8ff, 90, 12);
        termcade::fx_emit(game.fx, sx, sy, termcade::Burst { count: 26, color: 0x59c8ff, color2: 0xffffff, speed: 1.0, life: 26, drag: 0.94, size: 1.0 });
        popup(game, 12, 0, core, -4);
        return;
    }
    termcade::fx_freeze(game.fx, 3);
    termcade::fx_shake(game.fx, if e.hit == 2 { 2.4 } else { 1.8 }, 18);
    termcade::fx_flash(game.fx, 0xff3b52, 120, 12);
    let side = e.side as f64;
    termcade::fx_emit(game.fx, sx, sy + side * 2.0, termcade::Burst { count: 22, color: 0xfff2b0, color2: 0xff7a3c, speed: 1.1, scatter: 0.6, life: 30,
        gravity: 0.03, drag: 0.95, size: 1.0, angle: 3.14159 / 2.0 * (0.0 - side) - 3.14159 / 2.0 * (if e.side == 0 { 0.0 } else { 0.0 }), arc: 2.6 });
    termcade::fx_emit(game.fx, sx, sy, termcade::Burst { count: 12, color: 0xdde8ff, color2: 0x56628c, speed: 0.7, life: 36, gravity: 0.04, drag: 0.96, size: 1.0 });
    popup(game, 13, core.hull, core, -4);
}

fn explode(game: Game&) {
    let core = game.core;
    let sx = px_f(core.x);
    let sy = px_f(core.y);
    game.phase = Phase.Crashing;
    game.crash_t = 0;
    termcade::fx_freeze(game.fx, 7);
    termcade::fx_shake(game.fx, 3.0, 40);
    termcade::fx_flash(game.fx, 0xffffff, 200, 10);
    termcade::fx_emit(game.fx, sx, sy, termcade::Burst { count: 60, color: 0xffd166, color2: 0xff5a3c, speed: 1.6, life: 70, gravity: 0.02, drag: 0.96, size: 1.0 });
    termcade::fx_emit(game.fx, sx, sy, termcade::Burst { count: 40, color: 0xffffff, color2: 0x7ff5e0, speed: 0.8, life: 90, gravity: 0.015, drag: 0.97, size: 1.0 });
    termcade::fx_emit(game.fx, sx, sy, termcade::Burst { count: 24, color: 0xdde8ff, color2: 0x56628c, speed: 1.1, life: 100, gravity: 0.05, drag: 0.98, size: 1.0 });
    let score = core_score(core);
    game.shown = score;
    game.new_best = score > game.start_record && score > 0;
    if game.new_best { game.records[game.mode] = score; }
    // The Daily ghost is the best run on today's course, so it needs only to beat today's ghost.
    if game.persist && game.mode == 1 && score > game.ghost_score && score > 0 {
        game.ghost_saved = save_ghost(daily_seed(game.daily_day), game.rec, game.rec_len, score);
        if game.rec_len <= MAX_TICKS { game.ghost_masks = game.rec; game.ghost_len = game.rec_len; }
        game.ghost_score = score;
        game.ghost_on = true;
    }
}

// Presses and OS auto-repeat become one hop each. Key releases are never needed, so every
// terminal flies the same. If a held key sends no repeats at all, hops continue at 30 Hz.
fn hop_mask(game: Game&, input: termcade::Input) -> u32 {
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    let held = termcade::down(input, termcade::Button.A) || termcade::down(input, termcade::Button.Up);
    let events = termcade::steps(input, termcade::Button.A) + termcade::steps(input, termcade::Button.Up);
    var hop = false;
    if events > 0 || termcade::pressed(input, termcade::Button.A) || termcade::pressed(input, termcade::Button.Up) {
        hop = true;
        game.quiet = 0;
    } else if held {
        game.quiet++;
        if game.quiet >= SYNTH_AFTER && (game.quiet - SYNTH_AFTER) % SYNTH_EVERY == 0 { hop = true; }
    } else { game.quiet = 0; }
    var mask: u32 = if hop { a } else { 0 };
    if termcade::down(input, termcade::Button.B) { mask |= b; }
    return mask;
}

fn step(game: Game&, input: termcade::Input) {
    game.age++;
    termcade::tween_tick(game.banner);
    termcade::tween_tick(game.piece);
    termcade::tween_tick(game.launch);
    termcade::tween_tick(game.ended);
    termcade::tween_tick(game.flash_mult);
    if game.hurt > 0 { game.hurt--; }
    for i in POPUPS { if game.popups[i].life > 0 { game.popups[i].life--; } }
    if game.phase == Phase.Crashing {
        game.crash_t++;
        // Slow motion: the debris only advances every third tick.
        if game.crash_t % 3 == 0 { termcade::fx_update(game.fx); }
        if game.crash_t >= CRASH_TICKS { game.phase = Phase.Results; termcade::tween_start(game.ended, 40); }
        return;
    }
    if !termcade::fx_update(game.fx) { return; }
    let go = termcade::pressed(input, termcade::Button.A) || termcade::pressed(input, termcade::Button.Up)
        || termcade::pressed(input, termcade::Button.Start);
    let side = termcade::pressed(input, termcade::Button.Left) || termcade::pressed(input, termcade::Button.Right);
    if game.phase == Phase.Title {
        if side { toggle_mode(game); }
        if go { start_run(game); } else { step_demo(game); }
        return;
    }
    if game.phase == Phase.Results {
        if game.ended.time > 24 && side { toggle_mode(game); }
        if game.ended.time > 24 && go { start_run(game); }
        return;
    }
    let mask = hop_mask(game, input);
    if game.rec_len < MAX_TICKS { game.rec[game.rec_len] = pack_mask(mask); game.rec_len++; }
    core_step(game.core, mask);
    if game.ghost_on && game.ghost.alive {
        let at = game.core.tick - 1;
        if at < game.ghost_len { core_step(game.ghost, mask_bits(game.ghost_masks[at])); }
        if !game.ghost.alive { game.ghost_gone = 40; }
    }
    if game.ghost_gone > 0 { game.ghost_gone--; }
    let target = if game.core.dash > 0 { 9 * U } else { 0 };
    game.lead += (target - game.lead) / 5;
    game.cam_y += (cam_target(game.core) - game.cam_y) / 16;
    react(game);
    let score = core_score(game.core);
    if game.shown < score { game.shown += max(1, (score - game.shown) / 5); }
}

fn step_demo(game: Game&) {
    if !game.demo.alive {
        game.demo_dead++;
        if game.demo_dead > 40 { game.demo_runs++; game.demo = demo_core(game.seed, game.demo_runs); game.demo_dead = 0; game.pilot = Pilot { .. }; game.demo_cam = cam_target(game.demo); }
        return;
    }
    if game.demo_cam == 0 { game.demo_cam = cam_target(game.demo); }
    core_step(game.demo, pilot(game.pilot, game.demo));
    // The attract flight never runs dry and shrugs off the odd scrape.
    game.demo.fuel = FUEL_MAX;
    if game.demo.hull < 2 { game.demo.hull = HULL_MAX; }
    game.demo_cam += (cam_target(game.demo) - game.demo_cam) / 16;
    let core = game.demo;
    let sx = px_f(core.x);
    let sy = px_f(core.y);
    if core.events.flap {
        termcade::fx_emit(game.fx, sx - 3.0, sy + 1.0, termcade::Burst { count: 4, color: 0xffb347, color2: 0xff5a3c, speed: 0.5,
            scatter: 0.4, life: 16, drag: 0.93, angle: 1.9, arc: 0.9, size: 1.0 });
    }
}

fn result(game: const Game&) -> termcade::Result {
    let live = game.phase != Phase.Title;
    return termcade::Result { score: if live { core_score(game.core) } else { 0 },
        complete: game.phase == Phase.Crashing || game.phase == Phase.Results, category: game.mode as i32 };
}
