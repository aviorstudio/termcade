namespace gravwell;

import termcade from "..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.gravwell.model;
import termcade.examples.gravwell.sim;
import termcade.examples.gravwell.ai;
import termcade.examples.gravwell.game;
import termcade.examples.gravwell.view;
import termcade.examples.gravwell.preview;
import os;
import std;
import math;

// Headless checks for Gravwell: `goose run --offline --debug tests/gravwell.goose`.
//   -- --bots [matches]   difficulty ladder: CPU levels against each other and a weak pilot

fn near(a: f64, b: f64, tolerance: f64) -> bool { return abs(a - b) <= tolerance; }

// A game with a calm fight already running (both ships alive, no power-up drops).
fn fight(arena: i32 = A_STAR, seed: u64 = 7) -> Game {
    var g = create(seed, 1);
    g.run.mode = M_VERSUS;
    g.run.pick = arena + 1;
    begin_match(g);
    g.run.phase = Phase.Fight;
    g.run.pick_t = 1000000;
    return g;
}

fn idle_input() -> termcade::Input { return termcade::Input { .. }; }

fn run_ticks(g: Game&, n: i32, a: Pad = Pad { .. }, b: Pad = Pad { .. }) -> i32 {
    var acts = [a, b];
    for _ in n {
        let w = sim_tick(g, acts);
        if w >= 0 { return w; }
    }
    return -1;
}

fn put(g: Game&, i: i32, x: f64, y: f64, vx: f64, vy: f64, ang: f64) {
    let s .= g.run.ships[i];
    s.x = x; s.y = y; s.vx = vx; s.vy = vy; s.ang = ang;
}

// ---- Physics ----

fn check_orbits() {
    var g = fight();
    let r .= g.run;
    // Both ships start in a near-circular orbit: they survive until sudden death and stay in a band.
    var lo = 1000.0;
    var hi = 0.0;
    for _ in 2300 {
        run_ticks(g, 1);
        for i in 2 {
            let d, _ = nearest_well(r, r.ships[i].x, r.ships[i].y);
            lo = min(lo, d);
            hi = max(hi, d);
        }
    }
    assert(r.ships[0].alive && r.ships[1].alive);
    print("orbit band ", lo, " to ", hi);
    assert(lo > 20.0 && hi < 40.0);
    // Gravity falls off with distance and points at the well.
    let ax, ay = gravity(r, W / 2.0 + 28.0, H / 2.0);
    assert(ax < 0.0 && abs(ay) < 0.001 && near(sqrt(ax * ax + ay * ay), 26.0, 3.0));
    let bx, _ = gravity(r, W / 2.0 + 56.0, H / 2.0);
    assert(abs(bx) < abs(ax) / 3.0);
}

fn check_well_kills() {
    var g = fight();
    let r .= g.run;
    put(g, 0, W / 2.0 + 12.0, H / 2.0, 0.0, 0.0, 0.0);
    put(g, 1, 10.0, 10.0, 0.0, 0.0, 0.0);
    // With no thrust a ship dropped near the well falls in.
    var winner = -1;
    for _ in 600 { winner = run_ticks(g, 1); if winner >= 0 { break; } }
    assert(winner == 1 && !r.ships[0].alive && r.ships[0].cause == 3);
    // With thrust away from the well it escapes.
    var h = fight();
    put(h, 0, W / 2.0 + 21.0, H / 2.0, 0.0, 0.0, 0.0);
    put(h, 1, 10.0, 10.0, 0.0, 0.0, 0.0);
    run_ticks(h, 60, Pad { thrust: true, .. });
    assert(h.run.ships[0].alive);
    let d, _ = nearest_well(h.run, h.run.ships[0].x, h.run.ships[0].y);
    assert(d > 27.0);
}

fn check_wrap() {
    var g = fight();
    let r .= g.run;
    put(g, 0, W - 1.0, 60.0, 30.0, 0.0, 0.0);
    put(g, 1, 20.0, 10.0, 0.0, 0.0, 0.0);
    run_ticks(g, 30);
    assert(r.ships[0].x < 40.0 && r.ships[0].x >= 0.0);
    put(g, 0, 70.0, 0.5, 0.0, -40.0, 0.0);
    run_ticks(g, 20);
    assert(r.ships[0].y > H - 30.0);
    assert(near(wrap_delta(10.0, W - 10.0, W), -20.0, 0.001));
    assert(near(dist(1.0, 1.0, W - 1.0, H - 1.0), sqrt(8.0), 0.001));
}

