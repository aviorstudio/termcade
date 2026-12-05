namespace hollowrun;

import .world;
import .sim;
import .scene;
import .bot;
import .game;
import termcade;
import loon;
import math;
import std;

fn white_shadow() -> loon::Pixel { return termcade::rgb(0x05060f); }

// The ship points right. `tilt` leans the nose with vertical speed.
fn ship_art(c: termcade::Canvas&, v: const View&, sx: i64, sy: i64, vy: i64, thr: i64, tick: i64, hull: u32, alpha: i64) {
    let tilt = clamp(vy / 3, -520, 520);
    let a = clamp(alpha, 0, 255) as u8;
    if thr > 20 {
        let flick = (tick % 3) * 300;
        let length = U / 2 + thr * 3 * U / 256 + flick;
        frect(c, v, sx - 5 * U / 2 - length, sy - U / 3, sx - 5 * U / 2, sy + U / 3, termcade::rgba(0xff5a3c, (a as i64 * 7 / 10) as u8));
        frect(c, v, sx - 5 * U / 2 - length * 6 / 10, sy - U / 5, sx - 5 * U / 2, sy + U / 5, termcade::rgba(0xfff2b0, a));
    }
    frect(c, v, sx - 5 * U / 2, sy - 3 * U / 2 - tilt / 8, sx - 3 * U / 2, sy + 3 * U / 2 - tilt / 8, termcade::rgba(0x5c6aa0, a));
    frect(c, v, sx - 5 * U / 2, sy - U, sx + 3 * U / 2, sy + U, termcade::rgba(hull, a));
    frect(c, v, sx - 5 * U / 2, sy + U / 4, sx + 3 * U / 2, sy + U, termcade::rgba(0x8fa4e8, a));
    frect(c, v, sx + 3 * U / 2, sy - U / 2 + tilt, sx + 3 * U, sy + U / 2 + tilt, termcade::rgba(hull, a));
    frect(c, v, sx - U / 4, sy - 3 * U / 4, sx + 3 * U / 2, sy - U / 8, termcade::rgba(0x2fe0c8, a));
}

fn ship_with_ghost(c: termcade::Canvas&, v: const View&, game: const Game&, core: const Core&, cam: i64) {
    let sx = core.x - cam;
    let sy = ys(v, core.y);
    glow(c, v, sx, sy, 15 * U, 0xbfeaff, 16);
    if core.dash > 0 {
        for k in 1..4 {
            ship_art(c, v, sx - k * 3 * U, sy, 0, 100, core.tick, 0x7ff5e0, 90 - k * 22);
        }
    }
    ship_art(c, v, sx, sy, core.vy, core.thr, core.tick, 0xffffff, 255);
}

fn ghost_ship(c: termcade::Canvas&, v: const View&, game: const Game&, cam: i64) {
    if !game.ghost_on || game.phase == Phase.Title { return; }
    let g = game.ghost;
    if !g.alive {
        if game.ghost_gone > 0 {
            let sx = g.x - cam;
            let sy = ys(v, g.y);
            glow(c, v, sx, sy, (40 - game.ghost_gone + 4) * U / 4, 0x7ff5e0, 20);
        }
        return;
    }
    let sx = g.x - cam;
    if sx < -6 * U || sx > vw(v) + 6 * U { return; }
    ship_art(c, v, sx, ys(v, g.y), g.vy, g.thr, g.tick, 0x7ff5e0, 105);
}

