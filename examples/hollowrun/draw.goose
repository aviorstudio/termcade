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

fn shadow() -> loon::Pixel { return termcade::rgb(0x05060f); }
fn i32_of(v: i64) -> i32 { return v as i32; }

// The ship sits this many pixels from the left edge: a quarter of the width, so a wider
// terminal reveals more of the way ahead while the ship stays put.
fn ship_sx(c: termcade::Canvas&) -> i64 { return clamp(c.width / 4, 20, 56); }

fn heart(c: termcade::Canvas&, x: i32, y: i32, full: bool, flash: bool) {
    let body = if flash { termcade::rgb(0xffffff) } else if full { termcade::rgb(0xff4d6d) } else { termcade::rgb(0x2c2234) };
    let edge = if full || flash { termcade::rgb(0xffa0b4) } else { termcade::rgb(0x4a3a56) };
    termcade::fill_rect(c, x + 1, y, 1, 1, body);
    termcade::fill_rect(c, x + 3, y, 1, 1, body);
    termcade::fill_rect(c, x, y + 1, 5, 2, body);
    termcade::fill_rect(c, x + 1, y + 3, 3, 1, body);
    termcade::fill_rect(c, x + 2, y + 4, 1, 1, body);
    if full || flash { termcade::plot(c, x + 1, y + 1, edge); }
}

fn ship_art(c: termcade::Canvas&, v: const View&, sx: i64, wy: i64, alpha: i64, ghost: bool) {
    sprite(c, v, ART_SHIP, if ghost { COL_GHOST } else { COL_SHIP }, sx, wy, alpha);
}

fn shield_ring(c: termcade::Canvas&, v: const View&, sx: i64, wy: i64, tick: i64) {
    let cy = screen_y(v, wy) / U;
    let cx = sx / U;
    glow(c, v, sx, wy, 9 * U, 0x59c8ff, 26);
    for k in 28 {
        let a = k as f64 * 6.2831853 / 28.0 + tick / 30.0;
        let x = cx + (cos(a) * 6.5) as! i64;
        let y = cy + (sin(a) * 5.5) as! i64;
        if x < 0 || x >= v.w || y < v.top || y >= v.top + v.h { continue; }
        termcade::plot(c, i32_of(x), i32_of(y), termcade::rgba(0x9fe0ff, if (k + tick / 4) % 5 == 0 { 255 } else { 140 }));
    }
}

fn ship_with_ghost(c: termcade::Canvas&, v: const View&, game: const Game&, core: const Core&, sx: i64) {
    glow(c, v, sx, core.y, 12 * U, 0xbfeaff, 14);
    if core.dash > 0 {
        for k in 1..4 { ship_art(c, v, sx - k * 4 * U, core.y, 90 - k * 22, true); }
    }
    let blink = core.invuln > 0 && !core.shield && (core.tick / 3) % 2 == 0;
    ship_art(c, v, sx, core.y, if blink { 70 } else { 255 }, false);
    if core.shield { shield_ring(c, v, sx, core.y, core.tick); }
}

fn ghost_ship(c: termcade::Canvas&, v: const View&, game: const Game&, cam: i64) {
    if !game.ghost_on || game.phase == Phase.Title { return; }
    let g = game.ghost;
    let sx = g.x - cam;
    if !g.alive {
        if game.ghost_gone > 0 { glow(c, v, sx, g.y, (40 - game.ghost_gone + 4) * U / 4, 0x7ff5e0, 20); }
        return;
    }
    if sx < -6 * U || sx > vw(v) + 6 * U { return; }
    ship_art(c, v, sx, g.y, 110, true);
}

// Drifting motes that slide by faster than the rock for a sense of depth.
fn dust(c: termcade::Canvas&, v: const View&, cam: i64, tick: i64, kind: i64) {
    for i in 24 {
        let h = hash(7, 60, i);
        let speed = 130 + (h % 80);
        let x = v.w * U - ((cam * speed / 100 + h * 37) % (v.w * U + 8 * U));
        var y = (v.top * U + (h / 7 % 1000) * v.h * U / 1000);
        if kind == 4 { y = (v.top + v.h) * U - ((tick * (6 + h % 9) * 8 + h * 11) % (v.h * U)); }
        let a = if kind == 3 { 60 } else { 46 };
        let color: u32 = match kind { 0 => 0x7ff5e0, 1 => 0xffb066, 2 => 0xe8b0ff, 3 => 0xe6f4ff, _ => 0xffa050 };
        frect_screen(c, v, x, y, x + U * 3 / 4, y + U * 3 / 4, termcade::rgba(color, a as u8));
    }
}

