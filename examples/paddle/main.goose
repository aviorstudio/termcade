import termcade from "../..";
import loon from "nicodes/loon@aaba7d3ae31c7530b1ee6b6d7e8d62ef8b24fceb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import .game;
import os;

fn main() {
    let status = termcade::local<paddle_rally::Game>(paddle_rally::info(), args()[1..],
        paddle_rally::create, paddle_rally::reset, paddle_rally::step, paddle_rally::draw, paddle_rally::result);
    if status != 0 { termcade_platform::exit_code(status); }
}