fn dust(c: termcade::Canvas&, v: const View&, cam: i64, tick: i64, kind: i64) {
    for i in 22 {
        let h = hash(7, 60, i);
        let speed = 130 + (h % 80);
        let wx = (cam * speed / 100 + h * 37) % (vw(v) + 8 * U);
        let x = vw(v) - wx;
        var y = (h / 7 % (PH * 10)) * U / 10;
        if kind == 4 { y = (PH * U - (tick * (6 + h % 9) * 8 + h * 11) % (PH * U)); }
        if kind == 0 { y += wave(phase_of(tick, 160, h % 160)) * U / 2 / 1024; }
        let a = if kind == 3 { 70 } else { 55 };
        let color: u32 = match kind { 0 => 0x7ff5e0, 1 => 0xffb066, 2 => 0xe8b0ff, 3 => 0xe6f4ff, _ => 0xffa050 };
        if kind == 3 { frect(c, v, x, ys(v, y), x + 3 * U, ys(v, y) + U / 3, termcade::rgba(color, a as u8)); }
        else { frect(c, v, x, ys(v, y), x + U / 2 + U / 4, ys(v, y) + U / 2 + U / 4, termcade::rgba(color, a as u8)); }
    }
}

fn label_style(hex: u32, bold: bool = false) -> loon::Style { return termcade::label_color(hex, bold); }

fn digits(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], hex: u32) {
    termcade::text_px_shadow(c, x, y, text, termcade::rgb(hex), white_shadow());
}

fn hud(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let w = c.width;
    termcade::fill_rect(c, 0, 0, w, 7, termcade::rgb(0x070a14));
    termcade::fill_rect(c, 0, 7, w, 1, termcade::rgb(0x1d2748));
    let dim: u32 = 0x8a93c8;
    // Each value starts at its usual column but is pushed right by the one before it, so
    // long numbers never touch their neighbour (a label is as wide as its letters at 1x).
    let mult = mult_of(core);
    let lit_mult: u32 = if termcade::tween_active(game.flash_mult) { 0xffffff } else if mult > 1 { 0x7ff5e0 } else { 0x5a6490 };
    // Capped so the widest possible row (5, 6 and 2 digits) still fits left of the fuel bars.
    let distance = str(min(meters(core), 99999));
    let score = str(min(game.shown, 999999));
    let gems = str(min(core.gems, 99));
    let grazing = str("x", mult);
    var x: i32 = 2;
    termcade::label(c, x, 0, "DISTANCE M", label_style(dim));
    digits(c, x, 2, distance, 0xf4f6ff);
    x = max(24, x + max(10, termcade::text_width_px(distance)) + 3);
    termcade::label(c, x, 0, "SCORE", label_style(dim));
    digits(c, x, 2, score, 0xffd166);
    x = max(49, x + max(5, termcade::text_width_px(score)) + 3);
    termcade::label(c, x, 0, "GEMS", label_style(dim));
    digits(c, x, 2, gems, 0xffe9a0);
    let graze_x = max(58, x + max(4, termcade::text_width_px(gems)) + 3);
    termcade::label(c, graze_x, 0, "GRAZE", label_style(dim));
    digits(c, graze_x, 2, grazing, lit_mult);
    if core.chain > 0 {
        termcade::fill_rect(c, graze_x, 6, 7, 1, termcade::rgb(0x1d2748));
        termcade::fill_rect(c, graze_x, 6, (core.chain_timer * 7 / CHAIN_TICKS) as i32 + 1, 1, termcade::rgb(0x7ff5e0));
    }
    // Fuel and dash.
    let bars = w - 12;
    let low = core.fuel < FUEL_MAX / 5;
    let flash = low && (game.low_fuel / 8) % 2 == 0;
    termcade::label(c, bars, 0, "FUEL", label_style(if flash { 0xff6f91 } else { dim }));
    termcade::fill_rect(c, bars, 2, 10, 2, termcade::rgb(0x1d2748));
    let fill = (core.fuel * 10 / FUEL_MAX) as i32;
    termcade::fill_rect(c, bars, 2, fill, 2, termcade::rgb(if low { 0xff6f91 } else if core.fuel < FUEL_MAX / 2 { 0xffd166 } else { 0x4ee1a0 }));
    let ready = core.dash_cd == 0;
    termcade::label(c, bars, 4, "DASH", label_style(if ready { 0x7ff5e0 } else { dim }));
    termcade::fill_rect(c, bars, 6, 10, 1, termcade::rgb(0x1d2748));
    termcade::fill_rect(c, bars, 6, if ready { 10 } else { ((DASH_COOLDOWN - core.dash_cd) * 10 / DASH_COOLDOWN) as i32 },
        1, termcade::rgb(if ready { 0x7ff5e0 } else { 0x3a6a80 }));
}

