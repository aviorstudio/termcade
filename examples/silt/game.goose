namespace silt;

import .sim;
import .levels;
import termcade;
import loon;
import emden;
import os;
import std;
import math;

// Silt: a falling-sand sandbox with puzzle goals.
//   Challenges: twelve hand-built puzzles with material budgets, scored 1 to 3 stars.
//   Sandbox:    free play with every material.
// The grid is the playfield's own device pixels, so it follows the terminal and the Pixel detail
// setting. `draw` hands the real size to `adopt`, which rebuilds the scene at that resolution.

enum Screen { Title, Levels, Challenge, Sandbox }
enum Outcome { Playing, Won, Lost }

const HUD_ROWS: i32 = 4;
// The grid used before the first draw (and in headless tests): 80x34 cells in Octant.
const DEFAULT_W: i32 = 320;
const DEFAULT_H: i32 = 136;

const PAL_N: i32 = 15;
let PAL: i32[15] = [SAND, WATER, OIL, FIRE, STONE, WOOD, SEED, ACID, LAVA, ICE, PLANT, GLASS, SPOUT, DRAIN, AIR];
const EMIT_N: i32 = 6;
let EMITS: i32[6] = [WATER, SAND, OIL, LAVA, ACID, FIRE];
const BRUSH_N: i32 = 6;
let BRUSHES: i32[6] = [1, 2, 3, 4, 6, 9];

// Toast ids: short messages the HUD shows for a moment.
const T_NONE:    i32 = 0;
const T_EMPTY:   i32 = 1;
const T_RESIZED: i32 = 2;
const T_LOCKED:  i32 = 3;
const T_CLEARED: i32 = 4;
const T_PAUSED:  i32 = 5;

// Why an attempt ended.
const L_BUD:   i32 = 1;
const L_STUCK: i32 = 2;
const L_LOST:  i32 = 3;

// Sound cues reported by the simulation step (see `termcade::cue`); they never change play.
// arg: the material poured (a SAND, WATER, ... id), at most once every few steps while pouring.
const CUE_POUR = 1;
// arg: the material now selected.
const CUE_SELECT = 2;
// Reactions, aggregated per few steps; arg: how many happened in the step, capped at 20.
const CUE_STEAM = 3;
const CUE_QUENCH = 4;
const CUE_DISSOLVE = 5;
const CUE_IGNITE = 6;
// arg: stars earned, 1 to 3.
const CUE_CLEAR = 7;
const CUE_FAIL = 8;
const CUE_NAV = 9;
const CUE_CONFIRM = 10;
const CUE_LOCKED = 11;
const CUE_EMPTY = 12;

struct Game {
    fx:      termcade::Fx,
    screen:  Screen  = Screen.Title,
    outcome: Outcome = Outcome.Playing,
    menu:    i32     = 0,
    pick:    i32     = 0,
    level:   i32     = 0,
    stars:   i32[12] = [0; 12],
    lvl:     Level,
    // Play state.
    sel:    i32  = 0,
    brush:  i32  = 2,
    emit:   i32  = 0,
    cx:     i32  = 0,
    cy:     i32  = 0,
    drive:  i32  = 0,
    paused: bool = false,
    frame:  i32  = 0,
    // Budgets in cells, by material.
    left:  i32[20] = [0; 20],
    used:  i32     = 0,
    total: i32     = 0,
    // Goals.
    base:     i32[3] = [0; 3],
    buds:     i32    = 0,
    ok_ticks: i32    = 0,
    ticks:    i32    = 0,
    progress: i32    = 0,
    idle:     i32    = 0,
    why:      i32    = 0,
    // Results.
    won_stars: i32  = 0,
    won_secs:  i32  = 0,
    won_mat:   i32  = 0,
    new_best:  bool = false,
    win_flag:  bool = false,
    ended:     termcade::Tween,
    toast:     i32  = 0,
    toast_t:   i32  = 0,
    persist:   bool = true,
    map:       Map  = Map { 16, 0, 0 },
    // The grid last asked for, so a change of terminal or Pixel detail rebuilds the scene.
    want_w: i32 = DEFAULT_W,
    want_h: i32 = DEFAULT_H,
    sim:    Sim,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Silt", controls: "Arrows/WASD move · Space pour · 1-9 [ ] material · +/- brush · R retry · M menu",
        width: 80, height: 44, id: "silt",
        // The world prefers Octant (one cell per pixel, steps down to Sextant, Quadrant or HalfBlock);
        // the HUD stays exact HalfBlock on top.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.Octant, h: -HUD_ROWS, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, y: -HUD_ROWS, z: 1, .. },
            termcade::LayerSpec { .. }, termcade::LayerSpec { .. }], layer_count: 2 };
}