fn label_style(hex: u32, bold: bool = false) -> loon::Style { return termcade::label_color(hex, bold); }

fn digits(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], hex: u32) {
    termcade::text_px_shadow(c, x, y, text, termcade::rgb(hex), shadow());
}

fn hud(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let w = c.width;
    termcade::fill_rect(c, 0, 0, w, 7, termcade::rgb(0x070a14));
    termcade::fill_rect(c, 0, 7, w, 1, termcade::rgb(0x1d2748));
    let dim: u32 = 0x8a93c8;
    let mult = mult_of(core);
    let lit_mult: u32 = if termcade::tween_active(game.flash_mult) { 0xffffff } else if mult > 1 { 0x7ff5e0 } else { 0x5a6490 };
    let score = str(min(game.shown, 999999));
    var x: i32 = 2;
    termcade::label(c, x, 0, "SCORE", label_style(dim));
    digits(c, x, 2, score, 0xffd166);
    x = max(29, x + max(5, termcade::text_width_px(score)) + 3);
    termcade::label(c, x, 0, "ZONE", label_style(dim));
    let zone = str(core.zone + 1);
    digits(c, x, 2, zone, 0xf4f6ff);
    x += max(4, termcade::text_width_px(zone)) + 3;
    // The graze multiplier, with its chain timer under it.
    digits(c, x, 2, str("x", mult), lit_mult);
    if core.chain > 0 {
        termcade::fill_rect(c, x, 6, 7, 1, termcade::rgb(0x1d2748));
        termcade::fill_rect(c, x, 6, (core.chain_timer * 7 / CHAIN_TICKS) as i32 + 1, 1, termcade::rgb(0x7ff5e0));
    }
    x += 11;
    termcade::label(c, x, 0, "HULL", label_style(dim));
    for i in HULL_MAX {
        heart(c, x + i as i32 * 6, 2, i < core.hull, game.hurt > 0 && i == core.hull && (game.hurt / 3) % 2 == 0);
    }
    // Fuel and dash.
    let bars = w - 12;
    let low = core.fuel < FUEL_MAX / 6;
    let flash = low && (game.low_fuel / 8) % 2 == 0;
    termcade::label(c, bars, 0, "FUEL", label_style(if flash { 0xff6f91 } else { dim }));
    termcade::fill_rect(c, bars, 2, 10, 2, termcade::rgb(0x1d2748));
    termcade::fill_rect(c, bars, 2, (core.fuel * 10 / FUEL_MAX) as i32, 2,
        termcade::rgb(if low { 0xff6f91 } else if core.fuel < FUEL_MAX / 2 { 0xffd166 } else { 0x4ee1a0 }));
    let ready = core.dash_cd == 0;
    termcade::label(c, bars, 4, "DASH", label_style(if ready { 0x7ff5e0 } else { dim }));
    termcade::fill_rect(c, bars, 6, 10, 1, termcade::rgb(0x1d2748));
    termcade::fill_rect(c, bars, 6, if ready { 10 } else { ((DASH_COOLDOWN - core.dash_cd) * 10 / DASH_COOLDOWN) as i32 }, 1,
        termcade::rgb(if ready { 0x7ff5e0 } else { 0x3a6a80 }));
    // Wider terminals have room for the gem count.
    if w >= 100 {
        termcade::label(c, bars - 20, 0, "GEMS", label_style(dim));
        digits(c, bars - 20, 2, str(min(core.gems, 999)), 0xffe9a0);
    }
    // Active power-ups under the HUD, each with its remaining time.
    var row: i32 = TOP as i32 + 2;
    if core.shield {
        blit(c, ART_SHIELD, COL_SHIELD, 2, row, 255, 0, c.height, c.width);
        termcade::label(c, 11, row, "SHIELD", label_style(0x9fe0ff));
        row += 8;
    }
    if core.magnet > 0 {
        blit(c, ART_MAGNET, COL_MAGNET, 2, row, 255, 0, c.height, c.width);
        termcade::fill_rect(c, 11, row + 2, 14, 2, termcade::rgb(0x1d2748));
        termcade::fill_rect(c, 11, row + 2, (core.magnet * 14 / MAGNET_TICKS) as i32 + 1, 2, termcade::rgb(0xe0405a));
        row += 8;
    }
    if core.slow > 0 {
        blit(c, ART_SLOW, COL_SLOW, 3, row, 255, 0, c.height, c.width);
        termcade::fill_rect(c, 11, row + 2, 14, 2, termcade::rgb(0x1d2748));
        termcade::fill_rect(c, 11, row + 2, (core.slow * 14 / SLOW_TICKS) as i32 + 1, 2, termcade::rgb(0x7ff0ff));
    }
}

