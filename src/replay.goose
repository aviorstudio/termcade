namespace termcade;

import .input;
import .game;
import os;
import std;

// Feed replay text (see `parse_run`) to a game headlessly and report its result. Stops
// consuming input once the game is complete. Returns false and sets `error_at` to the byte
// offset of the first token that is not valid.
fn replay<Game, Step, GameResult>(game: Game&, timing: Timing, text: const u8[:], result: Result&, error_at: i64&) -> bool {
    var previous: u32 = 0;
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
            if timing == Timing.Fixed {
                input = tick_input(run.held, previous, input);
                previous = run.held;
                Step(game, input);
            } else if run.held != 0 || input.typed_count > 0 {
                input.held = run.held;
                input.pressed = run.held;
                Step(game, input);
            }
        }
        start = end;
    }
    result = GameResult(game);
    return true;
}
