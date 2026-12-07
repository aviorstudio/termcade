namespace hollowrun;

import .world;
import .sim;
import termcade;
import math;
import std;

// Pixel rendering of the cave at one pixel per terminal column and two per row. World x and y
// are fixed point (1/1024 px). Rock edges are drawn at device resolution with the fractional
// edge blended in, so the camera scrolls smoothly even though a pixel is a whole column.

// The part of the canvas the world shows. `top` and `h` are the screen rows (device pixels) the
// cave may use and `w` the screen columns. A view shorter than the world scrolls to follow the
// ship (`shift` is the world y at its top edge); a taller one centres the world, `off` being the
// gap above it. Positions are plain world coordinates; the drawing primitives below map them.
struct View { top: i64, w: i64, h: i64, shift: i64, off: i64 }

// How many world units (1/U px) fit across the view.
fn vw(v: const View&) -> i64 { return v.w * U; }

// The view for a canvas whose rows from `top` down show the cave. `cam_y` is the smoothed focus
// and `ship_y` the ship, which is always kept a few pixels inside the view.
fn view_for(c: termcade::Canvas&, top: i64, cam_y: i64, ship_y: i64) -> View {
    let region = c.height - top;
    let off = if region >= PH { (region - PH) * U / 2 } else { 0 };
    var shift: i64 = 0;
    if region < PH {
        let keep = min(10 * U, region * U / 4);
        shift = clamp(cam_y - region * U / 2, ship_y - region * U + keep, ship_y - keep);
        shift = clamp(shift, 0, (PH - region) * U);
    }
    return View { top, c.width, region, shift, off };
}

fn screen_y(v: const View&, wy: i64) -> i64 { return v.top * U + v.off + wy - v.shift; }

fn pal(b: const Blend&, field: i64) -> termcade::Pixel {
    return termcade::mix(termcade::rgb(palettes[b.a][field]), termcade::rgb(palettes[b.b][field]), b.t as i32);
}

fn lit(p: termcade::Pixel, alpha: i64) -> termcade::Pixel {
    var q = p;
    q.alpha = clamp(alpha, 0, 255) as u8;
    return q;
}

// Device pixel coverage of one axis: up to three runs (leading partial, whole, trailing partial).
struct Runs { start: i64[3] = [0; 3], size: i64[3] = [0; 3], weight: i64[3] = [0; 3], count: i64 = 0 }

fn runs_of(a0: i64, a1: i64) -> Runs {
    var r = Runs { .. };
    let first = a0 / 1024;
    let last = (a1 - 1) / 1024;
    if last == first {
        r.start[0] = first; r.size[0] = 1; r.weight[0] = a1 - a0; r.count = 1;
        return r;
    }
    let whole0 = (a0 + 1023) / 1024;
    let whole1 = a1 / 1024;
    if whole0 * 1024 > a0 { r.start[r.count] = whole0 - 1; r.size[r.count] = 1; r.weight[r.count] = whole0 * 1024 - a0; r.count++; }
    if whole1 > whole0 { r.start[r.count] = whole0; r.size[r.count] = whole1 - whole0; r.weight[r.count] = 1024; r.count++; }
    if a1 > whole1 * 1024 { r.start[r.count] = whole1; r.size[r.count] = 1; r.weight[r.count] = a1 - whole1 * 1024; r.count++; }
    return r;
}

// Fractional rectangle in world units (x already relative to the camera), clipped to the view,
// with every edge blended by its pixel coverage.
fn frect(c: termcade::Canvas&, v: const View&, x0: i64, y0: i64, x1: i64, y1: i64, p: termcade::Pixel) {
    frect_screen(c, v, x0, screen_y(v, y0), x1, screen_y(v, y1), p);
}

// The same with screen coordinates (device pixels in 1/U), for shapes laid out on the screen.
fn frect_screen(c: termcade::Canvas&, v: const View&, x0: i64, y0: i64, x1: i64, y1: i64, p: termcade::Pixel) {
    let ax0 = max(x0, 0);
    let ax1 = min(x1, v.w * U);
    let ay0 = max(y0, v.top * U);
    let ay1 = min(y1, (v.top + v.h) * U);
    if ax1 <= ax0 || ay1 <= ay0 { return; }
    let cols = runs_of(max(0, ax0 + c.dx * U), max(1, ax1 + c.dx * U));
    let rows = runs_of(max(0, ay0 + c.dy * U), max(1, ay1 + c.dy * U));
    let a = p.alpha as i64;
    for i in cols.count {
        for j in rows.count {
            let w = cols.weight[i] * rows.weight[j];
            let q = if w == 1024 * 1024 { p } else { lit(p, a * w / (1024 * 1024)) };
            termcade::fill_device(c, cols.start[i] as i32, rows.start[j] as i32, cols.size[i] as i32, rows.size[j] as i32, q);
        }
    }
}

