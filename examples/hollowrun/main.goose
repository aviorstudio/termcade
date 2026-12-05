import termcade from "../..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import .game;
import .draw;
import os;

fn main() {
    let all = args();
    let options = all[1..];
    var replaying = false;
    for option in options { if option == "--replay" { replaying = true; } }
    // Headless replays must not touch the player's stored ghost, so they use the plain core.
    let status = if replaying {
        termcade::local<hollowrun::Game>(hollowrun::info(), options,
            hollowrun::create, hollowrun::reset, hollowrun::step, hollowrun::draw, hollowrun::result)
    } else {
        termcade::local<hollowrun::Game>(hollowrun::info(), options,
            hollowrun::create_live, hollowrun::reset, hollowrun::step, hollowrun::draw, hollowrun::result)
    };
    if status != 0 { termcade_platform::exit_code(status); }
}
