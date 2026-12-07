import termcade from "../..";
import loon from "nicodes/loon@25a305e3e68713dd0c5db98dcc2210e3bec3c631";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import .view;
import .bench;
import os;

fn main() {
    if args().len > 1 && args()[1] == "--bench" { silt::bench(); return; }
    let status = termcade::local<silt::Game>(silt::info(), args()[1..],
        silt::create, silt::reset, silt::step, silt::draw, silt::result);
    if status != 0 { exit(status); }
}