fn check_shots() {
    var g = fight();
    let r .= g.run;
    // A shot fired past the well bends toward it instead of flying straight.
    put(g, 0, 20.0, H / 2.0 - 14.0, 0.0, 0.0, 0.0);
    put(g, 1, 10.0, 8.0, 0.0, 0.0, 0.0);
    run_ticks(g, 1, Pad { fire: true, .. });
    assert(r.shots.len == 1 && r.ships[0].ammo == MAX_AMMO - 1);
    let y0 = r.shots[0].y;
    run_ticks(g, 40);
    assert(r.shots.len == 1);
    // Straight flight would keep y; the pull bends it clearly toward the well (greater y).
    assert(r.shots[0].y - y0 > 2.0);
    // Shots inherit the ship's velocity.
    var h = fight();
    put(h, 0, 20.0, 20.0, 0.0, 30.0, 0.0);
    put(h, 1, 150.0, 80.0, 0.0, 0.0, 0.0);
    run_ticks(h, 1, Pad { fire: true, .. });
    assert(h.run.shots[0].vy > 25.0 && h.run.shots[0].vx > 90.0);
    // The fire rate and ammo are limited, and ammo comes back.
    var f = fight();
    put(f, 0, 20.0, 20.0, 0.0, 0.0, 0.0);
    put(f, 1, 150.0, 80.0, 0.0, 0.0, 0.0);
    run_ticks(f, 200, Pad { fire: true, .. });
    assert(f.run.stats[0].shots >= 7 && f.run.stats[0].shots <= 12);
    assert(f.run.ships[0].ammo >= 0 && f.run.ships[0].ammo <= MAX_AMMO);
    // A shot absorbed by the well disappears.
    var w = fight();
    put(w, 0, W / 2.0 - 12.0, H / 2.0, 0.0, 0.0, 0.0);
    put(w, 1, 150.0, 80.0, 0.0, 0.0, 0.0);
    run_ticks(w, 1, Pad { fire: true, .. });
    run_ticks(w, 40);
    assert(w.run.shots.len == 0);
}

fn check_hits_and_rounds() {
    var g = fight();
    let r .= g.run;
    // A point blank shot kills; the shooter wins the round and is credited.
    put(g, 0, 40.0, 70.0, 0.0, 0.0, 0.0);
    put(g, 1, 62.0, 70.0, 0.0, 0.0, 0.0);
    let w = run_ticks(g, 60, Pad { fire: true, .. });
    assert(w == 0 && !r.ships[1].alive && r.ships[1].cause == 1);
    assert(r.stats[0].hits == 1 && r.stats[0].kills_shot == 1);
    // Ending the round scores it and then the next round starts after the pause.
    var acts = [Pad { .. }; 2];
    end_round(g);
    assert(r.wins[0] == 1 && r.phase == Phase.RoundEnd);
    for _ in END_TICKS + COUNT_TICKS + 5 { step(g, idle_input()); }
    assert(r.round == 1 && r.phase == Phase.Fight && r.ships[0].alive && r.ships[1].alive);
    // Both dead in the same tick is a draw and scores nothing.
    var d = fight();
    put(d, 0, W / 2.0 + 6.0, H / 2.0, 0.0, 0.0, 0.0);
    put(d, 1, W / 2.0 - 6.0, H / 2.0, 0.0, 0.0, 0.0);
    var res = -1;
    for _ in 300 { res = run_ticks(d, 1); if res >= 0 { break; } }
    assert(res == 2);
    end_round(d);
    assert(d.run.wins[0] == 0 && d.run.wins[1] == 0);
    // Five rounds win the match, and a lost solo match is a completed ranked run.
    var m = fight();
    m.run.mode = M_SOLO;
    m.run.streak = 3;
    m.run.wins[1] = ROUNDS_TO_WIN - 1;
    m.run.winner = 1;
    end_round(m);
    for _ in END_TICKS + 2 { step(m, idle_input()); }
    assert(m.run.phase == Phase.MatchEnd && m.run.champion == 1 && m.run.finished);
    let out = result(m);
    assert(out.complete && out.ranked && out.score == 3 && out.category == level_category(D_NORMAL));
    // A won solo match extends the streak and is not yet complete.
    var v = fight();
    v.run.mode = M_SOLO;
    v.run.streak = 2;
    v.run.wins[0] = ROUNDS_TO_WIN - 1;
    v.run.winner = 0;
    end_round(v);
    for _ in END_TICKS + 2 { step(v, idle_input()); }
    assert(v.run.phase == Phase.MatchEnd && v.run.streak == 3 && !result(v).complete);
    // Versus matches are complete but never ranked.
    var p = fight();
    p.run.wins[0] = ROUNDS_TO_WIN - 1;
    p.run.winner = 0;
    end_round(p);
    for _ in END_TICKS + 2 { step(p, idle_input()); }
    assert(result(p).complete && !result(p).ranked);
}

