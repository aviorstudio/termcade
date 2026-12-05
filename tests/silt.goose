namespace silt;

import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.silt.sim;
import termcade.examples.silt.levels;
import termcade.examples.silt.game;
import termcade.examples.silt.view;
import termcade.examples.silt.preview;
import termcade.examples.silt.autoplay;
import os;
import std;

fn quiet(w: i32 = DEFAULT_W, h: i32 = DEFAULT_H) -> Game {
    var g = create(7, 1);
    g.persist = false;
    for i in LEVELS { g.stars[i] = 0; }
    adopt(g, w, h);
    return g;
}

let GLYPHS: const u8[:] = " #:s~o^*%wpaLIzdDbgA?";

fn dump(s: Sim&) {
    var y: i32 = 0;
    while y < s.h {
        var line: u8[>..] = [];
        var x: i32 = 0;
        while x < s.w {
            // The most interesting material in the block wins.
            var best: i32 = 0;
            for dy: i32 in 4 { for dx: i32 in 2 {
                let m = mat_at(s, x + dx, y + dy);
                if m != 0 && (best == 0 || best == 1 || (m != 1 && m != 2 && m != 9 && m != 13)) { best = m; }
            } }
            line.push(GLYPHS[best]);
            x += 2;
        }
        print(line);
        y += 4;
    }
}

fn bot_report(index: i32, w: i32, h: i32, limit: i32 = 0) {
    var g = quiet(w, h);
    var replay: u8[>..] = [];
    let r = play(g, index, 60, limit, replay);
    if limit > 0 { dump(g.sim); }
    let names = ["playing", "WON", "lost"];
    print("L", index + 1, " ", level(index).name, ": ", names[r.outcome], " ticks ", r.ticks, " secs ", r.secs, " used ", r.used, "% stars ", r.stars,
        " progress ", r.progress, "% k=", g.sim.k);
}

fn bench(w: i32, h: i32) {
    var s = sim_new();
    sim_resize(s, w, h);
    set_scale(s, min(w * 16 / 160, h * 16 / 80));
    for x in w { spawn(s, x, h - 1, STONE); }
    for step in 900 {
        if step % 3 == 0 { brush(s, w / 3, h / 4, 6, SAND, 0); }
        if step % 3 == 1 { brush(s, w * 2 / 3, h / 4, 6, WATER, 0); }
        if step % 20 == 5 { brush(s, w / 2, h / 2, 4, FIRE, 0); }
        sim_step(s);
    }
    let start = clock_ns();
    for _ in 300 { sim_step(s); }
    let ns = clock_ns() - start;
    print(w, "x", h, " ", ns / 300 / 1000, " us/tick, awake chunks ", s.awake, "/", s.cw * s.ch);
}

fn decimal(text: const u8[:]) -> i64 {
    var n: i64 = 0;
    for ch in text { n = n * 10 + (ch - '0'); }
    return n;
}

fn ::main() {
    if args().len > 1 && args()[1] == "--bot" {
        let w = if args().len > 3 { silt::decimal(args()[3]) as i32 } else { 320 };
        let h = if args().len > 4 { silt::decimal(args()[4]) as i32 } else { 136 };
        let limit = if args().len > 5 { silt::decimal(args()[5]) as i32 } else { 0 };
        if args().len > 2 && args()[2] != "all" { silt::bot_report(silt::decimal(args()[2]) as i32 - 1, w, h, limit); return; }
        for i in silt::LEVELS { silt::bot_report(i, w, h); }
        return;
    }
    silt::bench(400, 196);
    silt::bench(160, 68);
}

