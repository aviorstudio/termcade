namespace silt;

import .sim;
import .levels;
import .game;
import termcade;
import std;

// A bot that solves the challenges with the same inputs a person sends: it steers the cursor
// with the arrow keys, picks materials with the number keys and pours with Space. Each level has
// a short script in design units. `termcade::replay` plays its output back, so the bot also
// builds and checks the replay fixture, and the numbers it reports are what the stars are tuned against.

struct Press { mask: u32, key: u8 }

// One script step. GO moves, POUR holds Space for `a` ticks, LINE pours while sliding from
// (a, b) to (c, d) over `e` ticks, WAIT idles `a` ticks, SEL picks material `a`, SIZE sets the brush index.
const OP_GO:   i32 = 0;
const OP_POUR: i32 = 1;
const OP_LINE: i32 = 2;
const OP_WAIT: i32 = 3;
const OP_SEL:  i32 = 4;
const OP_SIZE: i32 = 5;

struct Op { kind: i32, a: i32, b: i32, c: i32, d: i32, e: i32 }

fn go(ops: Op[>..]&, x: i32, y: i32) { ops.push(Op { OP_GO, x, y, 0, 0, 0 }); }
fn pour(ops: Op[>..]&, ticks: i32) { ops.push(Op { OP_POUR, ticks, 0, 0, 0, 0 }); }
fn slide(ops: Op[>..]&, x0: i32, y0: i32, x1: i32, y1: i32, ticks: i32) { ops.push(Op { OP_LINE, x0, y0, x1, y1, ticks }); }
fn wait(ops: Op[>..]&, ticks: i32) { ops.push(Op { OP_WAIT, ticks, 0, 0, 0, 0 }); }
fn use_mat(ops: Op[>..]&, m: i32) { ops.push(Op { OP_SEL, m, 0, 0, 0, 0 }); }
fn size(ops: Op[>..]&, n: i32) { ops.push(Op { OP_SIZE, n, 0, 0, 0, 0 }); }

// Pour at one spot.
fn drop_at(ops: Op[>..]&, x: i32, y: i32, ticks: i32) { go(ops, x, y); pour(ops, ticks); }

fn solution(ops: Op[>..]&, i: i32) {
    if i == 0 {
        use_mat(ops, SAND);
        size(ops, 3);
        slide(ops, 119, 28, 133, 28, 150);
        slide(ops, 133, 28, 119, 28, 150);
        wait(ops, 400);
    } else if i == 1 {
        use_mat(ops, WATER);
        size(ops, 3);
        drop_at(ops, 80, 6, 260);
        wait(ops, 400);
    } else if i == 2 {
        use_mat(ops, FIRE);
        size(ops, 2);
        drop_at(ops, 48, 45, 30);
        wait(ops, 560);
        use_mat(ops, WATER);
        size(ops, 3);
        drop_at(ops, 124, 36, 70);
        wait(ops, 700);
    } else if i == 3 {
        use_mat(ops, SAND);
        size(ops, 4);
        slide(ops, 20, 50, 44, 50, 150);
        slide(ops, 44, 50, 20, 50, 150);
        wait(ops, 1500);
    } else if i == 4 {
        use_mat(ops, WATER);
        size(ops, 3);
        slide(ops, 56, 34, 70, 34, 70);
        slide(ops, 70, 34, 56, 34, 70);
        slide(ops, 56, 34, 70, 34, 70);
        wait(ops, 600);
    } else if i == 5 {
        use_mat(ops, ACID);
        size(ops, 2);
        drop_at(ops, 65, 66, 120);
        wait(ops, 1200);
    } else if i == 6 {
        use_mat(ops, WOOD);
        size(ops, 3);
        drop_at(ops, 69, 72, 30);
        use_mat(ops, FIRE);
        size(ops, 2);
        drop_at(ops, 69, 70, 40);
        wait(ops, 1500);
    } else if i == 7 {
        use_mat(ops, WATER);
        size(ops, 3);
        drop_at(ops, 54, 40, 400);
        wait(ops, 600);
    } else if i == 8 {
        use_mat(ops, STONE);
        size(ops, 2);
        slide(ops, 62, 25, 84, 31, 80);
        use_mat(ops, SEED);
        size(ops, 2);
        drop_at(ops, 88, 24, 20);
        wait(ops, 3000);
    } else if i == 9 {
        use_mat(ops, STONE);
        size(ops, 2);
        slide(ops, 40, 54, 40, 70, 60);
        use_mat(ops, OIL);
        size(ops, 3);
        drop_at(ops, 100, 40, 200);
        wait(ops, 200);
        use_mat(ops, FIRE);
        size(ops, 2);
        drop_at(ops, 80, 56, 20);
        wait(ops, 1200);
    } else if i == 10 {
        use_mat(ops, STONE);
        size(ops, 2);
        slide(ops, 74, 31, 108, 31, 70);
        wait(ops, 900);
    } else {
        use_mat(ops, ACID);
        size(ops, 2);
        drop_at(ops, 82, 66, 50);
        wait(ops, 1800);
    }
}

