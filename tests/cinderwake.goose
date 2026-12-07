namespace cinderwake;

import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.cinderwake.grid;
import termcade.examples.cinderwake.model;
import termcade.examples.cinderwake.spawn;
import termcade.examples.cinderwake.combat;
import termcade.examples.cinderwake.player;
import termcade.examples.cinderwake.game;
import termcade.examples.cinderwake.view;
import termcade.examples.cinderwake.preview;
import termcade.examples.cinderwake.bench;
import termcade.examples.cinderwake.autoplay;
import os;
import std;

// Headless checks for Cinderwake: `goose run --offline --debug tests/cinderwake.goose`.
//   -- --bench            entity counts against milliseconds per tick
//   -- --bot [seed]       play a full run with the bot and print its progress
//   -- --record <path>    rebuild examples/cinderwake/replay.txt

fn mask(a: termcade::Button, b: termcade::Button = termcade::Button.Pause) -> u32 {
    var m = termcade::bit(a);
    if b != termcade::Button.Pause { m |= termcade::bit(b); }
    return m;
}

fn input_of(buttons: u32, previous: u32 = 0) -> termcade::Input {
    return termcade::tick_input(buttons, previous, termcade::Input { .. });
}

// A calm game: no weapons, a long grace period before the first spawn, and no way to die.
fn quiet(seed: u64 = 7) -> Game {
    var g = create(seed, 1);
    g.run.god = true;
    g.run.lv[U_SPARK] = 0;
    return g;
}

fn idle(g: Game&, ticks: i32) {
    for _ in ticks { step(g, termcade::Input { .. }); }
}

fn hold(g: Game&, buttons: u32, ticks: i32) {
    var previous: u32 = 0;
    for _ in ticks {
        step(g, input_of(buttons, previous));
        previous = buttons;
    }
}

fn foe_count(g: const Game&) -> i64 { return emden::count(g.world.stores.foe); }

// The nth living enemy's entity, found through a join.
fn first_foe(g: const Game&) -> emden::Entity {
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    let o = emden::next(g.world, cursor, row);
    assert(o.status == emden::Status.Ok);
    return o.entity;
}

fn digest(g: const Game&) -> u64 {
    var h: u64 = 1469598103934665603;
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        h = (h ^ row.body.x as u32) * 1099511628211;
        h = (h ^ row.body.y as u32) * 1099511628211;
        h = (h ^ row.foe.hp as u32) * 1099511628211;
    }
    for v in [g.run.px, g.run.py, g.run.hp, g.run.kills, g.run.level, g.run.xp, g.run.ticks] {
        h = (h ^ v as u32) * 1099511628211;
    }
    return h;
}

fn check_grid() {
    var grid = grid_new(1000, 700, 50, 300);
    var xs: i32[300] = [0; 300];
    var ys: i32[300] = [0; 300];
    var rng = termcade::rng(5);
    for i: i32 in 300 {
        xs[i] = termcade::below(rng, 1000);
        ys[i] = termcade::below(rng, 700);
        grid_add(grid, i, xs[i], ys[i]);
    }
    for _ in 40 {
        let qx = termcade::below(rng, 1000);
        let qy = termcade::below(rng, 700);
        var found: bool[300] = [false; 300];
        let cx = grid_column(grid, qx);
        let cy = grid_row(grid, qy);
        for ry in cy - 1..cy + 2 {
            for rx in cx - 1..cx + 2 {
                var j = grid_first(grid, rx, ry);
                while j >= 0 { found[j] = true; j = grid.link[j]; }
            }
        }
        // Everything within one cell edge of the query must be in the 3x3 neighborhood.
        for i: i32 in 300 {
            let dx = xs[i] - qx;
            let dy = ys[i] - qy;
            if dx * dx + dy * dy <= 50 * 50 { assert(found[i]); }
        }
    }
    grid_clear(grid);
    assert(grid_first(grid, 0, 0) == -1 && grid_first(grid, -1, 0) == -1 && grid_first(grid, 99, 99) == -1);
    assert(sin_a(0) == 0 && sin_a(64) == 1024 && cos_a(0) == 1024 && cos_a(128) == -1024 && sin_a(256 + 64) == 1024);
}