fn check_mines_and_pickups() {
    var g = fight();
    let r .= g.run;
    put(g, 0, 30.0, 70.0, 0.0, 0.0, 0.0);
    put(g, 1, 120.0, 20.0, 0.0, 0.0, 0.0);
    run_ticks(g, 1, Pad { mine: true, .. });
    assert(r.mines.len == 1 && r.ships[0].mines == START_MINES - 1);
    // Unarmed mines do nothing; ships within the trigger radius after arming set it off.
    put(g, 1, r.mines[0].x + 2.0, r.mines[0].y, 0.0, 0.0, 0.0);
    r.mines[0].vx = 0.0;
    r.mines[0].vy = 0.0;
    put(g, 0, 140.0, 80.0, 0.0, 0.0, 0.0);
    run_ticks(g, 10);
    assert(r.ships[1].alive && r.mines.len == 1);
    var w = -1;
    for _ in 80 { w = run_ticks(g, 1); if w >= 0 { break; } }
    assert(w == 0 && r.ships[1].cause == 2 && r.mines.len == 0);
    // Mines are limited per ship.
    var h = fight();
    put(h, 0, 30.0, 70.0, 0.0, 0.0, 0.0);
    put(h, 1, 120.0, 20.0, 0.0, 0.0, 0.0);
    for k: i32 in 4 {
        put(h, 0, 30.0 + 25.0 * k, 70.0, 0.0, 0.0, 0.0);
        run_ticks(h, MINE_GAP + 2, Pad { mine: true, .. });
    }
    assert(h.run.mines.len == MINE_MAX && h.run.ships[0].mines == START_MINES - MINE_MAX);
    // A shield absorbs one shot.
    var s = fight();
    put(s, 0, 40.0, 70.0, 0.0, 0.0, 0.0);
    put(s, 1, 62.0, 70.0, 0.0, 0.0, 0.0);
    s.run.ships[1].shield = 600;
    run_ticks(s, 20, Pad { fire: true, .. });
    assert(s.run.ships[1].alive && s.run.ships[1].shield == 0);
    // Collecting a power-up applies it.
    var p = fight();
    put(p, 0, 120.0, 20.0, 0.0, 0.0, 0.0);
    put(p, 1, 20.0, 80.0, 0.0, 0.0, 0.0);
    p.run.picks.push(Pick { 121.0, 20.0, 0.0, 0.0, P_JUMP, 0 });
    run_ticks(p, 2);
    assert(p.run.ships[0].jumps == START_JUMPS + 1 && p.run.picks.len == 0 && p.run.stats[0].picks == 1);
    p.run.picks.push(Pick { 120.0, 21.0, 0.0, 0.0, P_RAPID, 0 });
    run_ticks(p, 2);
    assert(p.run.ships[0].rapid > 0);
}

