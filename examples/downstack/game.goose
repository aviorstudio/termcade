namespace downstack;

import .rules;
import termcade;
import loon;
import math;
import std;

// Logical resolution 70x44: at 1x every pixel is half a terminal row, so the game needs a
// 70x24 terminal (the well is 20x40 pixels, each block 2x2). At 2x the same layout gets
// 4x4 pixel bevelled blocks.
const WIDTH = 70;
const HEIGHT = 44;
const BX = 25;
const BY = 2;
const BLOCK = 2;
const LEFT = 2;
const RIGHT = 47;

// Our own palette, one hue per piece (I J L O S T Z).
let palette: u32[7] = [0xff6f91, 0xffb347, 0x4ee1a0, 0x7aa2ff, 0xc084fc, 0x3dd6e8, 0xf5e663];

// Sound cues the game reports each step (see `termcade::cue`). `arg` is noted where used.
const CUE_MOVE = 1;
const CUE_ROTATE = 2;
const CUE_HOLD = 3;
const CUE_LOCK = 4;
// arg: rows the piece fell.
const CUE_DROP = 5;
// arg: lines cleared, 1 to 3.
const CUE_CLEAR = 6;
const CUE_TETRIS = 7;
// arg: the combo count, 1 and up.
const CUE_COMBO = 8;
const CUE_LEVEL = 9;
const CUE_OVER = 10;
const CUE_WIN = 11;
const CUE_GO = 12;
const CUE_PERFECT = 13;

struct Game {
    core:       Core,
    fx:         termcade::Fx,
    shown:      i64 = 0,
    banner:     termcade::Tween,
    kind:       i32 = 0,
    level:      termcade::Tween,
    level_wait: i32 = 0,
    note:       termcade::Tween,
    combo:      i32  = 0,
    b2b:        bool = false,
    perfect:    bool = false,
    trail:      termcade::Tween,
    drop:       Events = Events { .. },
    ended:      termcade::Tween,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Downstack",
        controls: "←→ Move · ↓ Soft · Space Drop · ↑ Rotate · Z/X Rotate back · C Hold",
        width:    WIDTH, height: HEIGHT, id: "downstack", timed: 2, fit: termcade::Fit.Board, max_zoom: 2,
        // The board and everything exact stay HalfBlock; line-clear sparks are Braille dots on top.
        layer_count: 2, layers: [termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. }, termcade::LayerSpec { .. }, termcade::LayerSpec { .. }] };
}

fn create(seed: u64, owner: u64) -> Game {
    return Game { core: core_new(seed), fx: termcade::fx_create(seed, owner), banner: termcade::Tween { .. },
        level: termcade::Tween { .. }, note: termcade::Tween { .. }, trail: termcade::Tween { .. }, ended: termcade::Tween { .. } };
}

fn reset(game: Game&, seed: u64, owner: u64) {
    game.core = core_new(seed);
    termcade::fx_reset(game.fx, seed, owner);
    clear_effects(game);
}

fn clear_effects(game: Game&) {
    game.shown = 0;
    game.banner = termcade::Tween { .. };
    game.level = termcade::Tween { .. };
    game.level_wait = 0;
    game.note = termcade::Tween { .. };
    game.trail = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.kind = 0;
}

fn px(game: const Game&, col: i32) -> i32 { return BX + col * BLOCK; }
fn py(row: i32) -> i32 { return BY + (row - HIDDEN) * BLOCK; }

fn color_of(piece: i32) -> u32 { return palette[piece]; }

