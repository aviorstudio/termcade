import termcade from "../..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import .game;
import .view;
import os;

fn main() {
    let status = termcade::local<gravwell::Game>(gravwell::info(), args()[1..],
        gravwell::create, gravwell::reset, gravwell::step, gravwell::draw, gravwell::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
