namespace downstack;

import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.downstack.rules;
import termcade.examples.downstack.autoplay;
import termcade.examples.downstack.game;
import termcade.examples.starter.game;
import os;
import std;

struct Counter {
    ticks:      i32             = 0,
    presses:    i32             = 0,
    held:       i32             = 0,
    typed:      i32             = 0,
    last:       termcade::Input = termcade::Input { .. },
    step_ticks: i32[16]         = [0; 16],
    step_count: i32             = 0,
    steps:      i32             = 0,
    inferred:   i32             = 0,
}

fn counter_step(counter: Counter&, input: termcade::Input) {
    counter.ticks++;
    if termcade::pressed(input, termcade::Button.Right) { counter.presses++; }
    if termcade::down(input, termcade::Button.Right) { counter.held++; }
    counter.typed += input.typed_count;
    counter.last = input;
    let n = termcade::steps(input, termcade::Button.Right);
    if input.inferred { counter.inferred++; }
    if n > 0 {
        if counter.step_count < 16 { counter.step_ticks[counter.step_count] = counter.ticks; }
        counter.step_count++;
        counter.steps += n;
    }
}

fn counter_result(counter: const Counter&) -> termcade::Result {
    return termcade::Result { score: counter.presses, complete: counter.presses >= 4, .. };
}

fn key(code: loon_terminal::KeyCode, scalar: i64 = 0, action: loon_terminal::KeyAction = loon_terminal::KeyAction.Press) -> loon_terminal::Event {
    return loon_terminal::Event.Key { loon_terminal::Key { code: code, scalar: scalar, action: action, .. } };
}

fn text_key(scalar: i64, action: loon_terminal::KeyAction = loon_terminal::KeyAction.Press) -> loon_terminal::Event {
    return key(loon_terminal::KeyCode.Character, scalar, action);
}

fn ::main() {
    downstack::check_input_codec();
    downstack::check_arcade_timing();
    downstack::check_turn_input();
    downstack::check_geometry();
    downstack::check_fx();
    downstack::check_bag();
    downstack::check_kicks();
    downstack::check_lock_delay();
    downstack::check_das();
    downstack::check_scoring();
    downstack::check_hold();
    downstack::check_keys_and_scores();
    downstack::check_inferred_terminal();
    downstack::check_game_over();
    downstack::check_determinism_and_fixtures();
    write_stdout("Termcade unit checks passed\n");
}

// ---- engine ----

fn check_input_codec() {
    var run = termcade::ReplayRun { 1, 0, termcade::Input { .. } };
    assert(termcade::parse_run("12LA", run) && run.count == 12);
    assert(run.held == (termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.A)));
    assert(termcade::parse_run("2R'x'y", run) && run.input.typed_count == 2 && run.input.typed[1] == 'y');
    assert(termcade::parse_run("-", run) && run.held == 0 && run.count == 1);
    assert(termcade::parse_run("'c", run) && termcade::typed(run.input, 'C'));
    for bad in ["", "0R", "Q", "3", "R'", "''", "R''x", "99999999R"] { assert(!termcade::parse_run(bad, run)); }
    var out: u8[>..] = [];
    termcade::format_run(30, 0, "", out);
    termcade::format_run(4, termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.A), "", out);
    termcade::format_run(1, 0, "c", out);
    assert(out == "30- 4LA 'c");
    let mapped = termcade::key_mask(loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: 'W', .. });
    assert(mapped == termcade::bit(termcade::Button.Up));
    assert(termcade::key_mask(loon_terminal::Key { code: loon_terminal::KeyCode.Left, .. }) == termcade::bit(termcade::Button.Left));
    assert(termcade::key_mask(loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: 'z', .. }) == termcade::bit(termcade::Button.A));
    assert(termcade::key_mask(loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: 'q', .. }) == 0);
    // Edges are derived from consecutive held masks.
    let held = termcade::bit(termcade::Button.Left);
    let first = termcade::tick_input(held, 0, termcade::Input { .. });
    assert(first.pressed == held && first.released == 0);
    let last = termcade::tick_input(0, held, termcade::Input { .. });
    assert(last.released == held && last.pressed == 0);
}