fn create(seed: u64, owner: u64) -> Game {
    var g = Game { fx: termcade::fx_create(seed, owner), lvl: level(0), sim: sim_new(), .. };
    sim_resize(g.sim, DEFAULT_W, DEFAULT_H);
    load_progress(g);
    enter_title(g);
    return g;
}

fn reset(g: Game&, seed: u64, owner: u64) {
    termcade::fx_reset(g.fx, seed, owner);
    g.win_flag = false;
    g.paused = false;
    g.toast = 0;
    g.toast_t = 0;
    load_progress(g);
    adopt(g, g.want_w, g.want_h);
    enter_title(g);
}

fn result(g: const Game&) -> termcade::Result {
    return termcade::Result { score: total_stars(g), complete: g.win_flag, .. };
}

// ---- progress ----

fn total_stars(g: const Game&) -> i64 {
    var n: i64 = 0;
    for i in LEVELS { n += g.stars[i]; }
    return n;
}

fn cleared(g: const Game&) -> i32 {
    var n: i32 = 0;
    for i in LEVELS { if g.stars[i] > 0 { n++; } }
    return n;
}

// A level is open once the one before it is cleared.
fn unlocked(g: const Game&, i: i32) -> bool { return i == 0 || g.stars[i - 1] > 0 || g.stars[i] > 0; }

fn progress_path() -> u8[>..] {
    let home = termcade::data_home();
    return if home.len == 0 { [] } else { str(home, "/termcade/silt-progress") };
}

fn load_progress(g: Game&) {
    for i in LEVELS { g.stars[i] = 0; }
    if !g.persist { return; }
    let path = progress_path();
    var text: u8[>..] = [];
    if path.len == 0 || !read_file(path, text) { return; }
    for i in min(LEVELS as i64, text.len) {
        let d = text[i];
        if d >= '0' && d <= '3' { g.stars[i] = (d - '0'); }
    }
}

fn save_progress(g: Game&) {
    if !g.persist { return; }
    let path = progress_path();
    if path.len == 0 { return; }
    var text: u8[>..] = [];
    for i in LEVELS { text.push('0' + g.stars[i] as u8); }
    text.push('\n');
    let directory = str(termcade::data_home(), "/termcade");
    if termcade::ensure_directory(directory) { write_file_atomic(path, text); }
}

// ---- scenes ----

// The attract scene behind the menus and in the Library: two spouts feed stone steps into a pond
// with a drain, a campfire burns on the right and lava meets ice on the left.
fn build_scene(s: Sim&, m: Map) {
    sim_resize(s, s.w, s.h);
    frame(s, m);
    box(s, m, STONE, 3, 58, 30, 19);
    box(s, m, ICE, 33, 62, 10, 15);
    box(s, m, LAVA, 12, 52, 21, 6);
    box(s, m, STONE, 24, 24, 34, 4);
    spout(s, m, 30, 12, 8, 3, SAND);
    box(s, m, STONE, 64, 36, 30, 4);
    spout(s, m, 76, 22, 6, 3, WATER);
    box(s, m, STONE, 88, 50, 22, 4);
    box(s, m, DRAIN, 60, 74, 26, 3);
    box(s, m, STONE, 52, 66, 8, 11);
    box(s, m, STONE, 86, 66, 8, 11);
    box(s, m, STONE, 120, 56, 37, 21);
    box(s, m, WOOD, 128, 46, 20, 10);
    box(s, m, PLANT, 122, 52, 4, 4);
    box(s, m, PLANT, 150, 48, 4, 8);
    box(s, m, BUD, 100, 44, 5, 6);
    ignite(s, m, 128, 52, 4, 4);
}

