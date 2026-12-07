namespace silt;

import .sim;
import .levels;
import .game;
import termcade;
import std;
import math;

// Colours of the materials (0xRRGGBB) and how much each cell's fixed tint may shift them.
let COLORS: u32[20] = [0x0c1024, 0x1d2238, 0x6d7482, 0xe0c068, 0x2f7de1, 0x4b3524, 0xffa020, 0x7a7e8c, 0xdbe9ff, 0x8a5a2b,
    0x3fae4a, 0x9dff3a, 0xd9480f, 0xbfe9ff, 0x8b6b3a, 0x4b5568, 0x1a1a22, 0x3a8f3a, 0x9fe0dc, 0x8f8f98];
let SPREAD: i32[20] = [0, 12, 30, 34, 12, 14, 0, 0, 0, 26, 34, 34, 0, 16, 24, 8, 0, 20, 10, 28];

inline fn px(r: i32, g: i32, b: i32) -> termcade::Pixel {
    return termcade::Pixel { clamp(r, 0, 255) as u8, clamp(g, 0, 255) as u8, clamp(b, 0, 255) as u8, 255 };
}

fn hex_px(hex: u32, shift: i32) -> termcade::Pixel {
    return px(((hex >> 16) & 255) as i32 + shift, ((hex >> 8) & 255) as i32 + shift, (hex & 255) as i32 + shift);
}

fn mix_px(a: termcade::Pixel, hex: u32, t: i32) -> termcade::Pixel {
    return px((a.red * (256 - t) + ((hex >> 16) & 255) as i32 * t) / 256,
        (a.green * (256 - t) + ((hex >> 8) & 255) as i32 * t) / 256,
        (a.blue * (256 - t) + (hex & 255) as i32 * t) / 256);
}

inline fn hash3(x: i32, y: i32, t: i32) -> u32 {
    var h = (x as u32) * 374761393 + (y as u32) * 668265263 + (t as u32) * 2246822519;
    h = (h ^ (h >> 13)) * 1274126177;
    return h ^ (h >> 16);
}

// The colour of one cell. `t` is the animation frame; the shimmer is a function of the cell, the
// material and `t`, so a still pool glints in place without any extra state.
fn shade(s: Sim&, x: i32, y: i32, c: u32, t: i32, bg: termcade::Pixel) -> termcade::Pixel {
    let m = mat_of(c);
    if m == AIR { return bg; }
    let tint = tint_of(c);
    let aux = aux_of(c);
    let n = ((tint * SPREAD[m]) >> 8) - SPREAD[m] / 2;
    if m == WATER {
        var lift: i32 = 0;
        if mat_at(s, x, y - 1) == AIR { lift = 34; }
        else if (hash3(x, y, t / 6) & 255) < 3 { lift = 50; }
        else if mat_at(s, x, y - 2) == AIR { lift = 14; }
        return hex_px(COLORS[m], n + lift);
    }
    if m == FIRE {
        let flicker = ((tint + t * 11 + x * 5) & 63) - 32;
        let heat = clamp((if aux >= FUEL { 200 } else { aux * 3 }) + flicker, 0, 255);
        if heat > 175 { return px(255, 244, 170); }
        if heat > 120 { return px(255, 196, 52); }
        if heat > 70 { return px(255, 118, 24); }
        return px(200 + heat / 3, 44, 22);
    }
    if m == LAVA {
        let phase = (x * 3 + y * 5 + t / 2) & 63;
        let wave = if phase < 32 { phase } else { 63 - phase };
        let k = clamp(wave * 7 + (tint >> 5) * 4, 0, 255);
        return px(150 + k * 105 / 255, 30 + k * 130 / 255, 6 + k * 24 / 255);
    }
    if m == SMOKE { return mix_px(bg, 0x8a8f9e, clamp(aux * 2, 36, 150)); }
    if m == STEAM { return mix_px(bg, 0xdbe9ff, clamp(aux, 28, 140)); }
    if m == WOOD {
        let grain: i32 = if ((y + (tint >> 6)) & 3) == 0 { -16 } else { 0 };
        return hex_px(COLORS[m], n + grain);
    }
    if m == SPOUT {
        let dot = ((x + y) & 1) == 0;
        return if dot { hex_px(COLORS[aux_color(aux)], 0) } else { hex_px(COLORS[m], n) };
    }
    if m == DRAIN { return if ((x + y) & 3) == 0 { px(70, 70, 92) } else { hex_px(COLORS[m], 0) }; }
    if m == BUD {
        if aux != 0 {
            let pulse = ((t / 8 + x) & 7) < 4;
            return if y % 2 == 0 { px(255, 120, 190) } else { px(255, if pulse { 226 } else { 200 }, 90) };
        }
        return if ((x * 3 + y) & 3) == 0 { px(240, 120, 160) } else { hex_px(COLORS[m], n) };
    }
    if m == ICE {
        return if (hash3(x, y, 5) & 31) == 0 { px(240, 252, 255) } else { hex_px(COLORS[m], n) };
    }
    return hex_px(COLORS[m], n);
}

