namespace gravwell;

import .model;
import .sim;
import .ai;
import termcade;
import std;
import math;

// Drawing. The arena is laid over the whole canvas (letterboxed to its 16:9 shape) and every
// layer draws the same world through fractional logical coordinates: the Braille layer carries
// everything fine and ghostly (stars, orbit guides, the accretion swirl, trails and the
// predicted path), the Sextant layer the solid things (wells, ships, shots, blasts) and the
// HalfBlock layer the HUD and cards.

struct View { s: f64, ox: f64, oy: f64, k: f64, ms: i64 }

fn view_for(c: termcade::Canvas&, ms: i64) -> View {
    let s = min(c.width / W, c.height / H);
    // Ships never draw smaller than a few pixels long, so a small terminal keeps readable craft.
    let k = max(1.0, 2.3 / (4.4 * s));
    return View { s, (c.width - W * s) / 2.0, (c.height - H * s) / 2.0, k, ms };
}

fn vx(v: View, x: f64) -> f64 { return v.ox + x * v.s; }
fn vy(v: View, y: f64) -> f64 { return v.oy + y * v.s; }

fn px(hex: u32) -> termcade::Pixel { return termcade::rgb(hex); }

// A solid colour a fraction `t` (0 to 1) of the way from the space background to `hex`, for
// layers that cannot blend.
fn dim(hex: u32, t: f64) -> termcade::Pixel {
    return termcade::solid(termcade::mix(px(0x090b14), px(hex), clamp((t * 256.0) as! i32, 0, 256)));
}

fn tone(a: u32, b: u32, t: f64) -> termcade::Pixel {
    return termcade::solid(termcade::mix(px(a), px(b), clamp((t * 256.0) as! i32, 0, 256)));
}

fn hash(n: i64) -> i64 {
    var h = (n * 2654435761 + 40503) & 0x7fffffff;
    h = (h ^ (h >> 13)) * 1274126177 & 0x7fffffff;
    return h ^ (h >> 16);
}

// ---- Primitives on any layer ----

// A filled triangle through the layer's own device pixels, so it is as crisp as the layer allows.
fn fill_tri(c: termcade::Canvas&, ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64, color: termcade::Pixel) {
    let fx = (c.scale * c.px_w) as f64;
    let fy = (c.scale * c.px_h) / 2.0;
    let left = termcade::dev_xf(c, min(ax, min(bx, cx))) - 1;
    let right = termcade::dev_xf(c, max(ax, max(bx, cx))) + 1;
    let top = termcade::dev_yf(c, min(ay, min(by, cy))) - 1;
    let bottom = termcade::dev_yf(c, max(ay, max(by, cy))) + 1;
    let d = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    if abs(d) < 0.000001 { return; }
    for v in top..bottom + 1 {
        let ly = (v + c.origin_y * c.px_h + 0.5) / fy - c.dy;
        for u in left..right + 1 {
            let lx = (u + c.origin_x * c.px_w + 0.5) / fx - c.dx;
            let w0 = ((by - cy) * (lx - cx) + (cx - bx) * (ly - cy)) / d;
            let w1 = ((cy - ay) * (lx - cx) + (ax - cx) * (ly - cy)) / d;
            if w0 >= 0.0 && w1 >= 0.0 && w0 + w1 <= 1.0 { termcade::surface_draw(c.surface, u, v, color); }
        }
    }
}

// Dots around a circle (for guides): `count` evenly spaced points, `phase` turns them.
fn dotted_ring(c: termcade::Canvas&, cx: f64, cy: f64, r: f64, count: i32, phase: f64, color: termcade::Pixel) {
    for i: i32 in count {
        let a = phase + i * TAU / count;
        termcade::spark(c, cx + cos(a) * r, cy + sin(a) * r, color);
    }
}

// ---- Space (Braille) ----

fn stars(c: termcade::Canvas&, v: View) {
    let w = c.width;
    let h = c.height;
    // Fixed stars in arena space, so they never swim when the terminal changes size.
    for i: i32 in 150 {
        let hh = hash(i * 7 + 3);
        let x = (hh % 1000) / 1000.0 * W;
        let y = (hh / 1000 % 1000) / 1000.0 * H;
        let tw = ((v.ms / 450 + hh) % 7) == 0;
        let level = if tw { 0.85 } else { 0.28 + (hh / 7 % 5) * 0.07 };
        let color: u32 = if hh % 5 == 0 { 0xffd9a8 } else if hh % 3 == 0 { 0xaecbff } else { 0xc8d0ff };
        termcade::spark(c, vx(v, x), vy(v, y), dim(color, level));
    }
}

fn arena_frame(c: termcade::Canvas&, v: View, r: const Run&) {
    // Soft corner marks show where the arena wraps.
    let m = dim(0x3b4a8a, 0.9);
    let l = 4.0 * v.s * 2.0;
    for corner: i32 in 4 {
        let x = if corner % 2 == 0 { vx(v, 0.0) } else { vx(v, W) - 0.5 };
        let y = if corner < 2 { vy(v, 0.0) } else { vy(v, H) - 0.5 };
        let dx = if corner % 2 == 0 { l } else { -l };
        let dy = if corner < 2 { l } else { -l };
        termcade::line_f(c, x, y, x + dx, y, m);
        termcade::line_f(c, x, y, x, y + dy, m);
    }
}