fn react(game: Game&) {
    let e = game.core.events;
    let core = game.core;
    let fx = game.fx;
    if e.started { clear_effects(game); termcade::fx_flash(game.fx, 0x7ce8ff, 60, 14); }
    if core.phase == Phase.Falling && core.ticks == 1 { game.kind = 5; termcade::tween_start(game.banner, 50); termcade::cue(CUE_GO); }
    if e.rotated { termcade::cue(CUE_ROTATE); } else if e.moved { termcade::cue(CUE_MOVE); }
    if e.held { termcade::cue(CUE_HOLD); }
    if e.hard_drop { termcade::cue(CUE_DROP, e.drop_distance); }
    else if e.locked { termcade::cue(CUE_LOCK); }
    if e.cleared == 4 { termcade::cue(CUE_TETRIS); } else if e.cleared > 0 { termcade::cue(CUE_CLEAR, e.cleared); }
    if e.combo > 0 { termcade::cue(CUE_COMBO, e.combo); }
    if e.perfect { termcade::cue(CUE_PERFECT); }
    if e.level_up { termcade::cue(CUE_LEVEL); }
    if e.ended { termcade::cue(if core.phase == Phase.Won { CUE_WIN } else { CUE_OVER }); }
    if e.locked {
        let color = color_of(e.piece);
        for i: i32 in 4 {
            let cx, cy = cell_at(e.piece, e.rotation, i);
            let x = px(game, e.x + cx);
            let y = py(e.y + cy);
            termcade::fx_emit_rect(game.fx, x, y + BLOCK, BLOCK, 0.0,
                termcade::Burst { count: if e.hard_drop { 3 } else { 1 }, color: color, speed: 0.5, life: 22, gravity: 0.03,
                    angle: -1.5708, arc: 2.6, size: 1.0 });
        }
    }
    if e.hard_drop {
        game.drop = e;
        termcade::tween_start(game.trail, 14);
        if e.drop_distance > 0 { termcade::fx_shake(game.fx, min(2.0, 0.6 + e.drop_distance / 12.0), 7); }
    }
    if e.cleared > 0 {
        let n = e.cleared;
        termcade::fx_freeze(game.fx, if n == 4 { 5 } else { 2 });
        game.kind = n;
        termcade::tween_start(game.banner, if n == 4 { 100 } else { 64 });
        for row: i32 in ROWS {
            if (e.clear_mask & (1 << row)) == 0 { continue; }
            for col: i32 in COLS {
                let v = board_at(core, col, row);
                if v == 0 { continue; }
                termcade::fx_emit_rect(game.fx, px(game, col), py(row), BLOCK, BLOCK,
                    termcade::Burst { count: 1 + n, color: color_of(v - 1), speed: 0.7 + 0.35 * n, life: 44, gravity: 0.05,
                        drag: 0.96, size: 1.0 });
            }
        }
        if n >= 3 { termcade::fx_shake(game.fx, 1.0 + (n - 3) * 1.5, 14 + n * 4); }
        if n == 4 {
            termcade::fx_flash(game.fx, 0xffffff, 120, 18);
            for k: i32 in 7 {
                termcade::fx_emit_rect(game.fx, BX, 0.0, 20.0, 3.0,
                    termcade::Burst { count: 36, color: color_of(k), color2: 0xffffff, speed: 1.2, life: 80, gravity: 0.045,
                        angle: 1.5708, arc: 2.4, size: 1.0 });
            }
        }
        if e.combo > 0 || e.back_to_back || e.perfect {
            game.combo = e.combo;
            game.b2b = e.back_to_back;
            game.perfect = e.perfect;
            termcade::tween_start(game.note, 80);
        }
    }
    if e.level_up {
        // Let a line-clear banner finish before announcing the level.
        game.level_wait = if e.cleared > 0 { 72 } else { 1 };
    }
    if game.level_wait > 0 {
        game.level_wait--;
        if game.level_wait == 0 {
            termcade::tween_start(game.level, 84);
            termcade::fx_flash(game.fx, 0xffe28a, 70, 20);
            for k: i32 in 5 {
                termcade::fx_emit_rect(game.fx, BX - 14, py(HIDDEN + 10), 48.0, 2.0,
                    termcade::Burst { count: 14, color: color_of(k), speed: 0.8, life: 50, gravity: -0.01, size: 1.0 });
            }
        }
    }
    if e.ended {
        termcade::tween_start(game.ended, 60);
        termcade::fx_shake(game.fx, 2.0, 24);
        termcade::fx_flash(game.fx, if core.phase == Phase.Won { 0xffe28a } else { 0xff4d6d }, 110, 22);
        for k: i32 in 7 {
            termcade::fx_emit_rect(game.fx, BX, BY, 20.0, 40.0,
                termcade::Burst { count: 24, color: color_of(k), speed: if core.phase == Phase.Won { 1.0 } else { 0.6 },
                    life: 70, gravity: if core.phase == Phase.Won { 0.03 } else { 0.06 }, size: 1.0 });
        }
    }
}