fn check_hyperspace() {
    var g = fight();
    let r .= g.run;
    put(g, 0, 30.0, 70.0, 20.0, 0.0, 0.0);
    put(g, 1, 130.0, 20.0, 0.0, 0.0, 0.0);
    run_ticks(g, 1, Pad { jump: true, .. });
    assert(r.ships[0].jump_t > 0 && r.ships[0].jumps == START_JUMPS - 1);
    // In transit the ship cannot be hurt, then it reappears elsewhere.
    let ox = r.ships[0].x;
    let oy = r.ships[0].y;
    assert(!kill_ship(g, 0, 1, 1) && r.ships[0].alive);
    run_ticks(g, JUMP_TICKS + 2);
    assert(dist(ox, oy, r.ships[0].x, r.ships[0].y) > 3.0 || !r.ships[0].alive);
    // About one in JUMP_RISK jumps malfunctions.
    var fails: i32 = 0;
    let trials: i32 = 600;
    for t: i32 in trials {
        var h = fight(A_STAR, 1000 + t as u64);
        put(h, 1, 130.0, 20.0, 0.0, 0.0, 0.0);
        run_ticks(h, 1, Pad { jump: true, .. });
        run_ticks(h, JUMP_TICKS + 2);
        if !h.run.ships[0].alive && h.run.ships[0].cause == 5 { fails++; }
    }
    assert(fails > trials / (JUMP_RISK * 2) && fails < trials * 2 / JUMP_RISK);
    // Jumps are limited.
    var j = fight();
    put(j, 1, 130.0, 20.0, 0.0, 0.0, 0.0);
    j.run.ships[0].jump_fail = false;
    for _ in 4 { run_ticks(j, JUMP_TICKS + 6, Pad { jump: true, .. }); j.run.ships[0].alive = true; }
    assert(j.run.ships[0].jumps >= 0 && j.run.stats[0].jumps <= START_JUMPS && j.run.stats[0].jumps >= 1);
}

fn check_arenas() {
    // Twin wells pull toward both; a drifting well moves; rocks kill ships and stop shots.
    var t = fight(A_TWIN);
    assert(t.run.well_count == 2);
    let ax, _ = gravity(t.run, 30.0, H / 2.0);
    let bx, _ = gravity(t.run, 130.0, H / 2.0);
    assert(ax > 0.0 && bx < 0.0);
    var d = fight(A_DRIFT);
    let x0 = d.run.wells[0].x;
    run_ticks(d, 300);
    assert(abs(d.run.wells[0].x - x0) > 5.0);
    var r = fight(A_RING);
    put(r, 0, rock_x(r.run, 0) - 6.0, rock_y(r.run, 0), 30.0, 0.0, 0.0);
    put(r, 1, 10.0, 80.0, 0.0, 0.0, 0.0);
    var w = -1;
    for _ in 60 { w = run_ticks(r, 1); if w >= 0 { break; } }
    assert(w == 1 && r.run.ships[0].cause == 4);
    // The veil hides ships inside it.
    var v = fight(A_VEIL);
    assert(in_veil(v.run, VEIL_X[0], VEIL_Y[0]) && !in_veil(v.run, W / 2.0, H / 2.0));
    // Every arena plays a minute without a crash and rounds rotate through them all.
    for a: i32 in ARENAS {
        var p = fight(a, 3 + a as u64);
        p.run.auto[0] = D_NORMAL;
        p.run.auto[1] = D_NORMAL;
        for _ in 3600 { step(p, idle_input()); }
        assert(p.run.wins[0] + p.run.wins[1] > 0 || p.run.phase != Phase.Fight || p.run.tick > 0);
    }
    var rot = create(1, 1);
    var seen: i32 = 0;
    for round: i32 in ARENAS { seen |= 1 << pick_arena(rot.run, round); }
    assert(seen == (1 << ARENAS) - 1);
}

fn check_sudden_death() {
    var g = fight();
    let r .= g.run;
    // Parked far from the well, a ship is still swallowed once the horizon has grown.
    put(g, 0, 20.0, 20.0, 0.0, 0.0, 0.0);
    put(g, 1, 140.0, 70.0, 0.0, 0.0, 0.0);
    r.ships[0].vx = 0.0;
    var w = -1;
    for _ in 4 * 3600 {
        // Hold them still so only the horizon can end the round.
        put(g, 0, 20.0, 20.0, 0.0, 0.0, 0.0);
        put(g, 1, 130.0, 70.0, 0.0, 0.0, 0.0);
        w = run_ticks(g, 1);
        if w >= 0 { break; }
    }
    assert(w >= 0 && r.tick > SUDDEN_AT);
    assert(kill_radius(r) > 20.0);
}

// ---- Input ----

fn raw_input(keys: u64, previous: u64 = 0, events: u64 = 0, inferred: bool = false) -> termcade::Input {
    return termcade::Input { inferred: inferred, raw: keys, raw_pressed: keys & ~previous, raw_events: events, .. };
}

