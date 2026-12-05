namespace gravwell;

import .model;
import termcade;
import std;
import math;

// ---- Arenas ----

fn base_kill(arena: i32) -> f64 { return if arena == A_TWIN { 3.4 } else { WELL_KILL }; }

fn kill_radius_at(arena: i32, tick: i32) -> f64 {
    let over = max(0, tick - SUDDEN_AT);
    return base_kill(arena) + over * HORIZON_RATE / TPS;
}

// The radius at which a well destroys whatever touches it. After SUDDEN_AT it swells until it
// swallows the arena, so a round cannot end in a stalemate.
fn kill_radius(r: const Run&) -> f64 { return kill_radius_at(r.arena, r.tick); }

// Gravity strength multiplier: constant, then rising a little during sudden death.
fn gravity_scale_at(tick: i32) -> f64 {
    let over = max(0, tick - SUDDEN_AT);
    return 1.0 + min(1.0, over / 1800.0);
}

fn well_count_of(arena: i32) -> i32 { return if arena == A_TWIN { 2 } else { 1 }; }

// Where well `i` is `tick` ticks into a round (a drifting well moves, the others stand still).
fn well_of(arena: i32, i: i32, tick: i32) -> Well {
    let t = tick / 60.0;
    if arena == A_TWIN { return Well { if i == 0 { 48.0 } else { W - 48.0 }, H / 2.0, WELL_G * 0.62 }; }
    if arena == A_DRIFT { return Well { W / 2.0 + 26.0 * sin(0.33 * t), H / 2.0 + 13.0 * sin(0.55 * t), WELL_G }; }
    return Well { W / 2.0, H / 2.0, WELL_G };
}

fn update_wells(r: Run&) {
    r.well_count = well_count_of(r.arena);
    for i: i32 in r.well_count as i32 { r.wells[i] = well_of(r.arena, i, r.tick); }
}

// Acceleration from every well on a point at a given tick, with the nearest wrapped image of
// each well. The AI uses future ticks to predict orbits around a drifting well.
fn gravity_at(r: const Run&, x: f64, y: f64, tick: i32) -> f64, f64 {
    var ax = 0.0;
    var ay = 0.0;
    let scale = gravity_scale_at(tick);
    for i: i32 in well_count_of(r.arena) {
        let w = well_of(r.arena, i, tick);
        let dx = wrap_delta(x, w.x, W);
        let dy = wrap_delta(y, w.y, H);
        let d2 = dx * dx + dy * dy + WELL_SOFT;
        let k = w.g * scale / (d2 * sqrt(d2));
        ax += dx * k;
        ay += dy * k;
    }
    return ax, ay;
}

fn gravity(r: const Run&, x: f64, y: f64) -> f64, f64 { return gravity_at(r, x, y, r.tick); }

// Distance to the nearest well, and which one.
fn nearest_well(r: const Run&, x: f64, y: f64) -> f64, i32 {
    var best = 1000000.0;
    var which: i32 = 0;
    for i: i32 in r.well_count as i32 {
        let d = dist(x, y, r.wells[i].x, r.wells[i].y);
        if d < best { best = d; which = i; }
    }
    return best, which;
}

fn rock_angle(i: i32, tick: i32) -> f64 { return i * TAU / ROCKS + 0.35 * (i % 3) + 0.30 * tick / 60.0; }
fn rock_orbit(i: i32) -> f64 { return if i % 2 == 0 { 36.0 } else { 43.0 }; }
fn rock_size(i: i32) -> f64 { return 2.6 + 0.5 * (i % 3); }
fn rock_xt(i: i32, tick: i32) -> f64 { return W / 2.0 + cos(rock_angle(i, tick)) * rock_orbit(i); }
fn rock_yt(i: i32, tick: i32) -> f64 { return H / 2.0 + sin(rock_angle(i, tick)) * rock_orbit(i) * 0.9; }
fn rock_x(r: const Run&, i: i32) -> f64 { return rock_xt(i, r.tick); }
fn rock_y(r: const Run&, i: i32) -> f64 { return rock_yt(i, r.tick); }

let VEIL_X: f64[2] = [40.0, 120.0];
let VEIL_Y: f64[2] = [24.0, 66.0];
const VEIL_R: f64 = 18.0;