fn enter_title(g: Game&) {
    g.screen = Screen.Title;
    g.outcome = Outcome.Playing;
    g.win_flag = false;
    g.paused = false;
    scene(g);
}

fn scene(g: Game&) {
    g.map = map_for(g.sim.w, g.sim.h);
    set_scale(g.sim, g.map.k);
    build_scene(g.sim, g.map);
    g.cx = g.sim.w / 2 * 256;
    g.cy = g.sim.h / 2 * 256;
}

fn palette_len(g: const Game&) -> i32 { return if g.screen == Screen.Challenge { g.lvl.n } else { PAL_N }; }

fn palette_mat(g: const Game&, index: i32) -> i32 {
    if g.screen == Screen.Challenge { return g.lvl.mats[clamp(index, 0, MAX_MATS - 1)]; }
    return PAL[clamp(index, 0, PAL_N - 1)];
}

fn current(g: const Game&) -> i32 { return palette_mat(g, g.sel); }

fn start_level(g: Game&, i: i32) {
    g.level = clamp(i, 0, LEVELS - 1);
    g.screen = Screen.Challenge;
    g.outcome = Outcome.Playing;
    g.lvl = level(g.level);
    g.win_flag = false;
    g.paused = false;
    g.sel = 0;
    g.ticks = 0;
    g.ok_ticks = 0;
    g.idle = 0;
    g.progress = 0;
    g.why = 0;
    g.used = 0;
    g.total = 0;
    g.toast = 0;
    for m in MATERIALS { g.left[m] = 0; }
    g.map = map_for(g.sim.w, g.sim.h);
    set_scale(g.sim, g.map.k);
    sim_resize(g.sim, g.sim.w, g.sim.h);
    g.sim.rng = 2463534242 ^ ((g.level as u32 + 1) * 2654435761);
    g.sim.tick = 0;
    build(g.sim, g.map, g.level);
    for i in g.lvl.n {
        let cells = cells_for(g.map, g.lvl.units[i]);
        g.left[g.lvl.mats[i]] = cells;
        g.total += cells;
    }
    for c in g.lvl.nc { g.base[c] = start_count(g, g.lvl.conds[c]); }
    g.buds = 0;
    let all = rect_of(g, cond(BUD, 0, 0, DESIGN_W, DESIGN_H, 0, 0));
    g.buds = count_in(g.sim, all.x, all.y, all.x + all.width, all.y + all.height, BUD);
    g.cx = g.sim.w / 2 * 256;
    g.cy = g.sim.h / 3 * 256;
    termcade::tween_start(g.ended, 1);
}

fn start_sandbox(g: Game&) {
    g.screen = Screen.Sandbox;
    g.outcome = Outcome.Playing;
    g.win_flag = false;
    g.paused = false;
    g.sel = 0;
    g.map = map_for(g.sim.w, g.sim.h);
    set_scale(g.sim, g.map.k);
    sim_resize(g.sim, g.sim.w, g.sim.h);
    fill_cells(g.sim, 0, g.sim.h - 3, g.sim.w, g.sim.h, STONE);
    g.cx = g.sim.w / 2 * 256;
    g.cy = g.sim.h / 3 * 256;
}

// Cells of a condition's rectangle on the current grid.
fn rect_of(g: const Game&, c: Cond) -> loon::Rect {
    let m = g.map;
    return loon::Rect { mx(m, c.x), my(m, c.y), max(1, mx(m, c.x + c.w) - mx(m, c.x)), max(1, my(m, c.y + c.h) - my(m, c.y)) };
}

fn start_count(g: Game&, c: Cond) -> i32 {
    let r = rect_of(g, c);
    let m = if c.mat == BLOOM { BUD } else { c.mat };
    return count_in(g.sim, r.x, r.y, r.x + r.width, r.y + r.height, m);
}

// The grid the terminal gave us changed: rebuild the scene at the new resolution.
fn adopt(g: Game&, w: i32, h: i32) {
    g.want_w = w;
    g.want_h = h;
    if g.sim.w == clamp(w, 8, MAX_W) && g.sim.h == clamp(h, 8, MAX_H) { return; }
    let screen = g.screen;
    if screen == Screen.Sandbox {
        resample(g.sim, w, h);
        g.map = map_for(g.sim.w, g.sim.h);
        set_scale(g.sim, g.map.k);
    } else {
        sim_resize(g.sim, w, h);
        if screen == Screen.Challenge {
            let keep = g.level;
            start_level(g, keep);
            g.toast = T_RESIZED;
            g.toast_t = 150;
        } else {
            scene(g);
        }
    }
    g.cx = clamp(g.cx, 0, g.sim.w * 256 - 1);
    g.cy = clamp(g.cy, 0, g.sim.h * 256 - 1);
}

