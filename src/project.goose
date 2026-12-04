namespace termcade;

import .arcade;
import .game;
import .platform;
import .replay;
import os;
import std;

fn local<Game, Create, Reset, Step, Paint, GameResult>(info: GameInfo, arguments: u8[:][:]) -> i32 {
    var seed:        u64     = 42;
    var replay_path: u8[>..] = [];
    var record_path: u8[>..] = [];
    var position = 0;
    while position < arguments.len {
        if position + 1 == arguments.len {
            write_stderr("Expected --seed <integer>, --replay <file> or --record <file>\n");
            return 2;
        }
        let option = arguments[position];
        if option == "--seed" {
            if !seed_value(arguments[position + 1], seed) { write_stderr("Invalid seed\n"); return 2; }
        } else if option == "--replay" {
            replay_path.clear();
            replay_path.append(arguments[position + 1]);
        } else if option == "--record" {
            record_path.clear();
            record_path.append(arguments[position + 1]);
        } else {
            write_stderr(str("Unknown game option: ", option, "\n"));
            return 2;
        }
        position += 2;
    }
    if replay_path.len == 0 {
        return if play<Game>(info, seed, record_path, Create, Reset, Step, Paint, GameResult) { 0 } else { 1 };
    }
    if !valid(info) { write_stderr("Invalid game name, controls, or playfield size\n"); return 1; }
    var steps: u8[>..] = [];
    if !read_file(replay_path, steps) {
        write_stderr(str("Could not read replay: ", replay_path, "\n"));
        return 1;
    }
    var game = Create(seed, 1);
    var result = Result { .. };
    var error_at = 0;
    if !replay(game, info.timing, steps, result, error_at, Step, GameResult) {
        write_stderr(str("Unrecognized replay input at byte ", error_at, "\n"));
        return 1;
    }
    write_stdout(str("Score ", result.score, "\nComplete ", if result.complete { "yes" } else { "no" }, "\n"));
    return 0;
}
