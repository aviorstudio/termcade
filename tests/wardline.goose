namespace wardline;

import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.wardline.model;
import termcade.examples.wardline.field;
import termcade.examples.wardline.waves;
import termcade.examples.wardline.sim;
import termcade.examples.wardline.commands;
import termcade.examples.wardline.ui;
import termcade.examples.wardline.game;
import termcade.examples.wardline.view;
import termcade.examples.wardline.bot;
import os;
import std;

fn checks() {
    if args().len > 1 && args()[1] == "--bot" {
        var seed: u64 = 42;
        var skill: i32 = 1;
        if args().len > 2 { termcade::seed_value(args()[2], seed); }
        if args().len > 3 { skill = args()[3].len as i32 - 1; }
        let start = clock_ns();
        var g = create(seed, 1);
        let rep = autoplay(g, skill, args().len > 4, 60 * 60 * 20, args().len > 5);
        print("ticks ", rep.ticks, " wave ", rep.wave, " lives ", rep.lives, " gold ", rep.gold, " kills ", rep.kills, " peak ", rep.peak,
            " towers ", rep.towers, " walls ", rep.walls, " won ", rep.won, " lost ", rep.lost, " ms ", (clock_ns() - start) / 1000000);
        return;
    }
    if args().len > 1 && args()[1] == "--probe" {
        var g = create(42, 1);
        let idle = termcade::Input { .. };
        for t: i32 in 3000 {
            step(g, idle);
            if t % 300 == 0 {
                var cursor = emden::select<FoeRow>(g.world);
                var row = FoeRow { .. };
                let o = emden::next(g.world, cursor, row);
                print("t ", t, " wave ", g.run.wave, " countdown ", g.run.countdown, " foes ", foes_alive(g), " lives ", g.run.lives, " first ", row.body.x, ",", row.body.y, " left ", row.foe.left, " groups ", g.run.groups.len);
            }
        }
        return;
    }
    print("Wardline checks passed");
}

fn ::main() { wardline::checks(); }