fn swirl(c: termcade::Canvas&, v: View, wx: f64, wy: f64, kill: f64, sudden: bool) {
    let cx = vx(v, wx);
    let cy = vy(v, wy);
    let spin = v.ms / 1000.0;
    for arm: i32 in 3 {
        for k: i32 in 64 {
            let t = k / 64.0;
            let a = arm * TAU / 3.0 + spin * (2.4 - t * 1.7) + t * 3.6;
            let r = (kill + 1.2 + t * t * 15.0 + t * 3.0) * v.s;
            let hot:  u32 = if sudden { 0xffd0a0 } else { 0xfff1d6 };
            let mid:  u32 = if sudden { 0xff4a3a } else { 0xff5fd2 };
            let cold: u32 = if sudden { 0x7a1030 } else { 0x4a2a9e };
            let color = if t < 0.35 { tone(hot, mid, t / 0.35) } else { tone(mid, cold, (t - 0.35) / 0.65) };
            termcade::spark(c, cx + cos(a) * r, cy + sin(a) * r * 0.92, color);
            // A second, offset dot thickens the inner arms.
            if t < 0.5 { termcade::spark(c, cx + cos(a + 0.05) * (r + 0.4), cy + sin(a + 0.05) * (r + 0.4) * 0.92, color); }
        }
    }
}

fn orbit_guides(c: termcade::Canvas&, v: View, r: const Run&) {
    let color = dim(0x2c3a78, 0.8);
    for i: i32 in r.well_count {
        let w = r.wells[i];
        let radius: f64 = if r.arena == A_TWIN { 26.0 } else { 28.0 };
        dotted_ring(c, vx(v, w.x), vy(v, w.y), radius * v.s, 48, 0.0, color);
    }
    if r.arena == A_RING {
        dotted_ring(c, vx(v, W / 2.0), vy(v, H / 2.0), rock_orbit(0) * v.s, 90, 0.0, dim(0x4a3a68, 0.7));
    }
}

fn veil(c: termcade::Canvas&, v: View, r: const Run&) {
    for cloud: i32 in 2 {
        let cx = VEIL_X[cloud];
        let cy = VEIL_Y[cloud];
        for i: i32 in 230 {
            let hh = hash(i * 13 + cloud * 977);
            let a = (hh % 628) / 100.0 + v.ms / 9000.0 * (if hh % 2 == 0 { 1.0 } else { -1.0 });
            let d = sqrt((hh / 628 % 1000) / 1000.0) * VEIL_R;
            let shade = 0.25 + (hh / 31 % 6) * 0.07;
            let color: u32 = if hh % 3 == 0 { 0x6a4fd0 } else if hh % 3 == 1 { 0x3a8fb0 } else { 0x8a5fc0 };
            termcade::spark(c, vx(v, cx + cos(a) * d), vy(v, cy + sin(a) * d * 0.9), dim(color, shade));
        }
    }
}

// ---- Things (Sextant) ----

fn well_core(c: termcade::Canvas&, v: View, wx: f64, wy: f64, kill: f64, sudden: bool) {
    let cx = vx(v, wx);
    let cy = vy(v, wy);
    let r = kill * v.s;
    let pulse = 0.5 + 0.5 * sin(v.ms / 260.0);
    termcade::fill_circle(c, cx, cy, r + 0.45, if sudden { px(0x7a1030) } else { px(0x6a2fb0) });
    termcade::fill_circle(c, cx, cy, r, px(0x010208));
    termcade::ring(c, cx, cy, r + 0.2, if sudden { tone(0xff6a4a, 0xffffff, pulse * 0.3) } else { tone(0xd9a8ff, 0xffffff, pulse * 0.4) });
}

fn ship_pts(x: f64, y: f64, ang: f64, k: f64, s: f64, out: f64[8]&) {
    let u = s * k;
    let ca = cos(ang);
    let sa = sin(ang);
    // Local points: nose, left wing, tail notch, right wing.
    let lx: f64[4] = [4.6, -3.2, -1.6, -3.2];
    let ly: f64[4] = [0.0, -2.9, 0.0, 2.9];
    for i: i32 in 4 {
        out[i * 2] = x + (lx[i] * ca - ly[i] * sa) * u;
        out[i * 2 + 1] = y + (lx[i] * sa + ly[i] * ca) * u;
    }
}