// A one device pixel wide vertical span between world y values, edges blended.
fn vspan(c: termcade::Canvas&, v: const View&, dcol: i64, wy0: i64, wy1: i64, p: termcade::Pixel) {
    // The canvas origin (shake, or the Library card) shifts every column.
    let col = (dcol + c.dx) as i32;
    let b0 = max(screen_y(v, wy0), v.top * U) + c.dy * U;
    let b1 = min(screen_y(v, wy1), (v.top + v.h) * U) + c.dy * U;
    if b1 <= b0 { return; }
    let iy0 = (b0 + 1023) / 1024;
    let iy1 = b1 / 1024;
    let a = p.alpha as i64;
    if iy1 <= iy0 {
        termcade::fill_device(c, col, (b0 / 1024) as i32, 1, 1, lit(p, a * (b1 - b0) / 1024));
        return;
    }
    termcade::fill_device(c, col, iy0 as i32, 1, (iy1 - iy0) as i32, p);
    if iy0 * 1024 > b0 { termcade::fill_device(c, col, (iy0 - 1) as i32, 1, 1, lit(p, a * (iy0 * 1024 - b0) / 1024)); }
    if b1 > iy1 * 1024 { termcade::fill_device(c, col, iy1 as i32, 1, 1, lit(p, a * (b1 - iy1 * 1024) / 1024)); }
}

// Filled disc with blended edges, built from device row slices. Centre and radius are world units.
fn disc(c: termcade::Canvas&, v: const View&, cx: i64, cy: i64, r: i64, p: termcade::Pixel) {
    let sy = screen_y(v, cy);
    let first = (sy - r) / U;
    let last = (sy + r) / U + 1;
    for ry in first..last + 1 {
        let mid = ry * U + U / 2;
        let dy = mid - sy;
        if abs(dy) >= r { continue; }
        let half = sqrt((r * r - dy * dy) as f64) as! i64;
        frect_screen(c, v, cx - half, ry * U, cx + half, ry * U + U + 1, p);
    }
}

// Soft light: nested ellipses of low alpha in `hex`, radius `r` world units around (cx, cy).
fn glow(c: termcade::Canvas&, v: const View&, cx: i64, cy: i64, r: i64, hex: u32, alpha: i64) {
    let sy = screen_y(v, cy);
    for layer in 3 {
        let rr = r * (3 - layer) / 3;
        let rows = rr * 2 / U;
        for row in -rows..rows + 1 {
            let dy = row * U / 2;
            if abs(dy) >= rr { continue; }
            let half = sqrt((rr * rr - dy * dy) as f64) as! i64 * 3 / 2;
            frect_screen(c, v, cx - half, sy + dy - U / 4, cx + half, sy + dy + U / 4, termcade::rgba(hex, clamp(alpha, 0, 255) as u8));
        }
    }
}

// Pixel art: digits pick a color from `colors`, anything else is clear. Drawn at whole pixels,
// centred on a screen position (x in device pixels, y a world y).
fn sprite(c: termcade::Canvas&, v: const View&, rows: const u8[:][:], colors: const u32[:], x: i64, wy: i64, alpha: i64 = 255) {
    let h = rows.len;
    let w = rows[0].len;
    blit(c, rows, colors, x / U - w / 2, screen_y(v, wy) / U - h / 2, alpha, v.top, v.top + v.h, v.w);
}

// The same at a whole screen position, kept inside rows `row0` to `row1` and columns up to `cols`.
fn blit(c: termcade::Canvas&, rows: const u8[:][:], colors: const u32[:], left: i64, up: i64, alpha: i64, row0: i64, row1: i64, cols: i64) {
    for ry in rows.len {
        for rx in rows[0].len {
            let ch = rows[ry][rx];
            if ch < '0' || ch > '9' { continue; }
            let px = left + rx;
            let py = up + ry;
            if px < 0 || px >= cols || py < row0 || py >= row1 { continue; }
            termcade::fill_rect(c, px as i32, py as i32, 1, 1, termcade::rgba(colors[ch - '0'], clamp(alpha, 0, 255) as u8));
        }
    }
}