// The colour a spout shows for what it emits.
fn aux_color(emits: i32) -> i32 { return if emits > 0 && emits < MATERIALS { emits } else { WATER }; }

fn background(y: i32, h: i32) -> termcade::Pixel {
    let t = y * 256 / max(1, h - 1);
    return px(10 + t * 10 / 256, 14 + t * 12 / 256, 34 + t * 22 / 256);
}

fn shade_world(s: Sim&, surface: termcade::Surface&, t: i32) {
    let w = min(s.w, surface.width);
    let h = min(s.h, surface.height);
    for y in h {
        let bg = background(y, h);
        let row = (y * s.w) as i64;
        let out = (y * surface.width) as i64;
        for x in w {
            surface.pixels[out + x] = shade(s, x, y, s.cells[row + x], t, bg);
        }
    }
}

// Blend a colour over a pixel of the surface.
fn tint(surface: termcade::Surface&, x: i32, y: i32, hex: u32, alpha: i32) {
    if x < 0 || y < 0 || x >= surface.width || y >= surface.height { return; }
    let i = (y * surface.width + x) as i64;
    surface.pixels[i] = mix_px(surface.pixels[i], hex, alpha);
}

fn dashed(surface: termcade::Surface&, r: termcade::Rect, hex: u32, alpha: i32, t: i32) {
    let shift = t / 7;
    for x in r.width {
        if ((x + shift) / 3) % 2 == 0 {
            tint(surface, r.x + x, r.y, hex, alpha);
            tint(surface, r.x + x, r.y + r.height - 1, hex, alpha);
        }
    }
    for y in r.height {
        if ((y + shift) / 3) % 2 == 0 {
            tint(surface, r.x, r.y + y, hex, alpha);
            tint(surface, r.x + r.width - 1, r.y + y, hex, alpha);
        }
    }
}

fn goal_color(c: Cond) -> u32 {
    if c.mat == BLOOM || c.mat == BUD { return 0xff8fd0; }
    if c.op == COUNT_MIN_AREA { return 0x7ce8ff; }
    if c.op == COUNT_MAX_START { return 0xffa24a; }
    return 0x6dffb0;
}

fn draw_goals(g: Game&, surface: termcade::Surface&) {
    let pulse = 120 + ((g.frame / 4) % 16) * 6;
    for i in g.lvl.nc {
        let c = g.lvl.conds[i];
        let r = rect_of(g, c);
        // Hide whole-field conditions (every fire out) behind nothing: they have no place to mark.
        if r.width > g.sim.w / 2 && r.height > g.sim.h / 2 { continue; }
        if c.op == COUNT_MIN_AREA {
            // The line to fill to: a bright dashed top edge over a faint wash.
            for y in r.height { for x in r.width { if mat_at(g.sim, r.x + x, r.y + y) == AIR { tint(surface, r.x + x, r.y + y, 0x7ce8ff, 14); } } }
            dashed(surface, termcade::Rect { r.x, r.y, r.width, 1 }, 0xffffff, pulse, g.frame);
        } else {
            dashed(surface, r, goal_color(c), pulse / 2, g.frame);
        }
    }
}