fn step(game: Game&, input: termcade::Input) {
    if !termcade::fx_update(game.fx) { return; }
    termcade::tween_tick(game.banner);
    termcade::tween_tick(game.level);
    termcade::tween_tick(game.note);
    termcade::tween_tick(game.trail);
    termcade::tween_tick(game.ended);
    core_step(game.core, input);
    react(game);
    let target = game.core.score;
    if game.shown < target { game.shown += max(1, (target - game.shown) / 6); }
    if game.shown > target { game.shown = target; }
}

// Marathon ranks by points. Sprint ranks by elapsed ticks (lower is better) and only a cleared
// Sprint counts.
fn result(game: const Game&) -> termcade::Result {
    let core = game.core;
    let category = if core.phase == Phase.Menu { core.choice } else { mode_index(core.mode) };
    let over = core.phase == Phase.Over || core.phase == Phase.Won;
    if category == 1 {
        return termcade::Result { score: if core.phase == Phase.Menu { 0 } else { core.ticks }, complete: over,
            category: 1, ranked: core.phase == Phase.Won };
    }
    return termcade::Result { score: if core.phase == Phase.Menu { 0 } else { core.score }, complete: over, category: 0 };
}

// ---- drawing ----

// A bevelled block at logical x, y (top-left). At 1x it is two pixels tall with a lit top row;
// from 2x up it gets a light top and left edge, a dark bottom and right edge and a glint.
fn cube(c: termcade::Canvas&, x: i32, y: i32, base: loon::Pixel) {
    let s = c.scale;
    let size = BLOCK * s;
    let left = (x + c.dx) * s;
    let top = (y + c.dy) * s;
    let light = termcade::lighten(base, 120);
    let dark = termcade::darken(base, 100);
    if s == 1 {
        termcade::fill_device(c, left, top, 2, 1, light);
        termcade::fill_device(c, left, top + 1, 1, 1, base);
        termcade::fill_device(c, left + 1, top + 1, 1, 1, dark);
        return;
    }
    let t = max(1, size / 6);
    termcade::fill_device(c, left, top, size, size, base);
    termcade::fill_device(c, left, top, size, t, light);
    termcade::fill_device(c, left, top + t, t, size - t, termcade::lighten(base, 55));
    termcade::fill_device(c, left + size - t, top + t, t, size - t, dark);
    termcade::fill_device(c, left + t, top + size - t, size - 2 * t, t, dark);
    termcade::fill_device(c, left + t, top + t, t, t, termcade::lighten(base, 170));
}

fn ghost_block(c: termcade::Canvas&, x: i32, y: i32, color: u32) {
    if c.scale == 1 {
        termcade::fill_rect(c, x, y, BLOCK, BLOCK, termcade::rgba(color, 70));
        return;
    }
    termcade::fill_rect(c, x, y, BLOCK, BLOCK, termcade::rgba(color, 38));
    termcade::outline(c, x, y, BLOCK, BLOCK, termcade::rgba(color, 150));
}

// Cosmetic noise only. The mixing is unsigned so the multiplications wrap on purpose
// (signed overflow aborts under `goose run --debug`).
fn hash(a: i64) -> i64 {
    var h = (a as u64) * 2654435761 + 40503;
    h = (h ^ (h >> 13)) * 1274126177;
    return ((h ^ (h >> 16)) & 0x7fffffff) as i64;
}

fn backdrop(c: termcade::Canvas&, tick: i64, ms: i64) {
    termcade::gradient(c, 0, 0, WIDTH, HEIGHT, termcade::rgb(0x161a45), termcade::rgb(0x07091a));
    for i: i32 in 44 {
        let h = hash(i);
        let twinkle = ((ms / 300 + h) % 5) as i32;
        let level = if twinkle == 0 { 120 } else { 56 };
        termcade::plot(c, (h % WIDTH) as i32, ((h / 97) % HEIGHT) as i32, termcade::rgba(0xaab4ff, level as u8));
    }
}