fn in_veil(r: const Run&, x: f64, y: f64) -> bool {
    if r.arena != A_VEIL { return false; }
    for i: i32 in 2 { if dist(x, y, VEIL_X[i], VEIL_Y[i]) < VEIL_R * 0.9 { return true; } }
    return false;
}

fn circular_speed(r: const Run&, x: f64, y: f64) -> f64 {
    let ax, ay = gravity(r, x, y);
    let d, _ = nearest_well(r, x, y);
    return sqrt(sqrt(ax * ax + ay * ay) * d);
}

fn pick_arena(r: const Run&, round: i32) -> i32 {
    if r.pick > 0 { return r.pick - 1; }
    return (round + r.matches * 2) % ARENAS;
}

// ---- Rounds ----

fn boom(g: Game&, x: f64, y: f64, kind: i32, color: u32, radius: f64, total: i32) {
    let r .= g.run;
    if r.booms.len >= MAX_BOOMS { return; }
    r.booms.push(Boom { x, y, 0, total, radius, color, kind });
}

// Puts both ships in orbit for a new round. The two start on opposite sides, in opposite senses,
// and the senses swap each round so neither side keeps the better lane.
fn setup_round(g: Game&) {
    let r .= g.run;
    r.arena = pick_arena(r, r.round);
    r.tick = 0;
    r.winner = -1;
    r.shots.clear();
    r.mines.clear();
    r.picks.clear();
    r.booms.clear();
    r.ships[0] = Ship { .. };
    r.ships[1] = Ship { .. };
    update_wells(r);
    r.pick_t = 6 * TPS + termcade::below(r.rng, 4 * TPS);
    let theta = unit_u(r.rng) * TAU;
    let sense = if r.round % 2 == 0 { 1.0 } else { -1.0 };
    var orbit = 28.0;
    if r.arena == A_RING { orbit = 25.0; }
    for i: i32 in 2 {
        let side = if i == 0 { 0.0 } else { PI };
        var x = r.wells[0].x + cos(theta + side) * orbit;
        var y = r.wells[0].y + sin(theta + side) * orbit;
        if r.arena == A_TWIN {
            let left = i == 0;
            x = if left { r.wells[0].x - 26.0 } else { r.wells[1].x + 26.0 };
            y = H / 2.0;
        }
        let v = circular_speed(r, x, y) * 0.96;
        // Tangent about the nearest well: counter-clockwise for the first ship in even rounds.
        let _, which = nearest_well(r, x, y);
        let rx = wrap_delta(r.wells[which].x, x, W);
        let ry = wrap_delta(r.wells[which].y, y, H);
        let len = max(0.001, sqrt(rx * rx + ry * ry));
        let dir = (if i == 0 { sense } else { -sense }) * (if r.arena == A_TWIN && i == 1 { -1.0 } else { 1.0 });
        let tx = -ry / len * dir;
        let ty = rx / len * dir;
        r.ships[i].x = x;
        r.ships[i].y = y;
        r.ships[i].vx = tx * v;
        r.ships[i].vy = ty * v;
        r.ships[i].ang = atan2(ty, tx);
    }
}

fn spawn_pick(g: Game&) {
    let r .= g.run;
    if r.picks.len >= MAX_PICKS { return; }
    for _: i32 in 14 {
        let x = unit_u(r.rng) * W;
        let y = unit_u(r.rng) * H;
        let d, which = nearest_well(r, x, y);
        if d < 22.0 + kill_radius(r) { continue; }
        var near = false;
        for i: i32 in 2 { if r.ships[i].alive && dist(x, y, r.ships[i].x, r.ships[i].y) < 16.0 { near = true; } }
        if near { continue; }
        if r.arena == A_RING {
            var hit = false;
            for k: i32 in ROCKS { if dist(x, y, rock_x(r, k), rock_y(r, k)) < 10.0 { hit = true; } }
            if hit { continue; }
        }
        let v = circular_speed(r, x, y) * 0.8;
        let rx = wrap_delta(r.wells[which].x, x, W);
        let ry = wrap_delta(r.wells[which].y, y, H);
        let len = max(0.001, sqrt(rx * rx + ry * ry));
        let dir = if termcade::below(r.rng, 2) == 0 { 1.0 } else { -1.0 };
        r.picks.push(Pick { x, y, -ry / len * v * dir, rx / len * v * dir, termcade::below(r.rng, 4), 0 });
        return;
    }
}