fn draw_cursor(g: Game&, surface: termcade::Surface&) {
    let cx = g.cx / 256;
    let cy = g.cy / 256;
    let r = radius_cells(g);
    let m = current(g);
    let hex: u32 = if m == AIR { 0xffffff } else { COLORS[m] };
    let blink = ((g.frame / 10) & 1) == 0;
    for y in cy - r - 1..cy + r + 2 {
        for x in cx - r - 1..cx + r + 2 {
            let dx = x - cx;
            let dy = y - cy;
            let d = dx * dx + dy * dy;
            if d <= (r + 1) * (r + 1) && d >= r * r - r {
                tint(surface, x, y, 0xffffff, if blink { 150 } else { 90 });
            }
        }
    }
    // The cell that is about to be poured on, in the material's colour.
    tint(surface, cx, cy, hex, 255);
    tint(surface, cx - 1, cy, 0xffffff, 120);
    tint(surface, cx + 1, cy, 0xffffff, 120);
    tint(surface, cx, cy - 1, 0xffffff, 120);
    tint(surface, cx, cy + 1, 0xffffff, 120);
}

// ---- text helpers ----

fn lc(hex: u32, bold: bool = false) -> termcade::Style { return termcade::label_color(hex, bold); }

fn fit(text: const u8[:], n: i32) -> const u8[:] { return text[..min(text.len, max(0, n))]; }

fn clock(secs: i32) -> u8[>..] { return str(secs / 60, ":", if secs % 60 < 10 { "0" } else { "" }, secs % 60); }

fn star_text(n: i32, total: i32 = 3) -> u8[>..] {
    var out: u8[>..] = [];
    for i in total { out.append(if i < n { "★" } else { "☆" }); }
    return out;
}

fn name_of(m: i32) -> const u8[:] { return if m == AIR { "Erase" } else { NAMES[m] }; }

fn toast_text(id: i32) -> const u8[:] {
    return match id {
        T_EMPTY => "Out of that material",
        T_RESIZED => "Terminal resized: level restarted",
        T_LOCKED => "Clear the level before it first",
        T_CLEARED => "Cleared!",
        T_PAUSED => "Pause toggled",
        _ => "",
    };
}

// ---- HUD ----

fn chip(hud: termcade::Canvas&, x: i32, y: i32, w: i32, m: i32, label: const u8[:], chosen: bool) {
    let base: u32 = if m == AIR { 0xdde3f5 } else { COLORS[m] };
    let fill = if chosen { hex_px(base, 0) } else { mix_px(hex_px(base, 0), 0x0b0e1c, 190) };
    termcade::fill_rect(hud, x, y, w, 2, fill);
    let ink: u32 = if chosen { 0x07090f } else { 0xaab4e0 };
    termcade::label(hud, x + 1, y, fit(label, w - 1), lc(ink, chosen));
}

fn hud_challenge(g: Game&, hud: termcade::Canvas&, y: i32) {
    let w = hud.width;
    let l = g.lvl;
    termcade::label(hud, 1, y, str(g.level + 1, "  ", l.name), lc(0xffd166, true));
    let right: u8[>..] = str("TIME ", clock(secs(g)), "  ", star_text(3 - (if secs(g) > l.par_time { 1 } else { 0 }) - (if g.used * 100 / max(1, g.total) > l.par_mat { 1 } else { 0 })));
    termcade::label(hud, w - termcade::text_width(right) as i32 - 1, y, right, lc(0xdde3f5, true));
    termcade::label(hud, 1, y + 2, fit(l.hint, w - 2), lc(0x8a93b8));
    // Material chips with what is left of each budget.
    var x: i32 = 1;
    for i in l.n {
        let m = l.mats[i];
        let total = max(1, cells_for(g.map, l.units[i]));
        let text = str(i + 1, " ", name_of(m), " ", g.left[m] * 100 / total, "%");
        let cw = termcade::text_width(text) as i32 + 2;
        chip(hud, x, y + 4, cw, m, text, i == g.sel);
        x += cw + 1;
    }
    // Goal progress bar and brush size.
    termcade::label(hud, 1, y + 6, "GOAL", lc(0x7ce8ff, true));
    let bar = clamp(w / 3, 16, 40);
    termcade::fill_rect(hud, 6, y + 6, bar, 2, termcade::pixel(0x1c2140));
    termcade::fill_rect(hud, 6, y + 6, bar * g.progress / 100, 2, termcade::pixel(if g.ok_ticks > 0 { 0x6dffb0 } else { 0x7ce8ff }));
    termcade::label(hud, 7 + bar, y + 6, str(g.progress, "%"), lc(0xdde3f5));
    let size = str("BRUSH ", BRUSHES[g.brush] * 2);
    termcade::label(hud, w - termcade::text_width(size) as i32 - 1, y + 6, size, lc(0x8a93b8));
}