// Decorative pieces drifting down behind the menu.
fn drifting(c: termcade::Canvas&, tick: i64) {
    for i: i32 in 12 {
        let h = hash(i + 7);
        let piece = (h % 7) as i32;
        let speed = 3 + (h / 7) % 4;
        let x = ((h / 31) % (WIDTH - 8)) as i32;
        let y = (((tick * speed) / 20 + h / 5) % (HEIGHT + 14)) as i32 - 8;
        let rot = ((tick / 90 + h) % 4) as i32;
        for k: i32 in 4 {
            let cx, cy = cell_at(piece, rot, k);
            cube(c, x + cx * BLOCK, y + cy * BLOCK, termcade::mix(termcade::rgb(color_of(piece)), termcade::rgb(0x0b0e28), 190));
        }
    }
}

fn well(c: termcade::Canvas&, game: const Game&) {
    termcade::fill_rect(c, BX - 1, BY - 1, 22, 42, termcade::rgb(0x4a5399));
    termcade::fill_rect(c, BX, BY, 20, 40, termcade::rgb(0x0a0d20));
    for row: i32 in VISIBLE {
        for col: i32 in COLS {
            if (row + col) % 2 == 0 { termcade::fill_rect(c, BX + col * BLOCK, BY + row * BLOCK, BLOCK, BLOCK, termcade::rgb(0x0e122b)); }
        }
    }
}

fn locked_cells(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    for row: i32 in HIDDEN..ROWS {
        for col: i32 in COLS {
            let v = board_at(core, col, row);
            if v == 0 { continue; }
            var color = termcade::rgb(color_of(v - 1));
            let f = core.flash[(row * COLS + col) as i64] as i32;
            if f > 0 { color = termcade::lighten(color, f * 200 / FLASH_TICKS); }
            if core.phase == Phase.Over { color = termcade::mix(color, termcade::rgb(0x3b3f5c), 150); }
            if core.phase == Phase.Clearing && (core.clear_mask & (1 << row)) != 0 {
                clearing_block(c, game, row, col, color);
                continue;
            }
            cube(c, px(game, col), py(row), color);
        }
    }
}

// Rows being cleared flash white, then wipe away from the center.
fn clearing_block(c: termcade::Canvas&, game: const Game&, row: i32, col: i32, color: loon::Pixel) {
    let core = game.core;
    let age = CLEAR_TICKS - core.clear_timer;
    if age < 16 {
        let on = (age / 2) % 2 == 0;
        cube(c, px(game, col), py(row), if on { termcade::lighten(color, 230) } else { termcade::lighten(color, 90) });
        return;
    }
    let reach = (age - 16) * 11 / (CLEAR_TICKS - 16);
    if abs(col * 2 + 1 - 10) >= reach { cube(c, px(game, col), py(row), termcade::lighten(color, 160)); }
}

fn active_piece(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    if core.phase != Phase.Falling { return; }
    let drop = drop_distance(core);
    let color = color_of(core.piece);
    for i: i32 in 4 {
        let cx, cy = cell_at(core.piece, core.rotation, i);
        let row = core.y + cy;
        let col = core.x + cx;
        if drop > 0 && row + drop >= HIDDEN { ghost_block(c, px(game, col), py(row + drop), color); }
    }
    // The piece darkens as its lock timer runs out, so lock-down is visible before it happens.
    let fade = if grounded(core) { core.lock_timer * 110 / LOCK_DELAY } else { 0 };
    for i: i32 in 4 {
        let cx, cy = cell_at(core.piece, core.rotation, i);
        let row = core.y + cy;
        if row < HIDDEN { continue; }
        cube(c, px(game, core.x + cx), py(row), termcade::darken(termcade::rgb(color), fade));
    }
}