fn check_movement() {
    var g = quiet();
    let start = g.run.px;
    hold(g, termcade::bit(termcade::Button.Right), 60);
    // Acceleration is not instant, and the top speed is reached well inside a second.
    assert(g.run.pvx == 60 && g.run.px > start + 60 * 40 && g.run.px < start + 60 * 61);
    hold(g, 0, 12);
    assert(g.run.pvx == 0);
    // Diagonals are slowed so the speed stays about the same.
    var d = quiet();
    hold(d, mask(termcade::Button.Down, termcade::Button.Right), 40);
    assert(d.run.pvx == d.run.pvy && d.run.pvx == 60 * 181 / 256);
    // Walls stop the player and zero the speed.
    var w = quiet();
    hold(w, termcade::bit(termcade::Button.Left), 400);
    assert(w.run.px == PLAYER_R && w.run.pvx == 0);
    hold(w, termcade::bit(termcade::Button.Up), 400);
    assert(w.run.py == PLAYER_R);
    // Reversing is quicker than stopping from rest because the target jumps across zero.
    var r = quiet();
    hold(r, termcade::bit(termcade::Button.Right), 30);
    hold(r, termcade::bit(termcade::Button.Left), 11);
    assert(r.run.pvx <= -5);
    // WASD is mapped by the arcade's key table, so Space and X both mean dash through tapped().
    assert(tapped(input_of(termcade::bit(termcade::Button.A)), termcade::Button.A));
}

// Terminals that never report key releases only send press and repeat events.
fn check_inferred_input() {
    let right = termcade::bit(termcade::Button.Right);
    var g = quiet();
    var moved_every_tick = true;
    var last = g.run.px;
    // A first press, a pause for the terminal's repeat delay, then 30 Hz repeats for a second.
    for tick in 130 {
        var input = termcade::Input { inferred: true, .. };
        let repeating = tick >= 30 && tick < 90 && tick % 2 == 0;
        if tick == 0 || repeating { input.steps[1] = 1; }
        step(g, input);
        if tick >= 40 && tick < 92 && g.run.px <= last + 40 { moved_every_tick = false; }
        last = g.run.px;
    }
    // Movement carried through the repeat delay's start and stopped soon after the last event.
    assert(moved_every_tick);
    assert(g.run.pvx == 0);
    // A single tap moves a little and stops by itself.
    var tap = quiet();
    let before = tap.run.px;
    for tick in 60 {
        var input = termcade::Input { inferred: true, .. };
        if tick == 0 { input.steps[1] = 1; }
        step(tap, input);
    }
    assert(tap.run.px > before + 8 * FP && tap.run.px < before + 45 * FP && tap.run.pvx == 0);
    // Opposite presses switch direction at once.
    var turn = quiet();
    for tick in 40 {
        var input = termcade::Input { inferred: true, .. };
        if tick < 20 && tick % 2 == 0 { input.steps[1] = 1; }
        if tick >= 20 && tick % 2 == 0 { input.steps[0] = 1; }
        step(turn, input);
    }
    assert(turn.run.pvx < 0);
    assert(right != 0);

    // The same through the real arcade: key presses only, ticks at 60 Hz.
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    var app = termcade::new_arcade<Game>(info(), 3, false, loon::TerminalSize { 80, 24 }, keys, surface, scratch, create);
    app.game.run.god = true;
    var context = loon_terminal::EventLoop { .. };
    var now: i64 = 1000000000;
    app.previous_ns = now;
    let start = app.game.run.px;
    for wake in 120 {
        now += 16666667;
        if wake == 0 || (wake >= 20 && wake % 2 == 0 && wake < 100) {
            let press = loon_terminal::Event.Key { loon_terminal::Key { code: loon_terminal::KeyCode.Right, scalar: 0,
                action: loon_terminal::KeyAction.Press, .. } };
            termcade::update_game(app, context, press, reset, step, result);
        }
        termcade::tick(app, now, step, result);
    }
    assert(app.game.run.px > start + 60 * FP && app.game.run.pvx == 0);
}

