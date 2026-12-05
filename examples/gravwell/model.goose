namespace gravwell;

import termcade;
import std;
import math;

// Gravwell: a two-player space duel around gravity wells. The arena is a fixed 160x90 world that
// wraps at every edge; the view maps it onto whatever terminal there is. Positions are in world
// units, velocities in units per second, and the simulation runs at 60 Hz.

const W:   f64 = 160.0;
const H:   f64 = 90.0;
const DT:  f64 = 1.0 / 60.0;
const TPS: i32 = 60;

// Ships.
const SHIP_R:      f64 = 2.3;
const TURN_RATE:   f64 = 3.9;
const THRUST:      f64 = 62.0;
const MAX_SPEED:   f64 = 88.0;
const MAX_AMMO:    i32 = 6;
const AMMO_REGEN:  i32 = 40;
const FIRE_GAP:    i32 = 13;
const RAPID_GAP:   i32 = 6;
const START_MINES: i32 = 3;
const START_JUMPS: i32 = 2;
const JUMP_TICKS:  i32 = 30;
// One jump in this many ends in a malfunction.
const JUMP_RISK: i32 = 6;

// Shots, mines and the well.
const SHOT_SPEED:   f64 = 108.0;
const SHOT_LIFE:    i32 = 100;
const SHOT_R:       f64 = 0.9;
const SHOT_GRACE:   i32 = 14;
const MINE_ARM:     i32 = 50;
const MINE_LIFE:    i32 = 660;
const MINE_TRIGGER: f64 = 7.0;
const MINE_BLAST:   f64 = 12.0;
const MINE_GAP:     i32 = 36;
const MINE_MAX:     i32 = 2;
const WELL_G:       f64 = 20700.0;
const WELL_SOFT:    f64 = 9.0;
const WELL_KILL:    f64 = 4.2;

// Rounds and matches.
const ROUNDS_TO_WIN: i32 = 5;
const COUNT_TICKS:   i32 = 150;
const END_TICKS:     i32 = 120;
// Sudden death: after this long the event horizon swells until it swallows the arena.
const SUDDEN_AT:    i32 = 40 * TPS;
const HORIZON_RATE: f64 = 1.25;

const MAX_SHOTS: i32 = 40;
const MAX_MINES: i32 = 8;
const MAX_PICKS: i32 = 3;
const MAX_BOOMS: i32 = 24;
const ROCKS:     i32 = 9;

// Arenas.
const A_STAR:  i32 = 0;
const A_TWIN:  i32 = 1;
const A_DRIFT: i32 = 2;
const A_RING:  i32 = 3;
const A_VEIL:  i32 = 4;
const ARENAS:  i32 = 5;

let ARENA_NAMES: const u8[:][5] = ["THE WELL", "TWIN WELLS", "WANDERER", "ROCK RING", "THE VEIL"];
let ARENA_BLURB: const u8[:][5] = ["One heavy star. Learn to fall.", "Two wells, one figure-eight.", "The well drifts. Nothing is fixed.",
    "Rocks sweep the orbit. Dodge or die.", "Clouds hide ships. Listen for engines."];

// Power-ups.
const P_SHIELD: i32 = 0;
const P_RAPID:  i32 = 1;
const P_MINES:  i32 = 2;
const P_JUMP:   i32 = 3;
let PICK_NAMES:  const u8[:][4] = ["SHIELD", "RAPID", "MINES", "JUMP"];
let PICK_COLORS: u32[4]         = [0x4dff9a, 0xfff176, 0xffb347, 0xc07bff];

// Modes and difficulty.
const M_VERSUS: i32 = 0;
const M_SOLO:   i32 = 1;
const D_EASY:   i32 = 0;
const D_NORMAL: i32 = 1;
const D_HARD:   i32 = 2;
let LEVEL_NAMES: const u8[:][3] = ["EASY", "NORMAL", "HARD"];

// Score category of each difficulty, so the Library's first two lines are Normal and Hard.
// Sound cues the simulation reports (see `termcade::cue`). `arg` is the player (0 or 1) unless noted, so the host can
// pan P1 left and P2 right.
const CUE_THRUST = 1;
const CUE_SHOT = 2;
const CUE_MINE = 3;
const CUE_JUMP = 4;
// arg: player + 10 * cause (1 shot, 2 mine, 3 well, 5 failed jump, others hazards).
const CUE_DESTROY = 5;
// A shield soaked a hit.
const CUE_SHIELD = 6;
// arg: the mine's owner.
const CUE_MINE_BLAST = 7;
// A shot swallowed by the well, a rock or a mine.
const CUE_SHOT_LOST = 8;
// arg: the winner, 0 or 1; 2 for a draw.
const CUE_ROUND_WIN = 9;
// arg: the champion.
const CUE_MATCH_WIN = 10;
const CUE_ROUND_START = 11;
const CUE_PICKUP = 12;

fn level_category(level: i32) -> i32 { return if level == D_NORMAL { 0 } else if level == D_HARD { 1 } else { 2 }; }

// Colours.
const COLOR_P1: u32 = 0x5ee7ff;
const COLOR_P2: u32 = 0xff9a3d;
let SHIP_COLOR: u32[2] = [COLOR_P1, COLOR_P2];

