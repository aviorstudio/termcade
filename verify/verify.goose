namespace termcade_verify;

// Server-side verification of a leaderboard submission: replay the run headlessly with the same simulation the
// client played and report the score it earns. Pure Goose with no async runtime, no clock and no terminal, so a server and
// every client reach the same result (see tools/check_boundaries.py and tests/determinism.goose).
//
// A board is one (game, mode) pair. Only games whose whole run is the held-button and typed-text log that a replay
// carries can have boards: a game that reads the pointer, raw keys or a random seed for its score cannot be
// reproduced, so it has none. Every run starts from `SEED`, the seed the Library plays with.

import termcade;
import std;
import examples.downstack.game;
import examples.glyphstorm.game;
import examples.cinderwake.game;
import examples.wardline.game;

const SEED: u64 = 42;

// The longest replay accepted, in bytes. Each board also has its own most simulated steps (60 per second of play).
const MAX_REPLAY_BYTES: i64 = 131072;

const BOARDS: i64 = 5;

struct Board {
    game:     const u8[:],
    mode:     const u8[:],
    category: i32,
    // The score is elapsed 1/60 s ticks and a lower score ranks higher.
    timed: bool,
    // The most steps a replay of this board may expand to: half an hour of play (108000), or ten minutes and a little
    // more (40000) for Cinderwake, whose run ends at ten minutes and whose steps cost the most.
    max_steps: i64,
}

// The boards, in display order. Names are lowercase letters, digits and `-`.
fn boards() -> Board[BOARDS] {
    return [
        Board { "downstack", "marathon", 0, false, 108000 },
        Board { "downstack", "sprint", 1, true, 108000 },
        Board { "glyphstorm", "score", 0, false, 108000 },
        Board { "cinderwake", "survive", 0, false, 40000 },
        Board { "wardline", "score", 0, false, 108000 },
    ];
}

// The index of the board named `game` and `mode`, or -1.
fn find_board(game: const u8[:], mode: const u8[:]) -> i32 {
    let all = boards();
    for i in BOARDS {
        if all[i].game == game && all[i].mode == mode { return i as i32; }
    }
    return -1;
}

enum Status {
    // The replay finished a ranked run of this board.
    Ok,
    NoBoard,
    // Too long, too many steps, or not valid replay text.
    BadReplay,
    // Valid, but the run did not finish.
    Incomplete,
    // Finished, but not a ranked run of this board (another mode, or a failed timed run).
    WrongRun,
}

struct Verified {
    status: Status = Status.NoBoard,
    score:  i64    = 0,
    // Simulated steps, at most the board's `max_steps`.
    steps: i64 = 0,
}

// The steps a replay expands to, or -1 when it is not valid replay text or exceeds `limit`.
fn count_steps(text: const u8[:], limit: i64) -> i64 {
    var total: i64 = 0;
    var start = 0;
    while start < text.len {
        if text[start] <= ' ' { start++; continue; }
        if text[start] == '#' {
            while start < text.len && text[start] != '\n' { start++; }
            continue;
        }
        var end = start + 1;
        while end < text.len && text[end] > ' ' { end++; }
        var run = termcade::ReplayRun { 1, 0, termcade::Input { .. } };
        if !termcade::parse_run(text[start..end], run) { return -1; }
        total += run.count;
        if total > limit { return -1; }
        start = end;
    }
    return total;
}

fn play<Game, Create, Step, GameResult>(info: termcade::GameInfo, text: const u8[:], out: Verified&) -> termcade::Result {
    var game = Create(SEED, 1);
    var result = termcade::Result { .. };
    var error_at = 0;
    if !termcade::replay(game, info.timing, text, result, error_at, Step, GameResult) { out.status = Status.BadReplay; }
    return result;
}

// Replays `text` on board `index` (from `find_board`) and reports the score. Status is Ok only for a finished,
// ranked run whose category is the board's.
fn verify(index: i32, text: const u8[:]) -> Verified {
    var out = Verified { .. };
    let all = boards();
    if index < 0 || index >= BOARDS { return out; }
    let board = all[index];
    if text.len == 0 || text.len > MAX_REPLAY_BYTES { out.status = Status.BadReplay; return out; }
    out.steps = count_steps(text, board.max_steps);
    if out.steps < 0 { out.steps = 0; out.status = Status.BadReplay; return out; }
    var result = termcade::Result { .. };
    if board.game == "downstack" {
        result = play<downstack::Game>(downstack::info(), text, out, downstack::create, downstack::step, downstack::result);
    } else if board.game == "glyphstorm" {
        result = play<glyphstorm::Game>(glyphstorm::info(), text, out, glyphstorm::create, glyphstorm::step, glyphstorm::result);
    } else if board.game == "cinderwake" {
        result = play<cinderwake::Game>(cinderwake::info(), text, out, cinderwake::create, cinderwake::step, cinderwake::result);
    } else {
        result = play<wardline::Game>(wardline::info(), text, out, wardline::create, wardline::step, wardline::result);
    }
    if out.status == Status.BadReplay { return out; }
    out.score = result.score;
    if !result.complete { out.status = Status.Incomplete; return out; }
    out.status = if result.ranked && result.category == board.category { Status.Ok } else { Status.WrongRun };
    return out;
}

// Whether a lower score ranks higher on board `index`.
fn is_timed(index: i32) -> bool {
    let all = boards();
    return index >= 0 && index < BOARDS && all[index].timed;
}