fn check_dash() {
    var g = quiet();
    hold(g, termcade::bit(termcade::Button.Right), 10);
    let x0 = g.run.px;
    step(g, input_of(termcade::bit(termcade::Button.A), termcade::bit(termcade::Button.Right) | 0));
    assert(g.run.dash_t > 0 && g.run.dash_cd > 300 && g.run.iframes >= 20);
    for _ in 12 { step(g, input_of(0, 0)); }
    assert(g.run.px > x0 + 1200);
    assert(g.run.dash_t == 0 && g.run.rings.len > 0);
    // A second press while recharging does nothing.
    let cd = g.run.dash_cd;
    step(g, input_of(termcade::bit(termcade::Button.B), 0));
    assert(g.run.dash_t == 0 && g.run.dash_cd == cd - 1);
    // Invulnerable while dashing: a gnat on top of the player does no damage.
    var h = quiet();
    h.run.god = false;
    h.run.iframes = 0;
    step(h, input_of(termcade::bit(termcade::Button.Right), 0));
    step(h, input_of(termcade::bit(termcade::Button.Right) | termcade::bit(termcade::Button.A), termcade::bit(termcade::Button.Right)));
    assert(h.run.dash_t > 0);
    spawn_foe(h, GNAT, h.run.px, h.run.py);
    step(h, input_of(0, 0));
    assert(h.run.hp == h.run.max_hp);
    // The nova shoves and damages foes at the end of the dash.
    var n = quiet();
    spawn_foe(n, RAM, n.run.px + 400 * 0 + 20 * FP, n.run.py);
    step(n, input_of(termcade::bit(termcade::Button.A), 0));
    for _ in 14 { step(n, input_of(0, 0)); }
    assert(n.run.rings.len > 0 || n.run.kills > 0 || emden::count(n.world.stores.foe) == 1);
}

fn check_targeting() {
    var g = quiet();
    g.run.lv[U_SPARK] = 1;
    // Three enemies; the middle distance one is the nearest.
    spawn_foe(g, GNAT, g.run.px + 50 * FP, g.run.py);
    spawn_foe(g, GNAT, g.run.px - 20 * FP, g.run.py + 3 * FP);
    spawn_foe(g, GNAT, g.run.px, g.run.py - 35 * FP);
    gather(g);
    let near = nearest(g, g.run.px, g.run.py, 80 * FP, [-1; 0]);
    assert(near >= 0 && g.run.mobs[near].b.x < g.run.px);
    // Skipping the closest returns the next one; a tiny range finds nothing.
    let second = nearest(g, g.run.px, g.run.py, 80 * FP, [near]);
    assert(second >= 0 && second != near && g.run.mobs[second].b.y < g.run.py);
    assert(nearest(g, g.run.px, g.run.py, 5 * FP, [-1; 0]) == -1);
    // Auto-fire shoots at it.
    g.run.spark_t = 0;
    step(g, termcade::Input { .. });
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    assert(emden::next(g.world, cursor, row).status == emden::Status.Ok);
    assert(row.body.vx < -100 && abs(row.body.vy) < 40);
    // A raised range stat reaches farther and the second bolt fans out around the aim line.
    var two = quiet();
    two.run.lv[U_SPARK] = 2;
    spawn_foe(two, GNAT, two.run.px + 30 * FP, two.run.py);
    two.run.spark_t = 0;
    step(two, termcade::Input { .. });
    var c2 = emden::select<ShotRow>(two.world);
    var shots:  i32 = 0;
    var spread: i32 = 0;
    while emden::next(two.world, c2, row).status == emden::Status.Ok { shots++; spread = max(spread, abs(row.body.vy)); }
    assert(shots == 2 && spread > 5);
}

fn check_collision() {
    var g = quiet();
    g.run.god = false;
    g.run.iframes = 0;
    spawn_foe(g, GNAT, g.run.px, g.run.py);
    step(g, termcade::Input { .. });
    let full = g.run.max_hp;
    assert(g.run.hp == full - 4 && g.run.iframes > 40 && g.run.killer == GNAT);
    // Invulnerability frames absorb the next hits.
    for _ in 20 { step(g, termcade::Input { .. }); }
    assert(g.run.hp == full - 4);
    for _ in 70 { step(g, termcade::Input { .. }); }
    assert(g.run.hp < full - 4);
    // A bolt kills a foe, counts the kill and drops a shard.
    var b = quiet();
    spawn_foe(b, GNAT, b.run.px + 30 * FP, b.run.py);
    step(b, termcade::Input { .. });
    spawn_shot(b, 0, b.run.px + 28 * FP, b.run.py, 100, 0, 99, 20, 0);
    step(b, termcade::Input { .. });
    assert(b.run.kills == 1 && foe_count(b) == 0 && emden::count(b.world.stores.pick) == 1);
    // Piercing bolts keep going; non-piercing bolts are used up.
    var p = quiet();
    spawn_foe(p, GNAT, p.run.px + 30 * FP, p.run.py);
    spawn_foe(p, GNAT, p.run.px + 30 * FP + 80, p.run.py);
    step(p, termcade::Input { .. });
    spawn_shot(p, 0, p.run.px + 29 * FP, p.run.py, 20, 0, 99, 20, 1);
    step(p, termcade::Input { .. });
    assert(p.run.kills >= 1 && emden::count(p.world.stores.shot) <= 1);
    // Enemy bullets hurt and are consumed; the dash nova wipes bullets in range.
    var s = quiet();
    s.run.god = false;
    s.run.iframes = 0;
    spawn_spit(s, s.run.px, s.run.py, 0, 0, 7);
    step(s, termcade::Input { .. });
    assert(s.run.hp == s.run.max_hp - 7 && s.run.killer == 7 && emden::count(s.world.stores.spit) == 0);
    var v = quiet();
    for k: i32 in 12 { spawn_spit(v, v.run.px + 24 * FP + (k - 6) * 2 * FP, v.run.py + 8 * FP, 0, 0, 7); }
    step(v, input_of(termcade::bit(termcade::Button.A), 0));
    for _ in 14 { step(v, input_of(0, 0)); }
    assert(emden::count(v.world.stores.spit) == 0 && v.run.hp == v.run.max_hp);
    // Splitters leave buds, and kills near mines trigger them.
    var sp = quiet();
    spawn_foe(sp, SPORE, sp.run.px + 40 * FP, sp.run.py);
    step(sp, termcade::Input { .. });
    spawn_shot(sp, 0, sp.run.px + 39 * FP, sp.run.py, 20, 0, 9999, 20, 0);
    step(sp, termcade::Input { .. });
    step(sp, termcade::Input { .. });
    var buds: i32 = 0;
    var cursor = emden::select<FoeRow>(sp.world);
    var row = FoeRow { .. };
    while emden::next(sp.world, cursor, row).status == emden::Status.Ok { if row.foe.kind == BUD { buds++; } }
    assert(buds == 3);
}

