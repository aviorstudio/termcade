import termcade from "../..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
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
