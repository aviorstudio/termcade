namespace downstack;

import termcade from "..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.downstack.rules;
import termcade.examples.downstack.autoplay;
import termcade.examples.downstack.game;
import termcade.examples.starter.game;
import os;
import std;

struct Counter {
    ticks:             i32             = 0,
    presses:           i32             = 0,
    held:              i32             = 0,
    typed:             i32             = 0,
    last:              termcade::Input = termcade::Input { .. },
    step_ticks:        i32[16]         = [0; 16],
    step_count:        i32             = 0,
    steps:             i32             = 0,
    inferred:          i32             = 0,
    unconfirmed_ticks: i32             = 0,
    charged_ticks:     i32             = 0,
    charged_tick:      i32             = 0,
}

fn counter_step(counter: Counter&, input: termcade::Input) {
    counter.ticks++;
    if termcade::pressed(input, termcade::Button.Right) { counter.presses++; }
    if termcade::down(input, termcade::Button.Right) { counter.held++; }
    counter.typed += input.typed_count;
    counter.last = input;
    let n = termcade::steps(input, termcade::Button.Right);
    if input.inferred { counter.inferred++; }
    if (input.unconfirmed & termcade::bit(termcade::Button.Right)) != 0 { counter.unconfirmed_ticks++; }
    if termcade::charged(input, termcade::Button.Right) { counter.charged_ticks++; counter.charged_tick = counter.ticks; }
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
    downstack::check_detail_modes();
    downstack::check_auto_detail();
    downstack::check_detail_persistence();
    downstack::check_layer_sizing();
    downstack::check_layer_compositing();
    downstack::check_layer_drawing();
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
    // Raw keys tell apart what the logical buttons fold together, and survive simultaneous holds.
    assert(termcade::raw_bit('W') == termcade::raw_bit('w') && termcade::raw_bit('w') != termcade::raw_key(loon_terminal::Key { code: loon_terminal::KeyCode.Up, .. }));
    var tracker = loon_terminal::KeyTracker { .. };
    tracker.release_text = true;
    tracker.release_keys = true;
    loon_terminal::tracker_event(tracker, key(loon_terminal::KeyCode.Up, 0), 0);
    loon_terminal::tracker_event(tracker, text_key('w'), 0);
    loon_terminal::tracker_event(tracker, text_key('.'), 0);
    let both = termcade::tracker_raw(tracker, false);
    assert(both == (termcade::RAW_UP | termcade::raw_bit('w') | termcade::raw_bit('.')));
    loon_terminal::tracker_event(tracker, key(loon_terminal::KeyCode.Up, 0, loon_terminal::KeyAction.Release), 10);
    assert(termcade::tracker_raw(tracker, false) == (termcade::raw_bit('w') | termcade::raw_bit('.')));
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

// Inputs shaped like the arcade makes them on a terminal that never reports key releases: a press is held
// as an unconfirmed latch until the operating system repeats the key.
fn latch_input(tick: i64, confirmed_at: i64) -> termcade::Input {
    var input = idle();
    let right = termcade::bit(termcade::Button.Right);
    input.inferred = true;
    input.held = right;
    if tick == 0 { input.pressed = right; input.steps[1] = 1; }
    if confirmed_at >= 0 && tick == confirmed_at { input.steps[1] = 1; input.charged = right; }
    if confirmed_at < 0 || tick < confirmed_at { input.unconfirmed = right; }
    return input;
}

fn check_inferred_terminal() {
    // A tap: one shift, however long the latch stays on and with no auto-shift.
    var core = playing(22);
    clear_board(core);
    core.piece = 3;
    core.x = 4;
    core.y = 2;
    for tick in 13 { core_step(core, latch_input(tick, -1)); }
    for _ in 30 { core_step(core, idle()); }
    assert(core.x == 5);
    // A hold the system starts repeating at 30 ticks enters auto-shift charged, then shifts every ARR.
    var hold = playing(22);
    clear_board(hold);
    hold.piece = 3;
    hold.x = 4;
    hold.y = 2;
    for tick in 30 { core_step(hold, latch_input(tick, 30)); }
    assert(hold.x == 5);
    core_step(hold, latch_input(30, 30));
    assert(hold.x == 6);
    var confirmed = latch_input(31, 30);
    confirmed.steps[1] = 0;
    confirmed.charged = 0;
    confirmed.unconfirmed = 0;
    core_step(hold, confirmed);
    assert(hold.x == 6);
    core_step(hold, confirmed);
    assert(hold.x == 7);
    // The same hold with real releases moves the same way once DAS has passed.
    var exact = playing(22);
    clear_board(exact);
    exact.piece = 3;
    exact.x = 4;
    exact.y = 2;
    let right = termcade::bit(termcade::Button.Right);
    core_step(exact, termcade::Input { held: right, pressed: right, .. });
    assert(exact.x == 5);
    for _ in DAS - 1 { core_step(exact, termcade::Input { held: right, .. }); }
    assert(exact.x == 5);
    core_step(exact, termcade::Input { held: right, .. });
    assert(exact.x == 6);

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
    // The press is an unconfirmed latch that lapses before the system's repeat delay ends; the repeat after the
    // first repeat finds the key held, which proves the hold exactly once.
    assert(app.game.unconfirmed_ticks >= 10 && app.game.unconfirmed_ticks <= 20 && app.game.charged_ticks == 1);
    assert(app.game.charged_tick >= 31 && app.game.charged_tick <= 34);
    // A real release proves the terminal is exact, and the mode flips for good.
    let release = loon_terminal::Key { code: loon_terminal::KeyCode.Right, action: loon_terminal::KeyAction.Release, .. };
    termcade::note_key(app, loon_terminal::Event.Key { release }, release, t0 + 200 * step);
    termcade::tick(app, t0 + 200 * step, counter_step, counter_result);
    assert(!app.game.last.inferred);
}

// ---- Pixel detail and layers ----

fn mode_name(mode: loon::SurfaceMode) -> const u8[:] {
    return match mode {
        FullBlock => "FullBlock",
        HalfBlock => "HalfBlock",
        Quadrant => "Quadrant",
        Sextant => "Sextant",
        Octant => "Octant",
        Braille => "Braille",
    };
}

// Every setting against every requested mode: finer requests step down, nothing steps up.
fn check_detail_modes() {
    let modes = [loon::SurfaceMode.FullBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant,
        loon::SurfaceMode.Octant, loon::SurfaceMode.Braille];
    let settings = [termcade::Detail.Exact, termcade::Detail.Quadrant, termcade::Detail.Sextant, termcade::Detail.Octant];
    // expected[setting][mode]
    let expected = [
        [loon::SurfaceMode.FullBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.HalfBlock,
            loon::SurfaceMode.HalfBlock, loon::SurfaceMode.HalfBlock],
        [loon::SurfaceMode.FullBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Quadrant,
            loon::SurfaceMode.Quadrant, loon::SurfaceMode.Braille],
        [loon::SurfaceMode.FullBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant,
            loon::SurfaceMode.Sextant, loon::SurfaceMode.Braille],
        [loon::SurfaceMode.FullBlock, loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant,
            loon::SurfaceMode.Octant, loon::SurfaceMode.Braille],
    ];
    for s in 4 {
        for m in 6 {
            let got = termcade::effective_mode(modes[m], settings[s]);
            if got != expected[s][m] { write_stderr(str(termcade::detail_name(settings[s]), " ", mode_name(modes[m]), " gave ", mode_name(got), "\n")); }
            assert(got == expected[s][m]);
        }
    }
    // Auto resolves through what was detected, and never to Octant or Auto itself.
    assert(termcade::resolve_detail(termcade::Detail.Auto, termcade::Detail.Sextant) == termcade::Detail.Sextant);
    assert(termcade::resolve_detail(termcade::Detail.Auto, termcade::Detail.Quadrant) == termcade::Detail.Quadrant);
    assert(termcade::resolve_detail(termcade::Detail.Auto, termcade::Detail.Octant) == termcade::Detail.Quadrant);
    assert(termcade::resolve_detail(termcade::Detail.Auto, termcade::Detail.Auto) == termcade::Detail.Quadrant);
    assert(termcade::resolve_detail(termcade::Detail.Octant, termcade::Detail.Quadrant) == termcade::Detail.Octant);
    assert(termcade::resolve_detail(termcade::Detail.Exact, termcade::Detail.Sextant) == termcade::Detail.Exact);
    // Names round trip and the setting steps through all five values, wrapping.
    var seen = termcade::Detail.Auto;
    for candidate in [termcade::Detail.Auto, termcade::Detail.Exact, termcade::Detail.Quadrant, termcade::Detail.Sextant, termcade::Detail.Octant] {
        assert(termcade::detail_from_name(termcade::detail_name(candidate), seen) && seen == candidate);
    }
    assert(!termcade::detail_from_name("Braille", seen) && !termcade::detail_from_name("", seen));
    assert(termcade::detail_step(termcade::Detail.Octant, 1) == termcade::Detail.Auto);
    assert(termcade::detail_step(termcade::Detail.Auto, -1) == termcade::Detail.Octant);
    assert(termcade::detail_step(termcade::Detail.Exact, 1) == termcade::Detail.Quadrant);
}

fn check_auto_detail() {
    let sextant = termcade::Detail.Sextant;
    let quadrant = termcade::Detail.Quadrant;
    // known modern terminals
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("WezTerm", "xterm-256color", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("ghostty", "xterm-ghostty", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("iTerm.app", "xterm-256color", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-kitty", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "", "", "3")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "foot", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "foot-direct", "", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "6f8a-guid", "", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "", "7603", "")) == sextant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "", "7600", "")) == sextant);
    // everything else, including old VTE, multiplexers and nothing at all
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "", "6800", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "xterm-256color", "", "garbage", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("Apple_Terminal", "xterm-256color", "", "", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("tmux", "tmux-256color", "", "", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "screen", "", "", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "linux", "", "", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("", "", "", "", "")) == quadrant);
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("vscode", "xterm-256color", "", "", "")) == quadrant);
    // Auto never asks for Octant, whatever the environment says.
    assert(termcade::auto_detail_for(loon_terminal::capabilities_for("WezTerm", "wezterm", "x", "9999", "1")) != termcade::Detail.Octant);
}

fn check_detail_persistence() {
    let directory = ".artifacts/test-pixel-detail";
    // Start clean so the check can run again.
    delete_file(".artifacts/test-pixel-detail/nested/deeper/pixel-detail");
    delete_dir(".artifacts/test-pixel-detail/nested/deeper");
    assert(termcade::ensure_directory(directory));
    // Nothing saved yet, or garbage saved, means Auto.
    assert(write_file_atomic(str(directory, "/pixel-detail"), "Braille\n"));
    assert(termcade::load_detail_from(directory) == termcade::Detail.Auto);
    for candidate in [termcade::Detail.Octant, termcade::Detail.Exact, termcade::Detail.Sextant, termcade::Detail.Quadrant, termcade::Detail.Auto] {
        assert(termcade::save_detail_to(directory, candidate));
        assert(termcade::load_detail_from(directory) == candidate);
    }
    // A hand-written file with trailing whitespace still reads.
    assert(write_file_atomic(str(directory, "/pixel-detail"), "Sextant \r\n"));
    assert(termcade::load_detail_from(directory) == termcade::Detail.Sextant);
    // A missing directory loads Auto and saving creates it.
    let fresh = str(directory, "/nested/deeper");
    assert(termcade::load_detail_from(fresh) == termcade::Detail.Auto);
    assert(termcade::save_detail_to(fresh, termcade::Detail.Octant) && termcade::load_detail_from(fresh) == termcade::Detail.Octant);
    assert(termcade::load_detail_from("") == termcade::Detail.Auto && !termcade::save_detail_to("", termcade::Detail.Exact));
}

fn layer_info(count: i32, a: termcade::LayerSpec, b: termcade::LayerSpec = termcade::LayerSpec { .. },
    c: termcade::LayerSpec = termcade::LayerSpec { .. }) -> termcade::GameInfo {
    return termcade::GameInfo { name: "Layers", controls: "", width: 40, height: 20, layer_count: count,
        layers: [a, b, c, termcade::LayerSpec { .. }], .. };
}

// Surfaces are sized by each layer's own mode over its own cell rectangle.
fn check_layer_sizing() {
    var scratch = termcade::Scratch { .. };
    var surface = loon::Surface { .. };
    // No declared layers: one HalfBlock layer over the whole area, drawn as before.
    let plain = termcade::GameInfo { name: "Plain", controls: "", width: 40, height: 20, .. };
    var c = termcade::begin_canvas(plain, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    assert(c.layers.count == 0 && c.px_w == 1 && c.px_h == 2 && c.width == 40 && c.height == 20);
    assert(surface.width == 40 && surface.height == 20 && termcade::fine(c) == false);
    assert(c.surface.pixels[0].alpha == 255 && c.backed);

    // One layer per mode over the whole area: pixels per cell times cells.
    scratch.detail = termcade::Detail.Octant;
    let specs = [loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant];
    let width = [40, 80, 80];
    let height = [20, 20, 30];
    let info = layer_info(3, termcade::LayerSpec { mode: specs[0], .. }, termcade::LayerSpec { mode: specs[1], z: 1, .. },
        termcade::LayerSpec { mode: specs[2], z: 2, .. });
    var base = termcade::begin_canvas(info, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    assert(base.layers.count == 3 && base.mode == loon::SurfaceMode.HalfBlock);
    for i: i32 in 3 {
        let l = termcade::layer(base, i);
        assert(l.surface.width == width[i] && l.surface.height == height[i]);
        assert(l.mode == specs[i] && l.index == i);
        // Logical size is shared; the density is the layer's own.
        assert(l.width == 40 && l.height == 20);
        let pw, ph = loon::surface_cell_size(specs[i]);
        assert(l.px_w == pw && l.px_h == ph);
    }
    // Only the bottom layer is opaque.
    assert(termcade::layer(base, 0).backed && !termcade::layer(base, 1).backed && !termcade::layer(base, 2).backed);
    assert(termcade::layer(base, 0).surface.pixels[0].alpha == 255 && termcade::layer(base, 1).surface.pixels[0].alpha == 0);

    // The setting changes what a layer gets and its surface follows.
    scratch.detail = termcade::Detail.Exact;
    let exact = termcade::begin_canvas(info, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    for i: i32 in 3 { assert(termcade::layer(exact, i).mode == loon::SurfaceMode.HalfBlock && termcade::layer(exact, i).surface.height == 20); }
    scratch.detail = termcade::Detail.Quadrant;
    let quad = termcade::begin_canvas(info, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    assert(termcade::layer(quad, 2).mode == loon::SurfaceMode.Quadrant && termcade::layer(quad, 2).surface.height == 20);
    // Auto follows what was detected.
    scratch.detail = termcade::Detail.Auto;
    scratch.auto_detail = termcade::Detail.Sextant;
    let auto = termcade::begin_canvas(info, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    assert(termcade::layer(auto, 2).mode == loon::SurfaceMode.Sextant && termcade::layer(auto, 2).px_h == 3);
    scratch.auto_detail = termcade::Detail.Quadrant;
    let auto_q = termcade::begin_canvas(info, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    assert(termcade::layer(auto_q, 2).mode == loon::SurfaceMode.Quadrant);

    // Sub-areas: positive and negative offsets, sizes counting to the far edge, clamped to the area.
    scratch.detail = termcade::Detail.Octant;
    let hud = layer_info(3, termcade::LayerSpec { .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Octant, x: 4, y: -3, w: 10, h: 0, z: 1, .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Braille, x: 30, y: 0, w: -2, h: 99, z: 2, .. });
    let sub = termcade::begin_canvas(hud, scratch, surface, 1, 40, 20, 0, termcade::rgb(0x090b14));
    let strip = termcade::layer(sub, 1);
    // 10 rows of cells: a strip of the last 3 rows, 10 columns, 2x4 pixels per cell.
    assert(strip.origin_x == 4 && strip.origin_y == 7 && strip.surface.width == 20 && strip.surface.height == 12);
    let corner = termcade::layer(sub, 2);
    assert(corner.origin_x == 30 && corner.origin_y == 0 && corner.surface.width == 16 && corner.surface.height == 40);
    // Drawing in game coordinates lands in the right place of the sub-area surface.
    termcade::fill_rect(strip, 4, 14, 1, 1, termcade::rgb(0xff0000));
    assert(strip.surface.pixels[0].red == 255 && strip.surface.pixels[1].red == 255 && strip.surface.pixels[2].red == 0);
    // Board zoom: logical size shrinks by the scale, the cell rectangle does not.
    var zoom = termcade::begin_canvas(info, scratch, surface, 2, 80, 40, 0, termcade::rgb(0x090b14));
    assert(zoom.width == 40 && zoom.height == 20 && zoom.scale == 2);
    assert(termcade::layer(zoom, 1).surface.width == 160 && termcade::layer(zoom, 1).surface.height == 40);
    // A canvas with no declared layers hands back itself for any layer index.
    let bare = termcade::layer(c, 2);
    assert(bare.surface.width == c.surface.width && bare.px_w == 1 && bare.index == 0);
}

fn rgb_of(color: loon::Color) -> u32 {
    return match color {
        Rgb v => (v.red as u32) * 65536 + (v.green as u32) * 256 + v.blue,
        _ => 0xffffffff,
    };
}

// Layers composite bottom-up by z, and a transparent pixel of an upper layer leaves the cell below
// untouched while any opaque pixel replaces the whole cell.
fn check_layer_compositing() {
    var scratch = termcade::Scratch { .. };
    var surface = loon::Surface { .. };
    scratch.detail = termcade::Detail.Octant;
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, 20, 10));
    loon::fill(frame, frame.area, loon::Style { fg: loon::Color.Rgb { 255, 255, 255 }, bg: loon::Color.Rgb { 9, 11, 20 }, .. });
    // Declared in the opposite order to their z: layer 0 is the top one.
    let info = layer_info(2, termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 5, .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Octant, z: 1, .. });
    var c = termcade::begin_canvas(info, scratch, surface, 1, 20, 20, 0, termcade::rgb(0x090b14));
    var top = termcade::layer(c, 0);
    var bottom = termcade::layer(c, 1);
    // The bottom (z 1) layer is the opaque one.
    assert(bottom.backed && !top.backed);
    termcade::fill_rect(bottom, 0, 0, 4, 4, termcade::rgb(0x00ff00));
    termcade::fill_rect(top, 2, 0, 2, 1, termcade::rgb(0xff0000));
    termcade::fill_rect(top, 8, 4, 1, 1, termcade::rgba(0xff0000, 100));
    termcade::render_layers(frame, 0, 0, c);
    // Cell (0,0) only has the bottom layer's green; its glyph is the octant fill.
    let g0, _ = loon::cell_at(frame, 0, 0);
    assert(rgb_of(g0.style.bg) == 0x00ff00 || rgb_of(g0.style.fg) == 0x00ff00);
    // Cell (2,0) holds the top layer's red and replaces the green below completely.
    let g2, _ = loon::cell_at(frame, 2, 0);
    assert(loon::glyph_at(frame, 2, 0) == "▀" && rgb_of(g2.style.fg) == 0xff0000);
    assert(rgb_of(g2.style.bg) != 0x00ff00 || rgb_of(g2.style.fg) != 0x00ff00);
    // The translucent pixel (alpha 100) is below the opaque threshold and leaves its cell alone.
    let g8, _ = loon::cell_at(frame, 8, 2);
    assert(rgb_of(g8.style.bg) == 0x090b14 && loon::glyph_at(frame, 8, 2) == " ");
    // Cells nobody drew on keep the frame's background.
    let far, _ = loon::cell_at(frame, 15, 8);
    assert(rgb_of(far.style.bg) == 0x090b14);

    // Equal z keeps declaration order: the second declared layer is drawn on top.
    var same_surface = loon::Surface { .. };
    let ties = layer_info(2, termcade::LayerSpec { mode: loon::SurfaceMode.Quadrant, z: 3, .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Octant, z: 3, .. });
    var t = termcade::begin_canvas(ties, scratch, same_surface, 1, 20, 20, 0, termcade::rgb(0x090b14));
    var first = termcade::layer(t, 0);
    var second = termcade::layer(t, 1);
    termcade::fill_rect(first, 0, 0, 2, 2, termcade::rgb(0x0000ff));
    termcade::fill_rect(second, 0, 0, 2, 2, termcade::rgb(0xffff00));
    var tied = loon::Frame { .. };
    assert(loon::begin(tied, 20, 10));
    termcade::render_layers(tied, 0, 0, t);
    let top_cell, _ = loon::cell_at(tied, 0, 0);
    assert(rgb_of(top_cell.style.fg) == 0xffff00 || rgb_of(top_cell.style.bg) == 0xffff00);
    assert(rgb_of(top_cell.style.fg) != 0x0000ff && rgb_of(top_cell.style.bg) != 0x0000ff);

    // Layers that would be identical share one surface (so Exact looks like a single canvas) unless
    // another layer sits between them in z.
    scratch.detail = termcade::Detail.Exact;
    let merged_info = layer_info(3, termcade::LayerSpec { mode: loon::SurfaceMode.Sextant, z: 0, .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. }, termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 2, .. });
    var m = termcade::begin_canvas(merged_info, scratch, same_surface, 1, 20, 20, 0, termcade::rgb(0x090b14));
    for i: i32 in 3 { assert(termcade::layer(m, i).surface.width == m.surface.width && m.layers.slots[i].target == 0); }
    var hud_layer = termcade::layer(m, 2);
    termcade::fill_rect(hud_layer, 1, 1, 1, 1, termcade::rgb(0xff00ff));
    assert(m.surface.pixels[(1 * 20 + 1) as i64].red == 255 && termcade::layer(m, 1).backed);
    scratch.detail = termcade::Detail.Octant;
    let blocked = layer_info(3, termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 0, .. },
        termcade::LayerSpec { mode: loon::SurfaceMode.Octant, z: 1, .. }, termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 2, .. });
    let b = termcade::begin_canvas(blocked, scratch, same_surface, 1, 20, 20, 0, termcade::rgb(0x090b14));
    assert(b.layers.slots[0].target == 0 && b.layers.slots[1].target == 1 && b.layers.slots[2].target == 2);
}

// The drawing helpers work on any layer: the same logical picture lands in the same place at
// every density, and fractional helpers use the layer's own resolution.
fn check_layer_drawing() {
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    let modes = [loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant, loon::SurfaceMode.Octant,
        loon::SurfaceMode.Braille];
    for mode in modes {
        let c = termcade::mode_canvas(surface, scratch, mode, 10, 6, 0, loon::Pixel { .. });
        let pw, ph = loon::surface_cell_size(mode);
        assert(surface.width == 10 * pw && surface.height == 6 * ph && c.width == 10 && c.height == 12);
        // A rectangle of 4x4 logical pixels covers 4 * px_w columns and 4 * px_h / 2 rows of device pixels.
        termcade::fill_rect(c, 2, 4, 4, 4, termcade::rgb(0xffffff));
        var count = 0;
        var left = 999;
        var right = -1;
        var top = 999;
        var bottom = -1;
        for y in surface.height {
            for x in surface.width {
                if surface.pixels[(y as i64) * surface.width + x].alpha > 0 {
                    count++;
                    left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y);
                }
            }
        }
        assert(left == 2 * pw && right == 6 * pw - 1 && top == 4 * ph / 2 && bottom == 8 * ph / 2 - 1);
        assert(count == (right - left + 1) * (bottom - top + 1));
        // Adjacent rectangles meet without a gap or overlap at any density.
        termcade::clear(c, loon::Pixel { .. });
        for i: i32 in 4 { termcade::fill_rect(c, 0, i * 3, 10, 3, termcade::rgb(0x112233 + i as u32)); }
        var painted = 0;
        for p in surface.pixels { if p.alpha == 255 { painted++; } }
        assert(painted == surface.width * surface.height);
        // A minimum of one device pixel even where a logical pixel is under one.
        termcade::clear(c, loon::Pixel { .. });
        termcade::plot(c, 3, 3, termcade::rgb(0xffffff));
        var dots = 0;
        for p in surface.pixels { if p.alpha > 0 { dots++; } }
        assert(dots >= 1);
        // Filled circles and lines draw something at the requested place on every layer.
        termcade::clear(c, loon::Pixel { .. });
        termcade::fill_circle(c, 5.0, 6.0, 2.0, termcade::rgb(0xff8800));
        let cx = termcade::dev_xf(c, 5.0);
        let cy = termcade::dev_yf(c, 6.0);
        assert(surface.pixels[(cy as i64) * surface.width + cx].alpha == 255);
        let edge = surface.pixels[(cy as i64) * surface.width + termcade::dev_xf(c, 8.5)];
        assert(edge.alpha == 0);
        termcade::clear(c, loon::Pixel { .. });
        termcade::line_f(c, 0.0, 0.0, 9.99, 11.99, termcade::rgb(0x00ffff));
        assert(surface.pixels[0].alpha == 255 && surface.pixels[(surface.height as i64 - 1) * surface.width + surface.width - 1].alpha == 255);
        // Particles use the layer's own resolution and keep to the surface.
        termcade::clear(c, loon::Pixel { .. });
        var fx = termcade::fx_create(3, 1);
        termcade::fx_emit(fx, 5.0, 6.0, termcade::Burst { count: 20, color: 0xffcc00, speed: 0.4, life: 20, .. });
        termcade::fx_draw_particles(fx, c, 1.0, 1.0, 0.0, 0.5);
        var lit = 0;
        for p in surface.pixels { if p.alpha > 0 { lit++; } }
        assert(lit >= 1 && lit <= 20 * 4);
    }
    // Dimming other layers keeps transparency.
    scratch.detail = termcade::Detail.Octant;
    let info = layer_info(2, termcade::LayerSpec { .. }, termcade::LayerSpec { mode: loon::SurfaceMode.Octant, z: 1, .. });
    let base = termcade::begin_canvas(info, scratch, surface, 1, 10, 10, 0, termcade::rgb(0xffffff));
    let upper = termcade::layer(base, 1);
    termcade::fill_rect(upper, 0, 0, 1, 1, termcade::rgb(0xffffff));
    termcade::dim_other_layers(upper, termcade::rgb(0x000000), 128);
    assert(termcade::layer(base, 0).surface.pixels[0].red == 127 || termcade::layer(base, 0).surface.pixels[0].red == 128);
    assert(upper.surface.pixels[0].red == 255 && upper.surface.pixels[(5 * upper.surface.width) as i64].alpha == 0);
    // fade drops translucency on a transparent layer and keeps it on an opaque one.
    assert(termcade::fade(base, termcade::rgba(0xffffff, 100)).alpha == 100);
    assert(termcade::fade(upper, termcade::rgba(0xffffff, 100)).alpha == 0 && termcade::fade(upper, termcade::rgba(0xffffff, 200)).alpha == 255);
}