fn check_input_mapping() {
    var g = create(1, 1);
    let r .= g.run;
    r.mode = M_VERSUS;
    // Two players hold keys at the same time: both ships get all their controls.
    let p1 = termcade::raw_bit('w') | termcade::raw_bit('a') | termcade::raw_bit('f');
    let p2 = termcade::RAW_UP | termcade::RAW_RIGHT | termcade::raw_bit('.');
    var acts = read_pads(r, raw_input(p1 | p2));
    assert(acts[0].thrust && acts[0].turn == -1 && acts[0].fire && !acts[0].mine);
    assert(acts[1].thrust && acts[1].turn == 1 && acts[1].fire && !acts[1].mine);
    // One-shot controls come from the press edge only.
    let jump = termcade::raw_bit('s') | termcade::RAW_DOWN;
    acts = read_pads(r, raw_input(p1 | p2 | jump, p1 | p2));
    assert(acts[0].jump && acts[1].jump);
    acts = read_pads(r, raw_input(p1 | p2 | jump, p1 | p2 | jump));
    assert(!acts[0].jump && !acts[1].jump);
    // Opposite turns cancel; capital letters are the same key.
    acts = read_pads(r, raw_input(termcade::raw_bit('A') | termcade::raw_bit('d')));
    assert(acts[0].turn == 0);
    // In solo either key set flies the ship, and the other ship belongs to the CPU.
    r.mode = M_SOLO;
    acts = read_pads(r, raw_input(termcade::RAW_LEFT | termcade::raw_bit('w')));
    assert(acts[0].thrust && acts[0].turn == -1);
}

// Without key releases the session's held-key policy decides what is held (see `held_timeouts`); Gravwell only
// reads the keys it is given. This drives the real tracker at 60 ticks per second.
const TICK_NS: i64 = 16666667;

var tracked = loon_terminal::KeyTracker { .. };

struct Feed { previous: u64 = 0, now: i64 = 1000000000 }

fn press(feed: Feed&, scalar: i64) {
    let key = loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: scalar, .. };
    loon_terminal::tracker_event(tracked, loon_terminal::Event.Key { key }, feed.now);
}

fn tick(feed: Feed&) -> termcade::Input {
    feed.now += TICK_NS;
    loon_terminal::tracker_tick(tracked, feed.now);
    let raw = termcade::tracker_raw(tracked, true);
    let input = termcade::Input { inferred: true, raw: raw, raw_pressed: raw & ~feed.previous, .. };
    feed.previous = raw;
    loon_terminal::tracker_end_frame(tracked);
    return input;
}

fn check_inferred_input() {
    var g = create(1, 1);
    let r .= g.run;
    r.mode = M_VERSUS;
    var feed = Feed { .. };
    tracked.timeouts = termcade::held_timeouts();
    // A tap holds thrust for a short latch, then lets go.
    var held: i32 = 0;
    press(feed, 'w');
    var acts = read_pads(r, tick(feed));
    if acts[0].thrust { held++; }
    for _ in 40 { acts = read_pads(r, tick(feed)); if acts[0].thrust { held++; } }
    assert(held >= 12 && held <= 14);
    // Repeats keep it held, and once repeating the release is noticed quickly.
    for k: i32 in 30 {
        if k % 2 == 0 { press(feed, 'w'); }
        acts = read_pads(r, tick(feed));
        assert(acts[0].thrust);
    }
    var after: i32 = 0;
    for _ in 30 { acts = read_pads(r, tick(feed)); if acts[0].thrust { after++; } }
    assert(after <= 8);
    // Streams for both players interleave without disturbing each other.
    var p1_ticks: i32 = 0;
    var p2_ticks: i32 = 0;
    let up = loon_terminal::Key { code: loon_terminal::KeyCode.Up, .. };
    for k: i32 in 120 {
        if k % 2 == 0 { press(feed, 'w'); }
        if k % 3 == 0 { loon_terminal::tracker_event(tracked, loon_terminal::Event.Key { key: up }, feed.now); }
        acts = read_pads(r, tick(feed));
        if acts[0].thrust { p1_ticks++; }
        if acts[1].thrust { p2_ticks++; }
    }
    assert(p1_ticks >= 110 && p2_ticks >= 110);
    // A held mine key does not keep dropping mines: the key must be released to press again.
    var drops: i32 = 0;
    for k: i32 in 60 {
        if k % 2 == 0 { press(feed, 'g'); }
        acts = read_pads(r, tick(feed));
        if acts[0].mine { drops++; }
    }
    assert(drops == 1);
}