let ART_SHIP:   const u8[:][5] = [".111...", "12331..", "1244551", "12331..", ".111..."];
let COL_SHIP:   u32[6]         = [0, 0x0a0d1c, 0xe8f0ff, 0x8fa4e8, 0x2fe0c8, 0xffd166];
let COL_GHOST:  u32[6]         = [0, 0x1f6a78, 0x9ff5e8, 0x4fb8b0, 0xc8fff6, 0xc8fff6];
let ART_GEM:    const u8[:][5] = ["..1..", ".121.", "12321", ".121.", "..1.."];
let COL_GEM:    u32[4]         = [0, 0xc88a1e, 0xffd166, 0xfff7d0];
let ART_CELL:   const u8[:][6] = [".111.", "12221", "12321", "12221", "12221", "11111"];
let COL_CELL:   u32[4]         = [0, 0x0f4a3a, 0x4ee1a0, 0xffffff];
let ART_SHIELD: const u8[:][7] = ["..111..", ".12221.", "1223221", "1232321", "1223221", ".12221.", "..111.."];
let COL_SHIELD: u32[4]         = [0, 0x1f5f8f, 0x59c8ff, 0xdff6ff];
let ART_MAGNET: const u8[:][6] = ["11...11", "22...22", "22...22", "23...32", ".22222.", "..333.."];
let COL_MAGNET: u32[4]         = [0, 0xe8e8f4, 0xe0405a, 0x7a1a2a];
let ART_SLOW:   const u8[:][6] = ["11111", "12221", ".121.", ".121.", "12221", "11111"];
let COL_SLOW:   u32[3]         = [0, 0xb8f4ff, 0x3aa8d8];
let ART_REPAIR: const u8[:][5] = [".111.", "11211", "12221", "11211", ".111."];
let COL_REPAIR: u32[3]         = [0, 0x0f5a3a, 0x7dffb0];

fn far_layer(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64, factor: i64, salt: i64, period: i64, depth: i64, blendto: i64) {
    for dcol in v.w {
        let wx = cam + dcol * U;
        let fx = cam * factor / 100 + dcol * U + START_PX * U;
        let b = blend_at(wx);
        let cv = cave_at(seed, wx);
        let top = cv.ceil + 2 * U + noise(seed, salt, fx, period) * depth * U / 1024;
        let bottom = cv.floor - 2 * U - noise(seed, salt + 1, fx, period + 7) * depth * U / 1024;
        let color = termcade::mix(termcade::mix(pal(b, 0), pal(b, 1), 128), pal(b, 2), blendto as i32);
        vspan(c, v, dcol, cv.ceil - 4 * U, top, color);
        vspan(c, v, dcol, bottom, cv.floor + 4 * U, color);
    }
}

fn sky(c: termcade::Canvas&, v: const View&, cam: i64) {
    let rows = v.h;
    let y0 = v.top + c.dy;
    for dcol in v.w {
        let b = blend_at(cam + dcol * U);
        let top = pal(b, 0);
        let bottom = pal(b, 1);
        for band in 8 {
            let r0 = rows * band / 8;
            let r1 = rows * (band + 1) / 8;
            termcade::fill_device(c, (dcol + c.dx) as i32, (y0 + r0) as i32, 1, (r1 - r0) as i32, termcade::mix(top, bottom, (band * 256 / 7) as i32));
        }
    }
}

