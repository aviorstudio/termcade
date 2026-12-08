namespace termcade;

import loon;
import loon.terminal;
import os;
import std;

// Logical buttons. Arrows and WASD map to the directions, Space and Z to A, X to B,
// Enter to Start and Escape to Pause (the arcade handles Escape itself).
enum Button { Left, Right, Up, Down, A, B, Start, Pause }

// One simulation tick of input. `held` is what is down this tick, `pressed` and `released`
// are the changes since the previous tick, and `typed` holds the text characters typed this
// tick as Unicode scalars (letters arrive both as text and, for the mapped keys, as buttons).
// Tab arrives as 9 and Backspace as 8.
// In Turn timing every press is its own Input and `held == pressed`.
const MAX_TYPED = 8;

struct Input {
    held:        u32    = 0,
    pressed:     u32    = 0,
    released:    u32    = 0,
    typed:       i64[8] = [0; 8],
    typed_count: i32    = 0,
    // Press and auto-repeat events per button this tick (every terminal sends the press, and the
    // operating system's repeats are events too, so this counts the same thing everywhere).
    steps: u8[8] = [0; 8],
    // Without key releases `held` is a latch guessed from repeat timing, so a tap looks held for a
    // moment. `unconfirmed` marks held buttons that are only that latch: not yet proven held by a real
    // release stream or by the operating system repeating the key. `charged` marks buttons whose hold
    // was proven this tick. Both are 0 when the terminal reports releases and in replays. Games never
    // branch on them; they use `holding` and `repeat`, which behave the same either way.
    unconfirmed: u32 = 0,
    charged:     u32 = 0,
    // True when the terminal never reports key releases. Informational only, for a hint such as a
    // controls card; no game behavior may depend on it.
    inferred: bool = false,
    // The pointer, for games that want a mouse (always optional: a terminal without mouse
    // reporting simply never sets `pointer_seen`). `pointer_x` and `pointer_y` are logical canvas
    // pixels, the same coordinates `draw` uses at any layer mode and zoom: the pixel at the
    // middle of the terminal cell under the pointer (a cell is one pixel wide and two tall at
    // 1x), -1 before the first report. `pointer_inside` is false over the status rows or the
    // margin around a Board game. `pointer_held`, `pointer_pressed` and `pointer_released` are
    // PointerButton bits like `held`; the edges are those seen since the previous tick, so a
    // click shorter than a tick still registers once. `wheel` is the net scroll this tick (up is
    // positive). Replays never carry the pointer. Turn timing games do not receive it.
    pointer_x:        i32  = -1,
    pointer_y:        i32  = -1,
    pointer_inside:   bool = false,
    pointer_seen:     bool = false,
    pointer_held:     u32  = 0,
    pointer_pressed:  u32  = 0,
    pointer_released: u32  = 0,
    wheel:            i32  = 0,
    // The drawing area in logical pixels (`Canvas.width` and `height`), so a game can lay out
    // clickable controls the same way `draw` does. Zero before the first tick.
    view_w: i32 = 0,
    view_h: i32 = 0,
    // Raw keys for games that need to tell keys apart (two players on one keyboard, or letters
    // that the logical buttons fold together). One bit per key, see `raw_bit`: `raw` is what is
    // held this tick, `raw_pressed` the keys newly down since the previous tick and `raw_events`
    // the keys that got a press or auto-repeat event this tick (the only signal on a terminal
    // without key releases, where `raw` is the tracker's guess). Replays carry no raw keys.
    raw:         u64 = 0,
    raw_pressed: u64 = 0,
    raw_events:  u64 = 0,
}

enum PointerButton { Left, Middle, Right }

fn pointer_bit(button: PointerButton) -> u32 {
    return match button { Left => 1, Middle => 2, Right => 4 };
}

fn pointer_down(input: const Input&, button: PointerButton) -> bool { return (input.pointer_held & pointer_bit(button)) != 0; }
fn pointer_pressed(input: const Input&, button: PointerButton) -> bool { return (input.pointer_pressed & pointer_bit(button)) != 0; }
fn pointer_released(input: const Input&, button: PointerButton) -> bool { return (input.pointer_released & pointer_bit(button)) != 0; }

