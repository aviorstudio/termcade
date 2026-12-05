namespace termcade;

import .input;
import .game;
import .sound;
import os;
import std;

// Feed replay text (see `parse_run`) to a game headlessly and report its result. Stops
// consuming input once the game is complete. Returns false and sets `error_at` to the byte
// offset of the first token that is not valid.
fn replay<Game, Step, GameResult>(game: Game&, timing: Timing, text: const u8[:], result: Result&, error_at: i64&) -> bool {
    var cues: Cue[>..] = [];
    return replay_inner(game, timing, text, result, error_at, false, cues, Step, GameResult);
}

// The same run, also collecting every sound cue the game reports. Each `Cue.step` is the absolute index of
// the simulated step that raised it (the first step is 0), so tests can assert what sounded and when. The
// game's own result is identical to `replay`'s: cues are output only.
fn replay_cues<Game, Step, GameResult>(game: Game&, timing: Timing, text: const u8[:], cues: Cue[>..]&, result: Result&,
    error_at: i64&) -> bool {
    return replay_inner(game, timing, text, result, error_at, true, cues, Step, GameResult);
}

fn replay_inner<Game, Step, GameResult>(game: Game&, timing: Timing, text: const u8[:], result: Result&, error_at: i64&,
    collect: bool, cues: Cue[>..]&) -> bool {
    var previous: u32 = 0;
    var steps:    i32 = 0;
    cues_clear();
    var start = 0;
    while start < text.len {
        if text[start] <= ' ' { start++; continue; }
        if text[start] == '#' {
            while start < text.len && text[start] != '\n' { start++; }
            continue;
        }
        var end = start + 1;
        while end < text.len && text[end] > ' ' { end++; }
        var run = ReplayRun { 1, 0, Input { .. } };
        if !parse_run(text[start..end], run) { error_at = start; return false; }
        for repeat in run.count {
            if GameResult(game).complete { break; }
            var input = if repeat == 0 { run.input } else { Input { .. } };
            var stepped = false;
            if timing == Timing.Fixed {
                input = tick_input(run.held, previous, input);
                previous = run.held;
                Step(game, input);
                stepped = true;
            } else if run.held != 0 || input.typed_count > 0 {
                input.held = run.held;
                input.pressed = run.held;
                Step(game, input);
                stepped = true;
            }
            if !stepped { continue; }
            cue_end_step();
            if collect {
                for i in cue_count() {
                    var found = cue_at(i);
                    found.step = steps;
                    cues.push(found);
                }
            }
            cues_clear();
            steps++;
        }
        start = end;
    }
    result = GameResult(game);
    return true;
}