// ---- Deaths and blasts ----

fn spray(g: Game&, x: f64, y: f64, color: u32, count: i32, speed: f64, life: i32) {
    termcade::fx_emit(g.fx, x, y, termcade::Burst { count: count, color: color, color2: 0xffffff, speed: speed, scatter: 0.8,
        life: life, drag: 0.955, size: 0.7, .. });
}

// Destroys a ship. A shield soaks one shot or blast instead. `by` is the owner credited, or -1.
fn kill_ship(g: Game&, i: i32, cause: i32, by: i32) -> bool {
    let r .= g.run;
    let s .= r.ships[i];
    if !s.alive || s.jump_t > 0 { return false; }
    if s.shield > 0 && (cause == 1 || cause == 2) {
        s.shield = 0;
        s.flash = 24;
        termcade::cue(CUE_SHIELD, i);
        boom(g, s.x, s.y, 3, SHIP_COLOR[i], 7.0, 24);
        spray(g, s.x, s.y, 0x9fffd0, 18, 0.7, 24);
        termcade::fx_shake(g.fx, 1.0, 8);
        return false;
    }
    s.alive = false;
    s.cause = cause;
    termcade::cue(CUE_DESTROY, i + 10 * cause);
    r.stats[i].deaths[cause]++;
    boom(g, s.x, s.y, 0, SHIP_COLOR[i], 15.0, 46);
    spray(g, s.x, s.y, SHIP_COLOR[i], 70, 1.1, 54);
    spray(g, s.x, s.y, 0xffffff, 24, 1.5, 30);
    termcade::fx_shake(g.fx, 2.0, 22);
    termcade::fx_flash(g.fx, SHIP_COLOR[i], 70, 10);
    termcade::fx_freeze(g.fx, 4);
    r.stats[i].longest = max(r.stats[i].longest, r.tick);
    if by >= 0 && by != i {
        if cause == 1 { r.stats[by].kills_shot++; }
        else if cause == 2 { r.stats[by].kills_mine++; }
        else { r.stats[by].kills_other++; }
    } else if cause == 3 || cause == 6 { r.stats[1 - i].kills_well++; }
    else { r.stats[1 - i].kills_other++; }
    return true;
}

recursive fn detonate(g: Game&, index: i32) {
    let r .= g.run;
    let m = r.mines[index];
    // Remove first so a chain cannot trigger the same mine twice.
    var keep: i32 = 0;
    for k: i32 in r.mines.len as i32 {
        if k != index { r.mines[keep] = r.mines[k]; keep++; }
    }
    r.mines.resize(keep);
    termcade::cue(CUE_MINE_BLAST, m.owner);
    boom(g, m.x, m.y, 1, 0xffd166, MINE_BLAST, 34);
    spray(g, m.x, m.y, 0xffb347, 44, 1.0, 40);
    spray(g, m.x, m.y, 0xffffff, 12, 1.4, 22);
    termcade::fx_shake(g.fx, 1.5, 14);
    if r.winner < 0 {
        for i: i32 in 2 {
            if r.ships[i].alive && dist(m.x, m.y, r.ships[i].x, r.ships[i].y) < MINE_BLAST { kill_ship(g, i, 2, m.owner); }
        }
    }
    // Neighbouring mines go off in turn.
    var k: i32 = 0;
    while k < r.mines.len {
        if dist(m.x, m.y, r.mines[k].x, r.mines[k].y) < MINE_BLAST * 0.8 { detonate(g, k); k = 0; } else { k++; }
    }
}

fn safe_spot(g: Game&, i: i32, x: f64&, y: f64&) {
    let r .= g.run;
    for _: i32 in 24 {
        let px = unit_u(r.rng) * W;
        let py = unit_u(r.rng) * H;
        let d, _ = nearest_well(r, px, py);
        if d < kill_radius(r) + 14.0 { continue; }
        if r.ships[1 - i].alive && dist(px, py, r.ships[1 - i].x, r.ships[1 - i].y) < 22.0 { continue; }
        var rock = false;
        if r.arena == A_RING { for k: i32 in ROCKS { if dist(px, py, rock_x(r, k), rock_y(r, k)) < rock_size(k) + 8.0 { rock = true; } } }
        if rock { continue; }
        x = px;
        y = py;
        return;
    }
    x = W / 2.0 + 40.0;
    y = H / 2.0;
}