// Popups and particles are laid out on the 80-pixel field (x from the camera, y below TOP). The view
// maps them onto the zoomed cave.
fn popups(c: termcade::Canvas&, game: const Game&, v: const View&) {
    for i in POPUPS {
        let p = game.popups[i];
        if p.life <= 0 { continue; }
        let age = 46 - p.life;
        let a = clamp(p.life * 12, 0, 255) as u8;
        let y = ((v.top * U + v.off) / U + (p.y - age / 5 - TOP) * v.z / 1024) as i32;
        var text:  u8[>..] = [];
        var color: u32     = 0xffffff;
        if p.kind == 1 { text = str("GRAZE +", p.value); color = 0xfff2b0; }
        else if p.kind == 2 { text = str("+", p.value); color = 0xffd166; }
        else if p.kind == 3 { text = str("CHAIN LOST"); color = 0xff6f91; }
        else if p.kind == 4 { text = str("FUEL +"); color = 0x4ee1a0; }
        else { text = str("PHASE +", p.value); color = 0x7ff5e0; }
        let x = clamp(p.x * v.z / 1024, 2, c.width - 2 - termcade::text_width_px(text)) as i32;
        termcade::text_px(c, x + 1, y + 1, text, termcade::rgba(0x05060f, a / 2));
        termcade::text_px(c, x, y, text, termcade::rgba(color, a));
    }
}

fn banners(c: termcade::Canvas&, game: const Game&) {
    let w = c.width;
    if termcade::tween_active(game.banner) {
        let t = termcade::tween_t(game.banner);
        let name: const u8[:] = if game.banner_kind > 0 { biome_names[game.banner_kind - 1] } else { "GO" };
        let alpha = if t > 0.7 { 1.0 - (t - 0.7) / 0.3 } else { 1.0 };
        let rise = (termcade::ease_out_back(min(1.0, t * 4.0)) * 4.0) as! i32;
        let size: i32 = if game.banner_kind > 0 { 1 } else { 2 };
        let y = TOP as i32 + 14 - rise;
        let accent = if game.banner_kind > 0 { palettes[game.banner_kind - 1][5] } else { 0xffffff };
        termcade::fill_rect(c, 0, y - 2, w, 6 * size + 3, termcade::rgba(0x05060f, (alpha * 120.0) as! u8));
        termcade::text_px_centered(c, w / 2 + 1, y + 1, name, termcade::rgba(0x05060f, (alpha * 200.0) as! u8), size);
        termcade::text_px_centered(c, w / 2, y, name, termcade::rgba(accent, (alpha * 255.0) as! u8), size);
        if game.banner_kind > 0 { termcade::text_px_centered(c, w / 2, y + 7, "NEW SECTION", termcade::rgba(0xdde3f5, (alpha * 200.0) as! u8), 1); }
    }
    if game.phase == Phase.Flying && game.core.tick < 150 && game.core.tick > 20 {
        let a = clamp((150 - game.core.tick) * 4, 0, 255) as u8;
        termcade::label_centered(c, w / 2, TOP as i32 + 22, "HOLD SPACE TO CLIMB · RELEASE TO SINK", termcade::label_color(0xdde3f5));
    }
    if game.core.alive && game.core.fuel < FUEL_MAX / 5 && game.phase == Phase.Flying && (game.low_fuel / 10) % 2 == 0 {
        termcade::text_px_centered(c, w / 2, TOP as i32 + 5, "LOW FUEL", termcade::rgb(0xff6f91), 1);
    }
    if game.ghost_on && game.phase == Phase.Flying && game.ghost.alive {
        let diff = (game.core.x - game.ghost.x) / U / PX_PER_M;
        termcade::label(c, 2, c.height - 2, str("GHOST ", if diff >= 0 { "+" } else { "" }, diff, "M"), label_style(0x7ff5e0));
    }
}

