import termcade from "../..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import .view;
import .bench;
import os;

fn main() {
    if args().len > 1 && args()[1] == "--bench" { cinderwake::bench(); return; }
    let status = termcade::local<cinderwake::Game>(cinderwake::info(), args()[1..],
        cinderwake::create, cinderwake::reset, cinderwake::step, cinderwake::draw, cinderwake::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
