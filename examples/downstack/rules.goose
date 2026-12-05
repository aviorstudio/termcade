namespace downstack;

import termcade;
import std;

// Downstack rules: a 10x20 well (plus two hidden spawn rows), seven four-cell pieces dealt
// from a shuffled bag, hold, lock delay with a capped number of resets, and held-key
// auto-shift. Everything here is integer math driven by `termcade::Input`, so a seed plus an
// input stream always plays out the same.

const COLS = 10;
const ROWS = 22;
const VISIBLE = 20;
const HIDDEN = 2;
const CELLS = 220;
const LOCK_DELAY = 30;
const MAX_RESETS = 15;
const DAS = 10;
const ARR = 2;
const SOFT_MIN = 128;
const COUNTDOWN = 120;
const CLEAR_TICKS = 28;
const SPRINT_LINES = 40;
const QUEUE_SIZE = 21;
const FLASH_TICKS = 12;

// Piece indices: 0 I, 1 J, 2 L, 3 O, 4 S, 5 T, 6 Z.
let base_x:   i32[4][7] = [[0, 1, 2, 3], [0, 0, 1, 2], [2, 0, 1, 2], [1, 2, 1, 2], [1, 2, 0, 1], [1, 0, 1, 2], [0, 1, 1, 2]];
let base_y:   i32[4][7] = [[1, 1, 1, 1], [0, 1, 1, 1], [0, 1, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1], [0, 1, 1, 1], [0, 0, 1, 1]];
let box_size: i32[7]    = [4, 3, 3, 4, 3, 3, 3];

// Wall and floor kicks as five (dx, dy) tests per rotation, screen coordinates (y grows down).
// Row = from_state * 2 + (0 clockwise, 1 counterclockwise).
let kicks_common: i32[10][8] = [
    [0, 0, -1, 0, -1, -1, 0, 2, -1, 2], [0, 0, 1, 0, 1, -1, 0, 2, 1, 2],
    [0, 0, 1, 0, 1, 1, 0, -2, 1, -2], [0, 0, 1, 0, 1, 1, 0, -2, 1, -2],
    [0, 0, 1, 0, 1, -1, 0, 2, 1, 2], [0, 0, -1, 0, -1, -1, 0, 2, -1, 2],
    [0, 0, -1, 0, -1, 1, 0, -2, -1, -2], [0, 0, -1, 0, -1, 1, 0, -2, -1, -2],
];
let kicks_long: i32[10][8] = [
    [0, 0, -2, 0, 1, 0, -2, 1, 1, -2], [0, 0, -1, 0, 2, 0, -1, -2, 2, 1],
    [0, 0, -1, 0, 2, 0, -1, -2, 2, 1], [0, 0, 2, 0, -1, 0, 2, -1, -1, 2],
    [0, 0, 2, 0, -1, 0, 2, -1, -1, 2], [0, 0, 1, 0, -2, 0, 1, 2, -2, -1],
    [0, 0, 1, 0, -2, 0, 1, 2, -2, -1], [0, 0, -2, 0, 1, 0, -2, 1, 1, -2],
];

// Gravity in 1/256 rows per tick for levels 1 to 20 (level 20 is instant).
let gravity:      i32[20] = [4, 5, 7, 8, 11, 14, 19, 26, 36, 53, 78, 119, 185, 295, 492, 850, 1400, 2300, 3800, 5120];
let clear_points: i32[5]  = [0, 100, 300, 500, 800];

enum Mode { Marathon, Sprint }
enum Phase { Menu, Countdown, Falling, Clearing, Over, Won }

fn mode_index(mode: Mode) -> i32 { return match mode { Marathon => 0, Sprint => 1 }; }

// What happened during the last step, for the presentation layer.
struct Events {
    locked:        bool = false,
    cleared:       i32  = 0,
    clear_mask:    u32  = 0,
    hard_drop:     bool = false,
    drop_from:     i32  = 0,
    drop_distance: i32  = 0,
    level_up:      bool = false,
    combo:         i32  = 0,
    back_to_back:  bool = false,
    perfect:       bool = false,
    rotated:       bool = false,
    moved:         bool = false,
    held:          bool = false,
    started:       bool = false,
    ended:         bool = false,
    spawned:       bool = false,
    piece:         i32  = 0,
    rotation:      i32  = 0,
    x:             i32  = 0,
    y:             i32  = 0,
}