// ---- Ship control ----

fn fire_gap(s: const Ship&) -> i32 { return if s.rapid > 0 { RAPID_GAP } else { FIRE_GAP }; }

fn live_mines(r: const Run&, owner: i32) -> i32 {
    var n: i32 = 0;
    for k: i32 in r.mines.len as i32 { if r.mines[k].owner == owner { n++; } }
    return n;
}

fn control_ship(g: Game&, i: i32, act: Pad) {
    let r .= g.run;
    let s .= r.ships[i];
    s.turn = 0;
    s.burn = max(0, s.burn - 1);
    s.flash = max(0, s.flash - 1);
    s.arrive = max(0, s.arrive - 1);
    if s.cool > 0 { s.cool--; }
    if s.mine_cd > 0 { s.mine_cd--; }
    if s.shield > 0 { s.shield--; }
    if s.rapid > 0 { s.rapid--; }
    if !s.alive { return; }
    if s.jump_t > 0 {
        s.jump_t--;
        if s.jump_t == 0 {
            var nx = s.x;
            var ny = s.y;
            safe_spot(g, i, nx, ny);
            s.x = nx;
            s.y = ny;
            s.vx *= 0.45;
            s.vy *= 0.45;
            if s.jump_fail {
                boom(g, nx, ny, 4, 0xffffff, 10.0, 18);
                kill_ship(g, i, 5, -1);
            } else {
                s.arrive = 24;
                boom(g, nx, ny, 4, SHIP_COLOR[i], 9.0, 20);
                spray(g, nx, ny, SHIP_COLOR[i], 16, 0.6, 22);
            }
        }
        return;
    }
    // Rotation is direct: no turning inertia, so aim is exact and fast.
    s.turn = act.turn;
    s.ang = wrap_angle(s.ang + act.turn * TURN_RATE * DT);
    var ax, ay = gravity(r, s.x, s.y);
    if act.thrust {
        ax += cos(s.ang) * THRUST;
        ay += sin(s.ang) * THRUST;
        s.burn = 3;
        r.stats[i].burn++;
        if r.stats[i].burn % 12 == 1 { termcade::cue(CUE_THRUST, i); }
    }
    if act.fire && s.cool == 0 && (s.ammo > 0 || s.rapid > 0) && r.shots.len < MAX_SHOTS {
        let dx = cos(s.ang);
        let dy = sin(s.ang);
        var shot = Shot { wrap_x(s.x + dx * 3.6), wrap_y(s.y + dy * 3.6), s.vx + dx * SHOT_SPEED, s.vy + dy * SHOT_SPEED, i, 0, [0.0; 16], 0 };
        shot.trail[0] = shot.x;
        shot.trail[1] = shot.y;
        shot.trail_len = 1;
        r.shots.push(shot);
        termcade::cue(CUE_SHOT, i);
        if s.rapid == 0 { s.ammo--; }
        s.cool = fire_gap(s);
        r.stats[i].shots++;
        spray(g, shot.x, shot.y, 0xffffff, 3, 0.5, 8);
    }
    if s.ammo < MAX_AMMO {
        s.regen += if s.rapid > 0 { 2 } else { 1 };
        if s.regen >= AMMO_REGEN { s.ammo++; s.regen = 0; }
    }
    if act.mine && s.mines > 0 && s.mine_cd == 0 && live_mines(r, i) < MINE_MAX && r.mines.len < MAX_MINES {
        let dx = cos(s.ang);
        let dy = sin(s.ang);
        r.mines.push(Mine { wrap_x(s.x - dx * 4.0), wrap_y(s.y - dy * 4.0), s.vx * 0.6, s.vy * 0.6, i, 0 });
        s.mines--;
        s.mine_cd = MINE_GAP;
        r.stats[i].mines++;
        termcade::cue(CUE_MINE, i);
    }
    if act.jump && s.jumps > 0 {
        s.jumps--;
        s.jump_t = JUMP_TICKS;
        s.jump_fail = termcade::below(r.rng, JUMP_RISK) == 0;
        r.stats[i].jumps++;
        termcade::cue(CUE_JUMP, i);
        boom(g, s.x, s.y, 4, SHIP_COLOR[i], 9.0, 20);
        spray(g, s.x, s.y, SHIP_COLOR[i], 14, 0.7, 20);
        return;
    }
    s.vx += ax * DT;
    s.vy += ay * DT;
    let speed = sqrt(s.vx * s.vx + s.vy * s.vy);
    if speed > MAX_SPEED { s.vx *= MAX_SPEED / speed; s.vy *= MAX_SPEED / speed; }
    s.x = wrap_x(s.x + s.vx * DT);
    s.y = wrap_y(s.y + s.vy * DT);
    if act.thrust && r.tick % 2 == 0 {
        let ex = s.x - cos(s.ang) * 3.2;
        let ey = s.y - sin(s.ang) * 3.2;
        termcade::fx_emit(g.fx, ex, ey, termcade::Burst { count: 1, color: 0xffd9a0, color2: SHIP_COLOR[i], speed: 0.22, scatter: 0.4,
            life: 16, drag: 0.92, size: 0.45, angle: s.ang + PI, arc: 0.7 });
    }
}