// Where the pointer is in the game's drawing area, given its terminal cell. `x0` and `y0` are
// the cell of the area's top-left pixel and `scale` its zoom. Returns the logical pixel at the
// middle of the cell (so a tile test lands on the cell's own tile) and whether it is inside
// the `width` x `height` pixel area.
fn pointer_pixel(cell_x: i32, cell_y: i32, x0: i32, y0: i32, scale: i32, width: i32, height: i32) -> i32, i32, bool {
    let device_x = cell_x - x0;
    let device_y = (cell_y - y0) * 2 + 1;
    let px = if device_x < 0 { -1 - (-device_x - 1) / scale } else { device_x / scale };
    let py = if device_y < 0 { -1 - (-device_y - 1) / scale } else { device_y / scale };
    return px, py, device_x >= 0 && device_y >= 0 && px < width && py < height;
}

fn pointer_button_of(button: loon_terminal::MouseButton) -> u32 {
    return match button { Left => 1, Middle => 2, Right => 4, _ => 0 };
}

fn bit(button: Button) -> u32 {
    return match button {
        Left => 1,
        Right => 2,
        Up => 4,
        Down => 8,
        A => 16,
        B => 32,
        Start => 64,
        Pause => 128,
    };
}

fn slot(button: Button) -> i32 {
    return match button { Left => 0, Right => 1, Up => 2, Down => 3, A => 4, B => 5, Start => 6, Pause => 7 };
}

// Press and repeat events for the button during this tick.
fn steps(input: const Input&, button: Button) -> i32 { return input.steps[slot(button)]; }

// The button is down and the hold is real: with key releases that is `down`; without them it waits for
// the operating system to repeat the key, so a tap is never mistaken for a hold.
fn holding(input: const Input&, button: Button) -> bool {
    return (input.held & ~input.unconfirmed & bit(button)) != 0;
}

// True on the tick a hold was first proven. A repeat that is already due should start charged.
fn charged(input: const Input&, button: Button) -> bool { return (input.charged & bit(button)) != 0; }

// Auto-repeat for one button, the same on every terminal. The first press steps at once. A confirmed
// hold then steps again after `delay` ticks and every `rate` ticks after that; a hold the terminal
// proves late (the operating system's own repeat delay) starts charged, so the first repeat is due at
// once. Keep one `Repeat` per repeating control and call `repeat` once per tick.
struct Repeat { ticks: i32 = 0 }

fn repeat(state: Repeat&, input: const Input&, button: Button, delay: i32, rate: i32) -> bool {
    if pressed(input, button) { state.ticks = 0; return true; }
    if !down(input, button) { state.ticks = 0; return false; }
    state.ticks++;
    if !holding(input, button) { return false; }
    if charged(input, button) { state.ticks = max(state.ticks, delay); }
    return state.ticks >= delay && (state.ticks - delay) % max(1, rate) == 0;
}

let buttons = [Button.Left, Button.Right, Button.Up, Button.Down, Button.A, Button.B, Button.Start, Button.Pause];

fn down(input: const Input&, button: Button) -> bool { return (input.held & bit(button)) != 0; }
fn pressed(input: const Input&, button: Button) -> bool { return (input.pressed & bit(button)) != 0; }
fn released(input: const Input&, button: Button) -> bool { return (input.released & bit(button)) != 0; }

// Raw keys. Bits 0 to 25 are the letters a to z (either case), 26 to 29 the arrows, 30 to 33 the
// punctuation , . / ; and 34 Space, 35 Enter, 36 to 45 the digits 0 to 9.
const RAW_COUNT = 46;
const RAW_LEFT:  u64 = 1 << 26;
const RAW_RIGHT: u64 = 1 << 27;
const RAW_UP:    u64 = 1 << 28;
const RAW_DOWN:  u64 = 1 << 29;
const RAW_SPACE: u64 = 1 << 34;
const RAW_ENTER: u64 = 1 << 35;

// The bit of a typed key (letter, digit, one of `,./;` or Space), or 0.
fn raw_bit(scalar: i64) -> u64 {
    if scalar >= 'a' && scalar <= 'z' { return 1 << (scalar - 'a'); }
    if scalar >= 'A' && scalar <= 'Z' { return 1 << (scalar - 'A'); }
    if scalar >= '0' && scalar <= '9' { return 1 << (36 + scalar - '0'); }
    return match scalar { ',' => 1 << 30, '.' => 1 << 31, '/' => 1 << 32, ';' => 1 << 33, ' ' => RAW_SPACE, _ => 0 };
}

