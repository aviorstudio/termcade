namespace termcade;

import .arcade;
import .game;
import .replay;
import .version;
import os;
import std;

// `text` on one line: control characters, which could rewrite a terminal or split a line, become spaces.
fn single_line(text: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for byte in text { out.push(if byte < 32 || byte == 127 { ' ' } else { byte }); }
    return out;
}

// What `--info` reports about a game, one `key: value` per line: `termcade` (the toolkit version the game was built
// with), `id`, `name`, `controls`, `width`, `height`, `timing` (`fixed` or `turn`) and `timed` (the bit mask of
// categories ranked by time). Text is on one line. `dev build` reads the id from it and `install` records the rest.
fn info_text(info: GameInfo) -> u8[>..] {
    return str("termcade: ", VERSION, "\nid: ", info.id, "\nname: ", single_line(info.name), "\ncontrols: ", single_line(info.controls),
        "\nwidth: ", info.width, "\nheight: ", info.height, "\ntiming: ", if info.timing == Timing.Turn { "turn" } else { "fixed" },
        "\ntimed: ", info.timed, "\n");
}

// Run a local game from a project's `main.goose`: `--seed`, `--replay`, `--record` and `--info <file>` (`-` for
// standard output), which write the game's `info_text` and exit.
fn local<Game, Create, Reset, Step, Paint, GameResult>(info: GameInfo, arguments: u8[:][:]) -> i32 {
    var seed:        u64     = 42;
    var replay_path: u8[>..] = [];
    var record_path: u8[>..] = [];
    var info_path:   u8[>..] = [];
    var position = 0;
    while position < arguments.len {
        if position + 1 == arguments.len {
            write_stderr("Expected --seed <integer>, --replay <file>, --record <file> or --info <file>\n");
            return 2;
        }
        let option = arguments[position];
        if option == "--seed" {
            if !seed_value(arguments[position + 1], seed) { write_stderr("Invalid seed\n"); return 2; }
        } else if option == "--replay" {
            replay_path.clear();
            replay_path.append(arguments[position + 1]);
        } else if option == "--info" {
            info_path.clear();
            info_path.append(arguments[position + 1]);
        } else if option == "--record" {
            record_path.clear();
            record_path.append(arguments[position + 1]);
        } else {
            write_stderr(str("Unknown game option: ", option, "\n"));
            return 2;
        }
        position += 2;
    }
    if info_path.len > 0 {
        if !valid(info) || info.id.len == 0 { write_stderr("Invalid game id, name, controls, or playfield size\n"); return 1; }
        let text = info_text(info);
        if info_path == "-" { write_stdout(text); return 0; }
        if !write_file_atomic(info_path, text) { write_stderr(str("Could not write game info: ", info_path, "\n")); return 1; }
        return 0;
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
