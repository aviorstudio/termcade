import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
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
