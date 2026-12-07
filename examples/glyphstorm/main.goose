import termcade from "../..";
import loon from "nicodes/loon@25a305e3e68713dd0c5db98dcc2210e3bec3c631";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import os;

fn main() {
    let status = termcade::local<glyphstorm::Game>(glyphstorm::info(), args()[1..],
        glyphstorm::create, glyphstorm::reset, glyphstorm::step, glyphstorm::draw, glyphstorm::result);
    if status != 0 { exit(status); }
}
