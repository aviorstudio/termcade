namespace downstack;

import termcade;
import std;

// A greedy autoplayer. It tries every rotation and column on a copy of the rules, picks the
// placement with the best stack, and plays it with the same inputs a person would send.
// `termcade::replay` plays its output back, so it builds and checks the replay fixture.

const BIT_NONE: u32 = 0;
const FIXTURE_HEADER = "# Sprint played by examples/downstack/autoplay.goose: menu, countdown, 40 lines.\n";

// Core rules only, for trying candidate placements on a copy.
struct Trial { core: Core, previous: u32 }

fn feed_trial(trial: Trial&, mask: u32) {
    let input = termcade::tick_input(mask, trial.previous, termcade::Input { .. });
    trial.previous = mask;
    core_step(trial.core, input);
}

// The real game, including its presentation freezes.
fn feed(game: Game&, previous: u32&, mask: u32, masks: u32[>..]&) {
    let input = termcade::tick_input(mask, previous, termcade::Input { .. });
    previous = mask;
    step(game, input);
    masks.push(mask);
}

// One planned placement as held-button masks, one per tick. Taps leave a gap so every press is
// a fresh edge and auto-shift never starts.
fn plan(rotations: i32, shift: i32, masks: u32[>..]&) {
    masks.clear();
    if rotations == 3 { masks.push(termcade::bit(termcade::Button.B)); masks.push(BIT_NONE); }
    else { for _ in rotations { masks.push(termcade::bit(termcade::Button.Up)); masks.push(BIT_NONE); } }
    for _ in abs(shift) {
        masks.push(termcade::bit(if shift < 0 { termcade::Button.Left } else { termcade::Button.Right }));
        masks.push(BIT_NONE);
    }
    masks.push(termcade::bit(termcade::Button.A));
    masks.push(BIT_NONE);
}

fn column_height(core: const Core&, col: i32) -> i32 {
    for row: i32 in ROWS { if board_at(core, col, row) != 0 { return ROWS - row; } }
    return 0;
}

// Higher is better: fewer holes, a flat low stack and cleared lines.
fn evaluate(core: const Core&, cleared: i32) -> i64 {
    var total:    i32 = 0;
    var holes:    i32 = 0;
    var bumps:    i32 = 0;
    var previous: i32 = 0;
    for col: i32 in COLS {
        let h = column_height(core, col);
        total += h;
        if col > 0 { bumps += abs(h - previous); }
        previous = h;
        var covered = false;
        for row: i32 in ROWS {
            if board_at(core, col, row) != 0 { covered = true; } else if covered { holes++; }
        }
    }
    return (cleared * 760 - total * 51 - holes * 360 - bumps * 18);
}

fn run_plan(trial: Trial&, masks: const u32[:]) {
    for mask in masks { feed_trial(trial, mask); }
}

// Plays a whole game from the menu on `game`. `masks` receives the held buttons for every tick.
fn autoplay(game: Game&, mode: Mode, limit: i32, masks: u32[>..]&) {
    var previous: u32      = 0;
    var menu:     u32[>..] = [];
    if mode == Mode.Sprint { menu.push(termcade::bit(termcade::Button.Down)); menu.push(BIT_NONE); }
    menu.push(termcade::bit(termcade::Button.Start));
    menu.push(BIT_NONE);
    for mask in menu { feed(game, previous, mask, masks); }
    var spins = 0;
    while spins < limit * 400 && game.core.pieces < limit {
        spins++;
        if game.core.phase == Phase.Clearing || game.core.phase == Phase.Countdown { feed(game, previous, BIT_NONE, masks); continue; }
        if game.core.phase != Phase.Falling { break; }
        var best:         i64      = -1000000000;
        var chosen:       i32      = 0;
        var shift_choice: i32      = 0;
        var candidate:    u32[>..] = [];
        for rotations: i32 in 4 {
            for shift: i32 in -5..6 {
                plan(rotations, shift, candidate);
                var trial = Trial { game.core, previous };
                let before = trial.core.lines;
                run_plan(trial, candidate);
                var score: i64 = -1000000000;
                if trial.core.phase != Phase.Over {
                    let cleared = trial.core.lines - before;
                    var after = trial.core;
                    if trial.core.phase == Phase.Clearing { collapse(after); }
                    score = evaluate(after, cleared);
                }
                if score > best { best = score; chosen = rotations; shift_choice = shift; }
            }
        }
        plan(chosen, shift_choice, candidate);
        for mask in candidate { feed(game, previous, mask, masks); }
    }
}

// Run-length encode per-tick masks in the replay format.
fn encode(masks: const u32[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    for mask in masks {
        if count > 0 && mask == held { count++; continue; }
        if count > 0 { termcade::format_run(count, held, "", out); }
        count = 1;
        held = mask;
    }
    if count > 0 { termcade::format_run(count, held, "", out); }
}