fn terrain(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64, tick: i64) {
    for dcol in v.w {
        let wx = cam + dcol * U + U / 2;
        let cv = cave_at(seed, wx);
        let b = blend_at(wx);
        let rock = pal(b, 3);
        let rim = pal(b, 5);
        let strata = noise(seed, 30, wx, 9) * 70 / 1024;
        let deep = termcade::mix(pal(b, 4), rock, strata as i32);
        let mid = termcade::mix(deep, rock, 170);
        let edge = cv.ceil;
        vspan(c, v, dcol, -300 * U, edge - 9 * U, deep);
        vspan(c, v, dcol, edge - 9 * U, edge - 4 * U, mid);
        vspan(c, v, dcol, edge - 4 * U, edge - U, rock);
        vspan(c, v, dcol, edge - U, edge, rim);
        let fedge = cv.floor;
        vspan(c, v, dcol, fedge + 9 * U, (PH + 300) * U, deep);
        vspan(c, v, dcol, fedge + 4 * U, fedge + 9 * U, mid);
        vspan(c, v, dcol, fedge + U, fedge + 4 * U, rock);
        vspan(c, v, dcol, fedge, fedge + U, rim);
        // Rim light spills a little into the corridor, and the magma depths glow from the floor.
        vspan(c, v, dcol, edge, edge + U, termcade::lighten(lit(rim, 70), 0));
        vspan(c, v, dcol, fedge - U, fedge, lit(rim, 70));
        if b.a == 4 || (b.b == 4 && b.t > 128) {
            let flicker = 40 + noise(seed, 31, wx + tick * 700, 5) * 30 / 1024;
            vspan(c, v, dcol, fedge - 5 * U, fedge - 3 * U, lit(termcade::rgb(0xff6a3c), flicker / 4));
            vspan(c, v, dcol, fedge - 3 * U, fedge - U, lit(termcade::rgb(0xff6a3c), flicker / 2));
        }
        if b.a == 2 && noise(seed, 32, wx, 3) > 930 { vspan(c, v, dcol, edge + U, edge + 2 * U, lit(termcade::rgb(0xffffff), 160)); }
    }
}

fn mine_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, wt: i64, ahead: i64) {
    let mx, my = mine_at(h, wt);
    let cx = mx;
    let pulse = (wt / 7) % 2 == 0;
    // A faint red halo shows the whole swing well ahead, and blinks as the ship nears.
    let near = ahead < 40 * U && ahead > -4 * U;
    glow(c, v, cx, my, 8 * U, 0xff4030, if near && pulse { 44 } else { 24 });
    for k in 8 {
        let a = (k * 128 + wt * 3) % 1024;
        let sx = wave(a + 256) * 4100 / 1024;
        let sy = wave(a) * 4100 / 1024;
        frect(c, v, cx + sx - 400, my + sy - 400, cx + sx + 400, my + sy + 400, termcade::rgb(0xc23a2c));
    }
    disc(c, v, cx, my, MINE_R, termcade::rgb(0x3a0e12));
    disc(c, v, cx, my, MINE_R * 7 / 10, termcade::rgb(0x9a2a20));
    disc(c, v, cx, my, MINE_R * 3 / 10, if pulse { termcade::rgb(0xffe27a) } else { termcade::rgb(0xff6a3c) });
}

fn jaws_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, cam: i64, wt: i64) {
    let close = jaw_close(h, wt);
    let top, bottom = jaw_tips(h, close);
    let warn = jaw_warning(h, wt);
    let flash = warn && (wt / 4) % 2 == 0;
    let body = if flash { termcade::rgb(0xff5a6a) } else { termcade::rgb(0x8a96c8) };
    let edge = if flash { termcade::rgb(0xffd0d0) } else { termcade::rgb(0xe0e8ff) };
    let x0 = h.x - cam;
    let x1 = x0 + JAW_W * U;
    // The lane stays open: green posts mark it, and a bar shows the safe gap while the jaws move.
    let lane_a = h.y - JAW_LANE;
    let lane_b = h.y + JAW_LANE;
    let beat = (wt / 12) % 2 == 0;
    let post = termcade::rgba(0x7dffb0, if warn { 230 } else { 150 });
    frect(c, v, x0 - U, lane_a - U, x0, lane_a, post);
    frect(c, v, x0 - U, lane_b, x0, lane_b + U, post);
    frect(c, v, x1, lane_a - U, x1 + U, lane_a, post);
    frect(c, v, x1, lane_b, x1 + U, lane_b + U, post);
    if warn || beat { frect(c, v, x0 + 2 * U, lane_a, x1 - 2 * U, lane_b, termcade::rgba(0x7dffb0, if warn { 26 } else { 12 })); }
    // Teeth: jaw blocks with a notched edge, stubs when open.
    let tip_t = max(top, h.top + 2 * U);
    let tip_b = min(bottom, h.bot - 2 * U);
    frect(c, v, x0, h.top - 2 * U, x1, tip_t, body);
    frect(c, v, x0, tip_b, x1, h.bot + 2 * U, body);
    for k in 4 {
        let tx = x0 + k * 2 * U;
        frect(c, v, tx, tip_t, tx + U, tip_t + U + (k % 2) * U, edge);
        frect(c, v, tx, tip_b - U - (k % 2) * U, tx + U, tip_b, edge);
    }
    if warn { glow(c, v, x0 + JAW_W * U / 2, h.y, 11 * U, 0xff4a5a, if flash { 36 } else { 18 }); }
}