// Steering state: which op, ticks into it, and which phase of a slide.
struct Bot { pc: i32 = 0, t: i32 = 0, phase: i32 = 0 }

fn arrow(g: const Game&, tx: i32, ty: i32, tolerance: i32) -> u32, bool {
    var mask: u32 = 0;
    let tol = tolerance * g.sim.k * 256 / 16;
    let dx = tx - g.cx;
    let dy = ty - g.cy;
    if dx < -tol { mask |= termcade::bit(termcade::Button.Left); }
    if dx > tol { mask |= termcade::bit(termcade::Button.Right); }
    if dy < -tol { mask |= termcade::bit(termcade::Button.Up); }
    if dy > tol { mask |= termcade::bit(termcade::Button.Down); }
    return mask, mask == 0;
}

fn aim_x(g: const Game&, ux: i32) -> i32 { return mx(g.map, ux) * 256 + 128; }
fn aim_y(g: const Game&, uy: i32) -> i32 { return my(g.map, uy) * 256 + 128; }

fn palette_slot(g: const Game&, m: i32) -> i32 {
    for i in palette_len(g) { if palette_mat(g, i) == m { return i; } }
    return 0;
}

fn bot_press(g: const Game&, ops: const Op[:], bot: Bot&) -> Press {
    var press = Press { 0, 0 };
    if bot.pc >= ops.len { return press; }
    let op = ops[bot.pc];
    var done = false;
    if op.kind == OP_GO {
        let mask, there = arrow(g, aim_x(g, op.a), aim_y(g, op.b), 1);
        press.mask = mask;
        done = there;
    } else if op.kind == OP_POUR {
        press.mask = termcade::bit(termcade::Button.A);
        bot.t++;
        done = bot.t >= op.a;
    } else if op.kind == OP_LINE {
        if bot.phase == 0 {
            let mask, there = arrow(g, aim_x(g, op.a), aim_y(g, op.b), 1);
            press.mask = mask;
            if there { bot.phase = 1; bot.t = 0; }
        } else {
            bot.t++;
            let f = min(bot.t, op.e);
            let tx = aim_x(g, op.a) + (aim_x(g, op.c) - aim_x(g, op.a)) * f / op.e;
            let ty = aim_y(g, op.b) + (aim_y(g, op.d) - aim_y(g, op.b)) * f / op.e;
            let mask, there = arrow(g, tx, ty, 0);
            press.mask = mask | termcade::bit(termcade::Button.A);
            done = bot.t >= op.e + 4;
        }
    } else if op.kind == OP_WAIT {
        bot.t++;
        done = bot.t >= op.a;
    } else if op.kind == OP_SEL {
        let slot = palette_slot(g, op.a);
        if g.sel == slot { done = true; } else { press.key = '1' + slot as u8; }
    } else {
        if g.brush == op.a { done = true; } else { press.key = if g.brush < op.a { '+' } else { '-' }; }
    }
    if done { bot.pc++; bot.t = 0; bot.phase = 0; }
    return press;
}

struct Report { outcome: i32, ticks: i32, used: i32, stars: i32, secs: i32, progress: i32 }

// Play a level's script from a fresh game and report how it ended. `replay` collects the inputs.
fn play(g: Game&, i: i32, extra: i32, limit: i32, replay: u8[>..]&) -> Report {
    start_level(g, i);
    var ops: Op[>..] = [];
    solution(ops, i);
    var bot = Bot { .. };
    var previous:  u32 = 0;
    var run_mask:  u32 = 0;
    var run_count: i32 = 0;
    var tail = 0;
    var finished = 0;
    for _ in 60 * 60 * 6 {
        if limit > 0 && g.ticks >= limit { break; }
        if bot.pc >= ops.len { finished++; if finished > 600 { break; } }
        let press = bot_press(g, ops, bot);
        var text = termcade::Input { .. };
        if press.key != 0 { termcade::type_char(text, press.key); }
        let input = termcade::tick_input(press.mask, previous, text);
        previous = press.mask;
        if press.key != 0 {
            if run_count > 0 { termcade::format_run(run_count, run_mask, "", replay); run_count = 0; }
            termcade::format_run(1, press.mask, [press.key][..], replay);
        } else if run_count > 0 && press.mask == run_mask { run_count++; }
        else {
            if run_count > 0 { termcade::format_run(run_count, run_mask, "", replay); }
            run_mask = press.mask;
            run_count = 1;
        }
        step(g, input);
        if g.outcome != Outcome.Playing { tail++; if tail > extra { break; } }
    }
    if run_count > 0 { termcade::format_run(run_count, run_mask, "", replay); }
    return Report { (if g.outcome == Outcome.Won { 1 } else if g.outcome == Outcome.Lost { 2 } else { 0 }), g.ticks, g.used * 100 / max(1, g.total), g.won_stars, g.won_secs, g.progress };
}