fn raw_key(key: loon_terminal::Key) -> u64 {
    return match key.code {
        Left => RAW_LEFT,
        Right => RAW_RIGHT,
        Up => RAW_UP,
        Down => RAW_DOWN,
        Enter => RAW_ENTER,
        Character => raw_bit(key.scalar),
        _ => 0,
    };
}

fn raw_id(index: i32) -> loon_terminal::KeyId {
    if index < 26 { return loon_terminal::char_id('a' + index); }
    if index < 30 { return loon_terminal::key_id([loon_terminal::KeyCode.Left, loon_terminal::KeyCode.Right,
        loon_terminal::KeyCode.Up, loon_terminal::KeyCode.Down][index - 26]); }
    if index < 34 { return loon_terminal::char_id(",./;"[index - 30]); }
    if index == 34 { return loon_terminal::char_id(' '); }
    if index == 35 { return loon_terminal::key_id(loon_terminal::KeyCode.Enter); }
    return loon_terminal::char_id('0' + index - 36);
}

fn raw_down(input: const Input&, key: u64) -> bool { return (input.raw & key) != 0; }
fn raw_pressed(input: const Input&, key: u64) -> bool { return (input.raw_pressed & key) != 0; }
fn raw_event(input: const Input&, key: u64) -> bool { return (input.raw_events & key) != 0; }

// True when this tick typed the character (case-insensitive for ASCII letters).
fn typed(input: const Input&, scalar: i64) -> bool {
    let want = if scalar >= 'A' && scalar <= 'Z' { scalar - 'A' + 'a' } else { scalar };
    for i in input.typed_count {
        let got = input.typed[i];
        if (if got >= 'A' && got <= 'Z' { got - 'A' + 'a' } else { got }) == want { return true; }
    }
    return false;
}

fn type_char(input: Input&, scalar: i64) {
    if input.typed_count < MAX_TYPED { input.typed[input.typed_count] = scalar; input.typed_count++; }
}

// The text a key press adds to `Input.typed`, or 0: printable characters as themselves, plus
// Tab as 9 and Backspace as 8 so typing games can drop a target or erase.
fn typed_scalar(key: loon_terminal::Key) -> i64 {
    return match key.code {
        Character => if key.scalar >= ' ' { key.scalar } else { 0 },
        Tab => 9,
        Backspace => 8,
        _ => 0,
    };
}

// The buttons a key press maps to, or 0.
fn key_mask(key: loon_terminal::Key) -> u32 {
    return match key.code {
        Left => bit(Button.Left),
        Right => bit(Button.Right),
        Up => bit(Button.Up),
        Down => bit(Button.Down),
        Enter => bit(Button.Start),
        Escape => bit(Button.Pause),
        Character => match key.scalar {
            'a', 'A' => bit(Button.Left),
            'd', 'D' => bit(Button.Right),
            'w', 'W' => bit(Button.Up),
            's', 'S' => bit(Button.Down),
            ' ', 'z', 'Z' => bit(Button.A),
            'x', 'X' => bit(Button.B),
            _ => 0,
        },
        _ => 0,
    };
}

const MAPPED_COUNT = 13;

fn mapped_id(index: i32) -> loon_terminal::KeyId {
    return match index {
        0 => loon_terminal::key_id(loon_terminal::KeyCode.Left),
        1 => loon_terminal::key_id(loon_terminal::KeyCode.Right),
        2 => loon_terminal::key_id(loon_terminal::KeyCode.Up),
        3 => loon_terminal::key_id(loon_terminal::KeyCode.Down),
        4 => loon_terminal::key_id(loon_terminal::KeyCode.Enter),
        5 => loon_terminal::key_id(loon_terminal::KeyCode.Escape),
        6 => loon_terminal::char_id('a'),
        7 => loon_terminal::char_id('d'),
        8 => loon_terminal::char_id('w'),
        9 => loon_terminal::char_id('s'),
        10 => loon_terminal::char_id(' '),
        11 => loon_terminal::char_id('z'),
        _ => loon_terminal::char_id('x'),
    };
}