// Nearest-neighbour copy of the world into a new grid size, for the sandbox.
fn resample(s: Sim&, nw: i32, nh: i32) {
    var old: u32[>..] = [];
    for i in s.cells.len { old.push(s.cells[i]); }
    let ow = s.w;
    let oh = s.h;
    sim_resize(s, nw, nh);
    for y in s.h {
        for x in s.w {
            s.cells[(y * s.w + x) as i64] = old[((y * oh / s.h) * ow + x * ow / s.w) as i64];
        }
    }
}

// ---- play ----

fn radius_cells(g: const Game&) -> i32 { return max(1, BRUSHES[g.brush] * g.sim.k / 16); }

fn pour(g: Game&) {
    let m = current(g);
    var limit: i32 = 1000000;
    if g.screen == Screen.Challenge {
        limit = g.left[m];
        if limit <= 0 {
            if g.toast != T_EMPTY || g.toast_t < 30 { g.toast = T_EMPTY; g.toast_t = 90; termcade::cue(CUE_EMPTY); }
            return;
        }
    }
    let n = brush(g.sim, g.cx / 256, g.cy / 256, radius_cells(g), m, EMITS[g.emit], limit);
    if g.screen == Screen.Challenge && m != AIR {
        g.left[m] -= n;
        g.used += n;
    }
    if n > 0 && g.frame % 7 == 0 { termcade::cue(CUE_POUR, m); }
}

// Sounds for what the simulation did this step: one cue per reaction kind, at most every 12th step.
fn reaction_cues(g: Game&) {
    if g.frame % 12 != 0 { return; }
    for kind: i32 in 4 {
        let n = g.sim.react[kind];
        if n > 0 { termcade::cue(CUE_STEAM + kind, min(n, 20)); }
    }
}

fn select(g: Game&, index: i32) {
    let n = palette_len(g);
    g.sel = ((index % n) + n) % n;
}

fn total_left(g: const Game&) -> i32 {
    var n: i32 = 0;
    for i in g.lvl.n { n += g.left[g.lvl.mats[i]]; }
    return n;
}

fn move_cursor(g: Game&, input: termcade::Input) {
    var dx: i32 = 0;
    var dy: i32 = 0;
    if termcade::down(input, termcade::Button.Left) { dx -= 1; }
    if termcade::down(input, termcade::Button.Right) { dx += 1; }
    if termcade::down(input, termcade::Button.Up) { dy -= 1; }
    if termcade::down(input, termcade::Button.Down) { dy += 1; }
    if dx == 0 && dy == 0 { g.drive = 0; return; }
    g.drive = min(g.drive + 1, 40);
    // Units per tick, accelerating while a key stays down, then scaled to the grid.
    let speed = (150 + g.drive * 7) * g.sim.k / 16;
    g.cx = clamp(g.cx + dx * speed, 0, g.sim.w * 256 - 1);
    g.cy = clamp(g.cy + dy * speed, 0, g.sim.h * 256 - 1);
}

// `handle_keys`, and a tick cue when the material or brush changed.
fn keys(g: Game&, input: termcade::Input) {
    let sel = g.sel;
    let brush = g.brush;
    handle_keys(g, input);
    if g.sel != sel || g.brush != brush { termcade::cue(CUE_SELECT, current(g)); }
}