fn hud_sandbox(g: Game&, hud: termcade::Canvas&, y: i32) {
    let w = hud.width;
    termcade::label(hud, 1, y, "SANDBOX", lc(0xffd166, true));
    let pos = str(if g.paused { "PAUSED  " } else { "" }, "grid ", g.sim.w, "x", g.sim.h, "  awake ", g.sim.awake);
    termcade::label(hud, w - termcade::text_width(pos) as i32 - 1, y, pos, lc(0x8a93b8));
    termcade::label(hud, 1, y + 2, "Pour anything. [ ] or 1-0 pick  E spout kind  C clear  P pause  M menu", lc(0x8a93b8));
    // A window of chips around the chosen material.
    var first = g.sel;
    var span: i32 = 0;
    while first > 0 && span < w - 24 {
        first--;
        span += 9;
    }
    var x: i32 = 1;
    for i in first..PAL_N {
        let m = PAL[i];
        var text: u8[>..] = [];
        if i < 9 { text.append(str(i + 1, " ")); } else if i == 9 { text.append("0 "); }
        text.append(if m == SPOUT { str("Spout ", NAMES[EMITS[g.emit]]) } else { str(name_of(m)) });
        let cw = termcade::text_width(text) as i32 + 2;
        if x + cw >= w { break; }
        chip(hud, x, y + 4, cw, m, text, i == g.sel);
        x += cw + 1;
    }
    let size = str("BRUSH ", BRUSHES[g.brush] * 2);
    termcade::label(hud, w - termcade::text_width(size) as i32 - 1, y + 6, size, lc(0x8a93b8));
}

fn draw_hud(g: Game&, hud: termcade::Canvas&) {
    let y = hud.height - HUD_ROWS * 2;
    termcade::fill_rect(hud, 0, y, hud.width, HUD_ROWS * 2, termcade::pixel(0x0b0e1c));
    termcade::fill_rect(hud, 0, y, hud.width, 1, termcade::pixel(0x2a3156));
    if g.screen == Screen.Challenge { hud_challenge(g, hud, y); }
    else if g.screen == Screen.Sandbox { hud_sandbox(g, hud, y); }
    else {
        let text: const u8[:] = if g.screen == Screen.Title { "Up/Down choose   Enter play   Esc library" }
            else { "Arrows choose   Enter play   M back   Esc library" };
        termcade::label_centered(hud, hud.width / 2, y + 4, text, lc(0x8a93b8));
    }
    if g.toast != T_NONE && g.toast != T_CLEARED && g.toast_t > 0 {
        let text = toast_text(g.toast);
        let tw = termcade::text_width(text) as i32;
        let x = (hud.width - tw) / 2;
        termcade::fill_rect(hud, x - 2, y - 4, tw + 4, 2, termcade::pixel(0x2a1a2a));
        termcade::label(hud, x, y - 4, text, lc(0xffd166, true));
    }
}

// ---- screens drawn over the world ----

fn shade_over(world: termcade::Canvas&, alpha: i32) {
    termcade::fill_rect(world, 0, 0, world.width, world.height - HUD_ROWS * 2, termcade::rgba(0x05060c, alpha as u8));
}

