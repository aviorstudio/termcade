namespace cinderwake;

import .model;
import .spawn;
import .game;
import termcade;
import emden;
import os;
import std;

// Headless benchmark: jump the clock to a point in the run, give the player a mid-game build and
// time simulation steps. Prints entity counts against milliseconds per tick.

fn arm(g: Game&, sec: i32) {
    let r .= g.run;
    r.god = true;
    r.ticks = sec * TICKS_PER_SECOND;
    r.elites = if sec >= 400 { 3 } else if sec >= 250 { 2 } else if sec >= 100 { 1 } else { 0 };
    r.boss = if sec >= 540 { 1 } else { 0 };
    let level = min(5, 1 + sec / 100);
    r.lv[U_SPARK] = level;
    r.lv[U_HALO] = level;
    r.lv[U_ARC] = min(level, 4);
    r.lv[U_HASTE] = 2;
    r.lv[U_MIGHT] = 2;
    r.max_hp = 100000;
    r.hp = 100000;
}

fn bench_point(sec: i32, ticks: i32, seed: u64, armed: bool) {
    var g = create(seed, 1);
    arm(g, sec);
    if !armed { g.run.lv[U_SPARK] = 0; g.run.lv[U_HALO] = 0; g.run.lv[U_ARC] = 0; }
    let idle = termcade::Input { .. };
    var worst:    i64 = 0;
    var total:    i64 = 0;
    var foes:     i64 = 0;
    var entities: i64 = 0;
    var peak:     i32 = 0;
    // Warm up to the target population first, untimed.
    for _ in 900 { step(g, idle); if g.run.phase == Phase.Choosing { confirm_choice(g, 0); } }
    for t in ticks {
        // Walk in a circle so the swarm keeps moving.
        let a = (t / 3) & 255;
        var input = termcade::Input { .. };
        if a < 64 { input.held = termcade::bit(termcade::Button.Right); }
        else if a < 128 { input.held = termcade::bit(termcade::Button.Down); }
        else if a < 192 { input.held = termcade::bit(termcade::Button.Left); }
        else { input.held = termcade::bit(termcade::Button.Up); }
        let start = clock_ns();
        step(g, input);
        let spent = clock_ns() - start;
        if g.run.phase == Phase.Choosing { confirm_choice(g, 0); }
        worst = max(worst, spent);
        total += spent;
        foes += total_foes(g);
        entities += emden::entity_count(g.world);
        peak = max(peak, total_foes(g));
    }
    print(if armed { "armed " } else { "swarm " }, "t=", sec, "s  foes avg ", foes / ticks, " peak ", peak, "  entities avg ", entities / ticks, "  particles ",
        termcade::fx_particle_count(g.fx), "  ms/tick avg ", total / ticks / 10000 / 100.0, " worst ", worst / 10000 / 100.0);
}

fn bench() {
    print("Cinderwake simulation benchmark (budget 16.7 ms per tick)");
    let points: i32[7] = [10, 90, 200, 300, 420, 520, 580];
    for sec in points { bench_point(sec, 600, 7, true); }
    for sec in points { bench_point(sec, 600, 7, false); }
}
