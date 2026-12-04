import termcade from "../..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import .game;
import os;

fn main() {
    let status = termcade::local<starter::Game>(starter::info(), args()[1..],
        starter::create, starter::reset, starter::step, starter::draw, starter::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
