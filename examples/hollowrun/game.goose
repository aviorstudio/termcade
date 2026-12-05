namespace hollowrun;

import .world;
import .sim;
import .bot;
import .ghost;
import termcade;
import loon;
import math;
import std;

// Hollowrun: a cave flyer. Hold A (Space or Z) or Up to thrust, tap B (X) to dash through
// hazards. The smallest view is 80x44: an 8 pixel HUD above a 36 pixel cave, which fits an
// 80x24 terminal at 1x. Bigger terminals show the cave at up to 1.7x with smooth edges and
// reveal more of the way ahead; the cave itself never changes with the terminal.

const WIDTH:        i32 = 80;
const HEIGHT:       i32 = 44;
const TOP:          i64 = 8;
const SHIP_SX:      i64 = 22;
const CRASH_TICKS:  i64 = 80;
const LATCH_FIRST:  i64 = 26;
const LATCH_REPEAT: i64 = 9;
const POPUPS:       i64 = 6;

enum Phase { Title, Flying, Crashing, Results }

struct Popup { life: i64 = 0, x: i64 = 0, y: i64 = 0, kind: i64 = 0, value: i64 = 0 }

struct Game {
    seed:         u64,
    core:         Core,
    demo:         Core,
    pilot:        Pilot = Pilot { .. },
    demo_runs:    i64   = 0,
    demo_dead:    i64   = 0,
    ghost:        Core,
    ghost_masks:  u8[36000] = [0; 36000],
    ghost_len:    i64       = 0,
    ghost_score:  i64       = 0,
    ghost_on:     bool      = false,
    ghost_gone:   i64       = 0,
    rec:          u8[36000] = [0; 36000],
    rec_len:      i64       = 0,
    persist:      bool      = false,
    record:       i64       = 0,
    start_record: i64       = 0,
    phase:        Phase     = Phase.Title,
    fx:           termcade::Fx,
    owner:        u64  = 1,
    latch:        i64  = 0,
    lead:         i64  = 0,
    crash_t:      i64  = 0,
    shown:        i64  = 0,
    new_best:     bool = false,
    banner:       termcade::Tween,
    banner_kind:  i64 = 0,
    launch:       termcade::Tween,
    ended:        termcade::Tween,
    flash_mult:   termcade::Tween,
    low_fuel:     i64      = 0,
    popups:       Popup[6] = [Popup { .. }; 6],
    popup_at:     i64      = 0,
    ghost_saved:  bool     = false,
    age:          i64      = 0,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Hollowrun",
        controls: "Hold Space/Z/↑ thrust · X dash through hazards · Enter retry",
        width: WIDTH, height: HEIGHT, id: "hollowrun", .. };
}

fn demo_core(seed: u64, runs: i64) -> Core {
    let starts = [0, 290, 590, 880, 1180];
    return core_new(seed, starts[runs % 5]);
}

fn create(seed: u64, owner: u64) -> Game {
    return Game { seed: seed, core: core_new(seed), demo: demo_core(seed, 0), ghost: core_new(seed),
        fx: termcade::fx_create(seed, owner), banner: termcade::Tween { .. }, launch: termcade::Tween { .. },
        ended: termcade::Tween { .. }, flash_mult: termcade::Tween { .. }, owner: owner, .. };
}

// The playable entry point: also loads the stored ghost and best score.
fn create_live(seed: u64, owner: u64) -> Game {
    var game = create(seed, owner);
    game.persist = true;
    game.record = termcade::high_score("hollowrun").value;
    load_stored(game);
    return game;
}

fn load_stored(game: Game&) {
    var score: i64 = 0;
    game.ghost_len = load_ghost(game.seed, game.ghost_masks, score);
    game.ghost_on = game.ghost_len > 0;
    game.ghost_score = if game.ghost_on { score } else { 0 };
}

fn reset(game: Game&, seed: u64, owner: u64) {
    game.seed = seed;
    game.owner = owner;
    game.core = core_new(seed);
    game.demo = demo_core(seed, 0);
    game.demo_runs = 0;
    game.demo_dead = 0;
    game.pilot = Pilot { .. };
    game.phase = Phase.Title;
    game.rec_len = 0;
    game.latch = 0;
    game.lead = 0;
    game.crash_t = 0;
    game.shown = 0;
    game.new_best = false;
    game.banner = termcade::Tween { .. };
    game.launch = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.popups = [Popup { .. }; 6];
    game.age = 0;
    termcade::fx_reset(game.fx, seed, owner);
    if game.persist { load_stored(game); }
}