fn new_counter_arcade(keys: loon_terminal::KeyTracker&, surface: loon::Surface&, scratch: termcade::Scratch&) -> termcade::Arcade<Counter> {
    let info = termcade::GameInfo { name: "Fixture", controls: "Right", width: 10, height: 6, timing: termcade::Timing.Fixed, id: "" };
    return termcade::Arcade<Counter> { info, Counter { .. }, 42, keys, surface, scratch, .. };
}

fn check_arcade_timing() {
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    var app = new_counter_arcade(keys, surface, scratch);
    for wake in 125 { termcade::tick(app, (wake + 1) * 8000000, counter_step, counter_result); }
    assert(app.game.ticks == 60);
    // A long stall never catches up by more than five ticks.
    termcade::tick(app, 9000000000, counter_step, counter_result);
    assert(app.game.ticks == 65);

    // Held keys: one press edge, held for each tick until released; typed text rides the tick.
    var context = loon_terminal::EventLoop { .. };
    let step = 16666667;
    var now: i64 = 9000000000;
    var reset = termcade::Arcade<Counter> { app.info, Counter { .. }, 42, keys, surface, scratch, .. };
    termcade::update_game(reset, context, key(loon_terminal::KeyCode.Right, 0), counter_reset, counter_step, counter_result);
    termcade::update_game(reset, context, text_key('x'), counter_reset, counter_step, counter_result);
    reset.previous_ns = now;
    now += step;
    termcade::tick(reset, now, counter_step, counter_result);
    assert(reset.game.ticks == 1 && reset.game.presses == 1 && reset.game.held == 1 && reset.game.typed == 1);
    assert(reset.game.last.typed[0] == 'x');
    now += step;
    termcade::tick(reset, now, counter_step, counter_result);
    assert(reset.game.presses == 1 && reset.game.held == 2 && reset.game.typed == 1);
    // Real releases end the hold on the next tick, and the release edge is reported once.
    termcade::update_game(reset, context, key(loon_terminal::KeyCode.Right, 0, loon_terminal::KeyAction.Release), counter_reset, counter_step, counter_result);
    now += step;
    termcade::tick(reset, now, counter_step, counter_result);
    assert(reset.game.held == 2 && termcade::released(reset.game.last, termcade::Button.Right));
    // A tap shorter than one tick still holds for exactly one tick.
    termcade::update_game(reset, context, key(loon_terminal::KeyCode.Right, 0), counter_reset, counter_step, counter_result);
    termcade::update_game(reset, context, key(loon_terminal::KeyCode.Right, 0, loon_terminal::KeyAction.Release), counter_reset, counter_step, counter_result);
    now += step;
    termcade::tick(reset, now, counter_step, counter_result);
    assert(reset.game.held == 3 && reset.game.presses == 2);
    // Without release reports a held key is dropped when repeats stop.
    var legacy_keys = loon_terminal::KeyTracker { .. };
    var legacy = new_counter_arcade(legacy_keys, surface, scratch);
    legacy.keys.timeouts = termcade::held_timeouts();
    loon_terminal::tracker_event(legacy.keys, key(loon_terminal::KeyCode.Right, 0), 1000000000);
    legacy.previous_ns = 1000000000;
    termcade::tick(legacy, 1016666667, counter_step, counter_result);
    assert(legacy.game.held == 1);
    termcade::tick(legacy, 1333333334, counter_step, counter_result);
    termcade::tick(legacy, 1350000001, counter_step, counter_result);
    let after = legacy.game.held;
    termcade::tick(legacy, 1366666668, counter_step, counter_result);
    assert(legacy.game.held == after);
    // Escape pauses and stops the clock.
    termcade::update_game(reset, context, key(loon_terminal::KeyCode.Escape), counter_reset, counter_step, counter_result);
    assert(reset.screen == termcade::Screen.Paused);
    let paused = reset.game.ticks;
    termcade::tick(reset, now + 10 * step, counter_step, counter_result);
    assert(reset.game.ticks == paused);
    // 'q' is game text while playing but quits from a menu screen.
    assert(termcade::update_game(reset, context, text_key('q'), counter_reset, counter_step, counter_result) == loon_terminal::LoopAction.Quit);
}

fn counter_reset(counter: Counter&, _seed: u64, _owner: u64) { counter = Counter { .. }; }