// Streaks left behind a hard drop.
fn trail(c: termcade::Canvas&, game: const Game&) {
    if !termcade::tween_active(game.trail) || game.drop.drop_distance < 2 { return; }
    let e = game.drop;
    let fade = 1.0 - termcade::tween_t(game.trail);
    for i: i32 in 4 {
        let cx, cy = cell_at(e.piece, e.rotation, i);
        let col = e.x + cx;
        let top = e.drop_from + cy;
        let height = e.drop_distance;
        for band: i32 in 4 {
            let alpha = ((band + 1) * 18) * fade;
            termcade::fill_rect(c, px(game, col), py(top) + band * height * BLOCK / 4, BLOCK, height * BLOCK / 4 + 1,
                termcade::rgba(color_of(e.piece), alpha as! u8));
        }
    }
}

fn mini(c: termcade::Canvas&, piece: i32, center_x: i32, center_y: i32, dim: bool) {
    var left:   i32 = 9;
    var right:  i32 = 0;
    var top:    i32 = 9;
    var bottom: i32 = 0;
    for i: i32 in 4 {
        let cx, cy = cell_at(piece, 0, i);
        left = min(left, cx); right = max(right, cx);
        top = min(top, cy); bottom = max(bottom, cy);
    }
    let x0 = center_x - (right - left + 1) * BLOCK / 2;
    let y0 = center_y - (bottom - top + 1) * BLOCK / 2;
    for i: i32 in 4 {
        let cx, cy = cell_at(piece, 0, i);
        let color = termcade::rgb(color_of(piece));
        cube(c, x0 + (cx - left) * BLOCK, y0 + (cy - top) * BLOCK, if dim { termcade::mix(color, termcade::rgb(0x161a3d), 190) } else { color });
    }
}

fn panel_box(c: termcade::Canvas&, x: i32, y: i32, w: i32, h: i32) {
    termcade::fill_rect(c, x - 1, y - 1, w + 2, h + 2, termcade::rgb(0x2b3163));
    termcade::fill_rect(c, x, y, w, h, termcade::rgb(0x0a0d20));
}

fn two(n: i32) -> u8[>..] { return str(if n < 10 { "0" } else { "" }, n); }

fn clock(ticks: i32) -> u8[>..] {
    let seconds = ticks / 60;
    return str(two(seconds / 60), ":", two(seconds % 60));
}

fn label_style(hex: u32) -> loon::Style { return termcade::label_color(hex); }

fn number(c: termcade::Canvas&, x: i32, y: i32, value: i64, color: u32) {
    let text = str(value);
    if text.len <= 6 { termcade::text_px_shadow(c, x, y, text, termcade::rgb(color), termcade::rgb(0x05060f)); }
    else { termcade::label(c, x, y, text, termcade::label_color(color, true)); }
}

fn hud(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let dim: u32 = 0x8a93c8;
    termcade::label(c, LEFT, 1, "HOLD", label_style(dim));
    panel_box(c, LEFT, 4, 20, 9);
    if core.hold >= 0 { mini(c, core.hold, LEFT + 10, 8, !core.can_hold); }
    termcade::label(c, LEFT, 15, "SCORE", label_style(dim));
    number(c, LEFT, 18, game.shown, 0xf4f6ff);
    termcade::label(c, LEFT, 26, "LEVEL", label_style(dim));
    number(c, LEFT, 29, core.level, 0xffd166);
    termcade::label(c, LEFT, 36, if core.mode == Mode.Sprint { "LINES / 40" } else { "LINES" }, label_style(dim));
    let lines = if core.mode == Mode.Sprint { str(core.lines, "/", SPRINT_LINES) } else { str(core.lines) };
    termcade::text_px_shadow(c, LEFT, 39, lines, termcade::rgb(0x7ce8ff), termcade::rgb(0x05060f));

    termcade::label(c, RIGHT, 1, "NEXT", label_style(dim));
    panel_box(c, RIGHT, 4, 20, 27);
    for i: i32 in 5 { mini(c, core.queue[i], RIGHT + 10, 8 + i * 5, false); }
    termcade::label(c, RIGHT, 33, "TIME", label_style(dim));
    termcade::text_px_shadow(c, RIGHT, 36, clock(core.ticks), termcade::rgb(0xf4f6ff), termcade::rgb(0x05060f));
    termcade::label(c, RIGHT + 20, 38, str(".", two((core.ticks % 60) * 100 / 60)), label_style(dim));
    termcade::label(c, RIGHT, 42, if core.mode == Mode.Sprint { "SPRINT" } else { "MARATHON" }, termcade::label_color(0xc084fc, true));
}

