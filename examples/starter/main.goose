import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.1.0";
import .game;
import os;

fn main() {
    let status = termcade::local<starter::Game>(starter::info(), args()[1..],
        starter::create, starter::reset, starter::step, starter::draw, starter::result);
    if status != 0 { exit(status); }
}