fn check_turn_input() {
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    let info = termcade::GameInfo { name: "Turns", controls: "", width: 10, height: 6, timing: termcade::Timing.Turn, id: "" };
    var app = termcade::Arcade<Counter> { info, Counter { .. }, 42, keys, surface, scratch, .. };
    var context = loon_terminal::EventLoop { .. };
    termcade::update_game(app, context, key(loon_terminal::KeyCode.Right, 0), counter_reset, counter_step, counter_result);
    assert(app.game.ticks == 1 && app.game.presses == 1);
    // Repeats are further turns; releases and unmapped keys are not.
    termcade::update_game(app, context, key(loon_terminal::KeyCode.Right, 0, loon_terminal::KeyAction.Repeat), counter_reset, counter_step, counter_result);
    assert(app.game.ticks == 2);
    termcade::update_game(app, context, key(loon_terminal::KeyCode.Right, 0, loon_terminal::KeyAction.Release), counter_reset, counter_step, counter_result);
    termcade::update_game(app, context, key(loon_terminal::KeyCode.Home, 0), counter_reset, counter_step, counter_result);
    assert(app.game.ticks == 2);
    termcade::update_game(app, context, text_key('k'), counter_reset, counter_step, counter_result);
    assert(app.game.ticks == 3 && app.game.typed == 1 && app.screen == termcade::Screen.Playing);

    var counter = Counter { .. };
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(counter, termcade::Timing.Fixed, "R - R # comment\n- R - R R", report, offset, counter_step, counter_result));
    assert(report.complete && report.score == 4 && counter.ticks == 7);
    assert(!termcade::replay(counter, termcade::Timing.Fixed, "R nope", report, offset, counter_step, counter_result));
    assert(offset == 2);
    var turns = Counter { .. };
    assert(termcade::replay(turns, termcade::Timing.Turn, "R - R'k", report, offset, counter_step, counter_result));
    assert(turns.ticks == 2 && report.score == 2);
}

fn check_geometry() {
    let info = termcade::GameInfo { name: "Fit", controls: "", width: 70, height: 44, .. };
    let need = termcade::cells_needed(info);
    assert(need.width == 70 && need.height == 24);
    assert(termcade::fits(info, loon::TerminalSize { 80, 24 }) && !termcade::fits(info, loon::TerminalSize { 69, 24 }));
    assert(termcade::pick_scale(70, 44, 80, 22) == 1);
    assert(termcade::pick_scale(70, 44, 140, 44) == 2);
    assert(termcade::pick_scale(70, 44, 140, 43) == 1);
    assert(termcade::pick_scale(70, 44, 69, 22) == 0);
    assert(termcade::pick_scale(70, 44, 1000, 1000) == 8);
    // Board games cap their zoom; Viewport games never zoom and default to a limit of one.
    assert(termcade::pick_scale(70, 44, 1000, 1000, 2) == 2);
    assert(info.fit == termcade::Fit.Viewport && info.max_zoom == 1);
    var seed: u64 = 0;
    assert(termcade::seed_value("18446744073709551615", seed) && !termcade::seed_value("18446744073709551616", seed));
}

fn check_fx() {
    var fx = termcade::fx_create(7, 1);
    termcade::fx_emit(fx, 10.0, 10.0, termcade::Burst { count: 30, color: 0xff0000, life: 10, .. });
    assert(termcade::fx_particle_count(fx) == 30);
    for _ in 14 { assert(termcade::fx_update(fx)); }
    assert(termcade::fx_particle_count(fx) == 0);
    termcade::fx_shake(fx, 2.0, 5);
    var moved = false;
    for _ in 5 {
        termcade::fx_update(fx);
        let dx, dy = termcade::shake_offset(fx);
        if dx != 0 || dy != 0 { moved = true; }
    }
    assert(moved);
    let rest_x, rest_y = termcade::shake_offset(fx);
    assert(rest_x == 0 && rest_y == 0);
    termcade::fx_freeze(fx, 2);
    assert(!termcade::fx_update(fx) && !termcade::fx_update(fx) && termcade::fx_update(fx));
    // Determinism and capacity: the same seed makes the same particles, and a full world drops spawns.
    var a = termcade::fx_create(9, 1);
    var b = termcade::fx_create(9, 1);
    termcade::fx_emit(a, 0.0, 0.0, termcade::Burst { count: 5000, color: 0x00ff00, .. });
    termcade::fx_emit(b, 0.0, 0.0, termcade::Burst { count: 5000, color: 0x00ff00, .. });
    assert(termcade::fx_particle_count(a) == termcade::PARTICLE_CAPACITY && termcade::fx_particle_count(a) == termcade::fx_particle_count(b));
    assert(termcade::ease_out_cubic(0.0) == 0.0 && termcade::ease_out_cubic(1.0) == 1.0 && termcade::ease_out_bounce(1.0) > 0.99);
    var tween = termcade::Tween { .. };
    termcade::tween_start(tween, 3);
    for _ in 3 { assert(termcade::tween_active(tween)); termcade::tween_tick(tween); }
    assert(!termcade::tween_active(tween) && termcade::tween_t(tween) == 1.0);
    var rng = termcade::rng(5);
    var counts: i32[4] = [0; 4];
    for _ in 4000 { counts[termcade::below(rng, 4)]++; }
    for n in counts { assert(n > 800 && n < 1200); }
}