fn banners(c: termcade::Canvas&, game: const Game&) {
    if termcade::tween_active(game.banner) && game.kind > 0 {
        let t = termcade::tween_t(game.banner);
        let names = ["", "SINGLE", "DOUBLE", "TRIPLE", "QUAD", "GO"];
        let name = names[game.kind];
        let size: i32 = if game.kind == 4 { 2 } else { 1 };
        let rise = (termcade::ease_out_back(min(1.0, t * 4.0)) * 6.0) as! i32;
        let alpha = if t > 0.7 { 1.0 - (t - 0.7) / 0.3 } else { 1.0 };
        let base = if game.kind == 4 { color_of(((c.ms / 90) % 7) as i32) } else { 0xffffff };
        let y = BY + (if game.kind == 4 { 6 } else { 9 }) - rise;
        let shadow = termcade::rgba(0x05060f, (alpha * 200.0) as! u8);
        termcade::text_px(c, 35 - termcade::text_width_px(name, size) / 2 + size, y + size, name, shadow, size);
        termcade::text_px(c, 35 - termcade::text_width_px(name, size) / 2, y, name, termcade::rgba(base, (alpha * 255.0) as! u8), size);
    }
    if termcade::tween_active(game.note) {
        let alpha = if termcade::tween_t(game.note) > 0.7 { 1.0 - (termcade::tween_t(game.note) - 0.7) / 0.3 } else { 1.0 };
        var line: i32 = 0;
        for i: i32 in 3 {
            let on = if i == 0 { game.combo > 0 } else if i == 1 { game.b2b } else { game.perfect };
            if !on { continue; }
            let text = match i { 0 => str("COMBO x", game.combo), 1 => str("BACK TO BACK"), _ => str("PERFECT CLEAR") };
            let width = termcade::text_width_px(text);
            termcade::text_px(c, 35 - width / 2 + 1, BY + 19 + line * 7 + 1, text, termcade::rgba(0x05060f, (alpha * 200.0) as! u8));
            termcade::text_px(c, 35 - width / 2, BY + 19 + line * 7, text, termcade::rgba(if i == 0 { 0x7ce8ff } else { 0xffd166 }, (alpha * 255.0) as! u8));
            line++;
        }
    }
    if termcade::tween_active(game.level) {
        let t = termcade::tween_t(game.level);
        let name = str("LEVEL ", game.core.level);
        let width = termcade::text_width_px(name, 2);
        let x = if t < 0.2 { -width + (35 + width / 2) * termcade::ease_out_cubic(t / 0.2) as! i32 }
            else if t > 0.8 { 35 - width / 2 + ((WIDTH - 35 + width / 2) * termcade::ease_in_quad((t - 0.8) / 0.2)) as! i32 }
            else { 35 - width / 2 };
        let x = if t < 0.2 { (-width + (35.0 + width / 2.0) * termcade::ease_out_cubic(t / 0.2)) as! i32 } else { x };
        termcade::fill_rect(c, 0, BY + 22, WIDTH, 12, termcade::rgba(0x05060f, 150));
        termcade::text_px_shadow(c, x, BY + 25, name, termcade::rgb(0xffd166), termcade::rgb(0x7a4a00), 2);
    }
}

