import platform.loon;
import termcade from "../..";
import loon from "nicodes/loon@v0.2.0";
import emden from "nicodes/emden@v0.1.0";
import .game;
import os;

fn main() {
    let status = termcade::local<glyphstorm::Game>(glyphstorm::info(), args()[1..],
        glyphstorm::create, glyphstorm::reset, glyphstorm::step, glyphstorm::draw, glyphstorm::result);
    if status != 0 { exit(status); }
}
