namespace wardline;

import termcade;
import emden;
import std;
import math;

// Wardline: an open-field tower defense. The player builds towers that form the maze and
// ground enemies follow a flow field around them, recomputed on every placement. Positions
// are integers in 1/256 tile (`U`), so a seed and an input stream replay exactly everywhere.

const U:       i32 = 256;
const FW:      i32 = 30;
const FH:      i32 = 16;
const TILES:   i32 = FW * FH;
const WORLD_W: i32 = FW * U;
const WORLD_H: i32 = FH * U;

// The gate enemies enter by (west edge) and the keep they must reach (east edge).
const GATE_Y0: i32 = 6;
const GATE_H:  i32 = 4;

const MAX_ENT:    i64 = 2600;
const MAX_FOES:   i64 = 1000;
const MAX_SHOTS:  i64 = 900;
const MAX_TOWERS: i64 = 460;

const TICKS_PER_SECOND: i32 = 60;
const FINAL_WAVE:       i32 = 20;
const START_GOLD:       i32 = 160;
const START_LIVES:      i32 = 20;
const SELL_PERCENT:     i32 = 70;
const MAX_LEVEL:        i32 = 4;

// Enemy kinds.
const GRUNT:      i32 = 0;
const SWARMER:    i32 = 1;
const BRUTE:      i32 = 2;
const SPLITTER:   i32 = 3;
const FLYER:      i32 = 4;
const BOSS:       i32 = 5;
const KIND_COUNT: i32 = 6;

// Tower kinds. 0 is the cheap wall that only shapes the maze.
const WALL:        i32 = 0;
const BOLT:        i32 = 1;
const MORTAR:      i32 = 2;
const FROST:       i32 = 3;
const ARC:         i32 = 4;
const LANCE:       i32 = 5;
const TOWER_KINDS: i32 = 6;

// Terrain.
const OPEN: u8 = 0;
const ZONE: u8 = 1;
const ROCK: u8 = 2;

// The flow field: blocked tiles (towers), distance to the keep in tenths of a tile (INF when
// cut off), the best next step (0 to 7, 8 for none) and the tiles of the current route from the gate.
const INF:    i32 = 1000000;
const LEAKED: i32 = -1000000;

struct Field {
    blocked: bool[480] = [false; 480],
    dist:    i32[480]  = [0; 480],
    step:    u8[480]   = [8; 480],
    route:   bool[480] = [false; 480],
    length:  i32       = 0,
}

struct Body { x: i32, y: i32, vx: i32, vy: i32 }

// `left` is the distance still to walk in 1/256 tile, the "first" metric for targeting.
struct Foe {
    kind:  i32,
    hp:    i32,
    max:   i32,
    slow:  i32 = 0,
    pct:   i32 = 0,
    jx:    i32 = 0,
    jy:    i32 = 0,
    flash: i32 = 0,
    left:  i32 = 0,
    seed:  i32 = 0,
    timer: i32 = 0,
    lane:  i32 = 0,
}

struct Tower {
    kind:  i32,
    level: i32,
    tx:    i32,
    ty:    i32,
    cool:  i32 = 0,
    flash: i32 = 0,
    aim_x: i32 = 256,
    aim_y: i32 = 0,
    spent: i32 = 0,
}

// Shots: 0 bolt (homing), 1 mortar shell (lobbed to a point).
struct Shot {
    kind:   i32,
    damage: i32,
    target: emden::Entity = emden::Entity { .. },
    life:   i32           = 60,
    total:  i32           = 60,
    sx:     i32           = 0,
    sy:     i32           = 0,
    tx:     i32           = 0,
    ty:     i32           = 0,
    radius: i32           = 0,
    owner:  i32           = 0,
}

struct Stores {
    body:  emden::Store<Body>,
    foe:   emden::Store<Foe>,
    tower: emden::Store<Tower>,
    shot:  emden::Store<Shot>,
}

struct FoeRow { body: Body, foe: Foe }
struct TowerRow { body: Body, tower: Tower }
struct ShotRow { body: Body, shot: Shot }

fn stores() -> Stores {
    return Stores {
        body:  emden::store<Body>(MAX_ENT, MAX_ENT),
        foe:   emden::store<Foe>(MAX_ENT, MAX_FOES),
        tower: emden::store<Tower>(MAX_ENT, MAX_TOWERS),
        shot:  emden::store<Shot>(MAX_ENT, MAX_SHOTS),
    };
}

fn new_world(owner: u64) -> emden::World<Stores> {
    return emden::world<Stores>(owner, MAX_ENT) { stores() };
}

// ---- Enemy and tower tables ----

struct Kind { hp: i32, speed: i32, armor: i32, bounty: i32, leak: i32, size: i32, flies: bool }