fn cause_name(game: const Game&) -> const u8[:] {
    let core = game.core;
    if core.cause == MINE { return "MINE BLAST"; }
    if core.cause == JAWS { return "CRUSHED"; }
    if core.cause == GATE { return "GATE SLAM"; }
    if core.fuel == 0 { return "OUT OF FUEL"; }
    return "HULL BREACH";
}

fn results(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let t = termcade::tween_t(game.ended);
    let w = c.width;
    let slide = ((1.0 - termcade::ease_out_cubic(min(1.0, t))) * 14.0) as! i32;
    termcade::fill_rect(c, 0, TOP as i32, w, c.height - TOP as i32, termcade::rgba(0x05060f, (150.0 * min(1.0, t * 2.0)) as! u8));
    if t < 0.15 { return; }
    // The results panel is laid out for 80x44 and centred in the view.
    c.dy += (c.height - HEIGHT) / 2;
    let x0: i32 = w / 2 - 26;
    let y0: i32 = TOP as i32 + 3 + slide;
    termcade::fill_rect(c, x0 - 1, y0 - 1, 54, 31, termcade::rgb(0x3a4a8a));
    termcade::fill_rect(c, x0, y0, 52, 29, termcade::rgb(0x0a0d20));
    let name = cause_name(game);
    termcade::text_px_centered(c, w / 2, y0 + 3, name, termcade::rgb(if core.cause == 0 { 0xff6f91 } else { 0xffa050 }), 1);
    let score = core_score(core);
    let hue = ((c.ms / 120) % 4) as i32;
    if game.new_best {
        termcade::text_px_centered(c, w / 2, y0 + 10, "NEW BEST!", termcade::rgb(match hue { 0 => 0xffd166, 1 => 0x7ff5e0, 2 => 0xffffff, _ => 0xff6f91 }), 1);
    } else {
        termcade::text_px_centered(c, w / 2, y0 + 10, str("BEST ", max(c.bests[0], game.record)), termcade::rgb(0x8a93c8), 1);
    }
    let rows: const u8[:][5] = ["Distance", "Score", "Gems", "Best graze chain", "Top multiplier"];
    for i in 5 {
        let y = y0 + 16 + i as i32 * 2;
        let value: u8[>..] = match i { 0 => str(meters(core), " m"), 1 => str(score), 2 => str(core.gems), 3 => str(core.best_chain), _ => str("x", core.best_mult) };
        termcade::label(c, x0 + 2, y, rows[i], label_style(0x8a93c8));
        termcade::label(c, x0 + 36, y, value, label_style(if i == 1 { 0xffd166 } else { 0xf4f6ff }, i == 1));
    }
    if (c.ms / 450) % 2 == 0 || game.ended.time < 30 {
        termcade::label_centered(c, w / 2, y0 + 27, if game.ghost_saved { "Ghost saved · Enter retry" } else { "Enter retry" }, label_style(0xffd166, true));
    }
}