struct Core {
    board:       u8[220] = [0; 220],
    flash:       u8[220] = [0; 220],
    phase:       Phase   = Phase.Menu,
    mode:        Mode    = Mode.Marathon,
    choice:      i32     = 0,
    rng:         termcade::Rng,
    queue:       i32[21] = [0; 21],
    queue_len:   i32     = 0,
    piece:       i32     = 0,
    rotation:    i32     = 0,
    x:           i32     = 3,
    y:           i32     = 0,
    hold:        i32     = -1,
    can_hold:    bool    = true,
    acc:         i32     = 0,
    lock_timer:  i32     = 0,
    resets:      i32     = 0,
    lowest:      i32     = 0,
    das_dir:     i32     = 0,
    das_timer:   i32     = 0,
    score:       i64     = 0,
    lines:       i32     = 0,
    level:       i32     = 1,
    combo:       i32     = -1,
    b2b:         bool    = false,
    ticks:       i32     = 0,
    countdown:   i32     = 0,
    clear_timer: i32     = 0,
    clear_mask:  u32     = 0,
    pieces:      i32     = 0,
    quads:       i32     = 0,
    best_combo:  i32     = 0,
    events:      Events  = Events { .. },
}

fn core_new(seed: u64) -> Core {
    var core = Core { rng: termcade::rng(seed), .. };
    refill(core);
    return core;
}

fn refill(core: Core&) {
    while core.queue_len <= QUEUE_SIZE - 7 {
        var bag = [0, 1, 2, 3, 4, 5, 6];
        for i in 6 {
            let j = termcade::below(core.rng, 7 - i as i32);
            let swap = bag[i];
            bag[i] = bag[i + j];
            bag[i + j] = swap;
        }
        for piece in bag { core.queue[core.queue_len] = piece as i32; core.queue_len++; }
    }
}

fn pop_piece(core: Core&) -> i32 {
    let piece = core.queue[0];
    for i in QUEUE_SIZE - 1 { core.queue[i] = core.queue[i + 1]; }
    core.queue_len--;
    refill(core);
    return piece;
}

// Offset of a piece's cell `index` inside its bounding box for a rotation state.
fn cell_at(piece: i32, rotation: i32, index: i32) -> i32, i32 {
    var x = base_x[piece][index];
    var y = base_y[piece][index];
    if piece == 3 { return x, y; }
    let n = box_size[piece];
    for _ in rotation {
        let turned = n - 1 - y;
        y = x;
        x = turned;
    }
    return x, y;
}

fn board_at(core: const Core&, x: i32, y: i32) -> i32 { return core.board[(y * COLS + x) as i64]; }

fn fits(core: const Core&, piece: i32, rotation: i32, x: i32, y: i32) -> bool {
    for i: i32 in 4 {
        let cx, cy = cell_at(piece, rotation, i);
        let bx = x + cx;
        let by = y + cy;
        if bx < 0 || bx >= COLS || by < 0 || by >= ROWS { return false; }
        if board_at(core, bx, by) != 0 { return false; }
    }
    return true;
}

fn grounded(core: const Core&) -> bool { return !fits(core, core.piece, core.rotation, core.x, core.y + 1); }

fn drop_distance(core: const Core&) -> i32 {
    var d: i32 = 0;
    while fits(core, core.piece, core.rotation, core.x, core.y + d + 1) { d++; }
    return d;
}

fn gravity_for(level: i32) -> i32 { return gravity[clamp(level, 1, 20) - 1]; }

// Take the next queued piece (or a held one) and place it at the top. False means blocked out.
fn spawn(core: Core&, piece: i32) -> bool {
    core.piece = piece;
    core.rotation = 0;
    core.x = 3;
    core.y = 0;
    core.acc = 0;
    core.lock_timer = 0;
    core.resets = 0;
    core.events.spawned = true;
    if !fits(core, piece, 0, core.x, core.y) { return false; }
    // Pieces enter one row down when there is room.
    if fits(core, piece, 0, core.x, core.y + 1) { core.y = 1; }
    core.lowest = core.y;
    return true;
}

fn spawn_next(core: Core&) {
    if !spawn(core, pop_piece(core)) { end_game(core, false); }
}

fn end_game(core: Core&, won: bool) {
    core.phase = if won { Phase.Won } else { Phase.Over };
    core.events.ended = true;
}

fn core_start(core: Core&, mode: Mode) {
    core.board = [0; 220];
    core.flash = [0; 220];
    core.mode = mode;
    core.choice = mode_index(mode);
    core.phase = Phase.Countdown;
    core.countdown = COUNTDOWN;
    core.hold = -1;
    core.can_hold = true;
    core.das_dir = 0;
    core.das_timer = 0;
    core.score = 0;
    core.lines = 0;
    core.level = 1;
    core.combo = -1;
    core.b2b = false;
    core.ticks = 0;
    core.clear_mask = 0;
    core.pieces = 0;
    core.quads = 0;
    core.best_combo = 0;
    refill(core);
}

fn shifted(core: Core&) {
    // A successful move or rotation on the ground buys more time, up to a cap.
    if grounded(core) && core.resets < MAX_RESETS {
        core.lock_timer = 0;
        core.resets++;
    }
}

