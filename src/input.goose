namespace termcade;

import loon;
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
    // Press and auto-repeat events per button this tick, and whether the terminal never reports
    // key releases. Without releases `held` is guessed from repeat timing, so games that want
    // crisp taps and hold-to-repeat should step once per event (`steps`) instead of timing a hold.
    steps:    u8[8] = [0; 8],
    inferred: bool  = false,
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

let buttons = [Button.Left, Button.Right, Button.Up, Button.Down, Button.A, Button.B, Button.Start, Button.Pause];

fn down(input: const Input&, button: Button) -> bool { return (input.held & bit(button)) != 0; }
fn pressed(input: const Input&, button: Button) -> bool { return (input.pressed & bit(button)) != 0; }
fn released(input: const Input&, button: Button) -> bool { return (input.released & bit(button)) != 0; }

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

fn tracker_mask(keys: const loon_terminal::KeyTracker&, include_pressed: bool) -> u32 {
    var mask: u32 = 0;
    let ids = [loon_terminal::key_id(loon_terminal::KeyCode.Left), loon_terminal::key_id(loon_terminal::KeyCode.Right),
        loon_terminal::key_id(loon_terminal::KeyCode.Up), loon_terminal::key_id(loon_terminal::KeyCode.Down),
        loon_terminal::key_id(loon_terminal::KeyCode.Enter), loon_terminal::key_id(loon_terminal::KeyCode.Escape),
        loon_terminal::char_id('a'), loon_terminal::char_id('d'), loon_terminal::char_id('w'),
        loon_terminal::char_id('s'), loon_terminal::char_id(' '), loon_terminal::char_id('z'),
        loon_terminal::char_id('x')];
    let bits = [bit(Button.Left), bit(Button.Right), bit(Button.Up), bit(Button.Down), bit(Button.Start), bit(Button.Pause),
        bit(Button.Left), bit(Button.Right), bit(Button.Up), bit(Button.Down), bit(Button.A), bit(Button.A), bit(Button.B)];
    for i in ids.len {
        if loon_terminal::key_down(keys, ids[i]) || (include_pressed && loon_terminal::key_pressed(keys, ids[i])) {
            mask |= bits[i];
        }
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
