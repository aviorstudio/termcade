import termcade from "../..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import os;

fn main() {
    let status = termcade::local<downstack::Game>(downstack::info(), args()[1..],
        downstack::create, downstack::reset, downstack::step, downstack::draw, downstack::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