fn mapped_bit(index: i32) -> u32 {
    return match index {
        0, 6 => bit(Button.Left),
        1, 7 => bit(Button.Right),
        2, 8 => bit(Button.Up),
        3, 9 => bit(Button.Down),
        4 => bit(Button.Start),
        5 => bit(Button.Pause),
        10, 11 => bit(Button.A),
        _ => bit(Button.B),
    };
}

fn tracker_mask(keys: const loon_terminal::KeyTracker&, include_pressed: bool) -> u32 {
    var mask: u32 = 0;
    for i: i32 in MAPPED_COUNT {
        let id = mapped_id(i);
        if loon_terminal::key_down(keys, id) || (include_pressed && loon_terminal::key_pressed(keys, id)) {
            mask |= mapped_bit(i);
        }
    }
    return mask;
}

// The held buttons that are held through a key the terminal reports releases for, so they are exact
// rather than a timing latch. Text keys and the others report releases separately.
fn tracker_exact(keys: const loon_terminal::KeyTracker&) -> u32 {
    var mask: u32 = 0;
    for i: i32 in MAPPED_COUNT {
        let id = mapped_id(i);
        let reports = if id.code == loon_terminal::KeyCode.Character { keys.release_text } else { keys.release_keys };
        if reports && (loon_terminal::key_down(keys, id) || loon_terminal::key_pressed(keys, id)) { mask |= mapped_bit(i); }
    }
    return mask;
}

// The raw keys the tracker holds, plus those pressed since the last frame when `include_pressed`.
fn tracker_raw(keys: const loon_terminal::KeyTracker&, include_pressed: bool) -> u64 {
    var mask: u64 = 0;
    for i: i32 in RAW_COUNT {
        let id = raw_id(i);
        if loon_terminal::key_down(keys, id) || (include_pressed && loon_terminal::key_pressed(keys, id)) { mask |= 1 << i; }
    }
    return mask;
}

// Replay text. Tokens are separated by whitespace and `#` starts a comment. A token is an
// optional repeat count, then the held buttons as letters (L R U D A B S P) or `-` for none,
// then any number of `'c` typed characters delivered on the first of its ticks:
//   30-    thirty idle ticks         4LA    four ticks with Left and A held
//   'c     one tick typing c         2R'x   two ticks of Right, typing x on the first
// In Turn timing each repeat is one turn whose pressed buttons are the token's buttons.
const REPLAY_LETTERS = "LRUDABSP";

struct ReplayRun { count: i64, held: u32, input: Input }

fn parse_run(token: const u8[:], run: ReplayRun&) -> bool {
    var at = 0;
    var count: i64 = 0;
    var digits = 0;
    while at < token.len && token[at] >= '0' && token[at] <= '9' {
        count = count * 10 + (token[at] - '0');
        if count > 1000000 { return false; }
        digits++;
        at++;
    }
    run = ReplayRun { if digits == 0 { 1 } else { count }, 0, Input { .. } };
    if run.count == 0 { return false; }
    var keys = 0;
    while at < token.len && token[at] != '\'' {
        if token[at] == '-' { keys++; at++; continue; }
        var found = false;
        for letter, index in REPLAY_LETTERS {
            if letter == token[at] { run.held |= bit(buttons[index]); found = true; }
        }
        if !found { return false; }
        keys++;
        at++;
    }
    while at < token.len {
        if token[at] != '\'' || at + 1 >= token.len || token[at + 1] <= ' ' || token[at + 1] == '\'' { return false; }
        type_char(run.input, token[at + 1]);
        at += 2;
    }
    return keys > 0 || run.input.typed_count > 0;
}

fn format_run(count: i64, held: u32, typed_text: const u8[:], out: u8[>..]&) {
    if out.len > 0 { out.push(' '); }
    if count > 1 { out.append(str(count)); }
    if held == 0 { if typed_text.len == 0 { out.push('-'); } }
    for letter, index in REPLAY_LETTERS { if (held & bit(buttons[index])) != 0 { out.push(letter); } }
    for byte in typed_text { out.push('\''); out.push(byte); }
}

// Derives edges from the previous tick's held mask. Used live and in replay so both agree.
fn tick_input(held: u32, previous: u32, text: Input) -> Input {
    var input = text;
    input.held = held;
    input.pressed = held & ~previous;
    input.released = previous & ~held;
    return input;
}
