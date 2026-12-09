import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.1";
import emden from "nicodes/emden@v0.2.0";
import .game;
import .view;
import os;

fn main() {
    let status = termcade::local<wardline::Game>(wardline::info(), args()[1..],
        wardline::create, wardline::reset, wardline::step, wardline::draw, wardline::result);
    if status != 0 { exit(status); }
}