// Speed is 1/256 tile per tick, size in 1/100 tile of drawn radius.
let KINDS: Kind[6] = [
    Kind { hp: 14, speed: 10, armor: 0, bounty: 3, leak: 1, size: 22, flies: false },
    Kind { hp: 5, speed: 17, armor: 0, bounty: 1, leak: 1, size: 15, flies: false },
    Kind { hp: 110, speed: 7, armor: 3, bounty: 14, leak: 2, size: 30, flies: false },
    Kind { hp: 46, speed: 9, armor: 0, bounty: 6, leak: 1, size: 27, flies: false },
    Kind { hp: 26, speed: 12, armor: 0, bounty: 5, leak: 1, size: 22, flies: true },
    Kind { hp: 1700, speed: 5, armor: 5, bounty: 180, leak: 10, size: 70, flies: false },
];

let KIND_NAMES:  const u8[:][6] = ["Grunt", "Swarmer", "Brute", "Splitter", "Flyer", "Colossus"];
let KIND_COLORS: u32[6]         = [0xe8b84a, 0xff6b6b, 0x9aa6c4, 0xc58cff, 0x7ce8ff, 0xff5c7a];

struct Spec { cost: i32, upgrade: i32 }

let TOWER_NAMES:  const u8[:][6] = ["Wall", "Bolt", "Mortar", "Frost", "Arc", "Lance"];
let TOWER_ROLES:  const u8[:][6] = ["Shapes the maze", "Rapid fire", "Ground splash", "Slows a crowd", "Chains foes", "Pierces a line"];
let TOWER_COLORS: u32[6]         = [0x7a86b8, 0xffd166, 0xff8a3d, 0x6ee7ff, 0xb98cff, 0x6dffb0];
let COSTS:        i32[6]         = [4, 28, 60, 42, 70, 85];
// Upgrade cost as a share of the base cost for levels 2, 3 and 4.
let UP_PERCENT: i32[3] = [70, 110, 170];

// Per level (1 to 4) tables: damage, range in 1/100 tile and reload in ticks.
let DAMAGE: i32[24] = [0, 0, 0, 0, 5, 8, 12, 19, 20, 32, 50, 80, 2, 3, 5, 8, 10, 16, 25, 40, 30, 48, 78, 130];
let RANGE:  i32[24] = [0, 0, 0, 0, 340, 365, 390, 420, 520, 540, 560, 600, 230, 250, 270, 300, 330, 350, 370, 400, 650, 680, 710, 760];
let RELOAD: i32[24] = [0, 0, 0, 0, 18, 15, 12, 9, 110, 100, 90, 80, 75, 65, 55, 45, 48, 42, 36, 30, 96, 86, 76, 66];
let SLOW:   i32[4]  = [40, 50, 60, 68];
let SPLASH: i32[4]  = [100, 110, 120, 135];
let CHAINS: i32[4]  = [3, 4, 5, 7];

fn stat(table: const i32[24], kind: i32, level: i32) -> i32 { return table[kind * 4 + clamp(level, 1, MAX_LEVEL) - 1]; }
fn tower_damage(kind: i32, level: i32) -> i32 { return stat(DAMAGE, kind, level); }
fn tower_range(kind: i32, level: i32) -> i32 { return stat(RANGE, kind, level) * U / 100; }
fn tower_reload(kind: i32, level: i32) -> i32 { return stat(RELOAD, kind, level); }

fn build_cost(kind: i32) -> i32 { return COSTS[kind]; }
fn upgrade_cost(kind: i32, level: i32) -> i32 { return if level >= MAX_LEVEL { 0 } else { max(1, COSTS[kind] * UP_PERCENT[level - 1] / 100) }; }

fn sell_value(t: Tower) -> i32 { return t.spent * SELL_PERCENT / 100; }

// ---- Run ----

enum Phase { Playing, Won, Lost }

// One spawning group of a wave.
struct Group { kind: i32, left: i32, gap: i32, timer: i32, boss_hp: i32 }

// Short-lived visuals: a beam or chain link, an expanding ring, a floating label.
struct Zap { x0: i32, y0: i32, x1: i32, y1: i32, ttl: i32, total: i32, color: u32, width: i32 }
struct Ring { x: i32, y: i32, radius: i32, grow: i32, ttl: i32, total: i32, color: u32 }
struct Pop { x: i32, y: i32, value: i32, ttl: i32, color: u32 }

