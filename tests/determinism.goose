import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.4.0";
import emden from "nicodes/emden@v0.3.0";
import termcade.examples.starter.game;
import termcade.examples.downstack.game;
import termcade.examples.glyphstorm.game;
import termcade.examples.hollowrun.game;
import termcade.examples.cinderwake.game;
import termcade.examples.wardline.game;
import termcade.examples.gravwell.game;
import termcade.examples.gravwell.model;
import termcade.examples.silt.game;
import binary;
import math;
import os;
import std;

// Prints what a replay does, as numbers a different machine can compare exactly:
//
//   goose run --offline tests/determinism.goose              (or build it natively and run the program)
//
// Every line is `key value...`. A hash is FNV-1a over raw bits (floats are hashed through `bits_of_f64`, never through
// printed text), so one differing bit anywhere changes it. tools/determinism.py runs this on a machine and compares the
// outputs of several. Lines starting `replay` and `state` are integer simulations and must be identical everywhere,
// because a server replays what clients played. Lines starting `libm` and `float` show how the C library's math differs
// and what that does to Gravwell's continuous physics (informational: Gravwell has no board).

fn mix(h: u64&, v: u64) { h = (h ^ v) * 1099511628211; }
fn mixf(h: u64&, v: f64) { mix(h, binary::bits_of_f64(v)); }
fn start() -> u64 { return 14695981039346656037; }

fn hex(v: u64) -> u8[>..] {
    var out: u8[>..] = [];
    for i in 16 { out.push("0123456789abcdef"[((v >> ((15 - i) * 4)) & 15) as! i64]); }
    return out;
}

// ---- The C library ----

fn probe(name: const u8[:], which: i32) {
    var h = start();
    var first = 0.0;
    for i in 4001 {
        let x = (i as f64 - 2000.0) * 0.00628318530717958;   // -4 pi to 4 pi
        let y = (i as f64 - 1000.0) * 0.0013;
        var v = 0.0;
        if which == 0 { v = sin(x); }
        else if which == 1 { v = cos(x); }
        else if which == 2 { v = tan(x * 0.2); }
        else if which == 3 { v = atan2(y, x + 0.0001); }
        else if which == 4 { v = hypot(x, y); }
        else if which == 5 { v = sqrt(x * x + y * y); }
        else if which == 6 { v = exp(x * 0.3); }
        else if which == 7 { v = log(abs(x) + 0.001); }
        else { v = pow(abs(x) + 0.1, y * 0.01); }
        if i == 1234 { first = v; }
        mixf(h, v);
    }
    print("libm ", name, " ", hex(h), " ", hex(binary::bits_of_f64(first)));
}

// ---- Replays ----

fn gravwell_state(h: u64&, g: gravwell::Game&) {
    let r .= g.run;
    for i in 2 {
        mixf(h, r.ships[i].x); mixf(h, r.ships[i].y); mixf(h, r.ships[i].vx); mixf(h, r.ships[i].vy); mixf(h, r.ships[i].ang);
        mixf(h, r.ai[i].heading); mixf(h, r.ai[i].jitter);
    }
    for i in r.shots.len { mixf(h, r.shots[i].x); mixf(h, r.shots[i].y); mixf(h, r.shots[i].vx); mixf(h, r.shots[i].vy); }
    for i in r.mines.len { mixf(h, r.mines[i].x); mixf(h, r.mines[i].y); mixf(h, r.mines[i].vx); mixf(h, r.mines[i].vy); }
    for i in r.picks.len { mixf(h, r.picks[i].x); mixf(h, r.picks[i].y); }
    for i in 2 { mixf(h, r.wells[i].x); mixf(h, r.wells[i].y); }
    mix(h, r.rng.state);
    mix(h, r.tick as! u64);
}

fn nodigest_downstack(h: u64&, g: downstack::Game&) {}
fn nodigest_glyphstorm(h: u64&, g: glyphstorm::Game&) {}
fn nodigest_hollowrun(h: u64&, g: hollowrun::Game&) {}
fn nodigest_cinderwake(h: u64&, g: cinderwake::Game&) {}
fn nodigest_wardline(h: u64&, g: wardline::Game&) {}
fn nodigest_silt(h: u64&, g: silt::Game&) {}