fn check_menu_and_flow() {
    var g = create(1, 1);
    let r .= g.run;
    assert(r.phase == Phase.Menu && !result(g).complete);
    var down = termcade::Input { pressed: termcade::bit(termcade::Button.Down), held: termcade::bit(termcade::Button.Down), .. };
    step(g, down);
    assert(r.row == 1);
    var right = termcade::Input { pressed: termcade::bit(termcade::Button.Right), .. };
    step(g, right);
    assert(r.level == D_HARD);
    step(g, termcade::Input { .. });
    var start = termcade::Input { pressed: termcade::bit(termcade::Button.Start), .. };
    step(g, start);
    assert(r.phase == Phase.Brief);
    for _ in 20 { step(g, termcade::Input { .. }); }
    step(g, start);
    assert(r.phase == Phase.Countdown && r.wins[0] == 0);
    for _ in COUNT_TICKS + 2 { step(g, termcade::Input { .. }); }
    assert(r.phase == Phase.Fight);
    // Versus has no difficulty row.
    r.mode = M_VERSUS;
    assert(menu_rows(r) == 3 && row_kind(r, 1) == 2);
    // Every drawing path runs at several sizes in every phase.
    let widths:  i32[3] = [78, 120, 200];
    let heights: i32[3] = [44, 68, 108];
    for size: i32 in 3 {
        let cols: i32 = widths[size];
        let rows: i32 = heights[size];
        for ph: i32 in 6 {
            r.phase = [Phase.Menu, Phase.Brief, Phase.Countdown, Phase.Fight, Phase.RoundEnd, Phase.MatchEnd][ph];
            r.champion = 0;
            r.winner = 0;
            var scratch = termcade::Scratch { .. };
            var surface = loon::Surface { .. };
            var c = termcade::begin_canvas(info(), scratch, surface, 1, cols, rows, 1500, termcade::rgb(0x090b14));
            draw(g, c);
            scratch.labels.clear();
        }
    }
}

// ---- The CPU ----

// Aims at a stationary and an orbiting target with gravity-bent shots.
fn check_aim_solver() {
    var g = fight();
    let r .= g.run;
    put(g, 0, 30.0, 20.0, 0.0, 0.0, 0.0);
    put(g, 1, 130.0, 70.0, 0.0, 0.0, 0.0);
    var hits: i32 = 0;
    // A shot at a coasting target on the far side of the well: aim, fire and see whether it lands.
    for trial: i32 in 12 {
        var t = fight(A_STAR, 50 + trial as u64);
        let r2 .= t.run;
        put(t, 0, W / 2.0 - 30.0, H / 2.0 - 8.0, 0.0, 0.0, 0.0);
        let angle = trial * 0.5;
        put(t, 1, W / 2.0 + cos(angle) * 30.0, H / 2.0 + sin(angle) * 30.0, -sin(angle) * 22.0, cos(angle) * 22.0, 0.0);
        var path = Path { [0.0; 100], [0.0; 100] };
        coast_path(r2, r2.ships[1].x, r2.ships[1].y, r2.ships[1].vx, r2.ships[1].vy, path);
        let a, miss, when = solve_aim(r2, r2.ships[0], path);
        if miss > 4.0 { continue; }
        // Face the solution, fire once, and let the target coast.
        r2.ships[0].ang = a;
        run_ticks(t, 1, Pad { fire: true, .. });
        var winner = -1;
        for _ in 110 { winner = run_ticks(t, 1); if winner >= 0 { break; } }
        if winner == 0 { hits++; }
    }
    assert(hits >= 6);
}

fn check_ai_survival() {
    // Dropped into a fall, the CPU burns away from the well rather than dying.
    var survived: i32 = 0;
    for trial: i32 in 8 {
        var g = fight(A_STAR, 90 + trial as u64);
        let r .= g.run;
        r.auto[0] = D_NORMAL;
        put(g, 0, W / 2.0 + 22.0, H / 2.0 + trial, 0.0, 0.0, PI * 0.6);
        put(g, 1, 10.0, 10.0, 0.0, 0.0, 0.0);
        var acts = [Pad { .. }; 2];
        for _ in 480 {
            acts[0] = ai_pad(r, 0, ai_level(D_NORMAL, 0));
            if sim_tick(g, acts) >= 0 { break; }
            put(g, 1, 10.0, 10.0, 0.0, 0.0, 0.0);
        }
        if r.ships[0].alive { survived++; } else { print("died cause ", r.ships[0].cause, " tick ", r.tick); }
    }
    assert(survived >= 7);
}

