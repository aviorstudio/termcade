namespace hollowrun;

import .world;
import .sim;
import termcade;
import loon;
import math;
import std;

// Pixel rendering of the cave. World x and y are fixed point (1/1024 px). Everything is
// drawn at device resolution with fractional edges blended in, so the camera scrolls
// smoothly even at 1x where one pixel is a whole terminal column.

// The part of the canvas the world shows. `top` and `h` are the screen rows (device pixels) the
// cave may use and `w` the screen columns. The world is drawn at zoom `z` (1024 is 1x; the
// arcade never draws more than 1.7x, so edges stay smooth rather than blocky): world x runs
// from the camera and world y from `shift`, both scaled by `z`. A view taller than the cave
// centres it, `off` being the gap above it. Positions are plain world coordinates; the
// drawing primitives below do the mapping.
struct View { top: i64, w: i64, h: i64, shift: i64, z: i64, off: i64 }

// World y stays itself: `frect`, `vspan` and `disc` map it to the screen.
fn ys(v: const View&, wy: i64) -> i64 { return wy; }

// How many world units (1/U px) fit across the view.
fn vw(v: const View&) -> i64 { return v.w * U * 1024 / v.z; }

// The view for a canvas whose rows from `top` down show the cave.
fn view_for(c: termcade::Canvas&, top: i64, focus: i64) -> View {
    let region = c.height - top;
    let z = clamp(region * 1024 / PH, 1024, 1700);
    let visible = region * 1024 / z;
    // A region shorter than the cave scrolls to follow `shift`; a taller one centres the cave.
    let off = if visible >= PH { (region * U - PH * U * z / 1024) / 2 } else { 0 };
    let shift = if visible >= PH { 0 } else { clamp(focus - visible * U / 2, 0, (PH - visible) * U) };
    return View { top, c.width, region, shift, z, off };
}

fn screen_y(v: const View&, wy: i64) -> i64 { return v.top * U + v.off + (wy - v.shift) * v.z / 1024; }

fn pal(b: const Blend&, field: i64) -> loon::Pixel {
    return termcade::mix(termcade::rgb(palettes[b.a][field]), termcade::rgb(palettes[b.b][field]), b.t as i32);
}

