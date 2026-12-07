import termcade from "..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import riffle from "nicodes/riffle@v0.3.0";
import termcade.sound.session;
import os;
import std;

// Render every cue to `<directory>/<game>-<cue>.wav` through the offline mixer, for listening:
// `goose run --offline tests/render_sounds.goose -- <directory> [game]`. Each file is 1.5 seconds of stereo audio.
fn main() {
    let arguments = args();
    if arguments.len < 2 || arguments.len > 3 {
        write_stderr("usage: render_sounds <output directory> [game]\n");
        exit(2);
    }
    assert(termcade::ensure_directory(arguments[1]));
    var count = 0;
    for game_id in termcade_sound::GAME_IDS {
        if arguments.len == 3 && arguments[2] != game_id { continue; }
        var list: termcade_sound::Audition[>..] = [];
        termcade_sound::auditions(game_id, list);
        for item in list {
            let clip = termcade_sound::render_cue(game_id, item.cue, item.arg, 1.5);
            let path = str(arguments[1], "/", game_id, "-", item.name, ".wav");
            let error = riffle::save_wav(path, clip);
            if !error.ok() { write_stderr(str(path, ": ", error, "\n")); exit(1); }
            count++;
        }
    }
    print("Rendered ", count, " cues to ", arguments[1]);
}
