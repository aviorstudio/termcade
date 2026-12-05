namespace cinderwake;

import .grid;
import termcade;
import emden;
import std;
import math;

// Cinderwake: a 10 minute swarm survival run. Everything that moves is an Emden entity.
// Positions are integers in 1/64 pixel (`FP`) so a seed and an input stream replay exactly on
// every platform. The world is 240x144 pixels and the camera shows 80x44 of it.

const FP:       i32 = 64;
const WORLD_W:  i32 = 240;
const WORLD_H:  i32 = 144;
const VIEW_W:   i32 = 80;
const VIEW_H:   i32 = 44;
const WORLD_UW: i32 = WORLD_W * FP;
const WORLD_UH: i32 = WORLD_H * FP;

const MAX_ENT:   i64 = 3000;
const MAX_FOES:  i64 = 1400;
const MAX_SHOTS: i64 = 160;
const MAX_SPITS: i64 = 420;
const MAX_PICKS: i64 = 760;

const GNAT:    i32 = 0;
const RAM:     i32 = 1;
const SPORE:   i32 = 2;
const BUD:     i32 = 3;
const SPITTER: i32 = 4;
const WARDEN:  i32 = 5;
const CROWN:   i32 = 6;

const TICKS_PER_SECOND: i32 = 60;
const RUN_TICKS:        i32 = 600 * TICKS_PER_SECOND;

struct Body { x: i32, y: i32, vx: i32, vy: i32 }

// Enemy state. `state` and `timer` drive each kind's behavior, `aim` is a locked direction
// (charges) or a pattern counter (spitters), `cool` blocks repeat hits from blades.
struct Foe { kind: i32, hp: i32, flash: i32, state: i32, timer: i32, aim_x: i32, aim_y: i32, seed: i32, cool: i32 }

// Player projectiles: kind 0 bolt, 1 mine.
struct Shot { kind: i32, damage: i32, life: i32, pierce: i32, last: i32 }

// Enemy bullets.
struct Spit { life: i32, damage: i32 }

// Pickups: kind 0 shard, 1 heart, 2 magnet.
struct Pick { kind: i32, value: i32, pulled: i32 }

struct Stores {
    body: emden::Store<Body>,
    foe:  emden::Store<Foe>,
    shot: emden::Store<Shot>,
    spit: emden::Store<Spit>,
    pick: emden::Store<Pick>,
}

struct FoeRow { body: Body, foe: Foe }
struct ShotRow { body: Body, shot: Shot }
struct SpitRow { body: Body, spit: Spit }
struct PickRow { body: Body, pick: Pick }

struct Mob { e: emden::Entity, b: Body, f: Foe, dead: bool }
struct ShotItem { e: emden::Entity, b: Body, s: Shot, gone: bool }
struct SpitItem { e: emden::Entity, b: Body, s: Spit, gone: bool }
struct PickItem { e: emden::Entity, b: Body, p: Pick, gone: bool }

struct Kind { hp: i32, speed: i32, radius: i32, damage: i32, xp: i32, size: i32 }

// Per kind stats: speed in 1/64 pixel per tick, radius in 1/64 pixel, size in drawn pixels.
let KINDS: Kind[7] = [
    Kind { hp: 3, speed: 27, radius: 80, damage: 4, xp: 1, size: 2 },
    Kind { hp: 16, speed: 19, radius: 150, damage: 11, xp: 4, size: 4 },
    Kind { hp: 22, speed: 13, radius: 170, damage: 8, xp: 3, size: 5 },
    Kind { hp: 4, speed: 31, radius: 100, damage: 4, xp: 1, size: 3 },
    Kind { hp: 11, speed: 17, radius: 130, damage: 6, xp: 5, size: 4 },
    Kind { hp: 300, speed: 13, radius: 330, damage: 20, xp: 80, size: 10 },
    Kind { hp: 2400, speed: 9, radius: 580, damage: 28, xp: 400, size: 18 },
];

const PLAYER_R: i32 = 118;

let KILLERS: const u8[:][8] = ["a gnat swarm", "a ram", "a spore", "a bud", "a spitter", "the Warden", "the Hollow Crown", "a bullet"];

// Upgrade ids. 0-3 weapons, 4-11 stats, 12-15 evolutions of the weapon at the same index.
const U_SPARK:   i32 = 0;
const U_HALO:    i32 = 1;
const U_ARC:     i32 = 2;
const U_SEEDS:   i32 = 3;
const U_HASTE:   i32 = 4;
const U_MIGHT:   i32 = 5;
const U_REACH:   i32 = 6;
const U_MAGNET:  i32 = 7;
const U_VIGOR:   i32 = 8;
const U_SWIFT:   i32 = 9;
const U_FLARE:   i32 = 10;
const U_MEND:    i32 = 11;
const U_EVOLVE:  i32 = 12;
const U_HEAL:    i32 = 16;
const U_COUNT:   i32 = 17;
const MAX_LEVEL: i32 = 5;

let UP_NAMES: const u8[:][17] = ["Ember Bolt", "Halo Blades", "Chain Arc", "Seed Mines", "Quickening", "Heavy Flame", "Wide Glow", "Lodestone",
    "Thick Soot", "Fleetfoot", "Afterglow", "Mending Light", "Starshower", "Sunwheel", "Stormcrown", "Starfall", "Second Wind"];