fn start_run(game: Game&) {
    game.core = core_new(game.seed);
    game.ghost = core_new(game.seed);
    game.ghost_gone = 0;
    game.rec_len = 0;
    game.latch = 0;
    game.lead = 0;
    game.crash_t = 0;
    game.shown = 0;
    game.new_best = false;
    game.ghost_saved = false;
    game.start_record = game.record;
    game.phase = Phase.Flying;
    game.banner_kind = 0;
    termcade::tween_start(game.banner, 55);
    termcade::tween_start(game.launch, 50);
    game.ended = termcade::Tween { .. };
    game.popups = [Popup { .. }; 6];
    termcade::fx_flash(game.fx, 0x7ff5e0, 70, 14);
}

fn world_to_screen(game: const Game&, core: const Core&, x: i64) -> f64 { return (x - cam_x(game, core)) as f64 / U; }

// Camera: the ship sits at a fixed screen x that leads forward during a dash.
fn cam_x(game: const Game&, core: const Core&) -> i64 { return core.x - SHIP_SX * U - game.lead; }

fn popup(game: Game&, kind: i64, value: i64, x: i64, y: i64) {
    game.popups[game.popup_at] = Popup { 46, x, y - (game.popup_at % 3) * 6, kind, value };
    game.popup_at = (game.popup_at + 1) % POPUPS;
}

fn px_f(v: i64) -> f64 { return v as f64 / U; }

fn react(game: Game&) {
    let core = game.core;
    let e = core.events;
    let sy = TOP + px_f(core.y);
    let spd = px_f(core_speed(core));
    let sx = SHIP_SX + px_f(game.lead);
    if core.alive {
        // Exhaust: flame while thrusting, faint spores otherwise.
        if core.thr > 40 {
            termcade::fx_emit(game.fx, sx - 3.0, sy, termcade::Burst { count: 2, color: 0xffb347, color2: 0xff5a3c, speed: spd + 0.25,
                scatter: 0.3, life: 15, drag: 1.0, angle: 3.14159, arc: 0.5, size: 1.0 });
        } else if core.tick % 3 == 0 {
            termcade::fx_emit(game.fx, sx - 3.0, sy, termcade::Burst { count: 1, color: 0x7ff5e0, color2: 0x2a6a80, speed: spd,
                scatter: 0.2, life: 20, drag: 1.0, angle: 3.14159, arc: 0.4, size: 1.0 });
        }
        if core.dash > 0 {
            termcade::fx_emit_rect(game.fx, sx - 4.0, sy - 1.0, 3.0, 2.0, termcade::Burst { count: 3, color: 0xffffff, color2: 0x7ff5e0,
                speed: spd + 0.4, scatter: 0.3, life: 18, drag: 1.0, angle: 3.14159, arc: 0.3, size: 1.0 });
        }
    }
    if e.grazing != 0 {
        let side = e.grazing as f64;
        let hot = if e.grazing == 2 { 0 } else { e.grazing };
        let rise = if hot == 0 { -0.8 } else { 0.7 * (hot as f64) };
        termcade::fx_emit(game.fx, sx + 1.0, sy + side * 1.1 * (if hot == 0 { 0.0 } else { 1.0 }),
            termcade::Burst { count: 2, color: 0xfff2b0, color2: 0xff9b45, speed: 0.9, scatter: 0.5, life: 14, gravity: 0.03,
                drag: 0.97, angle: 3.14159 + rise, arc: 0.7, size: 1.0 });
    }
    if e.graze != 0 {
        popup(game, 1, 6 * mult_of(core), SHIP_SX + 4, TOP + core.y / U - 4);
        if e.mult_up { termcade::tween_start(game.flash_mult, 30); termcade::fx_flash(game.fx, 0xffd166, 40, 8); }
    }
    if e.chain_lost { popup(game, 3, 0, SHIP_SX - 6, TOP + core.y / U - 6); }
    if e.gems > 0 || e.cell {
        let ix = world_to_screen(game, core, e.item_x);
        let iy = TOP + px_f(e.item_y);
        termcade::fx_emit(game.fx, ix, iy, termcade::Burst { count: if e.cell { 18 } else { 10 }, color: if e.cell { 0x4ee1a0 } else { 0xffd166 },
            color2: 0xffffff, speed: 0.9, life: 26, gravity: 0.02, drag: 0.95, size: 1.0 });
        popup(game, if e.cell { 4 } else { 2 }, if e.cell { 0 } else { 15 * mult_of(core) }, SHIP_SX + 2, TOP + core.y / U + 4);
    }
    if e.dash {
        termcade::fx_flash(game.fx, 0x7ff5e0, 50, 10);
        termcade::fx_shake(game.fx, 0.8, 6);
    }
    if e.phased { popup(game, 5, 30 * mult_of(core), SHIP_SX + 6, TOP + core.y / U - 6); termcade::fx_flash(game.fx, 0xffffff, 60, 8); }
    if e.biome >= 0 && e.biome > 0 {
        game.banner_kind = biome_kind(e.biome) + 1;
        termcade::tween_start(game.banner, 120);
        termcade::fx_flash(game.fx, 0xffffff, 50, 14);
    }
    if core.alive && core.fuel < FUEL_MAX / 5 { game.low_fuel++; } else { game.low_fuel = 0; }
    if e.crashed { explode(game); }
}