fn handle_keys(g: Game&, input: termcade::Input) {
    for i in input.typed_count {
        let ch = input.typed[i];
        if ch >= '1' && ch <= '9' { if (ch - '1') < palette_len(g) { g.sel = (ch - '1') as i32; } }
        else if ch == '0' && palette_len(g) >= 10 { g.sel = 9; }
        else if ch == ']' || ch == '.' { select(g, g.sel + 1); }
        else if ch == '[' || ch == ',' { select(g, g.sel - 1); }
        else if ch == '+' || ch == '=' { g.brush = min(BRUSH_N - 1, g.brush + 1); }
        else if ch == '-' || ch == '_' { g.brush = max(0, g.brush - 1); }
        else if ch == 'm' || ch == 'M' || ch == 8 {
            if g.screen == Screen.Challenge { g.screen = Screen.Levels; g.win_flag = false; scene(g); }
            else { enter_title(g); }
            return;
        }
        else if ch == 'r' || ch == 'R' { if g.screen == Screen.Challenge { start_level(g, g.level); return; } }
        else if (ch == 'c' || ch == 'C') && g.screen == Screen.Sandbox {
            sim_resize(g.sim, g.sim.w, g.sim.h);
            fill_cells(g.sim, 0, g.sim.h - 3, g.sim.w, g.sim.h, STONE);
        }
        else if (ch == 'p' || ch == 'P') && g.screen == Screen.Sandbox { g.paused = !g.paused; g.toast = T_PAUSED; g.toast_t = 60; }
        else if (ch == 'e' || ch == 'E') && g.screen == Screen.Sandbox { g.emit = (g.emit + 1) % EMIT_N; }
        else if ch == 'x' || ch == 'X' { select(g, g.sel + 1); }
    }
    if tapped(input, termcade::Button.B) { select(g, g.sel + 1); }
}

// Evaluate the goal conditions on the live grid. Returns true when all hold.
fn evaluate(g: Game&) -> bool {
    var all = true;
    var worst: i32 = 100;
    var lost = false;
    for i in g.lvl.nc {
        let c = g.lvl.conds[i];
        let r = rect_of(g, c);
        let n = count_in(g.sim, r.x, r.y, r.x + r.width, r.y + r.height, c.mat);
        var target: i32 = 0;
        var ok = false;
        var pct: i32 = 100;
        if c.op == COUNT_MIN_AREA {
            target = max(1, r.width * r.height * c.pct / 100);
            ok = n >= target;
            pct = n * 100 / target;
        } else if c.op == COUNT_MIN_START {
            target = (g.base[i] * c.pct + 99) / 100;
            ok = g.base[i] > 0 && n >= target;
            pct = if target == 0 { 0 } else { n * 100 / target };
            if g.base[i] > 0 && n < target && (c.mat == WOOD || c.mat == PLANT || c.mat == BUD) { lost = true; }
        } else {
            target = g.base[i] * c.pct / 100;
            ok = n <= target;
            pct = if n <= target { 100 } else { max(0, 100 - (n - target) * 100 / max(1, g.base[i] - target)) };
        }
        if !ok { all = false; }
        worst = min(worst, clamp(pct, 0, 100));
    }
    g.progress = worst;
    if g.lvl.protect {
        let r = rect_of(g, cond(BUD, 0, 0, DESIGN_W, DESIGN_H, 0, 0));
        if count_in(g.sim, r.x, r.y, r.x + r.width, r.y + r.height, BUD) < g.buds { g.why = L_BUD; return false; }
    }
    if lost && g.why == 0 { g.why = L_LOST; }
    return all;
}

fn secs(g: const Game&) -> i32 { return g.ticks / 60; }

fn win(g: Game&) {
    g.outcome = Outcome.Won;
    let budget = max(1, g.total);
    g.won_mat = g.used * 100 / budget;
    g.won_secs = secs(g);
    var stars: i32 = 1;
    if g.won_mat <= g.lvl.par_mat { stars++; }
    if g.won_secs <= g.lvl.par_time { stars++; }
    g.won_stars = stars;
    g.new_best = stars > g.stars[g.level];
    if g.new_best { g.stars[g.level] = stars; save_progress(g); }
    g.win_flag = true;
    g.toast = T_CLEARED;
    g.toast_t = 120;
    termcade::tween_start(g.ended, 90);
    termcade::cue(CUE_CLEAR, stars);
    termcade::fx_flash(g.fx, 0xfff2b0, 120, 22);
    let w = g.sim.w as f64;
    termcade::fx_emit_rect(g.fx, 0.0, 0.0, w, 2.0, termcade::Burst { count: 90, color: 0xffd166, color2: 0x7ce8ff,
        speed: 0.5, scatter: 0.6, life: 70, gravity: 0.02, size: 0.6, angle: 1.5708, arc: 1.4 });
}