struct Ship {
    x:       f64  = 0.0,
    y:       f64  = 0.0,
    vx:      f64  = 0.0,
    vy:      f64  = 0.0,
    ang:     f64  = 0.0,
    alive:   bool = true,
    ammo:    i32  = MAX_AMMO,
    regen:   i32  = 0,
    cool:    i32  = 0,
    mine_cd: i32  = 0,
    mines:   i32  = START_MINES,
    jumps:   i32  = START_JUMPS,
    // Ticks left in hyperspace (invisible and untouchable), and whether it will malfunction.
    jump_t:    i32  = 0,
    jump_fail: bool = false,
    shield:    i32  = 0,
    rapid:     i32  = 0,
    // Drawing: engine flame and turning this tick, shield hit flash, last jump arrival glow.
    burn:   i32 = 0,
    turn:   i32 = 0,
    flash:  i32 = 0,
    arrive: i32 = 0,
    // Why the ship died: 0 none, 1 shot, 2 mine, 3 well, 4 rock, 5 jump, 6 horizon.
    cause: i32 = 0,
}

struct Shot { x: f64, y: f64, vx: f64, vy: f64, owner: i32, age: i32, trail: f64[16], trail_len: i32 }
struct Mine { x: f64, y: f64, vx: f64, vy: f64, owner: i32, age: i32 }
struct Pick { x: f64, y: f64, vx: f64, vy: f64, kind: i32, age: i32 }
// An explosion for drawing: kind 0 ship, 1 mine, 2 shot spark, 3 shield, 4 jump flash.
struct Boom { x: f64, y: f64, age: i32, total: i32, radius: f64, color: u32, kind: i32 }
struct Well { x: f64, y: f64, g: f64 }

// What a ship is told to do this tick. `fire` is held, `mine` and `jump` are presses.
struct Pad { turn: i32 = 0, thrust: bool = false, fire: bool = false, mine: bool = false, jump: bool = false }

// Counted over a match for the results screen.
struct Stats {
    rounds:      i32 = 0,
    shots:       i32 = 0,
    hits:        i32 = 0,
    kills_shot:  i32 = 0,
    kills_mine:  i32 = 0,
    kills_well:  i32 = 0,
    kills_other: i32 = 0,
    mines:       i32 = 0,
    jumps:       i32 = 0,
    picks:       i32 = 0,
    // Longest stretch of a round survived, in ticks, and total ticks spent burning.
    longest: i32 = 0,
    burn:    i32 = 0,
    // Times this pilot died, by cause (see Ship.cause).
    deaths: i32[7] = [0; 7],
}

enum Phase { Menu, Brief, Countdown, Fight, RoundEnd, MatchEnd }

struct Ai { timer: i32 = 0, heading: f64 = 0.0, thrust: bool = false, fire: bool = false, turn_lock: i32 = 0,
    jitter: f64 = 0.0, mode: i32 = 0, mode_t: i32 = 0, cool: i32 = 0 }

struct Run {
    rng:     termcade::Rng,
    phase:   Phase = Phase.Menu,
    phase_t: i32   = 0,
    // Menu settings and what they mean.
    mode:  i32 = M_SOLO,
    level: i32 = D_NORMAL,
    // 0 rotates through the arenas, 1 to ARENAS pins one.
    pick: i32 = 0,
    row:  i32 = 0,
    // The match.
    arena: i32    = 0,
    round: i32    = 0,
    wins:  i32[2] = [0; 2],
    // Round winner: -1 undecided, 2 draw, else the winning ship.
    winner:      i32     = -1,
    tick:        i32     = 0,
    match_ticks: i32     = 0,
    ships:       Ship[2] = [Ship { .. }; 2],
    shots:       Shot[..40],
    mines:       Mine[..8],
    picks:       Pick[..3],
    booms:       Boom[..24],
    wells:       Well[2]  = [Well { 0.0, 0.0, 0.0 }; 2],
    well_count:  i32      = 1,
    stats:       Stats[2] = [Stats { .. }; 2],
    ai:          Ai[2]    = [Ai { .. }; 2],
    pick_t:      i32      = 0,
    // Input latches for terminals without key releases: ticks a key still counts as held, per
    // player and control, and whether its repeat has been seen (so release is detected sooner).
    latch:     i32[12]  = [0; 12],
    repeating: bool[12] = [false; 12],
    // Solo.
    streak:      i32 = 0,
    streak_best: i32 = 0,
    matches:     i32 = 0,
    // Match over: the finish (scored) flag and who won.
    finished: bool = false,
    champion: i32  = -1,
    // Presentation.
    banner:   i32  = 0,
    tap_mode: bool = false,
    // Test and attract hook: a level (0 to 2) makes the CPU fly that ship; -1 leaves it to the keys.
    auto:                 i32[2] = [-1; 2],
    lamps:                u64    = 0,
    lamps_hold:           u64    = 0,
    shown_wins:           i32[2] = [0; 2],
    best_streak_at_start: i32    = 0,
    seed:                 u64    = 0,
}

struct Game {
    fx:  termcade::Fx,
    run: Run,
}

// ---- Math helpers ----

fn sq(v: f64) -> f64 { return v * v; }

// Shortest signed distance from `a` to `b` on a wrapping axis of length `span`.
fn wrap_delta(a: f64, b: f64, span: f64) -> f64 {
    var d = b - a;
    d -= span * floor(d / span + 0.5);
    return d;
}

fn wrap_x(x: f64) -> f64 { return x - W * floor(x / W); }
fn wrap_y(y: f64) -> f64 { return y - H * floor(y / H); }

fn angle_diff(from: f64, to: f64) -> f64 { return wrap_angle(to - from); }

fn dist(ax: f64, ay: f64, bx: f64, by: f64) -> f64 {
    return sqrt(sq(wrap_delta(ax, bx, W)) + sq(wrap_delta(ay, by, H)));
}

fn unit_u(rng: termcade::Rng&) -> f64 { return (termcade::next_u32(rng) % 10000) / 10000.0; }