// ---- Projectiles, pickups and collisions ----

fn move_body(r: const Run&, x: f64&, y: f64&, vx: f64&, vy: f64&) {
    let ax, ay = gravity(r, x, y);
    vx += ax * DT;
    vy += ay * DT;
    x = wrap_x(x + vx * DT);
    y = wrap_y(y + vy * DT);
}

fn update_shots(g: Game&) {
    let r .= g.run;
    var keep: i32 = 0;
    let kill = kill_radius(r);
    for k: i32 in r.shots.len as i32 {
        var s = r.shots[k];
        s.age++;
        move_body(r, s.x, s.y, s.vx, s.vy);
        if s.age % 2 == 0 {
            if s.trail_len < 8 { s.trail[s.trail_len * 2] = s.x; s.trail[s.trail_len * 2 + 1] = s.y; s.trail_len++; }
            else {
                for j: i32 in 7 { s.trail[j * 2] = s.trail[j * 2 + 2]; s.trail[j * 2 + 1] = s.trail[j * 2 + 3]; }
                s.trail[14] = s.x;
                s.trail[15] = s.y;
            }
        }
        var gone = s.age >= SHOT_LIFE;
        let d, _ = nearest_well(r, s.x, s.y);
        if d < kill * 0.9 { gone = true; termcade::cue(CUE_SHOT_LOST, s.owner); spray(g, s.x, s.y, 0xc07bff, 4, 0.4, 12); }
        if r.arena == A_RING && !gone {
            for i: i32 in ROCKS {
                if dist(s.x, s.y, rock_x(r, i), rock_y(r, i)) < rock_size(i) + SHOT_R {
                    gone = true;
                    spray(g, s.x, s.y, 0xb8c0e8, 5, 0.5, 14);
                }
            }
        }
        if !gone && r.winner < 0 {
            for i: i32 in 2 {
                if !r.ships[i].alive || r.ships[i].jump_t > 0 { continue; }
                if i == s.owner && s.age < SHOT_GRACE { continue; }
                if dist(s.x, s.y, r.ships[i].x, r.ships[i].y) < SHIP_R + SHOT_R {
                    r.stats[s.owner].hits++;
                    kill_ship(g, i, 1, s.owner);
                    gone = true;
                    break;
                }
            }
        }
        if !gone {
            for m: i32 in r.mines.len as i32 {
                if r.mines[m].age >= MINE_ARM / 2 && dist(s.x, s.y, r.mines[m].x, r.mines[m].y) < 2.4 {
                    detonate(g, m);
                    gone = true;
                    break;
                }
            }
        }
        if !gone { r.shots[keep] = s; keep++; }
    }
    r.shots.resize(keep);
}

