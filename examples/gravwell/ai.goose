namespace gravwell;

import .model;
import .sim;
import termcade;
import std;
import math;

// The CPU pilot. It reads the same world a human sees and returns the same Pad. It predicts
// orbits and shots by integrating gravity forward, so it leads a target on a curved path, bends
// its own shots around the well, steers clear of the event horizon and dodges incoming fire.

struct AiLevel {
    // Ticks between decisions, aim noise in radians, firing cone in radians, and the chance (in
    // percent) that a decision which could shoot does.
    interval: i32,
    noise:    f64,
    cone:     f64,
    fire_p:   i32,
    // The longest flight time (ticks) it trusts for a shot.
    reach:    i32,
    dodge:    bool,
    mines:    bool,
    jump:     bool,
    hunt:     bool,
    // The nearest shot it notices, in ticks until the closest approach.
    sight:    i32,
}

// Each win in a solo streak tightens the pilot a little, up to a cap.
fn ai_level(level: i32, streak: i32) -> AiLevel {
    var a = if level == D_EASY {
        AiLevel { 20, 0.26, 0.24, 32, 80, false, false, false, false, 0 }
    } else if level == D_NORMAL {
        AiLevel { 8, 0.07, 0.15, 75, 80, true, true, true, true, 32 }
    } else {
        AiLevel { 4, 0.022, 0.07, 100, 74, true, true, true, true, 48 }
    };
    let bonus = min(streak, 6);
    a.noise = a.noise * (1.0 - 0.07 * bonus);
    a.interval = max(3, a.interval - bonus / 3);
    a.fire_p = min(100, a.fire_p + bonus * 3);
    return a;
}

const PATH: i32 = 100;

struct Path { x: f64[100], y: f64[100] }

// A coasting body's positions on each of the next PATH ticks.
fn coast_path(r: const Run&, x0: f64, y0: f64, vx0: f64, vy0: f64, path: Path&) {
    var x = x0;
    var y = y0;
    var vx = vx0;
    var vy = vy0;
    for k: i32 in PATH {
        let ax, ay = gravity_at(r, x, y, r.tick + k);
        vx += ax * DT;
        vy += ay * DT;
        x = wrap_x(x + vx * DT);
        y = wrap_y(y + vy * DT);
        path.x[k] = x;
        path.y[k] = y;
    }
}

// Flies a shot fired at `angle` from a ship and returns the closest it gets to the target's
// predicted path, and the tick at which that happens.
fn shot_miss(r: const Run&, s: const Ship&, angle: f64, target: const Path&) -> f64, i32 {
    var x = wrap_x(s.x + cos(angle) * 3.6);
    var y = wrap_y(s.y + sin(angle) * 3.6);
    var vx = s.vx + cos(angle) * SHOT_SPEED;
    var vy = s.vy + sin(angle) * SHOT_SPEED;
    var best = 1000.0;
    var when: i32 = 0;
    for k: i32 in SHOT_LIFE {
        let ax, ay = gravity_at(r, x, y, r.tick + k);
        vx += ax * DT;
        vy += ay * DT;
        x = wrap_x(x + vx * DT);
        y = wrap_y(y + vy * DT);
        let d, _ = nearest_well(r, x, y);
        if d < kill_radius_at(r.arena, r.tick + k) * 0.9 { break; }
        if k < PATH {
            let miss = dist(x, y, target.x[k], target.y[k]);
            if miss < best { best = miss; when = k; }
        }
    }
    return best, when;
}

// The angle that sends a shot closest to the target's predicted path: a coarse sweep, then two
// finer passes around the best. Returns the angle, the miss distance and the flight time.
fn solve_aim(r: const Run&, s: const Ship&, target: const Path&) -> f64, f64, i32 {
    var best_angle = s.ang;
    var best_miss = 1000.0;
    var best_when: i32 = 0;
    for i: i32 in 36 {
        let a = i * TAU / 36.0;
        let m, w = shot_miss(r, s, a, target);
        if m < best_miss { best_miss = m; best_angle = a; best_when = w; }
    }
    var span = TAU / 36.0;
    for _: i32 in 2 {
        let centre = best_angle;
        for i: i32 in 9 {
            let a = centre + (i - 4) * span / 4.0;
            let m, w = shot_miss(r, s, a, target);
            if m < best_miss { best_miss = m; best_angle = a; best_when = w; }
        }
        span /= 4.0;
    }
    return best_angle, best_miss, best_when;
}