// Plays `text` step by step as `termcade::replay` does and hashes the game's result after every step, with the game's own
// state digest every 60 steps. Returns the number of steps.
fn trace<Game, Step, GameResult, Digest>(game: Game&, timing: termcade::Timing, text: const u8[:], h: u64&, state: u64&) -> i64 {
    var previous: u32 = 0;
    var steps:    i64 = 0;
    var start_at = 0;
    while start_at < text.len {
        if text[start_at] <= ' ' { start_at++; continue; }
        if text[start_at] == '#' {
            while start_at < text.len && text[start_at] != '\n' { start_at++; }
            continue;
        }
        var end = start_at + 1;
        while end < text.len && text[end] > ' ' { end++; }
        var run = termcade::ReplayRun { 1, 0, termcade::Input { .. } };
        if !termcade::parse_run(text[start_at..end], run) { return -1; }
        for repeat in run.count {
            let before = GameResult(game);
            if before.complete { break; }
            var input = if repeat == 0 { run.input } else { termcade::Input { .. } };
            var stepped = false;
            if timing == termcade::Timing.Fixed {
                input = termcade::tick_input(run.held, previous, input);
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
            let after = GameResult(game);
            mix(h, after.score as! u64);
            mix(h, if after.complete { 1 } else { 0 });
            mix(h, after.category as! u64);
            steps++;
            if steps % 60 == 0 { Digest(state, game); }
        }
        start_at = end;
    }
    Digest(state, game);
    return steps;
}

fn report<Game, Create, Step, GameResult, Digest>(kind: const u8[:], name: const u8[:], info: termcade::GameInfo, path: const u8[:]) {
    var text: u8[>..] = [];
    if !read_file(path, text) { print(kind, "replay ", name, " unreadable ", path); return; }
    var game = Create(42, 1);
    var h = start();
    var state = start();
    let steps = trace<Game>(game, info.timing, text[..], h, state, Step, GameResult, Digest);
    let result = GameResult(game);
    print(kind, "replay ", name, " steps ", steps, " score ", result.score, " complete ", result.complete, " category ", result.category, " trace ", hex(h));
    print(kind, "state ", name, " ", hex(state));
}

// Two CPU pilots fly many rounds of every arena: continuous physics with sin, cos, atan2 and sqrt feeding the AI, so a
// last-bit difference in any of them grows into a different fight. Hashes the whole float state every 60 ticks.
fn bots(seed: u64, arena: i32, level_a: i32, level_b: i32, ticks: i32) {
    var g = gravwell::create(seed, 1);
    g.run.mode = gravwell::M_VERSUS;
    g.run.pick = arena + 1;
    g.run.auto = [level_a, level_b];
    gravwell::begin_match(g);
    g.run.phase = gravwell::Phase.Fight;
    g.run.pick_t = 1000000;
    var h = start();
    var rounds = 0;
    var last_phase = 0;
    for tick in ticks {
        let input = termcade::Input { .. };
        gravwell::step(g, input);
        if g.run.phase == gravwell::Phase.MatchEnd { gravwell::begin_match(g); g.run.phase = gravwell::Phase.Fight; g.run.pick_t = 1000000; rounds++; }
        if tick % 60 == 0 { gravwell_state(h, g); }
    }
    print("floatstate gravwell-bots seed ", seed, " arena ", arena, " levels ", level_a, level_b, " rounds ", rounds, " ", hex(h));
}

fn main() {
    print("version ", termcade::SIM_VERSION);
    probe("sin", 0); probe("cos", 1); probe("tan", 2); probe("atan2", 3); probe("hypot", 4);
    probe("sqrt", 5); probe("exp", 6); probe("log", 7); probe("pow", 8);
    report<downstack::Game>("", "downstack", downstack::info(), "examples/downstack/replay.txt", downstack::create, downstack::step, downstack::result, nodigest_downstack);
    report<glyphstorm::Game>("", "glyphstorm", glyphstorm::info(), "examples/glyphstorm/replay.txt", glyphstorm::create, glyphstorm::step, glyphstorm::result, nodigest_glyphstorm);
    report<hollowrun::Game>("", "hollowrun", hollowrun::info(), "examples/hollowrun/replay.txt", hollowrun::create, hollowrun::step, hollowrun::result, nodigest_hollowrun);
    report<cinderwake::Game>("", "cinderwake", cinderwake::info(), "examples/cinderwake/replay.txt", cinderwake::create, cinderwake::step, cinderwake::result, nodigest_cinderwake);
    report<wardline::Game>("", "wardline", wardline::info(), "examples/wardline/replay.txt", wardline::create, wardline::step, wardline::result, nodigest_wardline);
    report<silt::Game>("", "silt", silt::info(), "examples/silt/replay.txt", silt::create, silt::step, silt::result, nodigest_silt);
    report<gravwell::Game>("float", "gravwell", gravwell::info(), "examples/gravwell/replay.txt", gravwell::create, gravwell::step, gravwell::result, gravwell_state);
    for arena: i32 in 5 { bots(7 + arena as! u64, arena, 2, 1, 6000); }
    bots(99, 0, 0, 2, 9000);
    report<gravwell::Game>("float", "gravwell-long", gravwell::info(), "tests/recorded/gravwell.txt", gravwell::create, gravwell::step, gravwell::result, gravwell_state);
}