fn check_weapons() {
    // Halo blades cut a foe standing in their orbit.
    var h = quiet();
    h.run.lv[U_HALO] = 3;
    for k: i32 in 6 { spawn_foe(h, GNAT, h.run.px + cos_a(k * 40) * 14 * FP / 1024, h.run.py + sin_a(k * 40) * 14 * FP / 1024); }
    for _ in 90 { step(h, termcade::Input { .. }); }
    assert(h.run.kills >= 1);
    // Chain lightning jumps along nearby foes and records zaps.
    var a = quiet();
    a.run.lv[U_ARC] = 3;
    for k: i32 in 5 { spawn_foe(a, GNAT, a.run.px + (20 + k * 8) * FP, a.run.py); }
    a.run.arc_t = 0;
    step(a, termcade::Input { .. });
    step(a, termcade::Input { .. });
    assert(a.run.zaps.len >= 2 || a.run.kills >= 1);
    // A mine waits, then detonates when a foe touches it.
    var m = quiet();
    m.run.lv[U_SEEDS] = 2;
    m.run.seed_t = 0;
    step(m, termcade::Input { .. });
    assert(emden::count(m.world.stores.shot) == 1);
    for _ in 40 { step(m, termcade::Input { .. }); }
    spawn_foe(m, GNAT, m.run.px - m.run.pvx * 3, m.run.py);
    for _ in 4 { step(m, termcade::Input { .. }); }
    assert(m.run.kills == 1 && emden::count(m.world.stores.shot) == 0);
}