// How far a coasting or burning ship stays from every hazard (the swelling horizon, and rocks),
// beyond the hazard's own size. `burn_angle` is where it points while burning for `burn` ticks;
// it turns toward it at the ship's turn rate first. Negative means a collision.
fn clearance(r: const Run&, s: const Ship&, burn_angle: f64, burn: i32, ticks: i32) -> f64 {
    var x = s.x;
    var y = s.y;
    var vx = s.vx;
    var vy = s.vy;
    var ang = s.ang;
    var best = 1000.0;
    for k in ticks {
        let diff = angle_diff(ang, burn_angle);
        let step = TURN_RATE * DT;
        if k < burn { ang = wrap_angle(ang + clamp(diff, -step, step)); }
        var ax, ay = gravity_at(r, x, y, r.tick + k);
        if k < burn && abs(angle_diff(ang, burn_angle)) < 0.5 { ax += cos(ang) * THRUST; ay += sin(ang) * THRUST; }
        vx += ax * DT;
        vy += ay * DT;
        let speed = sqrt(vx * vx + vy * vy);
        if speed > MAX_SPEED { vx *= MAX_SPEED / speed; vy *= MAX_SPEED / speed; }
        x = wrap_x(x + vx * DT);
        y = wrap_y(y + vy * DT);
        let kill = kill_radius_at(r.arena, r.tick + k);
        for w: i32 in well_count_of(r.arena) {
            let well = well_of(r.arena, w, r.tick + k);
            best = min(best, dist(x, y, well.x, well.y) - kill);
        }
        if r.arena == A_RING {
            for i: i32 in ROCKS { best = min(best, dist(x, y, rock_xt(i, r.tick + k), rock_yt(i, r.tick + k)) - rock_size(i)); }
        }
    }
    return best;
}

// The closest an incoming shot gets to a ship that burns toward `burn_angle` for `burn` ticks,
// over the next `ticks`, and the tick when that happens.
fn shot_clearance(r: const Run&, s: const Ship&, burn_angle: f64, burn: i32, shot: const Shot&, ticks: i32) -> f64, i32 {
    var x = s.x;
    var y = s.y;
    var vx = s.vx;
    var vy = s.vy;
    var ang = s.ang;
    var sx = shot.x;
    var sy = shot.y;
    var svx = shot.vx;
    var svy = shot.vy;
    var best = 1000.0;
    var when: i32 = 0;
    for k in ticks {
        let diff = angle_diff(ang, burn_angle);
        let step = TURN_RATE * DT;
        if k < burn { ang = wrap_angle(ang + clamp(diff, -step, step)); }
        var ax, ay = gravity_at(r, x, y, r.tick + k);
        if k < burn && abs(angle_diff(ang, burn_angle)) < 0.5 { ax += cos(ang) * THRUST; ay += sin(ang) * THRUST; }
        vx += ax * DT;
        vy += ay * DT;
        x = wrap_x(x + vx * DT);
        y = wrap_y(y + vy * DT);
        let bx, by = gravity_at(r, sx, sy, r.tick + k);
        svx += bx * DT;
        svy += by * DT;
        sx = wrap_x(sx + svx * DT);
        sy = wrap_y(sy + svy * DT);
        let d = dist(x, y, sx, sy);
        if d < best { best = d; when = k; }
    }
    return best, when;
}

// Picks the burn direction (of sixteen) that keeps `clear` the largest while meeting `need`.
fn best_escape(r: const Run&, s: const Ship&, burn: i32, ticks: i32, angle: f64&) -> f64 {
    var best = -1000.0;
    for i: i32 in 16 {
        let a = i * TAU / 16.0;
        // A mild preference for turning less, so the pilot does not spin for nothing.
        let c = clearance(r, s, a, burn, ticks) - abs(angle_diff(s.ang, a)) * 0.4;
        if c > best { best = c; angle = a; }
    }
    return best;
}

fn noise(r: Run&, scale: f64) -> f64 { return (unit_u(r.rng) + unit_u(r.rng) + unit_u(r.rng) - 1.5) * scale * 0.8; }

