import termcade from "..";
import loon from "nicodes/loon@25a305e3e68713dd0c5db98dcc2210e3bec3c631";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.hollowrun.autoplay;
import termcade.examples.hollowrun.game;
import os;
import std;

// Rebuild examples/hollowrun/replay.txt: `goose run --offline tests/hollowrun_autoplay.goose -- <path>`.
fn main() {
    var masks: u32[>..] = [];
    var game = hollowrun::create(42, 1);
    hollowrun::autoplay(game, 1500, masks);
    var text: u8[>..] = [];
    text.append(hollowrun::FIXTURE_HEADER);
    hollowrun::encode(masks, text);
    text.push('\n');
    write_stdout(str("score ", hollowrun::result(game).score, " complete ", hollowrun::result(game).complete, " ticks ", masks.len, "\n"));
    if args().len > 1 { assert(write_file_atomic(args()[1], text)); }
}