fn gate_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, cam: i64, wt: i64) {
    let x0 = h.x - cam;
    let x1 = x0 + GATE_W * U;
    let top = h.y - h.a;
    let bottom = h.y + h.a;
    let beat = (wt / 10) % 2 == 0;
    for k in 16 {
        let y = h.top - 2 * U + k * 2 * U;
        if y >= top { break; }
        frect(c, v, x0, y, x1, min(y + 2 * U, top), if k % 2 == 0 { termcade::rgb(0xffd166) } else { termcade::rgb(0x3a2a20) });
    }
    for k in 16 {
        let y = bottom + k * 2 * U;
        if y >= h.bot + 2 * U { break; }
        frect(c, v, x0, y, x1, min(y + 2 * U, h.bot + 2 * U), if k % 2 == 0 { termcade::rgb(0xffd166) } else { termcade::rgb(0x3a2a20) });
    }
    let hot = if beat { termcade::rgb(0xffffff) } else { termcade::rgb(0xff8a4a) };
    frect(c, v, x0 - U / 2, top - U, x1 + U / 2, top, hot);
    frect(c, v, x0 - U / 2, bottom, x1 + U / 2, bottom + U, hot);
    glow(c, v, x0 + GATE_W * U / 2, h.y, 7 * U, 0xffb060, 14);
}

// A rock from the ceiling or floor, tapering to its tip. Collapse rocks hang loose (with a
// flashing warning) until the ship nears, then fall; crystals stand still.
fn pillar_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, cam: i64, ship_x: i64, wt: i64, b: const Blend&) {
    let x0, x1, y0, y1 = pillar_box(h, ship_x);
    let crystal = h.c == 0;
    let fall = rock_fall(h, ship_x);
    let ahead = (h.x - ship_x) / U;
    let base = if crystal { termcade::rgb(0x6a3fb8) } else { termcade::rgb(0x6a4a32) };
    let shade = if crystal { termcade::rgb(0x3a2278) } else { termcade::rgb(0x3e2a1c) };
    let light = if crystal { termcade::rgb(0xe9b6ff) } else { termcade::rgb(0xc89a6a) };
    let len = if h.b < 0 { y1 - h.y } else { h.y - y0 };
    let sx = x0 - cam;
    let rows = len / U + 1;
    for r in rows {
        let t = r * 1024 / max(1, rows);
        let inset = (PILLAR_W * U / 2 - U / 2) * t * 6 / 10 / 1024;
        let ry = if h.b < 0 { h.y + r * U } else { h.y - (r + 1) * U };
        frect(c, v, sx + inset, ry, sx + PILLAR_W * U - inset, ry + U, base);
        frect(c, v, sx + PILLAR_W * U / 2 + inset / 2, ry, sx + PILLAR_W * U - inset, ry + U, shade);
        frect(c, v, sx + inset, ry, sx + inset + U, ry + U, light);
    }
    let tip = if h.b < 0 { h.y + len } else { h.y - len };
    if crystal { glow(c, v, sx + PILLAR_W * U / 2, tip, 6 * U, 0xd070ff, 26); }
    // A loose rock flashes before it drops and while it falls.
    if !crystal && fall < 1024 && ahead < 100 && ahead > 0 {
        let flash = (wt / 5) % 2 == 0;
        glow(c, v, sx + PILLAR_W * U / 2, tip, 9 * U, 0xff5a3c, if flash { 46 } else { 22 });
        frect(c, v, sx + 2 * U, tip - h.b * 3 * U, sx + 4 * U, tip - h.b * 2 * U, if flash { termcade::rgb(0xfff2b0) } else { termcade::rgb(0xff5a3c) });
    }
}

