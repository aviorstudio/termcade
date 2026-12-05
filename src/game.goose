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

// Pixel layers. A game may declare up to MAX_LAYERS pixel layers in `GameInfo.layers`. Each has a
// terminal character mode (how finely the layer's pixels are drawn), a cell rectangle inside the
// game area and a z-order; the arcade gives the game one surface per layer sized to that layer's
// mode and composites them bottom-up into the frame. See `termcade::layer` in canvas.goose.
//   x, y: cell offset inside the game area. Negative counts back from the far edge.
//   w, h: cells. 0 or negative means "to the far edge, minus the magnitude" (0 is the whole rest).
//   z:    higher draws later (on top). Equal z keeps declaration order.
// The lowest layer is cleared to the arcade background (opaque) unless it is Braille; every other
// layer starts fully transparent.
const MAX_LAYERS = 4;

struct LayerSpec {
    mode: loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    x:    i32               = 0,
    y:    i32               = 0,
    w:    i32               = 0,
    h:    i32               = 0,
    z:    i32               = 0,
}

// The player's "Pixel detail" setting. Exact draws HalfBlock everywhere (one exact colour per
// pixel). The others allow layers to ask for modes up to that fineness. Auto picks Sextant on
// terminals known to draw it cleanly and Quadrant otherwise; it never picks Octant.
enum Detail { Auto, Exact, Quadrant, Sextant, Octant }

fn detail_name(detail: Detail) -> const u8[:] {
    return match detail {
        Auto => "Auto",
        Exact => "Exact",
        Quadrant => "Quadrant",
        Sextant => "Sextant",
        Octant => "Octant",
    };
}

fn detail_from_name(text: const u8[:], detail: Detail&) -> bool {
    for candidate in [Detail.Auto, Detail.Exact, Detail.Quadrant, Detail.Sextant, Detail.Octant] {
        if detail_name(candidate) == text { detail = candidate; return true; }
    }
    return false;
}

// Next or previous setting, wrapping.
fn detail_step(detail: Detail, delta: i32) -> Detail {
    let all = [Detail.Auto, Detail.Exact, Detail.Quadrant, Detail.Sextant, Detail.Octant];
    var at = 0;
    for candidate, index in all { if candidate == detail { at = index as i32; } }
    return all[(at + all.len as i32 + delta) % all.len as i32];
}

fn text_has(text: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || text.len < needle.len { return false; }
    for start in text.len - needle.len + 1 {
        if text[start..start + needle.len] == needle { return true; }
    }
    return false;
}

fn lowercase(text: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    for byte in text { out.push(if byte >= 'A' && byte <= 'Z' { byte + 32 } else { byte }); }
    return out;
}

// Decimal value of `text`, or 0 when it is not a number.
fn decimal(text: const u8[:]) -> i64 {
    if text.len == 0 || text.len > 12 { return 0; }
    var value: i64 = 0;
    for byte in text {
        if byte < '0' || byte > '9' { return 0; }
        value = value * 10 + (byte - '0');
    }
    return value;
}

// What Auto resolves to for a terminal, from its environment. Known modern terminals (Windows
// Terminal, kitty, WezTerm, Ghostty, foot, iTerm2, VTE 0.76 and newer) draw Sextant cleanly. Everything
// else, including multiplexers and unknown terminals, gets Quadrant. Auto never returns Octant.
fn auto_detail_for(term_program: const u8[:], term: const u8[:], windows_session: const u8[:],
    vte_version: const u8[:], kitty_window: const u8[:]) -> Detail {
    if windows_session.len > 0 || kitty_window.len > 0 { return Detail.Sextant; }
    let program = lowercase(term_program);
    for name in ["wezterm", "ghostty", "iterm.app", "kitty", "foot", "windowsterminal"] {
        if program[..] == name { return Detail.Sextant; }
    }
    let kind = lowercase(term);
    for name in ["xterm-kitty", "xterm-ghostty", "wezterm", "foot"] {
        if text_has(kind, name) { return Detail.Sextant; }
    }
    if decimal(vte_version) >= 7600 { return Detail.Sextant; }
    return Detail.Quadrant;
}

fn detect_auto_detail() -> Detail {
    var program:         u8[>..] = [];
    var term:            u8[>..] = [];
    var windows_session: u8[>..] = [];
    var vte:             u8[>..] = [];
    var kitty:           u8[>..] = [];
    env("TERM_PROGRAM", program);
    env("TERM", term);
    env("WT_SESSION", windows_session);
    env("VTE_VERSION", vte);
    env("KITTY_WINDOW_ID", kitty);
    return auto_detail_for(program, term, windows_session, vte, kitty);
}

// The fineness the setting allows: never Auto (it is replaced by what was detected).
fn resolve_detail(detail: Detail, auto: Detail) -> Detail {
    if detail != Detail.Auto { return detail; }
    return if auto == Detail.Auto || auto == Detail.Octant { Detail.Quadrant } else { auto };
}

// Pixels per cell that the setting allows, as a fineness rank: HalfBlock 1, Quadrant 2, Sextant 3, Octant 4.
fn detail_rank(detail: Detail) -> i32 {
    return match detail { Auto => 2, Exact => 1, Quadrant => 2, Sextant => 3, Octant => 4 };
}

fn mode_rank(mode: loon::SurfaceMode) -> i32 {
    return match mode {
        FullBlock => 0,
        HalfBlock => 1,
        Quadrant => 2,
        Sextant => 3,
        Octant => 4,
        Braille => 4,
    };
}

fn rank_mode(rank: i32) -> loon::SurfaceMode {
    return if rank >= 4 { loon::SurfaceMode.Octant } else if rank == 3 { loon::SurfaceMode.Sextant }
        else if rank == 2 { loon::SurfaceMode.Quadrant } else { loon::SurfaceMode.HalfBlock };
}

// The mode a layer that asked for `requested` really gets under a setting: a finer request steps
// down (Octant, Sextant, Quadrant, HalfBlock). Braille stays Braille unless the setting is Exact,
// where it becomes HalfBlock. FullBlock is a deliberate coarse request and is kept as is.
// `detail` must already be resolved (see `resolve_detail`).
fn effective_mode(requested: loon::SurfaceMode, detail: Detail) -> loon::SurfaceMode {
    if requested == loon::SurfaceMode.FullBlock { return requested; }
    if requested == loon::SurfaceMode.Braille {
        return if detail == Detail.Exact { loon::SurfaceMode.HalfBlock } else { requested };
    }
    return rank_mode(min(mode_rank(requested), detail_rank(detail)));
}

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
    // Optional pixel layers; none means one HalfBlock layer over the whole game area.
    layers:      LayerSpec[MAX_LAYERS] = [LayerSpec { .. }; MAX_LAYERS],
    layer_count: i32                   = 0,
    // Whether P also pauses and resumes (Esc always pauses). Off for games that read typed letters.
    pause_key: bool = false,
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