// A dart-shaped ship: dark body, bright team-coloured edge, white cockpit and an engine flame.
fn draw_ship(c: termcade::Canvas&, v: View, x: f64, y: f64, ang: f64, color: u32, burn: bool, turn: i32, glow: i32) {
    var p: f64[8] = [0.0; 8];
    ship_pts(vx(v, x), vy(v, y), ang, v.k, v.s, p);
    let cx = vx(v, x);
    let cy = vy(v, y);
    let u = v.s * v.k;
    if burn {
        let flick = 0.7 + 0.5 * ((v.ms / 40 + (x * 7.0) as! i64) % 3) / 2.0;
        let bx = cx - cos(ang) * 1.6 * u;
        let by = cy - sin(ang) * 1.6 * u;
        let ex = cx - cos(ang) * (4.2 + 3.6 * flick) * u;
        let ey = cy - sin(ang) * (4.2 + 3.6 * flick) * u;
        fill_tri(c, bx + cos(ang + 1.57) * 1.1 * u, by + sin(ang + 1.57) * 1.1 * u, bx - cos(ang + 1.57) * 1.1 * u, by - sin(ang + 1.57) * 1.1 * u, ex, ey, px(0xff8a2a));
        fill_tri(c, bx + cos(ang + 1.57) * 0.5 * u, by + sin(ang + 1.57) * 0.5 * u, bx - cos(ang + 1.57) * 0.5 * u, by - sin(ang + 1.57) * 0.5 * u,
            cx - cos(ang) * (3.2 + 2.0 * flick) * u, cy - sin(ang) * (3.2 + 2.0 * flick) * u, px(0xfff0b0));
    }
    // Attitude jets: a tiny puff on the side opposite the turn.
    if turn != 0 {
        let side = ang + (if turn > 0 { -1.0 } else { 1.0 }) * 1.2;
        termcade::fill_circle(c, cx + cos(side) * 3.4 * u, cy + sin(side) * 3.4 * u, 0.35 * max(1.0, u), px(0xdde8ff));
    }
    let body = termcade::mix(px(color), px(0x05060f), 150);
    fill_tri(c, p[0], p[1], p[2], p[3], p[4], p[5], body);
    fill_tri(c, p[0], p[1], p[4], p[5], p[6], p[7], body);
    let edge = if glow > 0 { px(0xffffff) } else { px(color) };
    termcade::line_f(c, p[0], p[1], p[2], p[3], edge);
    termcade::line_f(c, p[0], p[1], p[6], p[7], edge);
    termcade::line_f(c, p[2], p[3], p[4], p[5], termcade::mix(px(color), px(0x05060f), 90));
    termcade::line_f(c, p[6], p[7], p[4], p[5], termcade::mix(px(color), px(0x05060f), 90));
    termcade::fill_circle(c, cx + cos(ang) * 0.9 * u, cy + sin(ang) * 0.9 * u, 0.55 * max(1.0, u * 0.8), px(0xffffff));
}

fn draw_shield(c: termcade::Canvas&, v: View, x: f64, y: f64, ticks: i32) {
    if ticks < 120 && (ticks / 6) % 2 == 0 { return; }
    let pulse = 0.5 + 0.5 * sin(v.ms / 130.0);
    termcade::ring(c, vx(v, x), vy(v, y), 4.6 * v.s * v.k + 0.4, tone(0x3ad07a, 0xb8ffd8, pulse));
}

fn draw_rock(c: termcade::Canvas&, v: View, wx: f64, wy: f64, size: f64, seed: i32) {
    let cx = vx(v, wx);
    let cy = vy(v, wy);
    let r = size * v.s * max(1.0, v.k * 0.8);
    termcade::fill_circle(c, cx, cy, r + 0.3, px(0x14172c));
    termcade::fill_ellipse(c, cx, cy, r, r * 0.9, px(0x6d7399));
    termcade::fill_ellipse(c, cx - r * 0.2, cy - r * 0.2, r * 0.5, r * 0.4, px(0x9aa2c8));
    termcade::fill_circle(c, cx + r * 0.3, cy + r * 0.25, r * 0.22, px(0x3c4266));
}

fn draw_mine(c: termcade::Canvas&, v: View, m: const Mine&) {
    let cx = vx(v, m.x);
    let cy = vy(v, m.y);
    let armed = m.age >= MINE_ARM;
    let blink = (v.ms / (if armed { 160 } else { 320 })) % 2 == 0;
    let body = px(if armed { then_color(blink) } else { 0x6a7399 });
    let r = 1.3 * v.s * max(1.0, v.k * 0.9);
    termcade::fill_circle(c, cx, cy, r + 0.3, px(0x05060f));
    termcade::fill_circle(c, cx, cy, r, body);
    // Spikes.
    for i: i32 in 4 {
        let a = i * PI / 2.0 + PI / 4.0 + m.age * 0.02;
        termcade::line_f(c, cx + cos(a) * r, cy + sin(a) * r, cx + cos(a) * (r + 0.8), cy + sin(a) * (r + 0.8), body);
    }
}

fn then_color(blink: bool) -> u32 { return if blink { 0xff4a3a } else { 0xffb347 }; }

fn draw_pick(c: termcade::Canvas&, v: View, p: const Pick&) {
    if p.age > 9 * TPS && (p.age / 5) % 2 == 0 { return; }
    let cx = vx(v, p.x);
    let cy = vy(v, p.y);
    let color: u32 = PICK_COLORS[p.kind];
    let r = 2.4 * v.s * max(1.0, v.k * 0.9);
    let bob = 0.5 + 0.5 * sin(v.ms / 200.0);
    termcade::fill_circle(c, cx, cy, r + 0.5, px(0x05060f));
    termcade::fill_circle(c, cx, cy, r, tone(color, 0xffffff, bob * 0.25));
    termcade::fill_circle(c, cx, cy, r * 0.55, px(0x0b0e26));
}

