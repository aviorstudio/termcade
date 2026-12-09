import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.1";
import emden from "nicodes/emden@v0.2.0";
import .game;
import .view;
import .bench;
import os;

fn main() {
    if args().len > 1 && args()[1] == "--bench" { cinderwake::bench(); return; }
    let status = termcade::local<cinderwake::Game>(cinderwake::info(), args()[1..],
        cinderwake::create, cinderwake::reset, cinderwake::step, cinderwake::draw, cinderwake::result);
    if status != 0 { exit(status); }
}
