import termcade from "../..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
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
