namespace gravwell;

import .model;
import .sim;
import .ai;
import .view;
import termcade;
import loon;
import std;
import math;

const LOOP_MS: i64 = 10000;

// A ship on a circular orbit around the star at time `t` seconds: position, velocity and heading.
struct Orbit { x: f64, y: f64, vx: f64, vy: f64, ang: f64 }

fn orbit_at(r: const Run&, radius: f64, start: f64, dir: f64, t: f64) -> Orbit {
    let x0 = W / 2.0 + radius;
    let speed = circular_speed(r, x0, H / 2.0);
    let omega = speed / radius * dir;
    let a = start + omega * t;
    let tangent = a + dir * (PI / 2.0);
    return Orbit { W / 2.0 + cos(a) * radius, H / 2.0 + sin(a) * radius, cos(tangent) * speed, sin(tangent) * speed, tangent };
}

// Flies a shot fired at `angle` from `from` and draws its trail and head `age` ticks after launch.
// Returns where it is, and whether it still flies.
fn preview_shot(r: const Run&, space: termcade::Canvas&, things: termcade::Canvas&, v: View, from: Orbit, angle: f64, age: i32, owner: i32) {
    var x = wrap_x(from.x + cos(angle) * 3.6);
    var y = wrap_y(from.y + sin(angle) * 3.6);
    var vx = from.vx + cos(angle) * SHOT_SPEED;
    var vy = from.vy + sin(angle) * SHOT_SPEED;
    var prev_x = x;
    var prev_y = y;
    let first = max(0, age - 16);
    for k: i32 in age {
        let ax, ay = gravity(r, x, y);
        vx += ax * DT;
        vy += ay * DT;
        x = wrap_x(x + vx * DT);
        y = wrap_y(y + vy * DT);
        if k >= first && k % 2 == 0 {
            let fade = 0.9 * (k - first) / 16.0;
            termcade::line_f(space, vx_of(v, prev_x), vy_of(v, prev_y), vx_of(v, x), vy_of(v, y), dim(SHIP_COLOR[owner], fade));
        }
        if k % 2 == 0 { prev_x = x; prev_y = y; }
    }
    let cx = vx_of(v, x);
    let cy = vy_of(v, y);
    let rr = 0.75 * max(1.0, v.s * 1.1);
    termcade::fill_circle(things, cx, cy, rr + 0.3, px(SHIP_COLOR[owner]));
    termcade::fill_circle(things, cx, cy, rr, px(0xffffff));
}

fn vx_of(v: View, x: f64) -> f64 { return vx(v, x); }
fn vy_of(v: View, y: f64) -> f64 { return vy(v, y); }