fn popup_text(p: Popup) -> u8[>..] {
    return match p.kind {
        1 => str("GRAZE +", p.value),
        2 => str("+", p.value),
        3 => str("CHAIN LOST"),
        5 => str("PHASE +", p.value),
        6 => str("FUEL +"),
        7 => str("SHIELD"),
        8 => str("MAGNET"),
        9 => str("SLOW-TIME"),
        10 => str("REPAIR"),
        11 => str("CLEAN ZONE +", p.value),
        12 => str("SHIELD POP"),
        _ => str("HULL ", p.value, "/3"),
    };
}

fn popup_color(kind: i64) -> u32 {
    return match kind {
        1 => 0xfff2b0,
        2 => 0xffd166,
        3 => 0xff6f91,
        5 => 0x7ff5e0,
        6 => 0x4ee1a0,
        7 => 0x9fe0ff,
        8 => 0xff7a90,
        9 => 0x9ff5ff,
        10 => 0x7dffb0,
        11 => 0x7dffb0,
        12 => 0x9fe0ff,
        _ => 0xff6f91,
    };
}

// Popups rise from where they were earned, in world pixels.
fn popups(c: termcade::Canvas&, game: const Game&, v: const View&, cam: i64) {
    for i in POPUPS {
        let p = game.popups[i];
        if p.life <= 0 { continue; }
        let age = 46 - p.life;
        let a = clamp(p.life * 12, 0, 255) as u8;
        let y = screen_y(v, (p.y - age / 5) * U) / U;
        let text = popup_text(p);
        let x = clamp(p.x - cam / U, 2, c.width - 2 - termcade::text_width_px(text));
        if y < v.top || y > v.top + v.h - 6 { continue; }
        termcade::text_px(c, i32_of(x + 1), i32_of(y + 1), text, termcade::rgba(0x05060f, a / 2));
        termcade::text_px(c, i32_of(x), i32_of(y), text, termcade::rgba(popup_color(p.kind), a));
    }
}