fn draw_boom(c: termcade::Canvas&, v: View, b: const Boom&) {
    let t = b.age / (b.total * 1.0);
    let cx = vx(v, b.x);
    let cy = vy(v, b.y);
    let r = b.radius * v.s * termcade::ease_out_cubic(t);
    if b.kind == 0 || b.kind == 1 {
        if t < 0.25 { termcade::fill_circle(c, cx, cy, r * 0.9, tone(0xffffff, b.color, t * 4.0)); }
        termcade::ring(c, cx, cy, r, tone(b.color, 0xffffff, 1.0 - t));
        if t < 0.6 { termcade::ring(c, cx, cy, r * 0.65, px(b.color)); }
    } else if b.kind == 3 {
        termcade::ring(c, cx, cy, r, tone(b.color, 0xffffff, 1.0 - t));
    } else {
        // Jump flash: the ring collapses onto the point.
        let rr = b.radius * v.s * (1.0 - t);
        termcade::ring(c, cx, cy, rr, tone(b.color, 0xffffff, t));
        if t < 0.3 { termcade::fill_circle(c, cx, cy, 1.4 * v.s * 2.0, px(0xffffff)); }
    }
}

// ---- The world ----

fn ship_visible(r: const Run&, i: i32) -> bool {
    let s = r.ships[i];
    return s.alive && s.jump_t == 0;
}

// Ships inside a nebula cannot be seen, only the glow of their engines.
fn ship_hidden(r: const Run&, i: i32) -> bool {
    return in_veil(r, r.ships[i].x, r.ships[i].y);
}

fn predicted_path(g: const Game&, space: termcade::Canvas&, v: View, i: i32) {
    let r .= g.run;
    let s = r.ships[i];
    if !ship_visible(r, i) || r.phase != Phase.Fight { return; }
    var path = Path { [0.0; 100], [0.0; 100] };
    coast_path(r, s.x, s.y, s.vx, s.vy, path);
    var lastx = s.x;
    var lasty = s.y;
    for k: i32 in 72 {
        // Dots every few ticks, fading away; a wrap leaves a gap rather than a long line.
        if k % 4 != 3 { continue; }
        let fade = 0.55 * (1.0 - k / 78.0);
        termcade::spark(space, vx(v, path.x[k]), vy(v, path.y[k]), dim(SHIP_COLOR[i], fade));
    }
}

fn draw_world(g: const Game&, space: termcade::Canvas&, things: termcade::Canvas&, v: View, showing_ships: bool) {
    let r .= g.run;
    let sudden = r.tick > SUDDEN_AT && (r.phase == Phase.Fight || r.phase == Phase.RoundEnd);
    let kill = kill_radius(r);
    // Space.
    stars(space, v);
    arena_frame(space, v, r);
    orbit_guides(space, v, r);
    if r.arena == A_VEIL { veil(space, v, r); }
    for i: i32 in r.well_count { swirl(space, v, r.wells[i].x, r.wells[i].y, kill, sudden); }
    if showing_ships { for i: i32 in 2 { predicted_path(g, space, v, i); } }
    for k: i32 in r.shots.len as i32 {
        let s = r.shots[k];
        let n = s.trail_len;
        var px0 = vx(v, s.x);
        var py0 = vy(v, s.y);
        var prev_x = s.x;
        var prev_y = s.y;
        var j: i32 = n - 1;
        while j >= 0 {
            let tx = s.trail[j * 2];
            let ty = s.trail[j * 2 + 1];
            // Skip the segment across a wrap.
            if abs(tx - prev_x) < W / 2.0 && abs(ty - prev_y) < H / 2.0 {
                let fade = 0.9 * (1.0 - (n - 1 - j) / (n + 1.0));
                termcade::line_f(space, vx(v, prev_x), vy(v, prev_y), vx(v, tx), vy(v, ty), dim(SHIP_COLOR[s.owner], fade));
            }
            prev_x = tx;
            prev_y = ty;
            j--;
        }
    }
    for i: i32 in r.mines.len as i32 {
        let m = r.mines[i];
        if m.age >= MINE_ARM { dotted_ring(space, vx(v, m.x), vy(v, m.y), MINE_TRIGGER * v.s, 14, v.ms / 700.0, dim(0xff6a4a, 0.55)); }
    }
    // Things.
    for i: i32 in r.well_count { well_core(things, v, r.wells[i].x, r.wells[i].y, kill, sudden); }
    if r.arena == A_RING { for i: i32 in ROCKS { draw_rock(things, v, rock_x(r, i), rock_y(r, i), rock_size(i), i); } }
    for i: i32 in r.picks.len as i32 { draw_pick(things, v, r.picks[i]); }
    for i: i32 in r.mines.len as i32 { draw_mine(things, v, r.mines[i]); }
    for i: i32 in r.shots.len as i32 {
        let s = r.shots[i];
        let cx = vx(v, s.x);
        let cy = vy(v, s.y);
        let rr = 0.75 * max(1.0, v.s * 1.1);
        termcade::fill_circle(things, cx, cy, rr + 0.3, px(SHIP_COLOR[s.owner]));
        termcade::fill_circle(things, cx, cy, rr, px(0xffffff));
    }
    if showing_ships {
        for i: i32 in 2 {
            let s = r.ships[i];
            if !ship_visible(r, i) { continue; }
            if ship_hidden(r, i) {
                // A faint dot, and the engine's glimmer.
                termcade::fill_circle(things, vx(v, s.x), vy(v, s.y), 0.55, dim(SHIP_COLOR[i], 0.5));
                if s.burn > 0 { termcade::fill_circle(things, vx(v, s.x - cos(s.ang) * 3.0), vy(v, s.y - sin(s.ang) * 3.0), 0.5, px(0xffb070)); }
                continue;
            }
            draw_ship(things, v, s.x, s.y, s.ang, SHIP_COLOR[i], s.burn > 0, s.turn, s.flash);
            if s.shield > 0 { draw_shield(things, v, s.x, s.y, s.shield); }
            if s.arrive > 0 { termcade::ring(things, vx(v, s.x), vy(v, s.y), (1.0 - s.arrive / 24.0) * 7.0 * v.s + 1.0, px(SHIP_COLOR[i])); }
        }
    }
    for i: i32 in r.booms.len as i32 { draw_boom(things, v, r.booms[i]); }
    // Blast particles go on the things layer; a dimmer scatter of them on the space layer.
    termcade::fx_draw_particles(g.fx, things, v.s, v.s, v.oy, 0.75, v.ox);
    termcade::fx_draw_particles(g.fx, space, v.s, v.s, v.oy, 0.5, v.ox);
}