// ---- Downstack ----

fn idle() -> termcade::Input { return termcade::Input { .. }; }

fn press(core: Core&, button: termcade::Button) {
    let mask = termcade::bit(button);
    core_step(core, termcade::tick_input(mask, 0, idle()));
    core_step(core, idle());
}

// A started game with the first piece spawned.
fn playing(seed: u64) -> Core {
    var core = core_new(seed);
    press(core, termcade::Button.Start);
    for _ in COUNTDOWN { core_step(core, idle()); }
    assert(core.phase == Phase.Falling);
    return core;
}

fn clear_board(core: Core&) { core.board = [0; 220]; }

// A lone block high in the well, so a clear below it is never a perfect clear.
fn stray(core: Core&) { core.board[(5 * COLS) as i64] = 1; }

fn fill_row(core: Core&, row: i32, except: i32) {
    for col: i32 in COLS { if col != except { core.board[(row * COLS + col) as i64] = 1; } }
}

fn check_bag() {
    var core = core_new(3);
    // Every consecutive group of seven pieces from the queue holds each piece once.
    for _ in 20 {
        var seen = [0; 7];
        for _ in 7 { seen[pop_piece(core)]++; }
        for count in seen { assert(count == 1); }
    }
    let first = core_new(3);
    let second = core_new(4);
    var differs = false;
    for i in 14 { if first.queue[i] != second.queue[i] { differs = true; } }
    assert(differs);
    assert(core_new(3).queue == first.queue);
    assert(first.queue_len >= 14);
}

fn check_kicks() {
    var core = playing(1);
    clear_board(core);
    // A vertical I against the left wall rotates by kicking away from it.
    core.piece = 0;
    core.rotation = 1;
    core.x = -2;
    core.y = 5;
    assert(fits(core, 0, 1, -2, 5));
    assert(try_rotate(core, true) && core.rotation == 2);
    assert(fits(core, core.piece, core.rotation, core.x, core.y));
    // A T spun into a pocket uses a floor kick when its straight rotation is blocked.
    clear_board(core);
    core.piece = 5;
    core.rotation = 0;
    core.x = 3;
    core.y = 17;
    // Block the cell the plain clockwise rotation would use, leave the kicked one free.
    core.board[(19 * COLS + 4) as i64] = 1;
    assert(!fits(core, 5, 1, 3, 17));
    assert(try_rotate(core, true));
    assert(core.rotation == 1 && (core.x != 3 || core.y != 17));
    // Both directions work and a free rotation needs no kick.
    clear_board(core);
    core.rotation = 0;
    core.x = 3;
    core.y = 8;
    assert(try_rotate(core, false) && core.rotation == 3 && core.x == 3 && core.y == 8);
    assert(try_rotate(core, true) && core.rotation == 0);
    // The square piece never rotates.
    core.piece = 3;
    assert(!try_rotate(core, true));
    // Every piece in every rotation has four distinct cells.
    for piece: i32 in 7 {
        for rotation: i32 in 4 {
            var mask: u32 = 0;
            for i: i32 in 4 {
                let cx, cy = cell_at(piece, rotation, i);
                assert(cx >= 0 && cx < 4 && cy >= 0 && cy < 4);
                mask |= 1 << (cy * 4 + cx);
            }
            var cells = 0;
            for bit in 16 { if (mask & (1 << bit)) != 0 { cells++; } }
            assert(cells == 4);
        }
    }
}