fn explode(game: Game&) {
    let core = game.core;
    let sx = SHIP_SX + px_f(game.lead);
    let sy = TOP + px_f(core.y);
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
    if game.new_best {
        game.record = score;
        if game.persist {
            game.ghost_saved = save_ghost(game.seed, game.rec, game.rec_len, score);
            if game.rec_len <= MAX_TICKS { game.ghost_masks = game.rec; game.ghost_len = game.rec_len; }
            game.ghost_score = score;
            game.ghost_on = true;
        }
    }
}

fn thrust_mask(game: Game&, input: termcade::Input) -> u32 {
    let a = termcade::bit(termcade::Button.A);
    let b = termcade::bit(termcade::Button.B);
    var mask: u32 = 0;
    var held = termcade::down(input, termcade::Button.A) || termcade::down(input, termcade::Button.Up);
    if input.inferred {
        // Terminals without key releases only report a press and OS repeats. Treat thrust as held
        // while those keep arriving, and carry it across the pause before the first repeat.
        let events = termcade::steps(input, termcade::Button.A) + termcade::steps(input, termcade::Button.Up);
        if events > 0 {
            let first = termcade::pressed(input, termcade::Button.A) || termcade::pressed(input, termcade::Button.Up) || game.latch == 0;
            game.latch = max(game.latch, if first { LATCH_FIRST } else { LATCH_REPEAT });
            if !first { game.latch = max(game.latch, LATCH_REPEAT); }
        }
        if game.latch > 0 { held = true; game.latch--; }
    }
    if held { mask |= a; }
    if termcade::down(input, termcade::Button.B) { mask |= b; }
    return mask;
}

fn step(game: Game&, input: termcade::Input) {
    game.age++;
    termcade::tween_tick(game.banner);
    termcade::tween_tick(game.launch);
    termcade::tween_tick(game.ended);
    termcade::tween_tick(game.flash_mult);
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
    if game.phase == Phase.Title {
        if go { start_run(game); } else { step_demo(game); }
        return;
    }
    if game.phase == Phase.Results {
        if game.ended.time > 24 && go { start_run(game); }
        return;
    }
    let mask = thrust_mask(game, input);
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
    react(game);
    let score = core_score(game.core);
    if game.shown < score { game.shown += max(1, (score - game.shown) / 5); }
}

fn step_demo(game: Game&) {
    if !game.demo.alive {
        game.demo_dead++;
        if game.demo_dead > 60 { game.demo_runs++; game.demo = demo_core(game.seed, game.demo_runs); game.demo_dead = 0; game.pilot = Pilot { .. }; }
        return;
    }
    core_step(game.demo, pilot(game.pilot, game.demo));
    let core = game.demo;
    let sy = TOP + px_f(core.y);
    let spd = px_f(core_speed(core));
    if core.thr > 40 {
        termcade::fx_emit(game.fx, SHIP_SX - 3.0, sy, termcade::Burst { count: 2, color: 0xffb347, color2: 0xff5a3c, speed: spd + 0.25,
            scatter: 0.3, life: 15, drag: 1.0, angle: 3.14159, arc: 0.5, size: 1.0 });
    }
    if core.events.crashed {
        termcade::fx_emit(game.fx, SHIP_SX, sy, termcade::Burst { count: 40, color: 0xffd166, color2: 0xff5a3c, speed: 1.4, life: 50, gravity: 0.02, drag: 0.96, size: 1.0 });
    }
}

fn result(game: const Game&) -> termcade::Result {
    let live = game.phase != Phase.Title;
    return termcade::Result { score: if live { core_score(game.core) } else { 0 },
        complete: game.phase == Phase.Crashing || game.phase == Phase.Results, category: 0 };
}