// ---- HUD ----

fn label_style(hex: u32, bold: bool = false) -> termcade::Style { return termcade::label_color(hex, bold); }

fn pips(c: termcade::Canvas&, x: i32, y: i32, count: i32, total: i32, color: u32, dir: i32) {
    for i: i32 in total {
        let at = x + dir * i * 4;
        if i < count { termcade::fill_rect(c, at, y, 3, 3, px(color)); termcade::fill_rect(c, at + 1, y + 1, 1, 1, px(0xffffff)); }
        else { termcade::fill_rect(c, at, y, 3, 3, px(0x1b2142)); termcade::fill_rect(c, at + 1, y + 1, 1, 1, px(0x090b14)); }
    }
}

fn name_of(r: const Run&, i: i32) -> const u8[:] {
    if r.mode == M_SOLO { return if i == 0 { "YOU" } else { "CPU" }; }
    return if i == 0 { "P1" } else { "P2" };
}

fn side_hud(g: const Game&, hud: termcade::Canvas&, i: i32) {
    let r .= g.run;
    let s = r.ships[i];
    let color = SHIP_COLOR[i];
    let right = i == 1;
    let w = hud.width;
    let edge = if right { w - 2 } else { 2 };
    let hs: i32 = if w >= 150 { 2 } else { 1 };
    let digit = str(r.wins[i]);
    // Score, big, with round pips beside it.
    let dw = termcade::text_width_px(digit, hs);
    let dx = if right { edge - dw } else { edge };
    termcade::text_px_shadow(hud, dx, 1, digit, px(color), px(0x05060f), hs);
    let pip_x = if right { dx - 5 - 2 } else { dx + dw + 4 };
    for k: i32 in ROUNDS_TO_WIN {
        let at = pip_x + (if right { -k * 4 } else { k * 4 });
        let on = k < r.wins[i];
        termcade::fill_rect(hud, at, 2, 3, 3, px(if on { color } else { 0x1b2142 }));
        if on { termcade::fill_rect(hud, at + 1, 3, 1, 1, px(0xffffff)); }
    }
    // Ammo ticks under the pips.
    for k: i32 in MAX_AMMO {
        let at = pip_x + (if right { -k * 3 } else { k * 3 });
        termcade::fill_rect(hud, at, 6, 2, 2, px(if k < s.ammo { then_ammo(s) } else { 0x1b2142 }));
    }
    // Name and counters as text.
    let status: u8[>..] = str(name_of(r, i), "  J", s.jumps, " M", s.mines);
    var extra: u8[>..] = [];
    if s.shield > 0 { extra.append(" SHIELD"); }
    if s.rapid > 0 { extra.append(" RAPID"); }
    let text: u8[>..] = str(status, extra);
    let tw = termcade::text_width(text) as i32;
    termcade::label(hud, if right { w - 2 - tw } else { 2 }, 5 * hs + 3, text, label_style(color, true));
}

fn then_ammo(s: const Ship&) -> u32 { return if s.rapid > 0 { 0xfff176 } else { 0xdde8ff }; }

fn banner(hud: termcade::Canvas&, text: const u8[:], sub: const u8[:], color: u32, size: i32, y: i32) {
    let cx = hud.width / 2;
    termcade::text_px_shadow(hud, cx - termcade::text_width_px(text, size) / 2, y, text, px(color), px(0x05060f), size);
    if sub.len > 0 { termcade::label_centered(hud, cx, y + 5 * size + 3, sub, label_style(0xdde3f5, false)); }
}

