import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.gloamdeep.autoplay;
import termcade.examples.gloamdeep.game;
import termcade.examples.gloamdeep.state;
import os;
import std;

// Rebuild examples/gloamdeep/replay.txt: `goose run --offline tests/gloamdeep_autoplay.goose -- <path>`.
fn main() {
    var ticks: gloamdeep::Tick[>..] = [];
    var game = gloamdeep::create(42, 1);
    gloamdeep::autoplay(game, 6000, ticks);
    var text: u8[>..] = [];
    text.append(gloamdeep::FIXTURE_HEADER);
    gloamdeep::encode(ticks, text);
    text.push('\n');
    write_stdout(str("depth ", game.depth, " kills ", game.kills, " turns ", game.turn, " phase ", game.phase, " score ", gloamdeep::score_of(game), " ticks ", ticks.len, "\n"));
    if args().len > 1 { assert(write_file_atomic(args()[1], text)); }
}
