import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.2.0";
import termcade.verify.verify;
import os;
import std;

// Headless checks for server-side replay verification: `goose run --offline --debug tests/verify.goose`.

fn check(board: i32, text: const u8[:], status: termcade_verify::Status, score: i64) {
    let r = termcade_verify::verify(board, text);
    if r.status != status || r.score != score {
        print("verify: expected ", status, " ", score, ", got ", r.status, " ", r.score, " for a ", text.len, "-byte replay");
        assert(false);
    }
}

fn check_file(board: i32, path: const u8[:], status: termcade_verify::Status, score: i64) {
    var text: u8[>..] = [];
    assert(read_file(path, text));
    check(board, text[..], status, score);
}

fn main() {
    let marathon = termcade_verify::find_board("downstack", "marathon");
    let sprint = termcade_verify::find_board("downstack", "sprint");
    let glyph = termcade_verify::find_board("glyphstorm", "score");
    let cinder = termcade_verify::find_board("cinderwake", "survive");
    let ward = termcade_verify::find_board("wardline", "score");
    assert(marathon == 0 && sprint == 1 && glyph >= 0 && cinder >= 0 && ward >= 0);
    assert(termcade_verify::find_board("downstack", "nope") == -1 && termcade_verify::find_board("gravwell", "normal") == -1);
    assert(termcade_verify::find_board("", "") == -1);
    assert(termcade_verify::is_timed(sprint) && !termcade_verify::is_timed(marathon) && !termcade_verify::is_timed(-1));

    // Choose Marathon, then hard drop until the stack tops out: a finished, ranked run.
    var topout: u8[>..] = [];
    topout.append("5- A");
    for _ in 300 { topout.append(" A -"); }
    check(marathon, topout[..], termcade_verify::Status.Ok, 222);
    // The same replay is a Marathon run, so the Sprint board refuses it.
    check(sprint, topout[..], termcade_verify::Status.WrongRun, 222);
    // Verification repeats exactly.
    let again = termcade_verify::verify(marathon, topout[..]);
    assert(again.status == termcade_verify::Status.Ok && again.score == 222 && again.steps == 606);

    // A run that has not finished, and a finished run of a game with no ranked score of this kind.
    check(marathon, "5- A A - A -", termcade_verify::Status.Incomplete, 0);
    check(glyph, "5- S 100000-", termcade_verify::Status.Ok, 0);
    check(ward, "5- S 100000-", termcade_verify::Status.Ok, 500);
    check(cinder, "5- S 20000-", termcade_verify::Status.Incomplete, 992);

    // The replays shipped with the examples (Downstack plays a cleared Sprint): the same results `termcade dev check` gives. Cinderwake has no ranked
    // finish here, and Wardline's replay stops before its run ends.
    check_file(sprint, "examples/downstack/replay.txt", termcade_verify::Status.Ok, 1890);
    check_file(marathon, "examples/downstack/replay.txt", termcade_verify::Status.WrongRun, 1890);
    check_file(glyph, "examples/glyphstorm/replay.txt", termcade_verify::Status.Ok, 17993);
    check_file(cinder, "examples/cinderwake/replay.txt", termcade_verify::Status.Ok, 9800);
    check_file(ward, "examples/wardline/replay.txt", termcade_verify::Status.Incomplete, 2915);

    // Replays that are not valid, empty, too long or too many steps.
    check(marathon, "", termcade_verify::Status.BadReplay, 0);
    check(marathon, "14L invalid", termcade_verify::Status.BadReplay, 0);
    check(marathon, "0L", termcade_verify::Status.BadReplay, 0);
    check(marathon, "1000000- 1000000-", termcade_verify::Status.BadReplay, 0);
    check(marathon, "108000- 1-", termcade_verify::Status.BadReplay, 0);
    check(cinder, "40000- 1-", termcade_verify::Status.BadReplay, 0);
    check(marathon, "# only a comment", termcade_verify::Status.Incomplete, 0);
    var long: u8[>..] = [];
    for _ in termcade_verify::MAX_REPLAY_BYTES / 2 + 1 { long.append("- "); }
    check(marathon, long[..], termcade_verify::Status.BadReplay, 0);
    check(99, "5- S", termcade_verify::Status.NoBoard, 0);
    check(-1, "5- S", termcade_verify::Status.NoBoard, 0);
    print("Termcade verification checks passed");
}
