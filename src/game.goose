namespace termcade;

import loon;
import os;
import std;

enum Timing { Turn, Fixed }

// `score` ranks runs, `complete` ends the run (the arcade records the score once) and
// `category` selects which stored best applies (for example one per game mode, 0 to 3).
struct Result {
    score:    i64  = 0,
    complete: bool = false,
    category: i32  = 0,
    // False when a finished run should not be recorded (for example a failed timed run).
    ranked: bool = true,
}

// How a game uses a terminal larger than its minimum.
//   Viewport: the surface fills the terminal at one pixel per column and two per row, and the
//     game draws into `Canvas.width` x `Canvas.height`, showing more or finer content.
//   Board:    a fixed `width` x `height` board, integer-zoomed up to `max_zoom` and centred.
enum Fit { Viewport, Board }

// `width` x `height` is the smallest playable size in pixels. The arcade draws HalfBlock, one
// pixel per terminal column and two pixels per row, so a game needs `width` columns and
// `ceil(height / 2) + 2` rows (one status row above and one controls row below); smaller
// terminals show a resize notice and pause. Rendering adapts to the space but the simulation
// never reads it, so replays are independent of the terminal size.
struct GameInfo {
    name:     const u8[:],
    controls: const u8[:],
    width:    i32,
    height:   i32,
    timing:   Timing      = Timing.Fixed,
    id:       const u8[:] = "",
    // Bit n set means category n ranks by `Result.score` as elapsed 1/60 s ticks, lower is better.
    timed:    u32 = 0,
    fit:      Fit = Fit.Viewport,
    max_zoom: i32 = 1,
}

fn valid(info: GameInfo) -> bool {
    if info.id.len > 48 { return false; }
    for byte in info.id {
        if (byte < 'a' || byte > 'z') && (byte < '0' || byte > '9') && byte != '-' { return false; }
    }
    return info.name.len > 0 && info.name.len <= 80 && info.controls.len <= 160
        && info.width > 0 && info.width <= 400 && info.height > 0 && info.height <= 300;
}

// Elapsed ticks as m:ss.cc.
fn clock_text(ticks: i64) -> u8[>..] {
    let seconds = ticks / 60;
    let hundredths = (ticks % 60) * 100 / 60;
    return str(seconds / 60, ":", if seconds % 60 < 10 { "0" } else { "" }, seconds % 60, ".", if hundredths < 10 { "0" } else { "" }, hundredths);
}

fn is_timed(info: GameInfo, category: i32) -> bool { return category >= 0 && category < 32 && (info.timed & (1 << category)) != 0; }

// Terminal cells a game needs at 1x.
fn cells_needed(info: GameInfo) -> loon::TerminalSize {
    return loon::TerminalSize { info.width, (info.height + 1) / 2 + 2 };
}

fn fits(info: GameInfo, size: loon::TerminalSize) -> bool {
    let need = cells_needed(info);
    return size.width >= need.width && size.height >= need.height;
}

// Largest integer scale whose pixels fit `columns` x `rows` cells, or 0 when even 1x does not.
fn pick_scale(width: i32, height: i32, columns: i32, rows: i32, limit: i32 = 8) -> i32 {
    var scale: i32 = 0;
    while scale < limit && width * (scale + 1) <= columns && (height * (scale + 1) + 1) / 2 <= rows { scale++; }
    return scale;
}

fn seed_value(text: const u8[:], seed: u64&) -> bool {
    const MAX_SEED: u64 = 18446744073709551615;
    if text.len == 0 { return false; }
    seed = 0;
    for byte in text {
        if byte < '0' || byte > '9' { return false; }
        let digit = (byte - '0') as u64;
        if seed > (MAX_SEED - digit) / 10 { return false; }
        seed = seed * 10 + digit;
    }
    return true;
}

// Deterministic random numbers for game rules (SplitMix64). Never use the wall clock.
struct Rng { state: u64 }

fn rng(seed: u64) -> Rng { return Rng { seed * 2654435761 + 12345 }; }

fn next_u32(rng: Rng&) -> u32 {
    rng.state += 0x9E3779B97F4A7C15;
    var z = rng.state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return ((z ^ (z >> 31)) >> 32) as u32;
}

// Uniform integer in 0..n.
fn below(rng: Rng&, n: i32) -> i32 { return (next_u32(rng) % (n as u32)) as i32; }