fn lose(g: Game&, why: i32) {
    g.outcome = Outcome.Lost;
    g.why = why;
    termcade::tween_start(g.ended, 60);
    termcade::cue(CUE_FAIL);
    termcade::fx_flash(g.fx, 0xff5c7a, 90, 16);
}

fn play_step(g: Game&, input: termcade::Input) {
    g.win_flag = false;
    let challenge = g.screen == Screen.Challenge;
    if challenge && g.outcome != Outcome.Playing {
        sim_step(g.sim);
        if tapped(input, termcade::Button.Start) && g.ended.time > 25 {
            if g.outcome == Outcome.Won && g.level + 1 < LEVELS { start_level(g, g.level + 1); }
            else if g.outcome == Outcome.Won { g.screen = Screen.Levels; scene(g); }
            else { start_level(g, g.level); }
            return;
        }
        keys(g, input);
        return;
    }
    keys(g, input);
    if g.screen != Screen.Challenge && g.screen != Screen.Sandbox { return; }
    move_cursor(g, input);
    if termcade::down(input, termcade::Button.A) || termcade::down(input, termcade::Button.Start) { pour(g); }
    if !g.paused { sim_step(g.sim); reaction_cues(g); }
    if !challenge { return; }
    g.ticks++;
    if g.ticks % 4 != 0 { return; }
    let done = evaluate(g);
    if g.why == L_BUD { lose(g, L_BUD); return; }
    if g.why == L_LOST { lose(g, L_LOST); return; }
    if done { g.ok_ticks += 4; } else { g.ok_ticks = 0; }
    if g.ok_ticks >= g.lvl.hold { win(g); return; }
    // Out of material with nothing left to change: give the attempt up after a few seconds.
    if total_left(g) <= 0 && g.sim.awake < 3 { g.idle += 4; } else { g.idle = 0; }
    if g.idle >= 300 { lose(g, L_STUCK); }
}

// A press this tick, counting repeated presses on terminals that never report key releases.
fn tapped(input: termcade::Input, button: termcade::Button) -> bool {
    return termcade::pressed(input, button) || termcade::steps(input, button) > 0;
}

fn menu_step(g: Game&, input: termcade::Input) {
    sim_step(g.sim);
    if g.screen == Screen.Title {
        if tapped(input, termcade::Button.Up) || tapped(input, termcade::Button.Down) { g.menu = 1 - g.menu; termcade::cue(CUE_NAV); }
        if tapped(input, termcade::Button.Start) || tapped(input, termcade::Button.A) {
            termcade::cue(CUE_CONFIRM);
            if g.menu == 0 {
                g.screen = Screen.Levels;
                g.pick = min(cleared(g), LEVELS - 1);
            } else { start_sandbox(g); }
        }
        return;
    }
    // Level select: a 4 wide grid.
    var p = g.pick;
    if tapped(input, termcade::Button.Left) { p--; }
    if tapped(input, termcade::Button.Right) { p++; }
    if tapped(input, termcade::Button.Up) { p -= 4; }
    if tapped(input, termcade::Button.Down) { p += 4; }
    if p >= 0 && p < LEVELS && p != g.pick { g.pick = p; termcade::cue(CUE_NAV); }
    for i in input.typed_count {
        if input.typed[i] == 'm' || input.typed[i] == 'M' || input.typed[i] == 8 { enter_title(g); return; }
    }
    if tapped(input, termcade::Button.Start) || tapped(input, termcade::Button.A) {
        if unlocked(g, g.pick) { start_level(g, g.pick); termcade::cue(CUE_CONFIRM); }
        else { g.toast = T_LOCKED; g.toast_t = 90; termcade::cue(CUE_LOCKED); }
    }
}

fn step(g: Game&, input: termcade::Input) {
    termcade::fx_update(g.fx);
    termcade::tween_tick(g.ended);
    g.frame++;
    if g.toast_t > 0 { g.toast_t--; if g.toast_t == 0 { g.toast = T_NONE; } }
    if g.screen == Screen.Title || g.screen == Screen.Levels { g.win_flag = false; menu_step(g, input); return; }
    play_step(g, input);
}