fn menu(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let tick = game.fx.tick;
    drifting(c, tick);
    termcade::fill_rect(c, 0, 11, WIDTH, 25, termcade::rgba(0x05060f, 150));
    let title = "DOWNSTACK";
    var x = 35 - termcade::text_width_px(title) / 2;
    for i in title.len {
        let hue = (i as i32 + (c.ms / 140) as i32) % 7;
        termcade::text_px_shadow(c, x + i as i32 * 4, 13, title[i..i + 1], termcade::rgb(color_of(hue)), termcade::rgb(0x05060f));
    }
    let names = ["MARATHON", "SPRINT 40"];
    for i: i32 in 2 {
        let on = core.choice == i;
        let text = str(if on { "› " } else { "  " }, names[i], if on { " ‹" } else { "  " });
        termcade::label_centered(c, 35, 20 + i * 5, text, termcade::label_color(if on { 0xffd166 } else { 0x6f78a8 }, on));
        let best: u8[>..] = if c.bests[i] == 0 { str("best --") } else if i == 1 { str("best ", termcade::clock_text(c.bests[i])) } else { str("best ", c.bests[i]) };
        termcade::label_centered(c, 35, 22 + i * 5, best, termcade::label_color(if on { 0xc9d0f2 } else { 0x4d5580 }));
    }
    termcade::label_centered(c, 35, 33, "↑ ↓ choose · Enter play", termcade::label_color(0x8a93c8));
}

fn countdown(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let n = (core.countdown + 39) / 40;
    let phase = ((core.countdown + 39) % 40) as f64 / 40.0;
    let pop = termcade::ease_out_cubic(1.0 - phase);
    let alpha = min(1.0, phase * 3.0 + 0.25);
    let text = str(n);
    let size: i32 = 3;
    let width = termcade::text_width_px(text, size);
    let y = BY + 14 + ((1.0 - pop) * 4.0) as! i32;
    termcade::text_px(c, 35 - width / 2 + 1, y + 1, text, termcade::rgba(0x05060f, 200), size);
    termcade::text_px(c, 35 - width / 2, y, text, termcade::rgba(color_of(n), (alpha * 255.0) as! u8), size);
    termcade::text_px_centered(c, 35, BY + 6, "READY", termcade::rgb(0x8a93c8), 1);
}

fn final_screen(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let t = termcade::tween_t(game.ended);
    let won = core.phase == Phase.Won;
    termcade::fill_rect(c, BX, BY, 20, 40, termcade::rgba(0x05060f, (170.0 * min(1.0, t * 2.0)) as! u8));
    if t < 0.3 { return; }
    let accent: u32 = if won { 0xffd166 } else { 0xff6f91 };
    if won {
        termcade::text_px_centered(c, 35, BY + 5, "CLEAR!", termcade::rgb(accent), 1);
        termcade::label_centered(c, 35, BY + 14, str("Time ", termcade::clock_text(core.ticks)), termcade::label_color(0xffd166, true));
        if c.bests[1] == core.ticks { termcade::label_centered(c, 35, BY + 17, "NEW BEST", termcade::label_color(0x7ce8ff, true)); }
    } else {
        termcade::text_px_centered(c, 35, BY + 5, "GAME", termcade::rgb(accent), 1);
        termcade::text_px_centered(c, 35, BY + 11, "OVER", termcade::rgb(accent), 1);
    }
    var y: i32 = 22;
    let seconds = max(1, core.ticks / 60);
    for i: i32 in 7 {
        let row = match i {
            0 => str("Score ", core.score),
            1 => str("Lines ", core.lines),
            2 => str("Level ", core.level),
            3 => str("Pieces ", core.pieces),
            4 => str("Best combo ", core.best_combo),
            5 => str("Quads ", core.quads),
            _ => str("PPS ", core.pieces * 10 / seconds / 10, ".", (core.pieces * 10 / seconds) % 10),
        };
        termcade::label_centered(c, 35, y, row, termcade::label_color(0xdde3f5));
        y += 2;
    }
    termcade::label_centered(c, 35, y + 1, "Enter retry", termcade::label_color(0xffd166, true));
    termcade::label_centered(c, 35, y + 3, "X modes", termcade::label_color(0x8a93c8));
}