fn try_move(core: Core&, dx: i32) -> bool {
    if !fits(core, core.piece, core.rotation, core.x + dx, core.y) { return false; }
    core.x += dx;
    core.events.moved = true;
    shifted(core);
    return true;
}

fn try_rotate(core: Core&, clockwise: bool) -> bool {
    if core.piece == 3 { return false; }
    let next = (core.rotation + (if clockwise { 1 } else { 3 })) % 4;
    let row = core.rotation * 2 + (if clockwise { 0 } else { 1 });
    for test: i32 in 5 {
        let dx = if core.piece == 0 { kicks_long[row][test * 2] } else { kicks_common[row][test * 2] };
        let dy = if core.piece == 0 { kicks_long[row][test * 2 + 1] } else { kicks_common[row][test * 2 + 1] };
        if fits(core, core.piece, next, core.x + dx, core.y + dy) {
            core.rotation = next;
            core.x += dx;
            core.y += dy;
            core.events.rotated = true;
            shifted(core);
            return true;
        }
    }
    return false;
}

fn use_hold(core: Core&) {
    if !core.can_hold { return; }
    let swap = core.hold;
    core.hold = core.piece;
    core.can_hold = false;
    core.events.held = true;
    if swap < 0 { spawn_next(core); } else if !spawn(core, swap) { end_game(core, false); }
}

// Left and right with delayed auto-shift while held. The most recently pressed direction wins
// and releasing it hands the shift to the other key already charged.
fn horizontal(core: Core&, input: termcade::Input) {
    // Terminals that never report key releases only tell us about presses and OS auto-repeats.
    // There the piece shifts once per event, like a text cursor: taps stay crisp and a hold
    // follows the system repeat rate without our own timing fighting it.
    if input.inferred {
        core.das_dir = 0;
        core.das_timer = 0;
        for _ in termcade::steps(input, termcade::Button.Left) { try_move(core, -1); }
        for _ in termcade::steps(input, termcade::Button.Right) { try_move(core, 1); }
        return;
    }
    let left = termcade::down(input, termcade::Button.Left);
    let right = termcade::down(input, termcade::Button.Right);
    if left && termcade::pressed(input, termcade::Button.Left) {
        core.das_dir = -1;
        core.das_timer = 0;
        try_move(core, -1);
        return;
    }
    if right && termcade::pressed(input, termcade::Button.Right) {
        core.das_dir = 1;
        core.das_timer = 0;
        try_move(core, 1);
        return;
    }
    if (core.das_dir < 0 && !left) || (core.das_dir > 0 && !right) {
        core.das_dir = if left { -1 } else if right { 1 } else { 0 };
        core.das_timer = DAS - 1;
    }
    if core.das_dir == 0 { core.das_timer = 0; return; }
    core.das_timer++;
    if core.das_timer >= DAS && (core.das_timer - DAS) % ARR == 0 { try_move(core, core.das_dir); }
}

fn lock(core: Core&) {
    var above = true;
    for i: i32 in 4 {
        let cx, cy = cell_at(core.piece, core.rotation, i);
        let index = ((core.y + cy) * COLS + core.x + cx) as i64;
        core.board[index] = (core.piece + 1) as u8;
        core.flash[index] = FLASH_TICKS;
        if core.y + cy >= HIDDEN { above = false; }
    }
    core.events.locked = true;
    core.events.piece = core.piece;
    core.events.rotation = core.rotation;
    core.events.x = core.x;
    core.events.y = core.y;
    core.pieces++;
    core.can_hold = true;
    var mask:   u32 = 0;
    var filled: i32 = 0;
    var count:  i32 = 0;
    for row: i32 in ROWS {
        var full = true;
        for col: i32 in COLS {
            if board_at(core, col, row) == 0 { full = false; } else { filled++; }
        }
        if full { mask |= 1 << row; count++; }
    }
    if count == 0 {
        core.combo = -1;
        if above { end_game(core, false); return; }
        spawn_next(core);
        return;
    }
    score_clear(core, count, filled == count * COLS);
    core.clear_mask = mask;
    core.clear_timer = CLEAR_TICKS;
    core.phase = Phase.Clearing;
    core.events.cleared = count;
    core.events.clear_mask = mask;
}

fn score_clear(core: Core&, count: i32, perfect: bool) {
    let level = core.level;
    var points = clear_points[count] * level;
    let difficult = count == 4;
    if difficult && core.b2b { points = points * 3 / 2; core.events.back_to_back = true; }
    core.b2b = difficult;
    core.combo++;
    if core.combo > 0 { points += 50 * core.combo * level; }
    core.events.combo = core.combo;
    core.best_combo = max(core.best_combo, core.combo);
    if perfect { let bonus: i32[5] = [0, 800, 1200, 1800, 2000]; points += bonus[count] * level; core.events.perfect = true; }
    if difficult { core.quads++; }
    core.score += points;
    core.lines += count;
    let next_level = min(30, core.lines / 10 + 1);
    if next_level > core.level { core.level = next_level; core.events.level_up = true; }
}