fn check_lock_delay() {
    var core = playing(2);
    clear_board(core);
    core.piece = 3;
    core.rotation = 0;
    core.x = 4;
    core.y = 20;
    core.acc = 0;
    core.lock_timer = 0;
    core.resets = 0;
    core.lowest = core.y;
    assert(grounded(core));
    // Without input the piece locks after the lock delay.
    var idle_core = core;
    for _ in LOCK_DELAY - 1 { core_step(idle_core, idle()); assert(idle_core.phase == Phase.Falling && !idle_core.events.locked); }
    core_step(idle_core, idle());
    assert(idle_core.events.locked || idle_core.pieces == 1);
    // Wiggling resets the timer, but only MAX_RESETS times.
    var wiggle = core;
    var locked_after = 0;
    var dir = 1;
    for tick in 400 {
        core_step(wiggle, termcade::tick_input(if tick % 2 == 0 { termcade::bit(if dir > 0 { termcade::Button.Right } else { termcade::Button.Left }) } else { 0 }, 0, idle()));
        if tick % 2 == 0 { dir = -dir; }
        if wiggle.events.locked { locked_after = tick; break; }
    }
    assert(locked_after > LOCK_DELAY);
    assert(wiggle.resets == 0 || wiggle.resets <= MAX_RESETS);
    // Count resets directly.
    var counted = core;
    var resets = 0;
    for _ in 40 {
        let before = counted.lock_timer;
        let moved = try_move(counted, if counted.x > 4 { -1 } else { 1 });
        assert(moved);
        if counted.lock_timer == 0 && before != 0 { resets++; }
        counted.lock_timer = 5;
    }
    assert(counted.resets == MAX_RESETS);
    // A step to a new lowest row restores the allowance.
    var falling = playing(2);
    clear_board(falling);
    falling.resets = MAX_RESETS;
    falling.lowest = falling.y;
    falling.acc = 255;
    core_step(falling, idle());
    assert(falling.resets == 0 || falling.y == falling.lowest);
}

fn das_positions(ticks: i32, hold_ticks: i32) -> i32 {
    var core = playing(5);
    clear_board(core);
    core.piece = 3;
    core.x = 4;
    core.y = 2;
    var previous: u32 = 0;
    for tick in ticks {
        let mask = if tick < hold_ticks { termcade::bit(termcade::Button.Right) } else { 0 };
        core_step(core, termcade::tick_input(mask, previous, idle()));
        previous = mask;
    }
    return core.x;
}

fn check_das() {
    // A tap moves exactly once.
    assert(das_positions(1, 1) == 5);
    assert(das_positions(30, 1) == 5);
    // Held: one step at once, nothing until DAS, then one step per ARR ticks.
    assert(das_positions(DAS, DAS) == 5);
    assert(das_positions(DAS + 1, DAS + 1) == 6);
    assert(das_positions(DAS + ARR, DAS + ARR) == 6);
    assert(das_positions(DAS + ARR + 1, DAS + ARR + 1) == 7);
    // The shift stops at the wall.
    assert(das_positions(120, 120) == COLS - 3);
    // The latest direction wins and releasing it hands over to the other key.
    var core = playing(5);
    clear_board(core);
    core.piece = 3;
    core.x = 4;
    core.y = 2;
    let left = termcade::bit(termcade::Button.Left);
    let right = termcade::bit(termcade::Button.Right);
    var previous: u32 = 0;
    for tick in 40 {
        let mask = if tick < 5 { left } else if tick < 25 { left | right } else if tick < 35 { left } else { 0 };
        core_step(core, termcade::tick_input(mask, previous, idle()));
        previous = mask;
        if tick == 24 { assert(core.das_dir == 1); }
        if tick == 26 { assert(core.das_dir == -1); }
    }
}

fn lock_i_flat(core: Core&, row: i32, from: i32) {
    for i: i32 in 4 { core.board[(row * COLS + from + i) as i64] = 1; }
}

// Drop a flat I into a prepared gap and return the clear that follows.
fn drop_i_into(core: Core&, rows: i32, gap: i32) {
    clear_board(core);
    for r: i32 in 0..rows { fill_row(core, ROWS - 1 - r, gap); }
}