fn draw_title(g: Game&, world: termcade::Canvas&) {
    let area_h = world.height - HUD_ROWS * 2;
    shade_over(world, 70);
    let size: i32 = if area_h >= 44 { 4 } else if area_h >= 30 { 3 } else { 2 };
    let logo_w = termcade::text_width_px("SILT", size);
    let top = max(2, (area_h - (size * 5 + 18)) / 3);
    let cx = world.width / 2;
    let letters: const u8[:] = "SILT";
    let tints:   u32[4]      = [0xe0c068, 0x2f7de1, 0xffa020, 0x3fae4a];
    for i: i32 in 4 {
        let lx = cx - logo_w / 2 + i * 4 * size;
        let one = [letters[i]];
        termcade::text_px(world, lx + size, top + size, one[..], termcade::pixel(0x05060c), size);
        termcade::text_px(world, lx, top, one[..], termcade::pixel(tints[i]), size);
    }
    termcade::label_centered(world, cx, top + size * 5 + 2, "Everything is a pixel of something", lc(0xdde3f5));
    let y = top + size * 5 + 6;
    let stars = str("Challenges   ", star_text(1, 1), " ", total_stars(g), "/", LEVELS * 3);
    termcade::fill_rect(world, cx - 17, y - 1, 34, 10, termcade::rgba(0x05060c, 190));
    for i: i32 in 2 {
        let chosen = g.menu == i;
        if chosen { termcade::fill_rect(world, cx - 15, y + i * 4, 30, 3, termcade::rgba(0x2a3156, 230)); }
        let ink = lc(if chosen { 0xffd166 } else { 0x9aa4d6 }, chosen);
        if i == 0 { termcade::label_centered(world, cx, y + i * 4 + 1, stars, ink); }
        else { termcade::label_centered(world, cx, y + i * 4 + 1, "Sandbox", ink); }
        if chosen { termcade::label(world, cx - 14, y + i * 4 + 1, "›", lc(0xffd166, true)); }
    }
}

fn draw_levels(g: Game&, world: termcade::Canvas&) {
    let area_h = world.height - HUD_ROWS * 2;
    shade_over(world, 150);
    let cw = clamp((world.width - 4) / 4 - 2, 14, 24);
    let ch:  i32 = 8;
    let gap: i32 = 2;
    let gw = cw * 4 + gap * 3;
    let gh = ch * 3 + 2 * 2;
    let x0 = (world.width - gw) / 2;
    let y0 = max(4, (area_h - gh) / 2 + 2);
    termcade::label_centered(world, world.width / 2, y0 - 4, "CHALLENGES", lc(0xffd166, true));
    termcade::label_centered(world, world.width / 2, y0 - 2, str(total_stars(g), " of ", LEVELS * 3, " stars"), lc(0x8a93b8));
    for i in LEVELS {
        let col = i % 4;
        let row = i / 4;
        let x = x0 + col * (cw + gap);
        let y = y0 + row * (ch + 2);
        let open = unlocked(g, i);
        let chosen = i == g.pick;
        let lv = level(i);
        let accent: u32 = if g.stars[i] > 0 { 0xffd166 } else if open { 0x7ce8ff } else { 0x4a5399 };
        termcade::fill_rect(world, x - 1, y - 1, cw + 2, ch + 2, termcade::pixel(if chosen { 0xffffff } else { 0x2a3156 }));
        termcade::fill_rect(world, x, y, cw, ch, termcade::pixel(if chosen { 0x161a40 } else { 0x0b0e24 }));
        termcade::fill_rect(world, x, y, cw, 1, termcade::pixel(accent));
        termcade::label(world, x + 1, y + 2, str(if i < 9 { "0" } else { "" }, i + 1), lc(accent, true));
        termcade::label(world, x + 1, y + 4, fit(lv.name, cw - 2), lc(if open { 0xdde3f5 } else { 0x5a6290 }, chosen));
        if open { termcade::label(world, x + 1, y + 6, star_text(g.stars[i]), lc(if g.stars[i] > 0 { 0xffd166 } else { 0x4a5399 })); }
        else { termcade::label(world, x + 1, y + 6, "locked", lc(0x5a6290)); }
    }
    let lv = level(g.pick);
    termcade::label_centered(world, world.width / 2, y0 + gh + 1, fit(lv.hint, world.width - 4), lc(0x9aa4d6));
}

