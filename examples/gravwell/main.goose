import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.3.1";
import emden from "nicodes/emden@v0.2.0";
import .game;
import .view;
import os;

fn main() {
    let status = termcade::local<gravwell::Game>(gravwell::info(), args()[1..],
        gravwell::create, gravwell::reset, gravwell::step, gravwell::draw, gravwell::result);
    if status != 0 { exit(status); }
}