fn update_mines(g: Game&) {
    let r .= g.run;
    var k: i32 = 0;
    let kill = kill_radius(r);
    while k < r.mines.len {
        let m .= r.mines[k];
        m.age++;
        move_body(r, m.x, m.y, m.vx, m.vy);
        let d, _ = nearest_well(r, m.x, m.y);
        var fizzle = m.age >= MINE_LIFE || d < kill * 0.9;
        if fizzle {
            spray(g, m.x, m.y, 0xaab4ff, 8, 0.4, 16);
            var keep: i32 = 0;
            for j: i32 in r.mines.len as i32 { if j != k { r.mines[keep] = r.mines[j]; keep++; } }
            r.mines.resize(keep);
            continue;
        }
        if m.age >= MINE_ARM && r.winner < 0 {
            var trip = false;
            for i: i32 in 2 {
                if r.ships[i].alive && r.ships[i].jump_t == 0 && dist(m.x, m.y, r.ships[i].x, r.ships[i].y) < MINE_TRIGGER { trip = true; }
            }
            if trip { detonate(g, k); k = 0; continue; }
        }
        k++;
    }
}

fn apply_pick(g: Game&, i: i32, kind: i32) {
    let r .= g.run;
    let s .= r.ships[i];
    termcade::cue(CUE_PICKUP, i);
    if kind == P_SHIELD { s.shield = 15 * TPS; }
    else if kind == P_RAPID { s.rapid = 8 * TPS; s.ammo = MAX_AMMO; }
    else if kind == P_MINES { s.mines = min(5, s.mines + 2); }
    else { s.jumps = min(3, s.jumps + 1); }
    r.stats[i].picks++;
    boom(g, s.x, s.y, 3, 0xfff3a0, 8.0, 20);
    spray(g, s.x, s.y, 0xfff3a0, 16, 0.6, 22);
}

fn update_picks(g: Game&) {
    let r .= g.run;
    var keep: i32 = 0;
    let kill = kill_radius(r);
    for k: i32 in r.picks.len as i32 {
        var p = r.picks[k];
        p.age++;
        move_body(r, p.x, p.y, p.vx, p.vy);
        let d, _ = nearest_well(r, p.x, p.y);
        var gone = p.age >= 12 * TPS || d < kill;
        if !gone && r.winner < 0 {
            for i: i32 in 2 {
                if r.ships[i].alive && r.ships[i].jump_t == 0 && dist(p.x, p.y, r.ships[i].x, r.ships[i].y) < SHIP_R + 3.4 {
                    apply_pick(g, i, p.kind);
                    gone = true;
                    break;
                }
            }
        }
        if !gone { r.picks[keep] = p; keep++; }
    }
    r.picks.resize(keep);
}

fn check_hazards(g: Game&) {
    let r .= g.run;
    let kill = kill_radius(r);
    for i: i32 in 2 {
        let s .= r.ships[i];
        if !s.alive || s.jump_t > 0 { continue; }
        let d, _ = nearest_well(r, s.x, s.y);
        if d < kill + 1.0 { kill_ship(g, i, if r.tick > SUDDEN_AT { 6 } else { 3 }, -1); continue; }
        if r.arena == A_RING {
            for k: i32 in ROCKS {
                if dist(s.x, s.y, rock_x(r, k), rock_y(r, k)) < rock_size(k) + SHIP_R * 0.7 { kill_ship(g, i, 4, -1); break; }
            }
        }
    }
}

fn age_booms(r: Run&) {
    var keep: i32 = 0;
    for k: i32 in r.booms.len as i32 {
        var b = r.booms[k];
        b.age++;
        if b.age < b.total { r.booms[keep] = b; keep++; }
    }
    r.booms.resize(keep);
}

// Advances one fight tick with the acts' intentions. Returns the round winner once decided
// (0 or 1, or 2 for a draw), else -1.
fn sim_tick(g: Game&, acts: Pad[2]) -> i32 {
    let r .= g.run;
    r.tick++;
    update_wells(r);
    age_booms(r);
    if r.winner < 0 {
        r.pick_t--;
        if r.pick_t <= 0 { spawn_pick(g); r.pick_t = 11 * TPS + termcade::below(r.rng, 6 * TPS); }
    }
    for i: i32 in 2 { control_ship(g, i, if r.winner < 0 { acts[i] } else { Pad { .. } }); }
    update_shots(g);
    update_mines(g);
    update_picks(g);
    if r.winner < 0 { check_hazards(g); }
    if r.winner < 0 {
        let a = r.ships[0].alive;
        let b = r.ships[1].alive;
        if !a && !b { r.winner = 2; }
        else if !a { r.winner = 1; }
        else if !b { r.winner = 0; }
    }
    return r.winner;
}