fn panel(world: termcade::Canvas&, w: i32, h: i32, accent: u32) -> i32, i32 {
    let area_h = world.height - HUD_ROWS * 2;
    let x = (world.width - w) / 2;
    let y = max(1, (area_h - h) / 2);
    termcade::fill_rect(world, x - 1, y - 1, w + 2, h + 2, termcade::pixel(accent));
    termcade::fill_rect(world, x, y, w, h, termcade::pixel(0x0b0e26));
    return x, y;
}

fn draw_outcome(g: Game&, world: termcade::Canvas&) {
    let t = termcade::tween_t(g.ended);
    if t < 0.15 { return; }
    let won = g.outcome == Outcome.Won;
    let accent: u32 = if won { 0xffd166 } else { 0xff5c7a };
    let big = world.height >= 90;
    let u: i32 = if big { 2 } else { 1 };
    let w: i32 = if big { 60 } else { 34 };
    let h: i32 = if won { 18 * u } else { 12 * u };
    let px_x, px_y = panel(world, w, h, accent);
    let cx = px_x + w / 2;
    if won {
        termcade::text_px_centered(world, cx, px_y + 2, "CLEARED", termcade::pixel(0xffd166), u);
        let shown = clamp((t * 6.0) as! i32 - 1, 0, 3);
        var row: u8[>..] = [];
        for i in 3 { row.append(if i < min(shown, g.won_stars) { "★ " } else { "☆ " }); }
        termcade::label_centered(world, cx, px_y + 7 * u, row, lc(0xffd166, true));
        termcade::label_centered(world, cx, px_y + 9 * u, str("Material ", g.won_mat, "%   par ", g.lvl.par_mat, "%   ", if g.won_mat <= g.lvl.par_mat { "★" } else { "-" }),
            lc(0xdde3f5));
        termcade::label_centered(world, cx, px_y + 11 * u, str("Time ", clock(g.won_secs), "   par ", clock(g.lvl.par_time), "   ", if g.won_secs <= g.lvl.par_time { "★" } else { "-" }),
            lc(0xdde3f5));
        termcade::label_centered(world, cx, px_y + 13 * u, if g.new_best { "New best!" } else { "" }, lc(0x7ce8ff, true));
        termcade::label_centered(world, cx, px_y + 15 * u, if g.level + 1 < LEVELS { "Enter next   R retry   M levels" } else { "Enter levels   R retry   M levels" },
            lc(0xffffff, true));
    } else {
        termcade::text_px_centered(world, cx, px_y + 2, "FAILED", termcade::pixel(0xff5c7a), u);
        let reason: const u8[:] = if g.why == L_BUD { "A bud was destroyed." }
            else if g.why == L_LOST { "Something you needed burned or dissolved." }
            else { "Out of material, and nothing is changing." };
        termcade::label_centered(world, cx, px_y + 7 * u, reason, lc(0xdde3f5));
        termcade::label_centered(world, cx, px_y + 9 * u, "Enter or R retry   M levels", lc(0xffffff, true));
    }
}

fn draw(g: Game&, c: termcade::Canvas&) {
    var world = termcade::layer(c, 0);
    var hud = termcade::layer(c, 1);
    adopt(g, world.surface.width, world.surface.height);
    shade_world(g.sim, world.surface, g.frame);
    if g.screen == Screen.Challenge && g.outcome == Outcome.Playing { draw_goals(g, world.surface); }
    if g.screen == Screen.Challenge || g.screen == Screen.Sandbox {
        if g.outcome == Outcome.Playing { draw_cursor(g, world.surface); }
    }
    if g.screen == Screen.Title { draw_title(g, world); }
    else if g.screen == Screen.Levels { draw_levels(g, world); }
    else if g.screen == Screen.Challenge {
        if g.outcome == Outcome.Won { termcade::fx_draw_particles(g.fx, world); }
        if g.outcome != Outcome.Playing { draw_outcome(g, world); }
    }
    termcade::fx_draw_flash(g.fx, world);
    draw_hud(g, hud);
}
