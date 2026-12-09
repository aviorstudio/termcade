import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.2.0";
import .game;
import os;

fn main() {
    let status = termcade::local<downstack::Game>(downstack::info(), args()[1..],
        downstack::create, downstack::reset, downstack::step, downstack::draw, downstack::result);
    if status != 0 { exit(status); }
}
