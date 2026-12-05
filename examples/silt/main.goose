import termcade from "../..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import .game;
import .view;
import .bench;
import os;

fn main() {
    if args().len > 1 && args()[1] == "--bench" { silt::bench(); return; }
    let status = termcade::local<silt::Game>(silt::info(), args()[1..],
        silt::create, silt::reset, silt::step, silt::draw, silt::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