fn wind_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, cam: i64, tick: i64) {
    let x0 = h.x - cam;
    let x1 = x0 + h.b * U;
    let dir:  i64 = if h.a > 0 { 1 } else { -1 };
    let tint: u32 = if dir > 0 { 0xffb8a0 } else { 0xa0e0ff };
    // The gust is a tinted column from rock to rock with moving streaks and arrowheads.
    frect(c, v, x0, h.top, x1, h.bot, termcade::rgba(tint, 9));
    for k in 8 {
        let seed = hash(1, 50 + k, h.id);
        let x = x0 + (k * 8 + 3) * U;
        let span = h.bot - h.top;
        let travel = ((tick * 3 + seed % 50) * U) % max(U, span);
        let y = if dir > 0 { h.top + travel } else { h.bot - travel };
        let a = clamp(190 - abs(travel - span / 2) * 190 / max(1, span / 2), 30, 190);
        let col = termcade::rgba(0xe6f4ff, a as u8);
        frect(c, v, x, y - 2 * U * dir, x + U, y, col);
        frect(c, v, x - U, y - U * dir, x, y, col);
        frect(c, v, x + U, y - U * dir, x + 2 * U, y, col);
    }
}

fn item_art(c: termcade::Canvas&, v: const View&, item: const Item&, cam: i64, tick: i64, ship_x: i64, ship_y: i64, magnet: bool) {
    let bob = wave(phase_of(tick, 90, item.id * 7)) * U / 3 / 1024;
    var wx = item.x;
    var wy = item.y + bob;
    // A magnet draws gems toward the ship.
    if magnet && (item.kind == GEM || item.kind == CELL) {
        let dx = ship_x - wx;
        let dy = ship_y - wy;
        if abs(dx) < MAGNET_R && abs(dy) < MAGNET_R {
            wx += dx * 4 / 10;
            wy += dy * 4 / 10;
        }
    }
    let x = wx - cam;
    if item.kind == GEM {
        glow(c, v, x, wy, 4 * U, 0xffd166, 18);
        sprite(c, v, ART_GEM, COL_GEM, x, wy);
        if (tick / 6 + item.id) % 6 == 0 { sprite(c, v, ["1"], [0, 0xffffff], x - U, wy - U); }
    } else if item.kind == CELL {
        glow(c, v, x, wy, 6 * U, 0x4ee1a0, 26);
        sprite(c, v, ART_CELL, COL_CELL, x, wy);
    } else if item.kind == SHIELD {
        glow(c, v, x, wy, 8 * U, 0x59c8ff, 34);
        sprite(c, v, ART_SHIELD, COL_SHIELD, x, wy);
    } else if item.kind == MAGNET {
        glow(c, v, x, wy, 8 * U, 0xe0405a, 30);
        sprite(c, v, ART_MAGNET, COL_MAGNET, x, wy);
    } else if item.kind == SLOW {
        glow(c, v, x, wy, 8 * U, 0x7ff0ff, 30);
        sprite(c, v, ART_SLOW, COL_SLOW, x, wy);
    } else {
        glow(c, v, x, wy, 8 * U, 0x7dffb0, 34);
        sprite(c, v, ART_REPAIR, COL_REPAIR, x, wy);
    }
}

// Everything that scrolls with the cave: sky, parallax, rock, wind, hazards and pickups.
fn scene(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64, tick: i64, core: const Core&) {
    sky(c, v, cam);
    far_layer(c, v, seed, cam, 18, 40, 41, 12, 90);
    far_layer(c, v, seed, cam, 40, 44, 23, 8, 170);
    let first = slot_of(cam) - 3;
    let last = slot_of(cam + vw(v)) + 3;
    for s in first..last + 1 {
        let h = hazard_slot(seed, s);
        if h.kind == WIND { wind_art(c, v, h, cam, tick); }
    }
    terrain(c, v, seed, cam, tick);
    let b0 = block_of(cam) - 1;
    let b1 = block_of(cam + vw(v)) + 1;
    for blk in b0..b1 + 1 {
        for k in 7 {
            let item = item_at(seed, blk, k);
            if !item.present || was_taken(core, item.id) { continue; }
            item_art(c, v, item, cam, tick, core.x, core.y, core.magnet > 0);
        }
    }
    for s in first..last + 1 {
        let h = hazard_slot(seed, s);
        if h.kind == NONE || h.kind == WIND { continue; }
        let b = blend_at(h.x);
        if h.kind == MINE {
            if was_taken(core, 1000000000 + h.id) { continue; }
            var local = h;
            local.x -= cam;
            mine_art(c, v, local, core.wt, h.x - core.x);
        }
        else if h.kind == JAWS { jaws_art(c, v, h, cam, core.wt); }
        else if h.kind == GATE { gate_art(c, v, h, cam, core.wt); }
        else { pillar_art(c, v, h, cam, core.x, core.wt, b); }
    }
}