struct Tally { deaths: i32[7] = [0; 7], wins: i32 = 0, lost_rounds: i32 = 0, ticks: i32 = 0, shots: i32 = 0, mines: i32 = 0, wells: i32 = 0, other: i32 = 0, hits: i32 = 0, fired: i32 = 0 }

// Plays one match of CPU against CPU and adds it to `t` from the side of ship `a`'s point of view.
fn bot_match(seed: u64, a: i32, b: i32, swap: bool, t: Tally&, arena: i32 = 0) {
    var g = create(seed, 1);
    g.run.mode = M_VERSUS;
    g.run.pick = arena;
    g.run.auto[0] = if swap { b } else { a };
    g.run.auto[1] = if swap { a } else { b };
    begin_match(g);
    var spins: i32 = 0;
    while g.run.phase != Phase.MatchEnd && spins < 60 * 60 * 40 {
        step(g, idle_input());
        spins++;
    }
    let mine = if swap { 1 } else { 0 };
    let r .= g.run;
    if r.wins[mine] >= ROUNDS_TO_WIN { t.wins++; }
    t.lost_rounds += r.wins[1 - mine];
    t.ticks += r.match_ticks;
    for i: i32 in 2 {
        t.shots += r.stats[i].kills_shot;
        t.mines += r.stats[i].kills_mine;
        t.wells += r.stats[i].kills_well;
        t.other += r.stats[i].kills_other;
        t.hits += r.stats[i].hits;
        t.fired += r.stats[i].shots;
        for c: i32 in 7 { t.deaths[c] += r.stats[i].deaths[c]; }
    }
}

// How often level `a` beats level `b` over `matches` matches, as a percentage; sides alternate.
fn win_rate(a: i32, b: i32, matches: i32) -> i32 {
    var t = Tally { .. };
    for m: i32 in matches { bot_match(100 + m as u64, a, b, m % 2 == 1, t); }
    print("  ", LEVEL_NAMES[a], " vs ", LEVEL_NAMES[b], ": wins ", t.wins * 100 / matches, "%, loser avg rounds ",
        t.lost_rounds * 10 / matches / 10.0, ", match ", t.ticks / matches / 60, " s, kills shot/mine/well/other ",
        t.shots, "/", t.mines, "/", t.wells, "/", t.other, ", accuracy ", t.hits * 100 / max(1, t.fired), "%, deaths by cause ", t.deaths);
    return t.wins * 100 / matches;
}

// Per arena: how rounds end when two CPUs of the given level fly it.
fn arena_report(level: i32, matches: i32) {
    for a: i32 in ARENAS {
        var t = Tally { .. };
        for m: i32 in matches { bot_match(300 + m as u64, level, level, m % 2 == 1, t, a + 1); }
        print("  ", LEVEL_NAMES[level], " in ", ARENA_NAMES[a], ": match ", t.ticks / matches / 60, " s, accuracy ", t.hits * 100 / max(1, t.fired),
            "%, deaths shot/mine/well/rock/jump/horizon ", t.deaths[1], "/", t.deaths[2], "/", t.deaths[3], "/", t.deaths[4], "/", t.deaths[5], "/", t.deaths[6]);
    }
}

fn check_ladder(matches: i32) {
    let hard_normal = win_rate(D_HARD, D_NORMAL, matches);
    let normal_easy = win_rate(D_NORMAL, D_EASY, matches);
    let hard_easy = win_rate(D_HARD, D_EASY, matches);
    win_rate(D_EASY, D_EASY, matches);
    win_rate(D_HARD, D_HARD, matches);
    assert(normal_easy >= 55 && hard_easy >= 65 && hard_normal >= 50);
}

fn check_ai_vs_idle() {
    // A CPU that is not opposed finishes a match against a sleeping ship, so a replay with no
    // input still completes.
    for level: i32 in 3 {
        var g = create(11 + level as u64, 1);
        g.run.mode = M_SOLO;
        g.run.level = level;
        begin_match(g);
        var ticks: i32 = 0;
        while g.run.phase != Phase.MatchEnd && ticks < 60 * 60 * 30 { step(g, idle_input()); ticks++; }
        assert(g.run.phase == Phase.MatchEnd);
        print("level ", level, " beat a sleeping ship in ", ticks / 60, " s");
    }
}

