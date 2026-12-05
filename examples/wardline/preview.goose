namespace wardline;

import .model;
import termcade;
import loon;
import math;
import std;

// A stateless looping attract for the Library: a serpentine of walls, a stream of enemies walking
// it, towers picking them off with bolts and beams. Everything is a function of `ms`.

let ROUTE_X:  f64[11] = [0.0, 3.0, 5.5, 7.5, 7.5, 10.5, 12.5, 12.5, 15.5, 17.5, 20.0];
let ROUTE_Y:  f64[11] = [5.5, 7.0, 10.5, 7.5, 3.0, 1.5, 4.0, 8.0, 10.5, 7.0, 5.5];
let TOWERS_X: i32[8]  = [3, 6, 8, 9, 11, 14, 16, 18];
let TOWERS_Y: i32[8]  = [4, 8, 6, 2, 5, 6, 8, 5];
let TOWERS_K: i32[8]  = [BOLT, FROST, ARC, BOLT, LANCE, MORTAR, BOLT, ARC];

fn hash(n: i64) -> i64 {
    var h = (n * 2654435761 + 40503) & 0x7fffffff;
    h = (h ^ (h >> 13)) * 1274126177 & 0x7fffffff;
    return h ^ (h >> 16);
}

fn route_length() -> f64 {
    var total = 0.0;
    for i: i32 in 10 { total += hypot_f(ROUTE_X[i + 1] - ROUTE_X[i], ROUTE_Y[i + 1] - ROUTE_Y[i]); }
    return total;
}

fn hypot_f(dx: f64, dy: f64) -> f64 { return sqrt(dx * dx + dy * dy); }

// The point `at` tiles along the route.
fn route_point(at: f64) -> f64, f64 {
    var left = at;
    for i: i32 in 10 {
        let seg = hypot_f(ROUTE_X[i + 1] - ROUTE_X[i], ROUTE_Y[i + 1] - ROUTE_Y[i]);
        if left <= seg {
            let t = left / seg;
            return ROUTE_X[i] + (ROUTE_X[i + 1] - ROUTE_X[i]) * t, ROUTE_Y[i] + (ROUTE_Y[i + 1] - ROUTE_Y[i]) * t;
        }
        left -= seg;
    }
    return ROUTE_X[10], ROUTE_Y[10];
}

fn preview(c: termcade::Canvas&, ms: i64) {
    let w = c.width;
    let h = c.height;
    let t = max(2, min(w / 20, h / 12));
    let ox = (w - 20 * t) / 2;
    let oy = (h - 12 * t) / 2;
    termcade::gradient(c, 0, 0, w, h, termcade::rgb(0x10163a), termcade::rgb(0x070916));
    for y: i32 in 12 {
        for x: i32 in 20 {
            if (x + y) % 2 == 0 { termcade::fill_rect(c, ox + x * t, oy + y * t, t, t, termcade::rgba(0x1b2350, 120)); }
        }
    }
    // The wall lines of the serpentine.
    for line: i32 in 3 {
        let x = 5 + line * 5;
        for y: i32 in 12 {
            let gap = if line % 2 == 0 { y >= 9 } else { y <= 2 };
            if gap { continue; }
            termcade::fill_rect(c, ox + x * t, oy + y * t, t, t, termcade::rgb(0x50598a));
            if t >= 3 { termcade::fill_rect(c, ox + x * t, oy + y * t, t, 1, termcade::rgb(0x7c88bd)); }
        }
    }
    termcade::fill_rect(c, ox, oy + 4 * t, 1, 4 * t, termcade::rgb(0x38d6ff));
    termcade::fill_rect(c, ox + 20 * t - 1, oy + 4 * t, 1, 4 * t, termcade::rgb(0xffd166));
    let loop_ms: i64 = 14000;
    let clock = (ms % loop_ms) / 1000.0;
    let length = route_length();
    // Enemies: a long stream of grunts and a few swarmers, spaced along the route, looping.
    var xs:    f64[48]  = [0.0; 48];
    var ys:    f64[48]  = [0.0; 48];
    var alive: bool[48] = [false; 48];
    for i: i32 in 48 {
        let hh = hash(i * 31 + 7);
        let swarmer = i % 3 == 0;
        let speed = if swarmer { 2.6 } else { 1.7 };
        let start = i * 0.55;
        let at = (clock * speed - start * 0.8) % (length + 8.0);
        if at < 0.0 { continue; }
        let px, py = route_point(at);
        xs[i] = ox + px * t + (hh % 5 - 2) * 0.12 * t;
        ys[i] = oy + py * t + ((hh / 7) % 5 - 2) * 0.12 * t;
        alive[i] = at < length;
    }
    // Towers, their reach and what they shoot.
    for k: i32 in 8 {
        let kind = TOWERS_K[k];
        let cx = ox + TOWERS_X[k] * t + t / 2.0;
        let cy = oy + TOWERS_Y[k] * t + t / 2.0;
        let reach = (if kind == LANCE { 5.5 } else if kind == MORTAR { 4.5 } else { 3.2 }) * t;
        var best = -1;
        var best_d = reach * reach;
        for i: i32 in 48 {
            if !alive[i] { continue; }
            let d = (xs[i] - cx) * (xs[i] - cx) + (ys[i] - cy) * (ys[i] - cy);
            if d < best_d { best_d = d; best = i; }
        }
        termcade::fill_rect(c, ox + TOWERS_X[k] * t, oy + TOWERS_Y[k] * t, t, t, termcade::rgb(0x1c2447));
        termcade::fill_circle(c, cx, cy, max(0.8, t * 0.34), termcade::rgb(TOWER_COLORS[kind]));
        if best < 0 { continue; }
        let phase = ((ms / 90 + k * 3) % 5) as i32;
        if kind == BOLT {
            let f = ((ms / 60 + k * 7) % 6) / 6.0;
            termcade::fill_circle(c, cx + (xs[best] - cx) * f, cy + (ys[best] - cy) * f, max(0.5, t * 0.16), termcade::rgb(0xfff1a8));
        } else if kind == ARC && phase < 3 {
            termcade::line_f(c, cx, cy, xs[best], ys[best], termcade::rgba(0xd7b8ff, 220));
        } else if kind == LANCE && phase < 2 {
            termcade::line_f(c, cx, cy, cx + (xs[best] - cx) * 2.4, cy + (ys[best] - cy) * 2.4, termcade::rgba(0xb4ffd8, 230));
        } else if kind == FROST && phase == 0 {
            termcade::ring(c, cx, cy, reach * 0.7, termcade::rgba(0x6ee7ff, 160));
        } else if kind == MORTAR && phase < 2 {
            termcade::ring(c, xs[best], ys[best], t * 0.8, termcade::rgba(0xff8a3d, 200));
        }
    }
    for i: i32 in 48 {
        if !alive[i] { continue; }
        let swarmer = i % 3 == 0;
        termcade::fill_circle(c, xs[i], ys[i], max(0.55, t * (if swarmer { 0.14 } else { 0.22 })), termcade::rgb(if swarmer { 0xff6b6b } else { 0xe8b84a }));
    }
    termcade::fill_rect(c, 0, 0, w, 3, termcade::rgba(0x05060f, 170));
    termcade::fill_rect(c, 1, 1, 12, 1, termcade::rgb(0x5ce87a));
    termcade::text_px_centered(c, w / 2 + 8, 0, if ((ms / 900) % 2) == 0 { "BUILD" } else { "THE MAZE" }, termcade::rgb(0xffd166));
}