fn shade(hud: termcade::Canvas&, amount: i32) { termcade::dim_other_layers(hud, px(0x03040a), amount); }

fn fight_hud(g: const Game&, hud: termcade::Canvas&, v: View) {
    let r .= g.run;
    side_hud(g, hud, 0);
    side_hud(g, hud, 1);
    let cx = hud.width / 2;
    let top: u8[>..] = str("ROUND ", r.round + 1);
    termcade::label_centered(hud, cx, 0, top, label_style(0xdde3f5, true));
    termcade::label_centered(hud, cx, 2, ARENA_NAMES[r.arena], label_style(0x7a86c8));
    // Teaching labels over the ships while the round is about to start.
    if r.phase == Phase.Countdown {
        for i: i32 in 2 {
            let s = r.ships[i];
            let hint: const u8[:] = if i == 0 { "A D · W · F G S" } else { "← → · ↑ · . / ↓" };
            let x = (vx(v, s.x)) as! i32;
            let y = (vy(v, s.y)) as! i32 + 5;
            termcade::label_centered(hud, clamp(x, 10, hud.width - 10), y, str(name_of(r, i)), label_style(SHIP_COLOR[i], true));
            termcade::label_centered(hud, clamp(x, 10, hud.width - 10), y + 2, hint, label_style(SHIP_COLOR[i], false));
        }
    }
    for k: i32 in r.picks.len as i32 {
        let p = r.picks[k];
        termcade::label_centered(hud, vx(v, p.x) as! i32, vy(v, p.y) as! i32 + 4, PICK_NAMES[p.kind], label_style(PICK_COLORS[p.kind], false));
    }
    if r.phase == Phase.Fight || r.phase == Phase.RoundEnd {
        let warn = SUDDEN_AT - 5 * TPS;
        if r.tick > warn && r.tick < SUDDEN_AT + 2 * TPS && (r.tick / 20) % 2 == 0 {
            termcade::label_centered(hud, cx, hud.height - 3, "THE WELL IS HUNGRY", label_style(0xff6a4a, true));
        } else if r.tick >= SUDDEN_AT + 2 * TPS && (r.tick / 30) % 3 != 0 {
            termcade::label_centered(hud, cx, hud.height - 3, "SUDDEN DEATH · THE HORIZON RISES", label_style(0xff6a4a, true));
        }
    }
    if r.tap_mode && r.phase == Phase.Fight && r.tick < 6 * TPS {
        termcade::label_centered(hud, cx, hud.height - 5, "No key releases here: tap mode", label_style(0xffd166, false));
    }
}

fn countdown_text(r: const Run&) -> u8[>..] {
    let left = count_ticks(r) - r.phase_t;
    let n = left * 3 / count_ticks(r) + 1;
    return str(clamp(n, 1, 3));
}

fn round_banner(r: const Run&) -> u8[>..] {
    if r.winner == 2 { return str("DRAW"); }
    return str(name_of(r, r.winner), " SCORES");
}

fn cause_text(cause: i32) -> const u8[:] {
    return match cause { 1 => "shot down", 2 => "mined", 3 => "fell into the well", 4 => "hit a rock", 5 => "hyperspace failed", 6 => "swallowed by the horizon", _ => "" };
}

fn menu_card(g: const Game&, hud: termcade::Canvas&) {
    let r .= g.run;
    shade(hud, 120);
    let w = hud.width;
    let h = hud.height;
    let cx = w / 2;
    let size: i32 = if w >= 170 { 3 } else { 2 };
    let top = max(2, (h - 60) / 3);
    let title_w = termcade::text_width_px("GRAVWELL", size);
    var x0 = cx - title_w / 2;
    // The title bends a little around an invisible well.
    termcade::text_px_shadow(hud, x0, top, "GRAVWELL", px(0xe8d6ff), px(0x3a1a6a), size);
    termcade::label_centered(hud, cx, top + 5 * size + 3, "a duel at the edge of the event horizon", label_style(0x9aa4d6));
    var row = (top + 5 * size + 10) / 2 * 2;
    let rows = menu_rows(r);
    for slot: i32 in rows {
        let kind = row_kind(r, slot);
        let chosen = slot == r.row;
        let accent: u32 = if chosen { 0xffd166 } else { 0x8a93b8 };
        var line: u8[>..] = [];
        if kind == 0 {
            line = str(if chosen { "› " } else { "  " }, "MODE    ", if r.mode == M_VERSUS { "[VERSUS]  solo " } else { " versus  [SOLO]" });
        } else if kind == 1 {
            line = str(if chosen { "› " } else { "  " }, "LEVEL   ", if r.level == D_EASY { "[EASY]" } else { " easy " }, " ",
                if r.level == D_NORMAL { "[NORMAL]" } else { " normal " }, " ", if r.level == D_HARD { "[HARD]" } else { " hard " });
        } else if kind == 2 {
            let which: u8[>..] = if r.pick == 0 { str("[ROTATE]") } else { str("[", ARENA_NAMES[r.pick - 1], "]") };
            line = str(if chosen { "› " } else { "  " }, "ARENA   ", which);
        } else {
            line = str(if chosen { "› " } else { "  " }, "START");
        }
        termcade::label_centered(hud, cx, row, line, label_style(accent, chosen));
        row += 2;
    }
    row += 2;
    let blurb: const u8[:] = if r.pick == 0 { "Arenas rotate each round: well, twins, wanderer, rocks, veil." } else { ARENA_BLURB[r.pick - 1] };
    termcade::label_centered(hud, cx, row, blurb, label_style(0x7a86c8));
    row += 2;
    if r.mode == M_SOLO {
        let best = hud.bests[level_category(r.level)];
        termcade::label_centered(hud, cx, row, str("Best streak on ", LEVEL_NAMES[r.level], "  ", best), label_style(0xffd166));
    } else {
        termcade::label_centered(hud, cx, row, "First to 5 rounds · two pilots, one keyboard", label_style(0xffd166));
    }
    termcade::label_centered(hud, cx, h - 3, "↑↓ select · ←→ change · Enter start", label_style(0xdde3f5));
}

