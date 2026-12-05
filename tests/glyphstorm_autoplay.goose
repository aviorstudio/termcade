import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.glyphstorm.autoplay;
import termcade.examples.glyphstorm.game;
import termcade.examples.glyphstorm.rules;
import os;
import std;

// Rebuild examples/glyphstorm/replay.txt: `goose run --offline tests/glyphstorm_autoplay.goose -- <path>`.
fn main() {
    var masks: u32[>..] = [];
    var keys:  u8[>..]  = [];
    var game = glyphstorm::create(42, 1);
    glyphstorm::autoplay(game, 3, 60000, masks, keys);
    var text: u8[>..] = [];
    text.append(glyphstorm::FIXTURE_HEADER);
    glyphstorm::encode(masks, keys, text);
    text.push('\n');
    write_stdout(str("wave ", game.core.wave, " score ", game.core.score, " correct ", game.core.correct, " misses ", game.core.misses,
        " words ", game.core.words, " ticks ", masks.len, " phase ", game.core.phase == glyphstorm::Phase.Over, "\n"));
    if args().len > 1 { assert(write_file_atomic(args()[1], text)); }
}