fn collapse(core: Core&) {
    var write = ROWS - 1;
    for row: i32 in 0..ROWS {
        let source = ROWS - 1 - row;
        if (core.clear_mask & (1 << source)) != 0 { continue; }
        if write != source {
            for col: i32 in COLS {
                core.board[(write * COLS + col) as i64] = core.board[(source * COLS + col) as i64];
                core.flash[(write * COLS + col) as i64] = core.flash[(source * COLS + col) as i64];
            }
        }
        write--;
    }
    while write >= 0 {
        for col: i32 in COLS { core.board[(write * COLS + col) as i64] = 0; core.flash[(write * COLS + col) as i64] = 0; }
        write--;
    }
    core.clear_mask = 0;
}

fn play_tick(core: Core&, input: termcade::Input) {
    core.ticks++;
    // Hold is C or Enter. Loon has no key code for a bare Shift, so Shift cannot be a hold key.
    if termcade::typed(input, 'c') || termcade::pressed(input, termcade::Button.Start) {
        use_hold(core);
        if core.phase != Phase.Falling { return; }
    }
    // Space and Z are both button A. A Z press also types a z, which turns it into
    // a counterclockwise rotation instead of a hard drop.
    let z = termcade::pressed(input, termcade::Button.A) && termcade::typed(input, 'z');
    if termcade::pressed(input, termcade::Button.Up) { try_rotate(core, true); }
    if termcade::pressed(input, termcade::Button.B) || z { try_rotate(core, false); }
    horizontal(core, input);
    if termcade::pressed(input, termcade::Button.A) && !z {
        let distance = drop_distance(core);
        core.events.hard_drop = true;
        core.events.drop_from = core.y;
        core.events.drop_distance = distance;
        core.y += distance;
        core.score += 2 * distance;
        lock(core);
        return;
    }
    if input.inferred {
        // One row per Down press or repeat.
        for _ in termcade::steps(input, termcade::Button.Down) {
            if !fits(core, core.piece, core.rotation, core.x, core.y + 1) { break; }
            core.y++;
            core.score += 1;
            if core.y > core.lowest { core.lowest = core.y; core.resets = 0; }
        }
    }
    let soft = !input.inferred && termcade::down(input, termcade::Button.Down);
    core.acc += if soft { max(gravity_for(core.level) * 20, SOFT_MIN) } else { gravity_for(core.level) };
    while core.acc >= 256 {
        if !fits(core, core.piece, core.rotation, core.x, core.y + 1) { core.acc = 255; break; }
        core.y++;
        core.acc -= 256;
        if soft { core.score += 1; }
        if core.y > core.lowest { core.lowest = core.y; core.resets = 0; }
    }
    if grounded(core) {
        core.lock_timer++;
        if core.lock_timer >= LOCK_DELAY { lock(core); }
    } else { core.lock_timer = 0; }
}

fn menu_tick(core: Core&, input: termcade::Input) {
    if termcade::pressed(input, termcade::Button.Up) || termcade::pressed(input, termcade::Button.Left) {
        core.choice = (core.choice + 1) % 2;
    }
    if termcade::pressed(input, termcade::Button.Down) || termcade::pressed(input, termcade::Button.Right) {
        core.choice = (core.choice + 1) % 2;
    }
    if termcade::pressed(input, termcade::Button.Start) || termcade::pressed(input, termcade::Button.A) {
        core_start(core, if core.choice == 0 { Mode.Marathon } else { Mode.Sprint });
        core.events.started = true;
    }
}

fn core_step(core: Core&, input: termcade::Input) {
    core.events = Events { .. };
    for i in CELLS { if core.flash[i] > 0 { core.flash[i]--; } }
    match core.phase {
        Menu => { menu_tick(core, input); },
        Countdown => {
            core.countdown--;
            if core.countdown <= 0 { core.phase = Phase.Falling; spawn_next(core); }
        },
        Falling => { play_tick(core, input); },
        Clearing => {
            core.ticks++;
            core.clear_timer--;
            if core.clear_timer <= 0 {
                collapse(core);
                if core.mode == Mode.Sprint && core.lines >= SPRINT_LINES { end_game(core, true); return; }
                core.phase = Phase.Falling;
                spawn_next(core);
            }
        },
        Over, Won => {
            if termcade::pressed(input, termcade::Button.Start) || termcade::pressed(input, termcade::Button.A) {
                core_start(core, core.mode);
                core.events.started = true;
            } else if termcade::pressed(input, termcade::Button.B) {
                core.phase = Phase.Menu;
            }
        },
    }
}