fn draw(game: const Game&, c: termcade::Canvas&) {
    let core = game.core;
    backdrop(c, game.fx.tick, c.ms);
    if core.phase == Phase.Menu {
        menu(c, game);
        termcade::fx_draw_flash(game.fx, c);
        return;
    }
    let dx, dy = termcade::shake_offset(game.fx);
    c.dx = dx;
    c.dy = dy;
    well(c, game);
    locked_cells(c, game);
    trail(c, game);
    active_piece(c, game);
    var sparks = termcade::layer(c, 1);
    termcade::fx_draw_particles(game.fx, sparks, 1.0, 1.0, 0.0, if termcade::fine(sparks) { 0.5 } else { 1.0 });
    c.dx = 0;
    c.dy = 0;
    hud(c, game);
    if core.phase == Phase.Countdown { countdown(c, game); }
    banners(c, game);
    if core.phase == Phase.Over || core.phase == Phase.Won { final_screen(c, game); }
    termcade::fx_draw_flash(game.fx, c);
}

// ---- Library preview ----

// A stateless looping attract: an I piece drops into a well, clears four rows with a
// flash and a burst of sparks under a QUAD banner, the stack above settles, and it repeats.
fn preview(c: termcade::Canvas&, ms: i64) {
    let t:    i32 = (ms % 7000) as i32;
    let cols: i32 = 10;
    let rows: i32 = c.height / BLOCK;
    let x0 = (c.width - cols * BLOCK) / 2;
    let landed:      i32 = 3200;
    let clear_start: i32 = 3500;
    let wipe_start:  i32 = 4150;
    let stack_rows:  i32 = 4;
    termcade::fill_rect(c, x0 - 1, -1, cols * BLOCK + 2, rows * BLOCK + 2, termcade::rgb(0x4a5399));
    termcade::fill_rect(c, x0, 0, cols * BLOCK, rows * BLOCK, termcade::rgb(0x0a0d20));
    // Settling of the rows above the cleared four, in rows.
    let settle = if t < wipe_start + 200 { 0 } else { min(stack_rows, (t - wipe_start - 200) * stack_rows / 400) };
    for row: i32 in 0..stack_rows + 3 {
        for col: i32 in 0..cols - 1 {
            let present = row < stack_rows || (col < 4 && row < stack_rows + 2) || (col == 5 && row == stack_rows);
            if !present { continue; }
            var color = termcade::rgb(color_of((hash(row * 17 + col * 5 + 3) % 7) as i32));
            var y = rows - 1 - row;
            if row < stack_rows {
                if t >= clear_start && t < wipe_start {
                    color = termcade::lighten(color, if ((t - clear_start) / 90) % 2 == 0 { 230 } else { 90 });
                } else if t >= wipe_start {
                    if abs(col * 2 - 8) < (t - wipe_start) * 10 / 200 { continue; }
                    color = termcade::lighten(color, 150);
                }
            } else { y += settle; }
            cube(c, x0 + col * BLOCK, y * BLOCK, color);
        }
    }
    // The falling I piece, stepping down one row at a time.
    if t < wipe_start {
        let fall = min(rows - 4, t * (rows - 4) / landed);
        for i: i32 in 0..4 {
            let lit = t >= clear_start;
            cube(c, x0 + (cols - 1) * BLOCK, (fall + i) * BLOCK,
                if lit { termcade::lighten(termcade::rgb(color_of(0)), 230) } else { termcade::rgb(color_of(0)) });
        }
    }
    if t >= clear_start && t < 5600 {
        var sparks = termcade::layer(c, 1);
        let age = (t - clear_start) / 40.0;
        for k: i32 in 0..40 {
            let h = hash(k + 99);
            let angle = (h % 628) / 100.0;
            let speed = 0.4 + (h / 7 % 100) / 100.0;
            let x = x0 + cols * BLOCK / 2 + cos(angle) * speed * age;
            let y = rows * BLOCK - 4 + sin(angle) * speed * age * 0.6 + 0.03 * age * age;
            let alpha = max(0.0, 1.0 - age / 30.0) * 255.0;
            termcade::spark(sparks, x, y, termcade::fade(sparks, termcade::rgba(color_of((h % 7) as i32), alpha as! u8)));
        }
        let rise = min(1.0, (t - clear_start) / 200.0);
        termcade::text_px_centered(c, c.width / 2, 6 + ((1.0 - rise) * 6.0) as! i32, "QUAD",
            termcade::rgb(color_of(((ms / 90) % 7) as i32)), 1);
    }
}