fn banners(c: termcade::Canvas&, game: const Game&, v: const View&) {
    let w = c.width;
    let mid = TOP as i32 + (c.height - TOP as i32) / 2;
    if termcade::tween_active(game.banner) {
        let t = termcade::tween_t(game.banner);
        let go = game.banner_zone == 0;
        let alpha = if t > 0.7 { 1.0 - (t - 0.7) / 0.3 } else { 1.0 };
        let rise = (termcade::ease_out_back(min(1.0, t * 4.0)) * 4.0) as! i32;
        let y = TOP as i32 + 10 - rise;
        let accent = if go { 0xffffff } else { palettes[biome_kind(game.banner_zone)][5] };
        let name: u8[>..] = if go { str("GO") } else { str("ZONE ", game.banner_zone + 1) };
        termcade::fill_rect(c, 0, y - 2, w, if go { 15 } else { 20 }, termcade::rgba(0x05060f, (alpha * 120.0) as! u8));
        termcade::text_px_centered(c, w / 2 + 1, y + 1, name, termcade::rgba(0x05060f, (alpha * 200.0) as! u8), 2);
        termcade::text_px_centered(c, w / 2, y, name, termcade::rgba(accent, (alpha * 255.0) as! u8), 2);
        if !go {
            termcade::text_px_centered(c, w / 2, y + 12, biome_names[biome_kind(game.banner_zone)], termcade::rgba(0xdde3f5, (alpha * 220.0) as! u8), 1);
            termcade::label_centered(c, w / 2, y + 18, str("SPEED UP · ", meters_text(game.core)), label_style(0x8a93c8));
        }
    }
    if termcade::tween_active(game.piece) && !termcade::tween_active(game.banner) {
        let t = termcade::tween_t(game.piece);
        let alpha = if t < 0.15 { t / 0.15 } else if t > 0.75 { 1.0 - (t - 0.75) / 0.25 } else { 1.0 };
        let kind = biome_kind(game.core.zone);
        let name = piece_names[kind];
        let accent = palettes[kind][5];
        termcade::fill_rect(c, 0, TOP as i32 + 8, w, 10, termcade::rgba(0x05060f, (alpha * 110.0) as! u8));
        termcade::text_px_centered(c, w / 2, TOP as i32 + 10, name, termcade::rgba(accent, (alpha * 255.0) as! u8), 1);
        let hint: const u8[:] = match kind { 0 => "Gems ahead", 1 => "Rocks are falling", 2 => "Weave between the crystals", 3 => "Gusts push you up and down", _ => "Thread each gate" };
        termcade::label_centered(c, w / 2, TOP as i32 + 14, hint, label_style(0xdde3f5));
    }
    if game.phase == Phase.Flying && game.core.tick < 170 {
        if game.core.tick > 12 && game.core.tick < 150 {
            termcade::label_centered(c, w / 2, mid - 4, "TAP SPACE TO HOP · HOLD TO CLIMB", label_style(0xdde3f5));
        }
        if game.core.tick > 30 {
            for i in 3 {
                termcade::label_centered(c, w / 2, mid + 2 + i as i32 * 2, str("GOAL · ", goal_text(game.goals[i])), label_style(0x8a93c8));
            }
        }
    }
    if game.core.alive && game.core.fuel < FUEL_MAX / 6 && game.phase == Phase.Flying && (game.low_fuel / 10) % 2 == 0 {
        termcade::text_px_centered(c, w / 2, TOP as i32 + 3, "LOW FUEL", termcade::rgb(0xff6f91), 1);
    }
    if game.ghost_on && game.phase == Phase.Flying && game.ghost.alive {
        let diff = (game.core.x - game.ghost.x) / U / PX_PER_M;
        termcade::label(c, 2, c.height - 2, str("GHOST ", if diff >= 0 { "+" } else { "" }, diff, "M"), label_style(0x7ff5e0));
    }
}

fn meters_text(core: const Core&) -> u8[>..] { return str(meters(core), " M"); }

fn cause_name(game: const Game&) -> const u8[:] {
    let core = game.core;
    if core.cause == MINE { return "MINE BLAST"; }
    if core.cause == JAWS { return "CRUSHED"; }
    if core.cause == GATE { return "GATE SLAM"; }
    if core.cause == PILLAR { return "ROCKFALL"; }
    return "HULL BREACH";
}

