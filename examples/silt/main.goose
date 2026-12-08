import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.1.0";
import .game;
import .view;
import .bench;
import os;

fn main() {
    if args().len > 1 && args()[1] == "--bench" { silt::bench(); return; }
    let status = termcade::local<silt::Game>(silt::info(), args()[1..],
        silt::create, silt::reset, silt::step, silt::draw, silt::result);
    if status != 0 { exit(status); }
}