// One player's key panel: each key lights while held.
fn key_panel(r: const Run&, hud: termcade::Canvas&, x: i32, y: i32, set: i32, color: u32, title: const u8[:]) {
    termcade::label(hud, x, y, title, label_style(color, true));
    let names: const u8[:][6] = if set == 0 { ["A", "D", "W", "F", "G", "S"] } else { ["←", "→", "↑", ".", "/", "↓"] };
    let what:  const u8[:][6] = ["turn left", "turn right", "thrust", "shoot", "mine", "jump"];
    var lines: i32 = 0;
    for slot: i32 in SLOTS {
        let lit = (r.lamps & key_for(set, slot)) != 0;
        let text: u8[>..] = str(if lit { "[" } else { " " }, names[slot], if lit { "]" } else { " " }, "  ", what[slot]);
        termcade::label(hud, x, y + 2 + lines * 2, text, label_style(if lit { 0xffffff } else { color }, lit));
        lines++;
    }
}

fn brief_card(g: const Game&, hud: termcade::Canvas&) {
    let r .= g.run;
    shade(hud, 150);
    let w = hud.width;
    let h = hud.height;
    let cx = w / 2;
    let top = max(1, (h - 40) / 3);
    banner(hud, "CONTROLS", "", 0xe8d6ff, 1, top);
    let y = top + 8;
    let left = max(2, cx - 33);
    key_panel(r, hud, left, y, 0, COLOR_P1, if r.mode == M_SOLO { "YOU (either set)" } else { "PLAYER 1" });
    key_panel(r, hud, cx + 8, y, 1, COLOR_P2, if r.mode == M_SOLO { "YOU (either set)" } else { "PLAYER 2" });
    let notes = y + 16;
    termcade::label_centered(hud, cx, notes, "Thrust fights the well. Shots and mines bend with it too.", label_style(0x9aa4d6));
    termcade::label_centered(hud, cx, notes + 2, str("Jump: ", START_JUMPS, " per round, one in ", JUMP_RISK, " fails. Mines hurt you as well."), label_style(0x9aa4d6));
    if r.mode == M_SOLO {
        termcade::label_centered(hud, cx, notes + 4, str("CPU ", LEVEL_NAMES[r.level], " · win to start a streak"), label_style(0xffd166));
    } else {
        termcade::label_centered(hud, cx, notes + 4, "First to 5 rounds wins the match", label_style(0xffd166));
    }
    if r.tap_mode {
        termcade::label_centered(hud, cx, notes + 6, "Key releases not reported: tap mode (kitty-style terminals play best)", label_style(0xff9a3d));
    }
    termcade::label_centered(hud, cx, h - 3, "Enter fight · M menu", label_style(0xdde3f5, true));
}

fn stat_row(hud: termcade::Canvas&, y: i32, name: const u8[:], a: const u8[:], b: const u8[:], left: i32, right: i32, center: i32) {
    termcade::label_centered(hud, center, y, name, label_style(0x7a86c8));
    termcade::label_centered(hud, left, y, a, label_style(COLOR_P1, true));
    termcade::label_centered(hud, right, y, b, label_style(COLOR_P2, true));
}

