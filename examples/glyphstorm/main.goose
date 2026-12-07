import termcade from "../..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import os;

fn main() {
    let status = termcade::local<glyphstorm::Game>(glyphstorm::info(), args()[1..],
        glyphstorm::create, glyphstorm::reset, glyphstorm::step, glyphstorm::draw, glyphstorm::result);
    if status != 0 { exit(status); }
}