struct Run {
    rng:   termcade::Rng,
    seed:  u64   = 0,
    owner: u64   = 0,
    phase: Phase = Phase.Playing,
    ticks: i32   = 0,
    // Economy and progress.
    gold:      i32 = START_GOLD,
    lives:     i32 = START_LIVES,
    wave:      i32 = 0,
    kills:     i32 = 0,
    built:     i32 = 0,
    leaked:    i32 = 0,
    earned:    i32 = 0,
    peak:      i32 = 0,
    countdown: i32 = 1500,
    cleared:   i32 = 0,
    // The maze: terrain and the flow field that ground enemies follow.
    terrain: u8[480] = [0; 480],
    field:   Field   = Field { .. },
    // Spawning.
    groups: Group[..24],
    zaps:   Zap[..96],
    rings:  Ring[..32],
    pops:   Pop[..14],
    // The cursor and build menu.
    cx:      i32              = 6,
    cy:      i32              = 8,
    pick:    i32              = BOLT,
    over:    bool             = false,
    held_l:  termcade::Repeat = termcade::Repeat { .. },
    held_r:  i32              = 0,
    held_u:  termcade::Repeat = termcade::Repeat { .. },
    held_d:  i32              = 0,
    mouse:   bool             = false,
    last_px: i32              = -1,
    last_py: i32              = -1,
    // Feedback.
    note:       i32 = 0,
    note_t:     i32 = 0,
    bad_x:      i32 = -1,
    bad_y:      i32 = -1,
    bad_t:      i32 = 0,
    leak_flash: i32 = 0,
    banner:     termcade::Tween,
    banner_id:  i32 = 0,
    ended:      termcade::Tween,
    rewards:    i32  = 0,
    wave_pay:   i32  = 0,
    wave_kills: i32  = 0,
    god:        bool = false,
    // Tower kinds that fired this step, as a bit mask (sound cues only).
    fired: u32 = 0,
}

// Notes shown on the message line.
const N_NONE:     i32 = 0;
const N_BLOCKED:  i32 = 1;
const N_GOLD:     i32 = 2;
const N_OCCUPIED: i32 = 3;
const N_ZONE:     i32 = 4;
const N_ENEMY:    i32 = 5;
const N_MAXED:    i32 = 6;
const N_NOTHING:  i32 = 7;
const N_BUILT:    i32 = 8;
const N_SOLD:     i32 = 9;
const N_UPGRADED: i32 = 10;
const N_EARLY:    i32 = 11;
const N_ROCK:     i32 = 12;
const N_SHUT:     i32 = 13;

let NOTES: const u8[:][14] = ["", "That would seal the route", "Not enough gold", "Tile is occupied", "The gate and keep stay clear",
    "An enemy is in the way", "Already at maximum level", "Nothing to do here", "Built", "Sold", "Upgraded", "Wave called early", "Solid rock", "Wave already running"];

// A spawn that waits until the pass that asked for it finishes (a query cursor must not see the
// world change underneath it).
struct Kid { kind: i32, x: i32, y: i32, hp: i32 }

// The world, indexes and scratch lists are sized at construction; `Run` is rebuilt on restart.
struct Game {
    world:  emden::World<Stores>,
    fx:     termcade::Fx,
    foes:   emden::Spatial,
    towers: emden::Spatial,
    run:    Run,
    // Entities that died or leaked this tick (a leaker has hp LEAKED), shots to remove, and spawns queued by a pass.
    dead: emden::Entity[..1100],
    gone: emden::Entity[..900],
    kids: Kid[..96],
    born: ShotRow[..320],
}

fn idx(x: i32, y: i32) -> i32 { return y * FW + x; }
fn in_field(x: i32, y: i32) -> bool { return x >= 0 && y >= 0 && x < FW && y < FH; }
fn seconds(g: const Game&) -> i32 { return g.run.ticks / TICKS_PER_SECOND; }

// Integer distance, exact for the axes and correct to rounding elsewhere.
fn hypot(dx: i32, dy: i32) -> i32 {
    let squared = dx * dx + dy * dy;
    if squared == 0 { return 0; }
    return sqrt(squared as f64) as! i32;
}

// Integer sine and cosine over 256 steps per turn, scaled by 1024.
let SIN: i32[64] = [
    0, 25, 50, 75, 100, 125, 150, 175, 200, 224, 249, 273, 297, 321, 345, 369,
    392, 415, 438, 460, 483, 505, 526, 548, 569, 590, 610, 630, 650, 669, 688, 706,
    724, 742, 759, 775, 792, 807, 822, 837, 851, 865, 878, 891, 903, 915, 926, 936,
    946, 955, 964, 972, 980, 987, 993, 999, 1004, 1009, 1013, 1016, 1019, 1021, 1023, 1024,
];

fn sin_a(angle: i32) -> i32 {
    let a = angle & 255;
    let q = a & 63;
    let v = if (a & 64) != 0 { SIN[63 - q] } else { SIN[q] };
    return if a >= 128 { -v } else { v };
}
fn cos_a(angle: i32) -> i32 { return sin_a(angle + 64); }
