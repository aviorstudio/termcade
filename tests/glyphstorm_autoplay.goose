import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.glyphstorm.autoplay;
import termcade.examples.glyphstorm.game;
import termcade.examples.glyphstorm.rules;
import os;
import std;

// Rebuild examples/glyphstorm/replay.txt: `goose run --offline tests/glyphstorm_autoplay.goose -- <path>`.
// `-- --pace <ticks per letter> [seed]` reports how far a steady typist gets before the base falls.
fn pace_report() {
    var pace: i64 = 18;
    var seed: u64 = 42;
    if args().len > 2 { var parsed: u64 = 0; if termcade::seed_value(args()[2], parsed) { pace = parsed as i64; } }
    if args().len > 3 { termcade::seed_value(args()[3], seed); }
    var masks: u32[>..] = [];
    var keys:  u8[>..]  = [];
    var game = glyphstorm::create(seed, 1);
    glyphstorm::autoplay(game, 99, 400000, masks, keys, pace as i32, true);
    let c .= game.core;
    write_stdout(str("pace ", pace, " seed ", seed, " reached wave ", c.wave, " over ", c.phase == glyphstorm::Phase.Over, " score ", c.score,
        " wpm ", glyphstorm::run_wpm(c), " accuracy ", glyphstorm::accuracy_of(c.correct, c.misses), " damage ", c.damage, " ticks ", masks.len, "\n"));
}

fn main() {
    if args().len > 1 && args()[1] == "--pace" { pace_report(); return; }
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