let UP_SHORT: const u8[:][17] = ["BOLT", "HALO", "ARC", "SEED", "HASTE", "FLAME", "GLOW", "LODE", "SOOT", "FOOT", "AFTER", "MEND", "STAR", "SUN", "STORM", "FALL", "HEAL"];
let UP_INFO: const u8[:][3][17] = [
    ["Fires at the", "nearest foe.", "More, faster bolts"],
    ["Blades circle you", "and cut the swarm.", "More blades"],
    ["Lightning jumps", "between foes.", "More jumps, harder"],
    ["Drops mines that", "burst on contact.", "Bigger, more often"],
    ["Weapons and dash", "recharge faster.", ""],
    ["All damage +15%.", "", ""],
    ["Wider blasts,", "longer reach.", ""],
    ["Pull shards from", "farther away.", ""],
    ["+25 max health", "and heal 25.", ""],
    ["Move faster.", "", ""],
    ["Dash recharges", "faster, nova grows.", ""],
    ["Slowly mend", "wounds as you go.", ""],
    ["Bolts fan out and", "pierce the swarm.", "EVOLUTION"],
    ["Eight huge blades", "with fiery trails.", "EVOLUTION"],
    ["Chains leap far", "and strike thrice.", "EVOLUTION"],
    ["Mines pull foes in,", "burst into bolts.", "EVOLUTION"],
    ["Heal 40 health.", "", ""],
];

enum Phase { Playing, Choosing, Dead, Won }

// A visual streak of chain lightning, a ring (dash nova) or a floating number.
struct Zap { x0: i32, y0: i32, x1: i32, y1: i32, ttl: i32 }
struct Ring { x: i32, y: i32, radius: i32, grow: i32, ttl: i32, total: i32, color: u32 }
struct Pop { x: i32, y: i32, value: i32, ttl: i32, color: u32 }

struct Run {
    rng:     termcade::Rng,
    mobs:    Mob[..1400],
    shots:   ShotItem[..160],
    spits:   SpitItem[..420],
    picks:   PickItem[..760],
    zaps:    Zap[..24],
    rings:   Ring[..8],
    pops:    Pop[..16],
    seed:    u64   = 0,
    owner:   u64   = 0,
    retries: u64   = 0,
    phase:   Phase = Phase.Playing,
    ticks:   i32   = 0,
    // Player.
    px:      i32  = 120 * 64,
    py:      i32  = 72 * 64,
    pvx:     i32  = 0,
    pvy:     i32  = 0,
    face_x:  i32  = 1,
    face_y:  i32  = 0,
    drive_x: i32  = 0,
    drive_y: i32  = 0,
    hp:      i32  = 120,
    max_hp:  i32  = 120,
    iframes: i32  = 0,
    hurt:    i32  = 0,
    dash_t:  i32  = 0,
    dash_cd: i32  = 0,
    dash_dx: i32  = 0,
    dash_dy: i32  = 0,
    regen:   i32  = 0,
    god:     bool = false,
    killer:  i32  = 0,
    nova_r:  i32  = 0,
    nova_x:  i32  = 0,
    nova_y:  i32  = 0,
    // Progress.
    xp:    i32     = 0,
    level: i32     = 1,
    kills: i32     = 0,
    lv:    i32[20] = [0; 20],
    // Level-up choice.
    pending: i32    = 0,
    choice:  i32[3] = [0; 3],
    choices: i32    = 0,
    picked:  i32    = 0,
    lock:    i32    = 0,
    // Timers and counters.
    spark_t:   i32    = 0,
    arc_t:     i32    = 0,
    seed_t:    i32    = 0,
    halo_a:    i32    = 0,
    spawn_t:   i32    = 0,
    budget:    i32    = 0,
    surge_at:  i32    = 0,
    elites:    i32    = 0,
    boss:      i32    = 0,
    boss_dead: bool   = false,
    counts:    i32[8] = [0; 8],
    mines:     i32    = 0,
    // Camera in 1/64 pixel.
    cam_x: i32 = 0,
    cam_y: i32 = 0,
    // Presentation.
    banner:    termcade::Tween,
    banner_id: i32 = 0,
    flash_hit: i32 = 0,
    ended:     termcade::Tween,
    shown_xp:  i32 = 0,
    pop_gate:  i32 = 0,
    peak:      i32 = 0,
    // What happened during this step, summed for the sound cues (output only; never read by the rules).
    step_hits:   i32 = 0,
    step_crown:  i32 = 0,
    step_shards: i32 = 0,
    step_hurt:   i32 = 0,
    // Timings for the benchmark.
    kills_peak: i32 = 0,
}

// The world, particles and spatial hash are sized at construction, so they cannot be
// reassigned; everything else lives in `Run`, which a restart rebuilds.
struct Game {
    world: emden::World<Stores>,
    fx:    termcade::Fx,
    grid:  Grid,
    run:   Run,
}

fn stores() -> Stores {
    return Stores {
        body: emden::store<Body>(MAX_ENT, MAX_ENT),
        foe:  emden::store<Foe>(MAX_ENT, MAX_FOES),
        shot: emden::store<Shot>(MAX_ENT, MAX_SHOTS),
        spit: emden::store<Spit>(MAX_ENT, MAX_SPITS),
        pick: emden::store<Pick>(MAX_ENT, MAX_PICKS),
    };
}

fn has(game: const Game&, id: i32) -> bool { return game.run.lv[id] > 0; }

// Level-ups needed: xp to go from `level` to `level + 1`.
fn xp_need(level: i32) -> i32 { return (8 + 6 * level + level * level / 3 + level * level * level / 40) * 14 / 10; }

fn seconds(game: const Game&) -> i32 { return game.run.ticks / TICKS_PER_SECOND; }

fn total_foes(game: const Game&) -> i32 {
    var n: i32 = 0;
    for i in 7 { n += game.run.counts[i]; }
    return n;
}

// Integer distance, exact for the axes and correct to rounding elsewhere.
fn hypot(dx: i32, dy: i32) -> i32 {
    let squared = dx * dx + dy * dy;
    if squared == 0 { return 0; }
    return sqrt(squared as f64) as! i32;
}