fn mode_name(game: const Game&) -> u8[>..] {
    return if game.mode == 1 { str("DAILY ", daily_label(game.daily_day)) } else { str("RUN") };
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
    let y0: i32 = TOP as i32 + 1 + slide;
    termcade::fill_rect(c, x0 - 1, y0 - 1, 54, 36, termcade::rgb(0x3a4a8a));
    termcade::fill_rect(c, x0, y0, 52, 34, termcade::rgb(0x0a0d20));
    termcade::text_px_centered(c, w / 2, y0 + 2, cause_name(game), termcade::rgb(if core.cause == 0 { 0xff6f91 } else { 0xffa050 }), 1);
    let hue = ((c.ms / 120) % 4) as i32;
    if game.new_best {
        termcade::text_px_centered(c, w / 2, y0 + 9, "NEW BEST!", termcade::rgb(match hue { 0 => 0xffd166, 1 => 0x7ff5e0, 2 => 0xffffff, _ => 0xff6f91 }), 1);
    } else {
        termcade::text_px_centered(c, w / 2, y0 + 9, str("BEST ", max(c.bests[game.mode], game.records[game.mode])), termcade::rgb(0x8a93c8), 1);
    }
    let score = core_score(core);
    let left:  const u8[:][3] = ["Distance", "Zone", "Best chain"];
    let right: const u8[:][3] = ["Score", "Gems", "Top mult"];
    for i in 3 {
        let y = y0 + 16 + i as i32 * 2;
        let lv: u8[>..] = match i { 0 => str(meters(core), " m"), 1 => str(core.zone + 1), _ => str(core.best_chain) };
        let rv: u8[>..] = match i { 0 => str(score), 1 => str(core.gems), _ => str("x", core.best_mult) };
        termcade::label(c, x0 + 2, y, left[i], label_style(0x8a93c8));
        termcade::label(c, x0 + 14, y, lv, label_style(0xf4f6ff));
        termcade::label(c, x0 + 27, y, right[i], label_style(0x8a93c8));
        termcade::label(c, x0 + 38, y, rv, label_style(if i == 0 { 0xffd166 } else { 0xf4f6ff }, i == 0));
    }
    termcade::label(c, x0 + 2, y0 + 23, "RUN GOALS", label_style(0x7ff5e0, true));
    let mode = mode_name(game);
    termcade::label(c, x0 + 50 - loon::text_width(mode) as i32, y0 + 23, mode, label_style(0x6dffb0));
    for i in 3 {
        let goal = game.goals[i];
        let met = goal_met(core, goal);
        let progress: u8[>..] = if goal.kind == 4 { str("") } else { str("  ", min(goal_value(core, goal), goal.target), "/", goal.target) };
        termcade::label(c, x0 + 2, y0 + 25 + 2 * i as i32, str(if met { "[x] " } else { "[ ] " }, goal_text(goal), progress),
            label_style(if met { 0x7dffb0 } else { 0x8a93c8 }, met));
    }
    if (c.ms / 450) % 2 == 0 || game.ended.time < 30 {
        termcade::label_centered(c, w / 2, y0 + 32, str(if game.ghost_saved { "Ghost saved · " } else { "" }, "Enter retry · ←/→ mode"), label_style(0xffd166, true));
    }
}

fn title_screen(c: termcade::Canvas&, game: const Game&) {
    let w = c.width;
    c.dy += (c.height - HEIGHT) / 2;
    termcade::fill_rect(c, 0, 10, w, 32, termcade::rgba(0x05060f, 150));
    let name = "HOLLOWRUN";
    let x = w / 2 - termcade::text_width_px(name, 2) / 2;
    for i in name.len {
        let hue = (i + c.ms / 160) % 5;
        let y = 12 + (wave(phase_of(c.ms / 16, 90, i * 12)) * 1 / 700) as i32;
        termcade::text_px(c, x + i as i32 * 8 + 2, y + 2, name[i..i + 1], shadow(), 2);
        termcade::text_px(c, x + i as i32 * 8, y, name[i..i + 1], termcade::rgb(palettes[hue][5]), 2);
    }
    termcade::label_centered(c, w / 2, 24, "CAVE FLYER", label_style(0x7ff5e0, true));
    termcade::label_centered(c, w / 2, 27, "Tap Space / Z / ↑ to hop · hold to climb", label_style(0xdde3f5));
    termcade::label_centered(c, w / 2, 29, "X dash · 3 hull · graze for multipliers", label_style(0xdde3f5));
    let mode_text: u8[>..] = if game.mode == 1 { str("◂ DAILY ", daily_label(game.daily_day), " ▸") } else { str("◂ RUN ▸ ") };
    termcade::label_centered(c, w / 2, 32, mode_text, label_style(0x6dffb0, true));
    if (c.ms / 500) % 2 == 0 { termcade::label_centered(c, w / 2, 35, "Enter or Space to launch", label_style(0xffd166, true)); }
    let best = max(c.bests[game.mode], game.records[game.mode]);
    let note:      const u8[:] = if game.mode == 1 { (if game.ghost_on { "  ·  Ghost ready" } else { "  ·  Race the best run" }) } else { "  ·  New cave every run" };
    let best_text: u8[>..]     = if best > 0 { str("Best ", best, note) } else { str("No runs yet", note) };
    termcade::label_centered(c, w / 2, 37, best_text, label_style(0x8a93c8));
}

