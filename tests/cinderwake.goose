namespace cinderwake;

import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.cinderwake.model;
import termcade.examples.cinderwake.spawn;
import termcade.examples.cinderwake.game;
import termcade.examples.cinderwake.bench;
import termcade.examples.cinderwake.autoplay;
import os;
import std;

fn ::main() {
    if args().len > 1 && args()[1] == "--bench" { cinderwake::bench(); return; }
    if args().len > 1 && args()[1] == "--bot" {
        var game = cinderwake::create(42, 1);
        var presses: cinderwake::Press[>..] = [];
        let start = clock_ns();
        cinderwake::autoplay(game, 36000, presses);
        let r .= game.run;
        print("ticks ", r.ticks, " phase ", r.phase, " level ", r.level, " kills ", r.kills, " hp ", r.hp, " peak foes ", r.peak,
            " ms ", (clock_ns() - start) / 1000000);
        return;
    }
}