fn lit(p: loon::Pixel, alpha: i64) -> loon::Pixel {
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

// Fractional rectangle in logical pixels (fixed point), clipped to the view, with every edge
// blended by its pixel coverage.
fn frect(c: termcade::Canvas&, v: const View&, x0: i64, y0: i64, x1: i64, y1: i64, p: loon::Pixel) {
    frect_screen(c, v, x0 * v.z / 1024, screen_y(v, y0), x1 * v.z / 1024, screen_y(v, y1), p);
}

// The same with screen coordinates (device pixels in 1/U), for shapes laid out on the screen.
fn frect_screen(c: termcade::Canvas&, v: const View&, x0: i64, y0: i64, x1: i64, y1: i64, p: loon::Pixel) {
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

// A one device pixel wide vertical span between fixed point screen y values, edges blended.
fn vspan(c: termcade::Canvas&, v: const View&, dcol: i64, wy0: i64, wy1: i64, p: loon::Pixel) {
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
fn disc(c: termcade::Canvas&, v: const View&, cx: i64, cy: i64, r: i64, p: loon::Pixel) {
    let sx = cx * v.z / 1024;
    let sy = screen_y(v, cy);
    let sr = r * v.z / 1024;
    let first = (sy - sr) / U;
    let last = (sy + sr) / U + 1;
    for ry in first..last + 1 {
        let mid = ry * U + U / 2;
        let dy = mid - sy;
        if abs(dy) >= sr { continue; }
        let half = sqrt((sr * sr - dy * dy) as f64) as! i64;
        frect_screen(c, v, sx - half, ry * U, sx + half, ry * U + U + 1, p);
    }
}

// Soft light: nested ellipses of low alpha in `hex`, radius `r` world units around (cx, cy).
fn glow(c: termcade::Canvas&, v: const View&, cx: i64, cy: i64, r: i64, hex: u32, alpha: i64) {
    let sx = cx * v.z / 1024;
    let sy = screen_y(v, cy);
    let sr = r * v.z / 1024;
    for layer in 3 {
        let rr = sr * (3 - layer) / 3;
        let rows = rr * 2 / U;
        for row in -rows..rows + 1 {
            let dy = row * U / 2;
            if abs(dy) >= rr { continue; }
            let half = sqrt((rr * rr - dy * dy) as f64) as! i64 * 3 / 2;
            frect_screen(c, v, sx - half, sy + dy - U / 4, sx + half, sy + dy + U / 4, termcade::rgba(hex, clamp(alpha, 0, 255) as u8));
        }
    }
}

fn far_layer(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64, factor: i64, salt: i64, period: i64, height: i64, blendto: i64) {
    let cols = v.w;
    for dcol in cols {
        let wx = cam * factor / 100 + dcol * U * 1024 / v.z + START_PX * U;
        let b = blend_at(cam + dcol * U * 1024 / v.z);
        let top = (noise(seed, salt, wx, period) * height * U / 1024) + 2 * U;
        let bottom = (noise(seed, salt + 1, wx, period + 7) * height * U / 1024) + 2 * U;
        let color = termcade::mix(termcade::mix(pal(b, 0), pal(b, 1), 128), pal(b, 2), blendto as i32);
        vspan(c, v, dcol, ys(v, 0), ys(v, top), color);
        vspan(c, v, dcol, ys(v, PH * U - bottom), ys(v, PH * U), color);
    }
}

fn sky(c: termcade::Canvas&, v: const View&, cam: i64) {
    let cols = v.w;
    let rows = v.h;
    let y0 = v.top + c.dy;
    for dcol in cols {
        let b = blend_at(cam + dcol * U * 1024 / v.z);
        let top = pal(b, 0);
        let bottom = pal(b, 1);
        for band in 6 {
            let r0 = rows * band / 6;
            let r1 = rows * (band + 1) / 6;
            termcade::fill_device(c, (dcol + c.dx) as i32, (y0 + r0) as i32, 1, (r1 - r0) as i32, termcade::mix(top, bottom, (band * 256 / 5) as i32));
        }
    }
}

fn terrain(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64) {
    let cols = v.w;
    for dcol in cols {
        let wx = cam + (dcol * 2 + 1) * U * 1024 / (2 * v.z);
        let cv = cave_at(seed, wx);
        let b = blend_at(wx);
        let rock = pal(b, 3);
        let rim = pal(b, 5);
        let strata = noise(seed, 30, wx, 9) * 70 / 1024;
        let deep = termcade::mix(pal(b, 4), rock, strata as i32);
        let edge = ys(v, cv.ceil);
        vspan(c, v, dcol, -200 * U, edge, deep);
        vspan(c, v, dcol, edge - 3 * U, edge, rock);
        vspan(c, v, dcol, edge - U, edge, rim);
        let fedge = ys(v, cv.floor);
        vspan(c, v, dcol, fedge, (PH + 200) * U, deep);
        vspan(c, v, dcol, fedge, fedge + 3 * U, rock);
        vspan(c, v, dcol, fedge, fedge + U, rim);
    }
}

fn mine_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, tick: i64, ms: i64, b: const Blend&) {
    let mx, my = mine_at(h, tick);
    let cx = mx;
    let cy = ys(v, my);
    let accent = palettes[b.a][7];
    let pulse = (tick / 8) % 2 == 0;
    glow(c, v, cx, cy, 6 * U, 0xff4030, 26);
    // Spikes turn slowly.
    for k in 8 {
        let a = (k * 128 + tick * 3) % 1024;
        let sx = wave(a + 256) * 3300 / 1024;
        let sy = wave(a) * 3300 / 1024;
        frect(c, v, cx + sx - 400, cy + sy - 400, cx + sx + 400, cy + sy + 400, termcade::rgb(0x9a2a20));
    }
    disc(c, v, cx, cy, MINE_R, termcade::rgb(0x5a1a18));
    disc(c, v, cx, cy, MINE_R * 6 / 10, termcade::rgb(0xc23a2c));
    disc(c, v, cx, cy, MINE_R * 3 / 10, if pulse { termcade::rgb(0xffe27a) } else { termcade::rgb(accent) });
}

fn jaws_art(c: termcade::Canvas&, v: const View&, seed: u64, h: const Hazard&, cam: i64, tick: i64) {
    let close = jaw_close(h, tick);
    let top, bottom = jaw_tips(seed, h, close);
    let warn = jaw_warning(h, tick);
    let flash = warn && (tick / 4) % 2 == 0;
    let body = if flash { termcade::rgb(0xff5a6a) } else { termcade::rgb(0x8a96c8) };
    let edge = if flash { termcade::rgb(0xffd0d0) } else { termcade::rgb(0xe0e8ff) };
    let cv = cave_at(seed, h.x + JAW_W * U / 2);
    let x0 = h.x - cam;
    let x1 = x0 + JAW_W * U;
    if close > 0 {
        frect(c, v, x0, ys(v, cv.ceil - U), x1, ys(v, top - 2 * U), body);
        frect(c, v, x0 + U, ys(v, top - 2 * U), x1 - U, ys(v, top - U), body);
        frect(c, v, x0 + 2 * U, ys(v, top - U), x1 - 2 * U, ys(v, top), edge);
        frect(c, v, x0, ys(v, bottom + 2 * U), x1, ys(v, cv.floor + U), body);
        frect(c, v, x0 + U, ys(v, bottom + U), x1 - U, ys(v, bottom + 2 * U), body);
        frect(c, v, x0 + 2 * U, ys(v, bottom), x1 - 2 * U, ys(v, bottom + U), edge);
    } else if warn {
        frect(c, v, x0, ys(v, cv.ceil - U), x1, ys(v, cv.ceil + U), if flash { termcade::rgb(0xff5a6a) } else { termcade::rgb(0x4a5280) });
        frect(c, v, x0, ys(v, cv.floor - U), x1, ys(v, cv.floor + U), if flash { termcade::rgb(0xff5a6a) } else { termcade::rgb(0x4a5280) });
    }
}

fn gate_art(c: termcade::Canvas&, v: const View&, seed: u64, h: const Hazard&, cam: i64, tick: i64) {
    let cv = cave_at(seed, h.x + GATE_W * U / 2);
    let x0 = h.x - cam;
    let x1 = x0 + GATE_W * U;
    let top = h.y - h.a;
    let bottom = h.y + h.a;
    let beat = (tick / 10) % 2 == 0;
    for k in 12 {
        let y = cv.ceil - U + k * 2 * U;
        if y >= top { break; }
        let stripe = if k % 2 == 0 { termcade::rgb(0xffd166) } else { termcade::rgb(0x3a2a20) };
        frect(c, v, x0, ys(v, y), x1, ys(v, min(y + 2 * U, top)), stripe);
    }
    for k in 12 {
        let y = bottom + k * 2 * U;
        if y >= cv.floor + U { break; }
        let stripe = if k % 2 == 0 { termcade::rgb(0xffd166) } else { termcade::rgb(0x3a2a20) };
        frect(c, v, x0, ys(v, y), x1, ys(v, min(y + 2 * U, cv.floor + U)), stripe);
    }
    let hot = if beat { termcade::rgb(0xffffff) } else { termcade::rgb(0xff8a4a) };
    frect(c, v, x0 - U / 2, ys(v, top - U), x1 + U / 2, ys(v, top), hot);
    frect(c, v, x0 - U / 2, ys(v, bottom), x1 + U / 2, ys(v, bottom + U), hot);
    glow(c, v, x0 + GATE_W * U / 2, ys(v, h.y), 5 * U, 0xffb060, 14);
}

fn wind_art(c: termcade::Canvas&, v: const View&, h: const Hazard&, cam: i64, tick: i64) {
    let x0 = h.x;
    let x1 = h.x + h.b * U;
    frect(c, v, x0, ys(v, 0), x1, ys(v, PH * U), termcade::rgba(0xd2ecff, 10));
    let dir: i64 = if h.a > 0 { 1 } else { -1 };
    for k in 7 {
        let seed = hash(1, 50 + k, h.id);
        let x = x0 + (k * 9 + 3) * U;
        let travel = ((tick * 2 + seed % 40) % 36) * U;
        let y = if dir > 0 { travel } else { PH * U - travel };
        let a = clamp(160 - abs(travel - 18 * U) * 160 / (18 * U), 0, 160);
        let ytop = ys(v, y);
        frect(c, v, x, ytop, x + U, ytop + 2 * U, termcade::rgba(0xe6f4ff, a as u8));
        frect(c, v, x - U, ytop + (if dir > 0 { U } else { 0 }), x, ytop + (if dir > 0 { 2 * U } else { U }), termcade::rgba(0xe6f4ff, a as u8));
        frect(c, v, x + U, ytop + (if dir > 0 { U } else { 0 }), x + 2 * U, ytop + (if dir > 0 { 2 * U } else { U }), termcade::rgba(0xe6f4ff, a as u8));
    }
}

fn gem_art(c: termcade::Canvas&, v: const View&, item: const Item&, tick: i64) {
    let bob = wave(phase_of(tick, 90, item.id * 7)) * U / 3 / 1024;
    let x = item.x;
    let y = ys(v, item.y + bob);
    let spark = (tick / 6 + item.id) % 5 == 0;
    glow(c, v, x, y, 4 * U, 0xffd166, 22);
    frect(c, v, x - U / 2, y - 3 * U / 2, x + U / 2, y + 3 * U / 2, termcade::rgb(0xffd166));
    frect(c, v, x - 3 * U / 2, y - U / 2, x + 3 * U / 2, y + U / 2, termcade::rgb(0xffd166));
    frect(c, v, x - U / 2, y - U / 2, x + U / 2, y + U / 2, if spark { termcade::rgb(0xffffff) } else { termcade::rgb(0xfff2b0) });
}

fn cell_art(c: termcade::Canvas&, v: const View&, item: const Item&, tick: i64) {
    let bob = wave(phase_of(tick, 120, item.id * 5)) * U / 3 / 1024;
    let x = item.x;
    let y = ys(v, item.y + bob);
    glow(c, v, x, y, 6 * U, 0x4ee1a0, 28);
    frect(c, v, x - 3 * U / 2, y - 2 * U, x + 3 * U / 2, y + 2 * U, termcade::rgb(0x0f4a3a));
    frect(c, v, x - U, y - 3 * U / 2, x + U, y + 3 * U / 2, termcade::rgb(0x4ee1a0));
    frect(c, v, x - U / 2, y - U / 2, x + U / 2, y + U / 2, termcade::rgb(0xffffff));
    frect(c, v, x - U / 2, y - 5 * U / 2, x + U / 2, y - 2 * U, termcade::rgb(0x9affd0));
}

// Everything that scrolls with the cave: sky, parallax, rock, wind, hazards and pickups.
fn scene(c: termcade::Canvas&, v: const View&, seed: u64, cam: i64, tick: i64, ms: i64, core: const Core&) {
    sky(c, v, cam);
    far_layer(c, v, seed, cam, 12, 40, 41, 10, 90);
    far_layer(c, v, seed, cam, 30, 44, 23, 8, 170);
    terrain(c, v, seed, cam);
    let first = slot_of(cam) - 3;
    let last = slot_of(cam + vw(v)) + 3;
    for s in first..last + 1 {
        let h = hazard_slot(seed, s);
        if h.kind == NONE { continue; }
        // Positions are world coordinates; subtract the camera into screen space.
        var local = h;
        local.x -= cam;
        if h.kind == WIND { wind_art(c, v, local, cam, tick); }
    }
    let b0 = block_of(cam) - 1;
    let b1 = block_of(cam + vw(v)) + 1;
    for blk in b0..b1 + 1 {
        for k in 6 {
            let item = item_at(seed, blk, k);
            if !item.present || was_taken(core, item.id) { continue; }
            var local = item;
            local.x -= cam;
            if k < 5 { gem_art(c, v, local, tick); } else { cell_art(c, v, local, tick); }
        }
    }
    for s in first..last + 1 {
        let h = hazard_slot(seed, s);
        if h.kind == NONE || h.kind == WIND { continue; }
        var local = h;
        local.x -= cam;
        let b = blend_at(h.x);
        if h.kind == MINE { mine_art(c, v, local, tick, ms, b); }
        else if h.kind == JAWS { jaws_art(c, v, seed, h, cam, tick); }
        else { gate_art(c, v, seed, h, cam, tick); }
    }
}
