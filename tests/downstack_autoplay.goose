import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.downstack.autoplay;
import termcade.examples.downstack.game;
import termcade.examples.downstack.rules;
import os;
import std;

// Rebuild examples/downstack/replay.txt: `goose run --offline tests/downstack_autoplay.goose -- <path>`.
fn main() {
    var masks: u32[>..] = [];
    var game = downstack::create(42, 1);
    downstack::autoplay(game, downstack::Mode.Sprint, 400, masks);
    var text: u8[>..] = [];
    text.append(downstack::FIXTURE_HEADER);
    downstack::encode(masks, text);
    text.push('\n');
    write_stdout(str("lines ", game.core.lines, " score ", game.core.score, " pieces ", game.core.pieces, " ticks ", masks.len, "\n"));
    if args().len > 1 { assert(write_file_atomic(args()[1], text)); }
}