fn title_screen(c: termcade::Canvas&, game: const Game&) {
    let w = c.width;
    c.dy += (c.height - HEIGHT) / 2;
    termcade::fill_rect(c, 0, 10, w, 30, termcade::rgba(0x05060f, 150));
    let name = "HOLLOWRUN";
    let x = w / 2 - termcade::text_width_px(name, 2) / 2;
    for i in name.len {
        let hue = (i + c.ms / 160) % 5;
        let y = 12 + (wave(phase_of(c.ms / 16, 90, i * 12)) * 1 / 700) as i32;
        termcade::text_px(c, x + i as i32 * 8 + 2, y + 2, name[i..i + 1], white_shadow(), 2);
        termcade::text_px(c, x + i as i32 * 8, y, name[i..i + 1], termcade::rgb(palettes[hue][5]), 2);
    }
    termcade::label_centered(c, w / 2, 25, "CAVE FLYER", label_style(0x7ff5e0, true));
    termcade::label_centered(c, w / 2, 28, "Hold Space / Z / ↑ to thrust", label_style(0xdde3f5));
    termcade::label_centered(c, w / 2, 30, "X dash through hazards", label_style(0xdde3f5));
    termcade::label_centered(c, w / 2, 32, "Graze walls for multipliers", label_style(0xdde3f5));
    if (c.ms / 500) % 2 == 0 { termcade::label_centered(c, w / 2, 35, "Enter or Space to launch", label_style(0xffd166, true)); }
    let best = max(c.bests[0], game.record);
    let ghost_note: const u8[:] = if game.ghost_on { "  ·  Ghost ready" } else { "" };
    let best_text:  u8[>..]     = if best > 0 { str("Best ", best, ghost_note) } else { str("No runs yet") };
    termcade::label_centered(c, w / 2, 37, best_text, label_style(0x8a93c8));
}

fn draw(game: const Game&, c: termcade::Canvas&) {
    let title = game.phase == Phase.Title;
    let core = if title { game.demo } else { game.core };
    let cam = if title { core.x - SHIP_SX * U } else { cam_x(game, core) };
    let dx, dy = termcade::shake_offset(game.fx);
    c.dx = dx;
    c.dy = dy;
    let v = view_for(c, TOP, 0);
    scene(c, v, game.seed, cam, core.tick, c.ms, core);
    dust(c, v, cam, core.tick, biome_kind(core.biome));
    ghost_ship(c, v, game, cam);
    if core.alive { ship_with_ghost(c, v, game, core, cam); }
    let zoom = v.z / 1024.0;
    termcade::fx_draw_particles(game.fx, c, zoom, zoom, (v.top * U + v.off) / (U as f64) - TOP * zoom);
    c.dx = 0;
    c.dy = 0;
    if title {
        let blend = blend_at(cam);
        termcade::fill_rect(c, 0, 0, c.width, TOP as i32, pal(blend, 4));
        termcade::fill_rect(c, 0, TOP as i32 - 1, c.width, 1, pal(blend, 5));
        title_screen(c, game);
    } else {
        hud(c, game);
        popups(c, game, v);
        banners(c, game);
        if game.phase == Phase.Results { results(c, game); }
    }
    termcade::fx_draw_flash(game.fx, c);
}

// ---- Library preview ----

var preview_core = core_new(42);
var preview_pilot = Pilot { .. };
var preview_ms:   i64 = 0;
var preview_runs: i64 = 0;
var preview_dead: i64 = 0;

// An autopilot flies the cave in a looping attract, started where the last run ended.
fn preview(c: termcade::Canvas&, ms: i64) {
    if ms < preview_ms || preview_ms == 0 { preview_core = demo_core(42, preview_runs); preview_pilot = Pilot { .. }; preview_dead = 0; }
    let ticks = clamp((ms - preview_ms) * 60 / 1000, 0, 4);
    if ms >= preview_ms && preview_ms > 0 {
        for _ in ticks {
            if preview_core.alive { core_step(preview_core, pilot(preview_pilot, preview_core)); }
            else {
                preview_dead++;
                if preview_dead > 50 { preview_runs++; preview_core = demo_core(42, preview_runs); preview_pilot = Pilot { .. }; preview_dead = 0; }
            }
        }
    }
    preview_ms = ms;
    let core = preview_core;
    let v = view_for(c, 0, core.y);
    let cam = core.x - 12 * U;
    scene(c, v, 42, cam, core.tick, ms, core);
    dust(c, v, cam, core.tick, biome_kind(core.biome));
    if core.alive { ship_art(c, v, 12 * U, ys(v, core.y), core.vy, core.thr, core.tick, 0xffffff, 255); }
    else {
        let age = preview_dead * 4;
        glow(c, v, 12 * U, ys(v, core.y), age * U / 2 + 2 * U, 0xffd166, 40);
    }
}