// One tick of the pilot for ship `i`. The plan (heading, thrust, fire) is refreshed every
// `interval` ticks and executed every tick.
fn ai_pad(r: Run&, i: i32, level: AiLevel) -> Pad {
    let s .= r.ships[i];
    let e .= r.ships[1 - i];
    let ai .= r.ai[i];
    var act = Pad { .. };
    if !s.alive || s.jump_t > 0 { return act; }
    ai.timer--;
    if ai.cool > 0 { ai.cool--; }
    if ai.timer <= 0 {
        ai.timer = level.interval;
        ai.fire = false;
        ai.thrust = false;
        let kill = kill_radius(r);
        // 1. Survive: look ahead for a collision and burn away from it.
        let ahead = clearance(r, s, s.ang, 0, 90);
        let margin = 5.0;
        var heading = s.ang;
        var handled = false;
        if ahead < margin {
            var angle = s.ang;
            let best = best_escape(r, s, 45, 90, angle);
            if best > margin - 1.0 { heading = angle; ai.thrust = true; handled = true; }
            else if level.jump && s.jumps > 0 && best < -3.0 { act.jump = true; handled = true; }
            else { heading = angle; ai.thrust = true; handled = true; }
        }
        // 2. Dodge a shot that will hit.
        if !handled && level.dodge {
            var worst = 1000.0;
            var worst_k: i32 = -1;
            var soon: i32 = 1000;
            for k: i32 in r.shots.len as i32 {
                let shot = r.shots[k];
                if shot.owner == i { continue; }
                let d, w = shot_clearance(r, s, s.ang, 0, shot, 50);
                if d < SHIP_R + 3.0 && w < level.sight + 20 && d < worst { worst = d; worst_k = k; soon = w; }
            }
            if worst_k >= 0 && soon <= level.sight {
                var best = -1.0;
                var angle = s.ang;
                for c: i32 in 12 {
                    let a = c * TAU / 12.0;
                    let d, _ = shot_clearance(r, s, a, 22, r.shots[worst_k], 50);
                    let hazard = clearance(r, s, a, 22, 60);
                    let score = min(d, hazard + 6.0);
                    if score > best { best = score; angle = a; }
                }
                if best < 0.8 && level.jump && s.jumps > 0 && soon < 8 { act.jump = true; }
                heading = angle;
                ai.thrust = true;
                handled = true;
            }
        }
        // 3. Shoot when a gravity-bent shot will meet the target.
        if !handled {
            var path = Path { [0.0; 100], [0.0; 100] };
            coast_path(r, e.x, e.y, e.vx, e.vy, path);
            let angle, miss, when = solve_aim(r, s, path);
            let hidden = in_veil(r, e.x, e.y);
            let aim = angle + noise(r, level.noise * (if hidden { 2.5 } else { 1.0 }));
            let good = miss < SHIP_R + SHOT_R + 1.6 && when <= level.reach && e.alive && (e.jump_t == 0);
            if good && (s.ammo > 0 || s.rapid > 0) {
                heading = aim;
                ai.fire = termcade::below(r.rng, 100) < level.fire_p;
                handled = true;
            } else if good {
                heading = aim;
                handled = true;
            }
        }
        // 4. Collect a power-up that is close and safe.
        if !handled && level.hunt && r.picks.len > 0 {
            var best = 40.0;
            for k: i32 in r.picks.len as i32 {
                let d = dist(s.x, s.y, r.picks[k].x, r.picks[k].y);
                if d < best {
                    best = d;
                    let dx = wrap_delta(s.x, r.picks[k].x, W) - s.vx * d / 60.0;
                    let dy = wrap_delta(s.y, r.picks[k].y, H) - s.vy * d / 60.0;
                    heading = atan2(dy, dx);
                    handled = true;
                    ai.thrust = true;
                }
            }
            if handled {
                let safe = clearance(r, s, heading, 40, 80);
                if safe < margin { handled = false; ai.thrust = false; }
            }
        }
        // 5. Otherwise hold a good orbit and drift toward the enemy's.
        if !handled {
            let d, which = nearest_well(r, s.x, s.y);
            let rx = wrap_delta(r.wells[which].x, s.x, W);
            let ry = wrap_delta(r.wells[which].y, s.y, H);
            let len = max(0.001, sqrt(rx * rx + ry * ry));
            let ux = rx / len;
            let uy = ry / len;
            // Keep circling the way it already is.
            let spin = (rx * s.vy - ry * s.vx) >= 0.0;
            let dir = if spin { 1.0 } else { -1.0 };
            let ed, _ = nearest_well(r, e.x, e.y);
            let wanted = if level.hunt { clamp(ed, 24.0 + kill, 55.0) } else { max(28.0, d) };
            let vc = circular_speed(r, s.x, s.y);
            let radial = clamp((wanted - d) * 0.6, -9.0, 9.0);
            let dvx = -uy * dir * vc + ux * radial - s.vx;
            let dvy = ux * dir * vc + uy * radial - s.vy;
            let need = sqrt(dvx * dvx + dvy * dvy);
            if need > 4.0 {
                heading = atan2(dvy, dvx);
                ai.thrust = true;
            } else {
                // Coasting well: face the target ahead of time so a shot is ready sooner.
                heading = atan2(wrap_delta(s.y, e.y, H), wrap_delta(s.x, e.x, W));
            }
        }
        // Mines: lay one in the path of a pursuer, or when the enemy is close behind.
        if level.mines && s.mines > 0 && s.mine_cd == 0 && ai.cool == 0 {
            let ed = dist(s.x, s.y, e.x, e.y);
            let bx = wrap_delta(s.x, e.x, W);
            let by = wrap_delta(s.y, e.y, H);
            let behind = bx * cos(s.ang) + by * sin(s.ang) < 0.0;
            if e.alive && ed < 24.0 && behind && termcade::below(r.rng, 100) < 55 { act.mine = true; ai.cool = 150; }
        }
        ai.heading = heading;
    }
    let diff = angle_diff(s.ang, ai.heading);
    if diff > 0.045 { act.turn = 1; } else if diff < -0.045 { act.turn = -1; }
    act.thrust = ai.thrust && abs(diff) < 0.45;
    act.fire = ai.fire && abs(diff) < level.cone;
    return act;
}