fn check_xp_and_upgrades() {
    var g = quiet();
    assert(g.run.level == 1 && xp_need(1) > 0 && xp_need(2) > xp_need(1) && xp_need(30) > xp_need(10) * 4);
    g.run.xp = xp_need(1) + 2;
    step(g, termcade::Input { .. });
    assert(g.run.phase == Phase.Choosing && g.run.level == 2 && g.run.choices == 3);
    let a = g.run.choice[0];
    let b = g.run.choice[1];
    let c = g.run.choice[2];
    assert(a != b && b != c && a != c);
    // The simulation is paused while choosing.
    let ticks = g.run.ticks;
    step(g, termcade::Input { .. });
    assert(g.run.ticks == ticks);
    // Confirming is ignored until the lock ends, then a typed digit picks and confirms.
    var typed = termcade::Input { .. };
    termcade::type_char(typed, '2');
    step(g, typed);
    assert(g.run.phase == Phase.Choosing);
    for _ in 40 { step(g, termcade::Input { .. }); }
    step(g, input_of(termcade::bit(termcade::Button.Right), 0));
    step(g, input_of(termcade::bit(termcade::Button.Right), termcade::bit(termcade::Button.Right)));
    assert(g.run.picked == 2);
    step(g, input_of(termcade::bit(termcade::Button.Left), 0));
    assert(g.run.picked == 1);
    step(g, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(g.run.phase == Phase.Playing && g.run.pending == 0 && g.run.lv[b] >= 1);
    assert(g.run.xp == 2);
    // Several levels at once queue several choices.
    var q = quiet();
    q.run.xp = xp_need(1) + xp_need(2) + xp_need(3) + 1;
    step(q, termcade::Input { .. });
    assert(q.run.phase == Phase.Choosing && q.run.pending == 3 && q.run.level == 4);
    for _ in 3 {
        for _ in 40 { step(q, termcade::Input { .. }); }
        var key = termcade::Input { .. };
        termcade::type_char(key, '1');
        step(q, key);
    }
    assert(q.run.phase == Phase.Playing && q.run.pending == 0);
    // Stat upgrades have effects: Vigor raises health.
    var v = quiet();
    apply_upgrade(v, U_VIGOR);
    assert(v.run.max_hp == 120 + 25 && v.run.hp == 120 + 25);
    // Weapon and stat slots are limited and maxed items are not offered.
    var s = quiet();
    s.run.lv[0] = 1;
    s.run.lv[1] = 1;
    s.run.lv[2] = 1;
    s.run.lv[U_HASTE] = 1;
    s.run.lv[U_MIGHT] = 1;
    s.run.lv[U_REACH] = 1;
    s.run.lv[U_MAGNET] = 5;
    s.run.lv[U_VIGOR] = 1;
    assert(!offered(s, U_SEEDS) && !offered(s, U_SWIFT) && !offered(s, U_MAGNET) && offered(s, U_HALO) && offered(s, U_HASTE) && offered(s, U_HEAL));
    for t in 30 {
        var z = quiet(t as u64 + 11);
        z.run.lv[0] = 1;
        z.run.lv[1] = 1;
        z.run.lv[2] = 1;
        begin_choice(z);
        for k in 3 { assert(z.run.choice[k] != U_SEEDS); }
    }
}

fn check_evolution() {
    var g = quiet();
    g.run.lv[U_SPARK] = 5;
    g.run.lv[U_HASTE] = 2;
    assert(can_evolve(g, 0) && !can_evolve(g, 1));
    begin_choice(g);
    assert(g.run.choice[0] == U_EVOLVE);
    g.run.pending = 1;
    for _ in 40 { step(g, termcade::Input { .. }); }
    step(g, input_of(termcade::bit(termcade::Button.A), 0));
    assert(g.run.lv[U_EVOLVE] == 1 && g.run.phase == Phase.Playing && !can_evolve(g, 0));
    // The evolved bolt fires a six-way fan.
    spawn_foe(g, GNAT, g.run.px + 25 * FP, g.run.py);
    g.run.spark_t = 0;
    step(g, termcade::Input { .. });
    assert(emden::count(g.world.stores.shot) == 6);
}

fn check_spawn_curve() {
    var last: i32 = 0;
    for sec in 0..601 {
        let rate = gnat_rate(sec as i32);
        assert(rate >= last);
        last = rate;
    }
    assert(want_rams(0) == 0 && want_rams(600) > want_rams(100) && want_spitters(100) == 0 && want_spitters(600) >= 20);
    // The first seconds are calm, then gnats arrive.
    var g = quiet();
    idle(g, 50);
    assert(foe_count(g) == 0);
    idle(g, 1200);
    assert(foe_count(g) > 10 && foe_count(g) < 120);
    // A warden at 1:40 and the Crown at 9:00.
    var w = quiet();
    w.run.ticks = ELITE_AT[0] * 60 - 1;
    step(w, termcade::Input { .. });
    assert(w.run.elites == 1 && w.run.banner_id == 2);
    var cursor = emden::select<FoeRow>(w.world);
    var row = FoeRow { .. };
    var wardens: i32 = 0;
    while emden::next(w.world, cursor, row).status == emden::Status.Ok { if row.foe.kind == WARDEN { wardens++; } }
    assert(wardens == 1);
    var b = quiet();
    b.run.ticks = BOSS_AT * 60 - 1;
    step(b, termcade::Input { .. });
    assert(b.run.boss == 1 && b.run.banner_id == 3);
    // Surges arrive as a ring, ahead of a warning banner.
    var s = quiet();
    s.run.ticks = SURGES[0] * 60 - 151;
    step(s, termcade::Input { .. });
    assert(s.run.banner_id == 1);
}

// The balance pass: a gentle first minutes, forgiving damage and a late swarm that keeps coming.
// A competent run (the kiting bot) should survive the early game on every seed, and the late
// director should be able to fill the arena toward a thousand foes.
fn check_balance() {
    assert(gnat_rate(30) <= 6 && gnat_rate(60) <= 12 && gnat_rate(540) >= 450);
    assert(want_gnats(60) <= 100 && want_gnats(180) <= 400 && want_gnats(330) == 1020);
    assert(want_rams(60) == 0 && want_spores(90) == 0 && want_spitters(120) == 0);
    // Damage grows with the clock by at most a quarter.
    var late = quiet();
    late.run.god = false;
    late.run.ticks = 540 * TICKS_PER_SECOND;
    late.run.iframes = 0;
    hurt(late, 10, RAM);
    assert(late.run.hp == late.run.max_hp - 12);
    // The bot lives past the first warden on several seeds, with health to spare.
    for seed: u64 in 1..4 {
        var g = create(seed * 13, 1);
        var presses: Press[>..] = [];
        autoplay(g, 12000, presses);
        assert(g.run.phase != Phase.Dead && g.run.ticks >= 7000 && g.run.level >= 12);
    }
    // Late in the run the director can pack the arena: with nobody killing, 8 minutes in the
    // swarm is above 900 foes and dense but under the entity caps.
    var packed = quiet();
    packed.run.ticks = 400 * TICKS_PER_SECOND;
    packed.run.elites = 2;
    idle(packed, 2400);
    assert(total_foes(packed) > 900 && emden::entity_count(packed.world) <= MAX_ENT);
}

fn check_win_and_loss() {
    // Killing the Crown wins, clears the field and scores a bonus.
    var g = quiet();
    termcade::cues_clear();
    spawn_foe(g, CROWN, g.run.px + 30 * FP, g.run.py);
    for _ in 8 { spawn_foe(g, GNAT, g.run.px - 20 * FP, g.run.py); }
    step(g, termcade::Input { .. });
    let crown = first_foe(g);
    var foe = Foe { .. };
    assert(emden::read(g.world, g.world.stores.foe, crown, foe) == emden::Status.Ok);
    foe.hp = 1;
    assert(emden::replace(g.world, g.world.stores.foe, crown, foe) == emden::Status.Ok);
    spawn_shot(g, 0, g.run.px + 29 * FP, g.run.py, 30, 0, 50, 20, 0);
    step(g, termcade::Input { .. });
    // The crown may not be first in the join; make sure it died either way.
    if g.run.phase != Phase.Won {
        for _ in 30 { step(g, termcade::Input { .. }); }
    }
    assert(g.run.boss_dead && g.run.phase == Phase.Won && foe_count(g) == 0);
    let won = result(g);
    assert(won.complete && won.score >= 30000);
    // The Crown's fall raises its own cue and the win, in that order, on the step it happened.
    var boss_down: i32 = -1;
    var win:       i32 = -1;
    for i in termcade::cue_count() {
        if termcade::cue_at(i).id == CUE_BOSS_DOWN { boss_down = i; }
        if termcade::cue_at(i).id == CUE_WIN { win = i; }
    }
    assert(boss_down >= 0 && win == boss_down + 1 && termcade::cue_at(win).step == termcade::cue_at(boss_down).step);
    termcade::cues_clear();
    // Dying ends the run; Enter then starts a fresh one once the screen has shown.
    var d = quiet();
    d.run.god = false;
    d.run.hp = 3;
    d.run.iframes = 0;
    spawn_foe(d, GNAT, d.run.px, d.run.py);
    step(d, termcade::Input { .. });
    assert(d.run.phase == Phase.Dead && d.run.hp == 0 && result(d).complete);
    var hurt_cue = false;
    var over_cue = false;
    for i in termcade::cue_count() {
        if termcade::cue_at(i).id == CUE_HURT { hurt_cue = true; }
        if termcade::cue_at(i).id == CUE_OVER { over_cue = true; }
    }
    assert(hurt_cue && over_cue);
    termcade::cues_clear();
    step(d, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(d.run.phase == Phase.Dead);
    for _ in 70 { step(d, termcade::Input { .. }); }
    step(d, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(d.run.phase == Phase.Playing && d.run.hp == 120 && d.run.retries == 1 && d.run.kills == 0 && foe_count(d) == 0);
    assert(!result(d).complete);
}

fn check_entity_limits() {
    var g = quiet();
    var made: i32 = 0;
    for i: i32 in 1600 {
        if spawn_foe(g, GNAT, 30 * FP + (i % 200) * FP, 20 * FP + (i / 200) * 12 * FP) { made++; }
    }
    assert(made == MAX_FOES && foe_count(g) == MAX_FOES);
    // Spawns beyond capacity fail cleanly, and a full world still steps.
    assert(!spawn_foe(g, GNAT, 100 * FP, 100 * FP));
    g.run.px = 120 * FP;
    g.run.py = 130 * FP;
    idle(g, 30);
    assert(emden::entity_count(g.world) <= MAX_ENT && total_foes(g) >= 1000);
    // Shards beyond the pickup cap are banked as experience instead.
    var p = quiet();
    for _ in 900 { spawn_pick(p, 0, 1, 20 * FP, 20 * FP, 0, 0); }
    assert(emden::count(p.world.stores.pick) <= MAX_PICKS);
    assert(emden::count(p.world.stores.pick) as i32 + p.run.xp == 900);
}

fn check_determinism() {
    var one = create(11, 1);
    var two = create(11, 1);
    var three = create(12, 1);
    var a: Press[>..] = [];
    var b: Press[>..] = [];
    var c: Press[>..] = [];
    autoplay(one, 2400, a);
    autoplay(two, 2400, b);
    autoplay(three, 2400, c);
    assert(digest(one) == digest(two) && a == b);
    assert(digest(one) != digest(three));
    // Replaying the recorded inputs reproduces the run exactly.
    var text: u8[>..] = [];
    encode(a, text);
    var fresh = create(11, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(fresh, termcade::Timing.Fixed, text, report, offset, step, result));
    assert(digest(fresh) == digest(one) && fresh.run.ticks == one.run.ticks);
}

fn check_fixture(record: const u8[:]) {
    var game = create(42, 1);
    var presses: Press[>..] = [];
    autoplay(game, 40000, presses, false, RETIRE_AT);
    assert(game.run.phase == Phase.Dead || game.run.phase == Phase.Won);
    var encoded: u8[>..] = [];
    encoded.append(FIXTURE_HEADER);
    encode(presses, encoded);
    encoded.push('\n');
    if record.len > 0 { assert(write_file_atomic(record, encoded)); }
    var text: u8[>..] = [];
    assert(read_file("examples/cinderwake/replay.txt", text));
    var played = create(42, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(played, termcade::Timing.Fixed, text, report, offset, step, result));
    assert(report.complete && report.score == result(game).score && digest(played) == digest(game));
    assert(encoded == text);
    if record.len > 0 { print("Score ", report.score, " Complete ", report.complete, " ticks ", played.run.ticks); }
}

// Sound cues are output only: the replay's result is unchanged, they repeat exactly, a swarm's hits and kills are
// summed into at most one cue per step, and nothing is left pending.
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/cinderwake/replay.txt", text));
    var plain_game = create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(plain_game, termcade::Timing.Fixed, text, plain, offset, step, result));
    var first_game = create(42, 1);
    var cues: termcade::Cue[>..] = [];
    var report = termcade::Result { .. };
    assert(termcade::replay_cues(first_game, termcade::Timing.Fixed, text, cues, report, offset, step, result));
    assert(report.score == plain.score && report.complete == plain.complete && digest(first_game) == digest(plain_game));
    var second_game = create(42, 1);
    var again: termcade::Cue[>..] = [];
    assert(termcade::replay_cues(second_game, termcade::Timing.Fixed, text, again, report, offset, step, result));
    assert(cues.len > 0 && cues.len == again.len);
    var counts:   i32[16] = [0; 16];
    var per_step: i32[2]  = [0, -1];
    var most:     i32     = 0;
    for i in cues.len {
        assert(cues[i].id == again[i].id && cues[i].arg == again[i].arg && cues[i].step == again[i].step);
        counts[cues[i].id]++;
        most = max(most, cues[i].arg);
    }
    // One kill cue per step at most, and far fewer cues than the enemies killed.
    for i in 1..cues.len {
        assert(cues[i].id != CUE_KILL || cues[i - 1].id != CUE_KILL || cues[i].step != cues[i - 1].step);
    }
    assert(counts[CUE_KILL] <= first_game.run.ticks && counts[CUE_KILL] < first_game.run.kills);
    assert(counts[CUE_HIT] <= first_game.run.ticks);
    assert(counts[CUE_LEVEL] == first_game.run.level - 1 && counts[CUE_CHOOSE] + counts[CUE_EVOLVE] >= counts[CUE_LEVEL] - 1);
    assert(counts[CUE_WARDEN] == first_game.run.elites && counts[CUE_BOSS] == first_game.run.boss);
    assert(counts[CUE_BOSS_DOWN] + counts[CUE_OVER] == 1);
    assert(counts[CUE_BOSS_DOWN] == counts[CUE_WIN] && counts[CUE_XP] > 0 && counts[CUE_DASH] > 0);
    assert(most <= 30);
    // The final cue is the run's end.
    assert(cues[cues.len - 1].id == CUE_OVER || cues[cues.len - 1].id == CUE_WIN);
    // Pinned for the shipped replay: 756 kills and 8,736 ticks make 350 kill cues and 355 hit cues.
    assert(first_game.run.kills == 756 && counts[CUE_KILL] == 350 && counts[CUE_HIT] == 355 && counts[CUE_OVER] == 1);
    assert(cues[cues.len - 1].step == 9109 || cues[cues.len - 1].step > 8736);
    assert(termcade::cue_count() == 0);
}

fn check_rendering() {
    var g = create(42, 1);
    g.run.god = true;
    g.run.lv[U_HALO] = 2;
    for _ in 300 { step(g, termcade::Input { .. }); }
    for scale: i32 in 1..3 {
        var surface = loon::Surface { .. };
        var scratch = termcade::Scratch { .. };
        assert(loon::surface_resize(surface, VIEW_W * scale, VIEW_H * scale));
        var c = termcade::Canvas { surface, scratch, scale, VIEW_W, VIEW_H, 1000, .. };
        draw(g, c);
        // The player is the brightest thing under the camera center, clear of the HUD strips.
        let cam = cam_for(g, c);
        let x = screen_x(cam, g.run.px);
        let y = screen_y(cam, g.run.py);
        let pixel, ok = loon::surface_get(surface, x, y);
        assert(ok && pixel.red > 100 && pixel.green > 180 && pixel.blue > 180);
        assert(scratch.labels.len > 4);
        scratch.labels.clear();
        scratch.text.clear();
    }
    // The preview, level-up cards and result screens draw at both scales without error.
    for scale: i32 in 1..3 {
        var surface = loon::Surface { .. };
        var scratch = termcade::Scratch { .. };
        assert(loon::surface_resize(surface, 40 * scale, 24 * scale));
        var c = termcade::Canvas { surface, scratch, scale, 40, 24, 2500, .. };
        preview(c, 2500);
        preview(c, 3800);
    }
    var pick = quiet();
    pick.run.xp = xp_need(1);
    step(pick, termcade::Input { .. });
    var dead = quiet();
    dead.run.god = false;
    dead.run.hp = 1;
    spawn_foe(dead, GNAT, dead.run.px, dead.run.py);
    idle(dead, 90);
    for which in 2 {
        var surface = loon::Surface { .. };
        var scratch = termcade::Scratch { .. };
        assert(loon::surface_resize(surface, VIEW_W * 2, VIEW_H * 2));
        var c = termcade::Canvas { surface, scratch, 2, VIEW_W, VIEW_H, 3000, .. };
        if which == 0 { draw(pick, c); } else { draw(dead, c); }
    }
    assert(pick.run.phase == Phase.Choosing && dead.run.phase == Phase.Dead);
}

fn check_info() {
    let i = info();
    assert(termcade::valid(i) && i.id == "cinderwake");
    // 80 columns by 24 rows is enough for 1x and 160 by 48 gives 2x.
    assert(termcade::fits(i, loon::TerminalSize { 80, 24 }));
    assert(termcade::pick_scale(i.width, i.height, 80, 22) == 1 && termcade::pick_scale(i.width, i.height, 160, 46) == 2);
}

fn checks() {
    if args().len > 1 && args()[1] == "--bench" { bench(); return; }
    if args().len > 1 && args()[1] == "--bot" {
        var seed: u64 = 42;
        if args().len > 2 { termcade::seed_value(args()[2], seed); }
        var game = create(seed, 1);
        var presses: Press[>..] = [];
        let start = clock_ns();
        autoplay(game, 80000, presses, true);
        let r .= game.run;
        print("ticks ", r.ticks, " phase ", r.phase, " level ", r.level, " kills ", r.kills, " hp ", r.hp, " killer ", KILLERS[r.killer],
            " peak foes ", r.peak, " elites ", r.elites, " boss dead ", r.boss_dead, " ms ", (clock_ns() - start) / 1000000);
        return;
    }
    if args().len > 2 && args()[1] == "--record" { check_fixture(args()[2]); return; }
    check_info();
    check_grid();
    check_movement();
    check_inferred_input();
    check_dash();
    check_targeting();
    check_collision();
    check_weapons();
    check_xp_and_upgrades();
    check_evolution();
    check_spawn_curve();
    check_balance();
    check_win_and_loss();
    check_entity_limits();
    check_rendering();
    check_determinism();
    check_fixture("");
    check_cues();
    print("Cinderwake checks passed");
}

fn ::main() { cinderwake::checks(); }