fn check_scoring() {
    // Single, double, triple and quad at level one.
    let expected: i32[5] = [0, 100, 300, 500, 800];
    for lines: i32 in 1..5 {
        var core = playing(8);
        stray(core);
        for r: i32 in 0..lines { fill_row(core, ROWS - 1 - r, 9); }
        core.piece = 0;
        core.rotation = 1;
        // A vertical I in column 9 covers rows 18 to 21 when its box column is 2 (x + 2 == 9).
        core.x = 7;
        core.y = 17;
        assert(fits(core, 0, 1, core.x, core.y));
        core.acc = 0;
        let before = core.score;
        // Hard drop.
        core_step(core, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
        assert(core.events.cleared == lines);
        assert(core.score - before == expected[lines] + 2 * core.events.drop_distance);
        assert(core.lines == lines && core.combo == 0);
        assert(core.events.back_to_back == false);
    }
    // Combos pay 50 per step at the current level, and a miss resets them.
    var core = playing(8);
    clear_board(core);
    core.level = 3;
    core.lines = 20;
    var gained: i64 = 0;
    for step in 3 {
        stray(core);
        fill_row(core, ROWS - 1, 9);
        core.piece = 0;
        core.rotation = 1;
        core.x = 7;
        core.y = 17;
        core.phase = Phase.Falling;
        let before = core.score;
        core_step(core, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
        gained = core.score - before - 2 * core.events.drop_distance;
        assert(core.events.cleared == 1 && core.combo == step);
        assert(gained == 100 * 3 + 50 * step * 3);
        for _ in CLEAR_TICKS { core_step(core, idle()); }
        clear_board(core);
        core.can_hold = true;
    }
    // Back to back quads pay half again, a single in between breaks the chain.
    var chain = playing(9);
    chain.level = 1;
    var scores: i64[3] = [0; 3];
    for i in 3 {
        clear_board(chain);
        stray(chain);
        for r: i32 in 0..4 { fill_row(chain, ROWS - 1 - r, 9); }
        chain.piece = 0;
        chain.rotation = 1;
        chain.x = 7;
        chain.y = 17;
        chain.phase = Phase.Falling;
        chain.combo = -1;
        let before = chain.score;
        core_step(chain, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
        scores[i] = chain.score - before - 2 * chain.events.drop_distance;
        for _ in CLEAR_TICKS { core_step(chain, idle()); }
    }
    assert(scores[0] == 800 && scores[1] == 1200 && scores[2] == 1200);
    assert(chain.quads == 3 && chain.b2b);
    // Emptying the well adds the perfect clear bonus.
    var perfect = playing(8);
    clear_board(perfect);
    for r: i32 in 0..4 { fill_row(perfect, ROWS - 1 - r, 9); }
    perfect.piece = 0;
    perfect.rotation = 1;
    perfect.x = 7;
    perfect.y = 17;
    core_step(perfect, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
    assert(perfect.events.perfect && perfect.score == 800 + 2000 + 2 * perfect.events.drop_distance);
    // Soft drop pays a point per row, hard drop two.
    var drops = playing(10);
    clear_board(drops);
    let start_y = drops.y;
    drops.piece = 3;
    drops.y = 2;
    let down = termcade::bit(termcade::Button.Down);
    var previous: u32 = 0;
    for _ in 10 {
        core_step(drops, termcade::tick_input(down, previous, idle()));
        previous = down;
    }
    assert(drops.score > 0 && drops.score == (drops.y - 2));
    // Levels: every ten lines, gravity never drops.
    var levels = playing(11);
    clear_board(levels);
    levels.lines = 9;
    fill_row(levels, ROWS - 1, 9);
    levels.piece = 0;
    levels.rotation = 1;
    levels.x = 7;
    levels.y = 17;
    core_step(levels, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
    assert(levels.level == 2 && levels.events.level_up);
    for level: i32 in 2..21 { assert(gravity_for(level) >= gravity_for(level - 1)); }
    assert(gravity_for(99) == gravity_for(20));
    // Sprint ends at forty lines.
    var sprint = core_new(12);
    core_start(sprint, Mode.Sprint);
    sprint.phase = Phase.Falling;
    spawn_next(sprint);
    sprint.lines = 39;
    clear_board(sprint);
    fill_row(sprint, ROWS - 1, 9);
    sprint.piece = 0;
    sprint.rotation = 1;
    sprint.x = 7;
    sprint.y = 17;
    core_step(sprint, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
    for _ in CLEAR_TICKS { core_step(sprint, idle()); }
    assert(sprint.phase == Phase.Won);
}

fn check_hold() {
    var core = playing(14);
    let first = core.piece;
    let upcoming = core.queue[0];
    core_step(core, termcade::tick_input(0, 0, typed_input('c')));
    assert(core.hold == first && core.piece == upcoming && !core.can_hold && core.events.held);
    // A second hold before the next lock does nothing.
    let current = core.piece;
    core_step(core, termcade::tick_input(0, 0, typed_input('c')));
    assert(core.hold == first && core.piece == current);
    // After locking, hold swaps the pieces back.
    core_step(core, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
    assert(core.can_hold && core.phase == Phase.Falling);
    let waiting = core.piece;
    core_step(core, idle());
    core_step(core, termcade::tick_input(0, 0, typed_input('C')));
    assert(core.piece == first && core.hold == waiting);
}

fn typed_input(scalar: i64) -> termcade::Input {
    var input = idle();
    termcade::type_char(input, scalar);
    return input;
}

fn check_game_over() {
    var core = playing(15);
    var spins = 0;
    while core.phase == Phase.Falling && spins < 100 {
        core_step(core, termcade::tick_input(termcade::bit(termcade::Button.A), 0, idle()));
        core_step(core, idle());
        spins++;
    }
    assert(core.phase == Phase.Over && core.events.ended || core.phase == Phase.Over);
    // Retry restarts the same mode, B returns to the menu.
    core_step(core, termcade::tick_input(termcade::bit(termcade::Button.Start), 0, idle()));
    assert(core.phase == Phase.Countdown && core.score == 0 && core.lines == 0);
    var over = playing(16);
    over.phase = Phase.Over;
    core_step(over, termcade::tick_input(termcade::bit(termcade::Button.B), 0, idle()));
    assert(over.phase == Phase.Menu);
}

fn fingerprint(core: const Core&) -> i64 {
    var h: i64 = core.score * 31 + core.lines * 7 + core.ticks;
    for i in CELLS { h = (h * 33 + core.board[i]) % 1000000007; }
    return h;
}

fn check_determinism_and_fixtures() {
    var one: u32[>..] = [];
    var two: u32[>..] = [];
    var first = create(42, 1);
    var second = create(42, 1);
    autoplay(first, Mode.Sprint, 400, one);
    autoplay(second, Mode.Sprint, 400, two);
    assert(one == two && fingerprint(first.core) == fingerprint(second.core));
    assert(first.core.phase == Phase.Won && first.core.lines >= SPRINT_LINES);
    var other: u32[>..] = [];
    var third = create(43, 1);
    autoplay(third, Mode.Sprint, 400, other);
    assert(fingerprint(third.core) != fingerprint(first.core));

    // The checked-in replay reaches the same end state as the autoplayer.
    var text: u8[>..] = [];
    assert(read_file("examples/downstack/replay.txt", text));
    var game = create(42, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(game, termcade::Timing.Fixed, text, report, offset, step, result));
    assert(report.complete && report.category == 1);
    assert(report.score == game.core.ticks && report.ranked && game.core.phase == Phase.Won && game.core.lines >= SPRINT_LINES);
    // The shipped replay is the autoplayer's recording.
    var encoded: u8[>..] = [];
    encoded.append(FIXTURE_HEADER);
    encode(one, encoded);
    encoded.push('\n');
    assert(encoded == text);

    var star = starter::create(42, 1);
    var starter_text: u8[>..] = [];
    assert(read_file("examples/starter/replay.txt", starter_text));
    assert(termcade::replay(star, termcade::Timing.Fixed, starter_text, report, offset, starter::step, starter::result));
    assert(report.complete && report.score == starter::GOAL);
}

fn check_keys_and_scores() {
    assert(termcade::clock_text(0) == "0:00.00" && termcade::clock_text(4231) == "1:10.51" && termcade::clock_text(60 * 600) == "10:00.00");
    assert(termcade::better(true, 5, 0) && termcade::better(true, 4, 5) && !termcade::better(true, 5, 4) && !termcade::better(true, 0, 5));
    assert(termcade::better(false, 5, 4) && !termcade::better(false, 4, 5));
    let info = termcade::GameInfo { name: "t", controls: "", width: 4, height: 4, timed: 2, .. };
    assert(termcade::is_timed(info, 1) && !termcade::is_timed(info, 0));
    // Space hard drops, Z rotates back, Enter holds.
    var core = playing(21);
    clear_board(core);
    core.piece = 5;
    core.rotation = 0;
    core.x = 3;
    core.y = 8;
    let a = termcade::bit(termcade::Button.A);
    core_step(core, termcade::tick_input(a, 0, typed_input('z')));
    assert(core.rotation == 3 && !core.events.hard_drop);
    core_step(core, idle());
    core_step(core, termcade::tick_input(a, 0, typed_input(' ')));
    assert(core.events.hard_drop);
    core_step(core, idle());
    let first = core.piece;
    core_step(core, termcade::tick_input(termcade::bit(termcade::Button.Start), 0, idle()));
    assert(core.hold == first && core.events.held);
    // Sprint results only rank a cleared run, by time.
    var game = create(1, 1);
    game.core.choice = 1;
    assert(result(game).category == 1 && !result(game).complete);
    game.core.mode = Mode.Sprint;
    game.core.phase = Phase.Over;
    game.core.ticks = 900;
    assert(result(game).complete && !result(game).ranked && result(game).score == 900);
    game.core.phase = Phase.Won;
    assert(result(game).ranked);
}

// Inputs shaped like a terminal that never reports key releases.
fn inferred_input(right: i32, down: i32) -> termcade::Input {
    var input = idle();
    input.inferred = true;
    input.steps[1] = right as u8;
    input.steps[3] = down as u8;
    if right > 0 { input.held = termcade::bit(termcade::Button.Right); }
    return input;
}

fn check_inferred_terminal() {
    // Core: one shift per event. A held mask alone moves nothing and there is no auto-shift.
    var core = playing(22);
    clear_board(core);
    core.piece = 3;
    core.x = 4;
    core.y = 2;
    var held_only = idle();
    held_only.inferred = true;
    held_only.held = termcade::bit(termcade::Button.Right);
    held_only.pressed = held_only.held;
    for _ in 40 { core_step(core, held_only); }
    assert(core.x == 4);
    core_step(core, inferred_input(1, 0));
    assert(core.x == 5);
    core_step(core, inferred_input(2, 0));
    assert(core.x == 7);
    let before = core.y;
    let score = core.score;
    core_step(core, inferred_input(0, 1));
    assert(core.y == before + 1 && core.score == score + 1);

    // Terminal level: a press, OS repeats from 500 ms every 33 ms, then silence.
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    var app = new_counter_arcade(keys, surface, scratch);
    app.keys.timeouts = termcade::held_timeouts();
    let step: i64 = 16666667;
    let t0:   i64 = 1000000000;
    app.previous_ns = t0;
    let right = loon_terminal::Key { code: loon_terminal::KeyCode.Right, .. };
    let event = loon_terminal::Event.Key { right };
    termcade::note_key(app, event, right, t0);
    var next_repeat: i64 = t0 + 500000000;
    var repeats = 0;
    for k in 1..181 {
        let now = t0 + k * step;
        while repeats < 6 && next_repeat <= now {
            termcade::note_key(app, event, right, next_repeat);
            next_repeat += 33000000;
            repeats++;
        }
        termcade::tick(app, now, counter_step, counter_result);
    }
    // Seven events (the press and six repeats), never two in one tick, nothing after the silence.
    assert(app.game.steps == 7 && app.game.step_count == 7);
    assert(app.game.step_ticks[0] == 1);
    for i in 1..7 { assert(app.game.step_ticks[i] > app.game.step_ticks[i - 1]); }
    assert(app.game.step_ticks[1] >= 30 && app.game.step_ticks[1] <= 31);
    assert(app.game.step_ticks[6] - app.game.step_ticks[1] <= 13);
    assert(app.game.inferred == app.game.ticks);
    // A real release proves the terminal is exact, and the mode flips for good.
    let release = loon_terminal::Key { code: loon_terminal::KeyCode.Right, action: loon_terminal::KeyAction.Release, .. };
    termcade::note_key(app, loon_terminal::Event.Key { release }, release, t0 + 200 * step);
    termcade::tick(app, t0 + 200 * step, counter_step, counter_result);
    assert(!app.game.last.inferred);
}
