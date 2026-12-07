namespace silt;

import .sim;
import .levels;
import .game;
import .view;
import termcade;
import loon;
import os;
import std;

// Native benchmark: a busy sandbox (spouts of sand, water, oil and lava, a bonfire, a plant bed)
// stepped and painted through the real Arcade pipeline at a terminal size in Octant detail.
// Prints microseconds per step, per paint and per whole frame against the 16667 us budget.

fn bench_size(cols: i32, rows: i32, ticks: i32) {
    var keys = loon_terminal::KeyTracker { .. };
    var surface = termcade::Surface { .. };
    var scratch = termcade::Scratch { .. };
    scratch.detail = termcade::Detail.Octant;
    let size = termcade::TerminalSize { cols, rows };
    var app = termcade::new_arcade<Game>(info(), 42, true, size, keys, surface, scratch, create);
    app.game.persist = false;
    var frame = termcade::Frame { .. };
    assert(termcade::frame_begin(frame, cols, rows));
    termcade::paint_arcade(app, frame, draw, result);
    let g .= app.game;
    start_sandbox(g);
    let s .= g.sim;
    let m = map_for(s.w, s.h);
    box(s, m, STONE, 0, 70, 160, 10);
    box(s, m, WOOD, 20, 50, 20, 20);
    box(s, m, PLANT, 130, 50, 6, 20);
    spout(s, m, 50, 4, 6, 3, SAND);
    spout(s, m, 80, 4, 6, 3, WATER);
    spout(s, m, 110, 4, 6, 3, OIL);
    spout(s, m, 140, 4, 6, 3, LAVA);
    ignite(s, m, 20, 50, 5, 20);
    let idle = termcade::Input { .. };
    for _ in 600 { step(g, idle); }
    var step_total:  i64 = 0;
    var paint_total: i64 = 0;
    var worst:       i64 = 0;
    for _ in ticks {
        let a = clock_ns();
        step(g, idle);
        let b = clock_ns();
        termcade::paint_arcade(app, frame, draw, result);
        let c = clock_ns();
        step_total += b - a;
        paint_total += c - b;
        worst = max(worst, c - a);
    }
    print(cols, "x", rows, " grid ", s.w, "x", s.h, " awake ", s.awake, "/", s.cw * s.ch, "  step ", step_total / ticks / 1000, " us  paint ", paint_total / ticks / 1000,
        " us  frame ", (step_total + paint_total) / ticks / 1000, " us  worst ", worst / 1000, " us  (budget 16667)");
}

fn bench() {
    bench_size(80, 24, 300);
    bench_size(120, 36, 300);
    bench_size(200, 56, 300);
}