fn results_card(g: const Game&, hud: termcade::Canvas&) {
    let r .= g.run;
    shade(hud, 175);
    let w = hud.width;
    let h = hud.height;
    let cx = w / 2;
    let champion_color = if r.champion == 0 { COLOR_P1 } else { COLOR_P2 };
    let top = max(1, (h - 46) / 3);
    let headline: u8[>..] = str(name_of(r, r.champion), if r.mode == M_SOLO && r.champion == 0 { " WIN" } else if r.mode == M_SOLO { " WINS" } else { " WINS" });
    banner(hud, headline, str(r.wins[0], " - ", r.wins[1], "  ·  ", r.match_ticks / TPS, " s in the fight"), champion_color, 1, top);
    let left = cx - 22;
    let right = cx + 22;
    var y = top + 12;
    stat_row(hud, y, "", name_of(r, 0), name_of(r, 1), left, right, cx);
    y += 2;
    let s0 = r.stats[0];
    let s1 = r.stats[1];
    let acc0 = if s0.shots == 0 { 0 } else { s0.hits * 100 / s0.shots };
    let acc1 = if s1.shots == 0 { 0 } else { s1.hits * 100 / s1.shots };
    stat_row(hud, y, "rounds", str(r.wins[0]), str(r.wins[1]), left, right, cx); y += 2;
    stat_row(hud, y, "accuracy", str(acc0, "%"), str(acc1, "%"), left, right, cx); y += 2;
    stat_row(hud, y, "shots fired", str(s0.shots), str(s1.shots), left, right, cx); y += 2;
    stat_row(hud, y, "kills by shot", str(s0.kills_shot), str(s1.kills_shot), left, right, cx); y += 2;
    stat_row(hud, y, "kills by mine", str(s0.kills_mine), str(s1.kills_mine), left, right, cx); y += 2;
    stat_row(hud, y, "well kills", str(s0.kills_well), str(s1.kills_well), left, right, cx); y += 2;
    stat_row(hud, y, "mines laid", str(s0.mines), str(s1.mines), left, right, cx); y += 2;
    stat_row(hud, y, "jumps", str(s0.jumps), str(s1.jumps), left, right, cx); y += 2;
    stat_row(hud, y, "power-ups", str(s0.picks), str(s1.picks), left, right, cx); y += 2;
    stat_row(hud, y, "longest round", str(s0.longest / TPS, " s"), str(s1.longest / TPS, " s"), left, right, cx); y += 2;
    y += 1;
    if r.mode == M_SOLO {
        let best = hud.bests[level_category(r.level)];
        if r.champion == 0 {
            termcade::label_centered(hud, cx, y, str("STREAK ", r.streak, " · best ", max(best, r.streak)), label_style(0xffd166, true));
            termcade::label_centered(hud, cx, h - 3, "Enter next opponent · M menu · Esc library", label_style(0xdde3f5, true));
        } else {
            termcade::label_centered(hud, cx, y, str("Streak ended at ", r.streak, " · best ", best, if r.streak > 0 && r.streak >= best { "  NEW BEST" } else { "" }), label_style(0xffd166, true));
            termcade::label_centered(hud, cx, h - 3, "Enter new streak · M menu · Esc library", label_style(0xdde3f5, true));
        }
    } else {
        termcade::label_centered(hud, cx, h - 3, "Enter rematch · M menu · Esc library", label_style(0xdde3f5, true));
    }
}

// The title screen shows two ships orbiting the arena's well, so the scene is alive behind the card.
fn demo_ships(g: const Game&, things: termcade::Canvas&, v: View) {
    let r .= g.run;
    let t = v.ms / 1000.0;
    for i: i32 in 2 {
        let a = t * 0.55 * (if i == 0 { 1.0 } else { -1.0 }) + i * PI;
        let rad = 30.0 + 4.0 * sin(t * 0.7 + i);
        let x = r.wells[0].x + cos(a) * rad;
        let y = r.wells[0].y + sin(a) * rad * 0.9;
        let dir = if i == 0 { 1.0 } else { -1.0 };
        draw_ship(things, v, x, y, a + dir * (PI / 2.0), SHIP_COLOR[i], true, 0, 0);
    }
}

fn draw(g: const Game&, c: termcade::Canvas&) {
    let r .= g.run;
    let dx, dy = termcade::shake_offset(g.fx);
    c.dx = dx;
    c.dy = dy;
    var space = termcade::layer(c, 0);
    var things = termcade::layer(c, 1);
    let v = view_for(c, c.ms);
    let menu = r.phase == Phase.Menu || r.phase == Phase.Brief;
    draw_world(g, space, things, v, !menu);
    if menu { demo_ships(g, things, v); }
    c.dx = 0;
    c.dy = 0;
    var hud = termcade::layer(c, 2);
    hud.dx = 0;
    hud.dy = 0;
    if !menu && r.phase != Phase.MatchEnd { fight_hud(g, hud, v); }
    match r.phase {
        Menu => { menu_card(g, hud); },
        Brief => { brief_card(g, hud); },
        Countdown => {
            let size: i32 = if hud.height >= 100 { 3 } else if hud.height >= 60 { 2 } else { 1 };
            banner(hud, countdown_text(r), "", 0xffffff, size, hud.height / 2 - 3 * size);
        },
        Fight => {
            if r.banner > 0 { banner(hud, "FIGHT", "", 0xffd166, 2, hud.height / 2 - 6); }
        },
        RoundEnd => {
            let color = if r.winner == 2 { 0xdde3f5 } else { SHIP_COLOR[r.winner] };
            banner(hud, round_banner(r), if r.winner < 2 { cause_text(r.ships[1 - r.winner].cause) } else { "both lost" }, color, 1, hud.height / 2 - 6);
        },
        MatchEnd => { results_card(g, hud); },
    }
    termcade::fx_draw_flash(g.fx, things);
}