fn check_info() {
    let i = info();
    assert(termcade::valid(i) && i.id == "gravwell" && i.layer_count == 3);
    assert(termcade::fits(i, loon::TerminalSize { 80, 24 }));
    assert(PICK_NAMES.len == 4 && ARENA_NAMES.len == ARENAS);
    // Input pack: the raw keys do not collide.
    var seen: u64 = 0;
    for i: i32 in termcade::RAW_COUNT {
        let bit: u64 = 1 << i;
        assert((seen & bit) == 0);
        seen |= bit;
    }
    assert(termcade::raw_bit('A') == termcade::raw_bit('a') && termcade::raw_bit('?') == 0);
    for i: i32 in termcade::RAW_COUNT {
        let id = termcade::raw_id(i);
        let key = loon_terminal::Key { code: id.code, scalar: id.scalar, .. };
        assert(termcade::raw_key(key) == (1 as u64) << i);
    }
}

// Sound cues: deterministic, bounded per step, output only (the result is the same as a plain replay).
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/gravwell/replay.txt", text));
    var quiet = create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(quiet, termcade::Timing.Fixed, text, plain, offset, step, result));
    var game = create(42, 1);
    var cues: termcade::Cue[>..] = [];
    var outcome = termcade::Result { .. };
    assert(termcade::replay_cues(game, termcade::Timing.Fixed, text, cues, outcome, offset, step, result));
    assert(outcome.score == plain.score && outcome.complete == plain.complete && outcome.category == plain.category);
    var again = create(42, 1);
    var cues_again: termcade::Cue[>..] = [];
    assert(termcade::replay_cues(again, termcade::Timing.Fixed, text, cues_again, outcome, offset, step, result));
    assert(cues.len > 0 && cues.len == cues_again.len);
    var counts:    i32[16] = [0; 16];
    var per_step:  i32     = 0;
    var last_step: i32     = -1;
    for i in cues.len {
        assert(cues[i].id == cues_again[i].id && cues[i].arg == cues_again[i].arg && cues[i].step == cues_again[i].step);
        assert(cues[i].step >= last_step && cues[i].id >= 1 && cues[i].id <= CUE_PICKUP);
        per_step = if cues[i].step == last_step { per_step + 1 } else { 1 };
        assert(per_step <= termcade::CUES_PER_STEP);
        last_step = cues[i].step;
        counts[cues[i].id]++;
    }
    // Round starts are announced once per round, each round win once, and the match ends with one champion cue.
    assert(counts[CUE_ROUND_START] == game.run.round + 1);
    assert(counts[CUE_ROUND_WIN] == game.run.round + 1 && counts[CUE_MATCH_WIN] == 1);
    assert(counts[CUE_DESTROY] > 0 && counts[CUE_SHOT] > 0 && counts[CUE_THRUST] > 0);
    // The match's champion cue is the last one, on the step the match ended.
    assert(cues[cues.len - 1].id == CUE_MATCH_WIN && cues[cues.len - 1].arg == game.run.champion);
    // The first round starts when the opening countdown ends (pinned for the shipped replay).
    for i in cues.len { if cues[i].id == CUE_ROUND_START { assert(cues[i].step == 174); break; } }
    assert(termcade::cue_count() == 0);
}

fn checks() {
    if args().len > 1 && args()[1] == "--bots" {
        var n: i32 = 24;
        if args().len > 2 { n = termcade::decimal(args()[2]) as i32; }
        check_ladder(n);
        for level: i32 in 3 { arena_report(level, n / 2); }
        return;
    }
    check_info();
    check_orbits();
    check_well_kills();
    check_wrap();
    check_shots();
    check_hits_and_rounds();
    check_mines_and_pickups();
    check_hyperspace();
    check_arenas();
    check_sudden_death();
    check_input_mapping();
    check_inferred_input();
    check_menu_and_flow();
    check_aim_solver();
    check_ai_survival();
    check_ai_vs_idle();
    check_cues();
    check_ladder(8);
    print("Gravwell checks passed");
}

fn ::main() { gravwell::checks(); }