// A stateless looping attract for the Library: two ships circle the well, one bends a shot
// into the other, the wreck blooms, and a jump flickers. Everything is a function of `ms`.
fn preview(c: termcade::Canvas&, ms: i64) {
    var space = termcade::layer(c, 0);
    var things = termcade::layer(c, 1);
    var hud = termcade::layer(c, 2);
    let v = view_for(c, ms);
    let t = (ms % LOOP_MS) / 1000.0;
    var r = Run { rng: termcade::rng(1), .. };
    r.arena = A_STAR;
    update_wells(r);
    stars(space, v);
    arena_frame(space, v, r);
    orbit_guides(space, v, r);
    swirl(space, v, W / 2.0, H / 2.0, WELL_KILL, false);
    well_core(things, v, W / 2.0, H / 2.0, WELL_KILL, false);
    // The two pilots. B is wrecked at the first volley and returns a few seconds later.
    let a = orbit_at(r, 29.0, 0.4, 1.0, t);
    let b = orbit_at(r, 25.0, 3.6, -1.0, t);
    // Volley one: A leads B with the real aim solver and hits.
    let fire1 = 0.9;
    var hit_t = 100.0;
    if t >= fire1 {
        var from = orbit_at(r, 29.0, 0.4, 1.0, fire1);
        var shooter = Ship { x: from.x, y: from.y, vx: from.vx, vy: from.vy, ang: from.ang, .. };
        let target = orbit_at(r, 25.0, 3.6, -1.0, fire1);
        var path = Path { [0.0; 100], [0.0; 100] };
        coast_path(r, target.x, target.y, target.vx, target.vy, path);
        let angle, miss, when = solve_aim(r, shooter, path);
        hit_t = fire1 + when / 60.0;
        let age = ((t - fire1) * 60.0) as! i32;
        if t < hit_t && miss < 5.0 { preview_shot(r, space, things, v, from, angle, age, 0); }
        else if miss >= 5.0 { hit_t = 100.0; }
    }
    // The target blooms at the hit, then waits to respawn.
    let down = hit_t < 100.0 && t >= hit_t && t < 4.6;
    let came = t - hit_t;
    if down {
        let u = came / 1.1;
        if u < 1.0 {
            let bx = vx(v, b.x);
            let by = vy(v, b.y);
            let rr = 14.0 * v.s * termcade::ease_out_cubic(u);
            if u < 0.25 { termcade::fill_circle(things, bx, by, rr * 0.9, tone(0xffffff, COLOR_P2, u * 4.0)); }
            termcade::ring(things, bx, by, rr, tone(COLOR_P2, 0xffffff, 1.0 - u));
            termcade::ring(things, bx, by, rr * 0.62, px(COLOR_P2));
            for k: i32 in 36 {
                let ang = k * TAU / 36.0 + hash(k) % 10 * 0.05;
                let d = rr * (0.4 + (hash(k * 3) % 60) / 100.0);
                termcade::spark(space, bx + cos(ang) * d, by + sin(ang) * d, tone(COLOR_P2, 0xffffff, (hash(k) % 100) / 100.0));
            }
        }
    } else {
        // Volley two: B answers and misses, curving past A.
        let fire2 = 5.4;
        if t >= fire2 && t < fire2 + 1.4 {
            let from = orbit_at(r, 25.0, 3.6, -1.0, fire2);
            let toward = atan2(wrap_delta(from.y, orbit_at(r, 29.0, 0.4, 1.0, fire2).y, H), wrap_delta(from.x, orbit_at(r, 29.0, 0.4, 1.0, fire2).x, W));
            preview_shot(r, space, things, v, from, toward + 0.55, ((t - fire2) * 60.0) as! i32, 1);
        }
        let burning = (ms / 90) % 2 == 0;
        draw_ship(things, v, b.x, b.y, b.ang, COLOR_P2, burning, 0, 0);
    }
    // A jumps at 7.6 s: it collapses to a point, then appears across the arena.
    var ax = a.x;
    var ay = a.y;
    var show = true;
    if t > 7.6 && t < 8.5 {
        let u = (t - 7.6) / 0.5;
        if u < 1.0 { termcade::ring(things, vx(v, a.x), vy(v, a.y), (1.0 - u) * 8.0 * v.s + 0.5, px(COLOR_P1)); }
        show = false;
    }
    if t >= 8.5 { ax = 120.0 - (t - 8.5) * 4.0; ay = 22.0; termcade::ring(things, vx(v, ax), vy(v, ay), (t - 8.5) * 8.0 * v.s + 1.0, px(COLOR_P1)); }
    if show { draw_ship(things, v, ax, ay, if t >= 8.5 { 2.4 } else { a.ang }, COLOR_P1, true, 0, 0); }
    // Scores and the title.
    let hs: i32 = if hud.width >= 120 { 2 } else { 1 };
    let rounds = if down || t > 4.6 { 1 } else { 0 };
    termcade::text_px_shadow(hud, 2, 1, str(rounds), px(COLOR_P1), px(0x05060f), hs);
    termcade::text_px_shadow(hud, hud.width - 2 - termcade::text_width_px("0", hs), 1, "0", px(COLOR_P2), px(0x05060f), hs);
    termcade::text_px_centered(hud, hud.width / 2, hud.height - 7, "GRAVWELL", px(0xe8d6ff), 1);
}