fn draw(game: const Game&, c: termcade::Canvas&) {
    let title = game.phase == Phase.Title;
    let core = if title { game.demo } else { game.core };
    let sx = ship_sx(c);
    let lead = if title { 0 } else { game.lead };
    let cam = core.x - sx * U - lead;
    let dx, dy = termcade::shake_offset(game.fx);
    c.dx = dx;
    c.dy = dy;
    let v = view_for(c, TOP, if title { game.demo_cam } else { game.cam_y }, core.y);
    scene(c, v, core.seed, cam, core.tick, core);
    dust(c, v, cam, core.tick, biome_kind(core.zone));
    ghost_ship(c, v, game, cam);
    if core.alive { ship_with_ghost(c, v, game, core, sx * U + lead); }
    // Particles live in world pixels: shift the canvas origin to the camera. They are drawn on
    // their own layer, as single dots where that layer is Braille.
    let cam_px = cam / U;
    var sparks = termcade::layer(c, 1);
    sparks.dx = c.dx + i32_of(-cam_px);
    sparks.dy = c.dy + i32_of(v.top + v.off / U - v.shift / U);
    termcade::fx_draw_particles(game.fx, sparks, 1.0, 1.0, 0.0, if termcade::fine(sparks) { 0.5 } else { 1.0 });
    c.dx = 0;
    c.dy = 0;
    if title {
        let blend = blend_at(cam);
        termcade::fill_rect(c, 0, 0, c.width, TOP as i32, pal(blend, 4));
        termcade::fill_rect(c, 0, TOP as i32 - 1, c.width, 1, pal(blend, 5));
        title_screen(c, game);
    } else {
        hud(c, game);
        popups(c, game, v, cam);
        banners(c, game, v);
        if game.phase == Phase.Results { results(c, game); }
    }
    termcade::fx_draw_flash(game.fx, c);
}

// ---- Library preview ----

var preview_core = core_new(42);
var preview_pilot = Pilot { .. };
var preview_cam:  i64 = 0;
var preview_ms:   i64 = 0;
var preview_runs: i64 = 0;
var preview_dead: i64 = 0;

// An autopilot flies the cave in a looping attract, starting each loop in another zone.
fn preview(c: termcade::Canvas&, ms: i64) {
    if ms < preview_ms || preview_ms == 0 {
        preview_core = demo_core(42, preview_runs);
        preview_pilot = Pilot { .. };
        preview_dead = 0;
        preview_cam = cam_target(preview_core);
    }
    let ticks = clamp((ms - preview_ms) * 60 / 1000, 0, 4);
    if ms >= preview_ms && preview_ms > 0 {
        for _ in ticks {
            if preview_core.alive {
                core_step(preview_core, pilot(preview_pilot, preview_core));
                preview_core.fuel = FUEL_MAX;
                if preview_core.hull < 2 { preview_core.hull = HULL_MAX; }
                preview_cam += (cam_target(preview_core) - preview_cam) / 16;
            } else {
                preview_dead++;
                if preview_dead > 30 { preview_runs++; preview_core = demo_core(42, preview_runs); preview_pilot = Pilot { .. }; preview_dead = 0; preview_cam = cam_target(preview_core); }
            }
        }
    }
    preview_ms = ms;
    let core = preview_core;
    let sx = clamp(c.width / 4, 10, 30);
    let v = view_for(c, 0, preview_cam, core.y);
    let cam = core.x - sx * U;
    scene(c, v, 42, cam, core.tick, core);
    dust(c, v, cam, core.tick, biome_kind(core.zone));
    if core.alive {
        glow(c, v, sx * U, core.y, 12 * U, 0xbfeaff, 14);
        ship_art(c, v, sx * U, core.y, 255, false);
        if core.shield { shield_ring(c, v, sx * U, core.y, core.tick); }
    }
    termcade::fill_rect(c, 0, 0, c.width, 7, termcade::rgba(0x05060f, 150));
    for i in HULL_MAX { heart(c, 2 + i as i32 * 6, 1, i < core.hull, false); }
    let zone: u8[>..] = if c.width >= 60 { str("ZONE ", core.zone + 1) } else { str("Z", core.zone + 1) };
    termcade::text_px(c, c.width - 2 - termcade::text_width_px(zone), 1, zone, termcade::rgb(0xf4f6ff));
}
