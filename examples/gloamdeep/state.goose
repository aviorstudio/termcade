namespace gloamdeep;

import .data;
import .dungeon;
import termcade;
import emden;
import loon;
import std;

// Components, the Emden schema and the whole game state.

struct Pos { x: i32 = 0, y: i32 = 0 }
struct Health { hp: i32 = 1, max: i32 = 1 }
struct Fighter { low: i32 = 1, high: i32 = 1, armor: i32 = 0, speed: i32 = 100, energy: i32 = 0 }
struct Brain { kind: i32 = 0, mode: i32 = 0, timer: i32 = 0, tx: i32 = 0, ty: i32 = 0, size: i32 = 0 }
struct Status { poison: i32 = 0, burn: i32 = 0, stun: i32 = 0, haste: i32 = 0, might: i32 = 0, skin: i32 = 0,
    dark: i32 = 0, glow: i32 = 0 }
struct Light { radius: i32 = 0, color: u32 = 0xffffff, fire: bool = false }
struct ItemData { kind: i32 = 0, sub: i32 = 0, plus: i32 = 0, count: i32 = 0 }
struct Inventory { slots: ItemData[9] = [ItemData { .. }; 9], equip: ItemData[4] = [ItemData { .. }; 4] }
struct Elite { kind: i32 = 0 }
struct Visual { ox: i32 = 0, oy: i32 = 0, flash: i32 = 0, tint: u32 = 0xffffff, face: i32 = 1, born: i32 = 0 }
struct Fixture { kind: i32 = 0 }

const F_BRAZIER = 0;
const F_FUNGUS = 1;
const F_BONES = 2;

struct Stores {
    pos:       emden::Store<Pos>,
    health:    emden::Store<Health>,
    fighter:   emden::Store<Fighter>,
    brain:     emden::Store<Brain>,
    status:    emden::Store<Status>,
    light:     emden::Store<Light>,
    item:      emden::Store<ItemData>,
    inventory: emden::Store<Inventory>,
    elite:     emden::Store<Elite>,
    visual:    emden::Store<Visual>,
    fixture:   emden::Store<Fixture>,
    dormant:   emden::Store<bool>,
    player:    emden::Store<bool>,
}

// Spawn bundles. Field names are store names.
struct MonsterBundle { pos: Pos, health: Health, fighter: Fighter, brain: Brain, status: Status, visual: Visual }
struct EliteBundle { pos: Pos, health: Health, fighter: Fighter, brain: Brain, status: Status, visual: Visual, elite: Elite }
struct DormantBundle { pos: Pos, health: Health, fighter: Fighter, brain: Brain, status: Status, visual: Visual, dormant: bool }
struct ItemBundle { pos: Pos, item: ItemData, visual: Visual }
struct FixtureBundle { pos: Pos, fixture: Fixture, light: Light, visual: Visual }
struct PlayerBundle { pos: Pos, health: Health, fighter: Fighter, status: Status, light: Light, inventory: Inventory,
    visual: Visual, player: bool }

// Projections for selections.
struct MonsterRow { pos: Pos, health: Health, brain: Brain }
struct ItemRow { pos: Pos, item: ItemData }
struct LightRow { pos: Pos, light: Light }
struct FixtureRow { pos: Pos, fixture: Fixture }
struct BurnRow { pos: Pos, status: Status, brain: Brain }
struct VisualRow { visual: Visual }
struct DormantFilter { dormant: emden::Presence }
struct NoPlayer { player: emden::Presence }

enum Edit {
    Despawn { entity: emden::Entity },
    Spawn { bundle: MonsterBundle },
    SpawnElite { bundle: EliteBundle },
    SpawnItem { bundle: ItemBundle },
}

const WORLD_CAPACITY = 360;
const QUEUE_CAPACITY = 64;

fn make_world(owner: u64) -> emden::World<Stores> {
    return emden::world<Stores>(owner, WORLD_CAPACITY) {
        Stores {
            emden::store<Pos>(WORLD_CAPACITY, 360), emden::store<Health>(WORLD_CAPACITY, 140),
            emden::store<Fighter>(WORLD_CAPACITY, 140), emden::store<Brain>(WORLD_CAPACITY, 140),
            emden::store<Status>(WORLD_CAPACITY, 140), emden::store<Light>(WORLD_CAPACITY, 160),
            emden::store<ItemData>(WORLD_CAPACITY, 120), emden::store<Inventory>(WORLD_CAPACITY, 1),
            emden::store<Elite>(WORLD_CAPACITY, 60), emden::store<Visual>(WORLD_CAPACITY, 340),
            emden::store<Fixture>(WORLD_CAPACITY, 110), emden::store<bool>(WORLD_CAPACITY, 40),
            emden::store<bool>(WORLD_CAPACITY, 1),
        }
    };
}

// ---- game state ----

const PHASE_TITLE = 0;
const PHASE_PLAY = 1;
const PHASE_DEAD = 2;
const PHASE_WON = 3;

const UI_MAP = 0;
const UI_PACK = 1;

const LOG_LINES = 6;

struct LogLine { text: u8[..110] = [], color: u32 = 0xdde3f5, age: i32 = 0 }
struct Floater { x: i32 = 0, y: i32 = 0, text: u8[..10] = [], color: u32 = 0xffffff, age: i32 = 0, life: i32 = 0 }
struct Glow { x: i32 = 0, y: i32 = 0, radius: i32 = 0, color: u32 = 0, ttl: i32 = 0, total: i32 = 1 }
struct Bolt { x0: i32 = 0, y0: i32 = 0, x1: i32 = 0, y1: i32 = 0, ttl: i32 = 0, color: u32 = 0xffffff }

// A requested player action for the next turn.
const ACT_NONE = 0;
const ACT_MOVE = 1;
const ACT_WAIT = 2;
const ACT_INTERACT = 3;
const ACT_USE = 4;
const ACT_DROP = 5;
const ACT_EXPLORE = 6;
struct Action { kind: i32 = 0, dx: i32 = 0, dy: i32 = 0, slot: i32 = 0 }

struct Game {
    phase:          i32 = 0,
    ui:             i32 = 0,
    sel:            i32 = 0,
    choice:         i32 = 0,
    mode:           i32 = 0,
    seed:           u64,
    run_seed:       u64 = 0,
    owner:          u64,
    rng:            termcade::Rng,
    title_ticks:    i32      = 0,
    depth:          i32      = 1,
    turn:           i32      = 0,
    kills:          i32      = 0,
    gold:           i32      = 0,
    xp:             i32      = 0,
    level:          i32      = 1,
    best_depth:     i32      = 1,
    regen:          i32      = 0,
    haste_free:     bool     = false,
    cause:          u8[..60] = [],
    world:          emden::World<Stores>,
    queue:          emden::Queue<Edit>,
    player:         emden::Entity = emden::Entity { .. },
    tiles:          u8[2560]      = [0; 2560],
    seen:           u8[2560]      = [0; 2560],
    skip:           u8[2560]      = [0; 2560],
    vis:            u8[2560]      = [0; 2560],
    opaque:         u8[2560]      = [0; 2560],
    mapped:         bool          = false,
    light_base:     u16[7680]     = [0; 7680],
    light_fire:     u16[7680]     = [0; 7680],
    light_own:      u16[7680]     = [0; 7680],
    scratch:        u8[2560]      = [0; 2560],
    dist:           i32[2560]     = [-1; 2560],
    rooms:          Room[..16]    = [],
    start_x:        i32           = 0,
    start_y:        i32           = 0,
    exit_x:         i32           = 0,
    exit_y:         i32           = 0,
    potion_map:     u8[8]         = [0, 1, 2, 3, 4, 5, 6, 7],
    scroll_map:     u8[6]         = [0, 1, 2, 3, 4, 5],
    potion_known:   bool[8]       = [false; 8],
    scroll_known:   bool[6]       = [false; 6],
    log:            LogLine[6]    = [LogLine { .. }; 6],
    log_count:      i32           = 0,
    floaters:       Floater[24]   = [Floater { .. }; 24],
    glows:          Glow[8]       = [Glow { .. }; 8],
    bolts:          Bolt[6]       = [Bolt { .. }; 6],
    fx:             termcade::Fx,
    cooldown:       i32    = 0,
    buffered:       Action = Action { .. },
    cam_x:          i32    = 0,
    cam_y:          i32    = 0,
    shown_hp:       i32    = 0,
    transition:     i32    = 0,
    pending_depth:  i32    = 0,
    banner:         termcade::Tween,
    ended:          termcade::Tween,
    hurt:           i32      = 0,
    tick:           i64      = 0,
    explored_msg:   bool     = false,
    boss_dead:      bool     = false,
    win_timer:      i32      = 0,
    last_hit:       i32      = 0,
    area:           u8[2560] = [0; 2560],
    cam_tx:         i32      = 0,
    cam_ty:         i32      = 0,
    hold:           i32      = 0,
    pending_spawns: Pos[16]  = [Pos { .. }; 16],
    pending_count:  i32      = 0,
}

// ---- small helpers ----

fn ok(status: emden::Status) { assert(status == emden::Status.Ok); }

fn tile_at(game: const Game&, x: i32, y: i32) -> u8 {
    if !inside(x, y) { return WALL; }
    return game.tiles[at(x, y)];
}

fn pos_of(game: const Game&, e: emden::Entity) -> Pos {
    var p = Pos { .. };
    emden::read(game.world, game.world.stores.pos, e, p);
    return p;
}

fn set_pos(game: Game&, e: emden::Entity, p: Pos) { ok(emden::replace(game.world, game.world.stores.pos, e, p)); }

fn health_of(game: const Game&, e: emden::Entity) -> Health {
    var h = Health { .. };
    emden::read(game.world, game.world.stores.health, e, h);
    return h;
}

fn set_health(game: Game&, e: emden::Entity, h: Health) { ok(emden::replace(game.world, game.world.stores.health, e, h)); }

fn fighter_of(game: const Game&, e: emden::Entity) -> Fighter {
    var f = Fighter { .. };
    emden::read(game.world, game.world.stores.fighter, e, f);
    return f;
}

fn set_fighter(game: Game&, e: emden::Entity, f: Fighter) { ok(emden::replace(game.world, game.world.stores.fighter, e, f)); }

fn brain_of(game: const Game&, e: emden::Entity) -> Brain {
    var b = Brain { .. };
    emden::read(game.world, game.world.stores.brain, e, b);
    return b;
}

fn set_brain(game: Game&, e: emden::Entity, b: Brain) { ok(emden::replace(game.world, game.world.stores.brain, e, b)); }

fn status_of(game: const Game&, e: emden::Entity) -> Status {
    var s = Status { .. };
    emden::read(game.world, game.world.stores.status, e, s);
    return s;
}

fn set_status(game: Game&, e: emden::Entity, s: Status) { ok(emden::replace(game.world, game.world.stores.status, e, s)); }

fn visual_of(game: const Game&, e: emden::Entity) -> Visual {
    var v = Visual { .. };
    emden::read(game.world, game.world.stores.visual, e, v);
    return v;
}

fn set_visual(game: Game&, e: emden::Entity, v: Visual) { ok(emden::replace(game.world, game.world.stores.visual, e, v)); }

fn elite_of(game: const Game&, e: emden::Entity) -> i32 {
    var el = Elite { .. };
    if emden::read(game.world, game.world.stores.elite, e, el) != emden::Status.Ok { return 0; }
    return el.kind;
}

fn inventory_of(game: const Game&) -> Inventory {
    var inv = Inventory { .. };
    emden::read(game.world, game.world.stores.inventory, game.player, inv);
    return inv;
}

fn set_inventory(game: Game&, inv: Inventory) { ok(emden::replace(game.world, game.world.stores.inventory, game.player, inv)); }

fn player_alive(game: const Game&) -> bool { return game.phase == PHASE_PLAY || game.phase == PHASE_WON; }

fn monster_def(kind: i32) -> MonsterDef { return monster_defs[kind]; }

// Every living monster entity right now.
fn monsters(game: const Game&) -> emden::Entity[..96] {
    var out: emden::Entity[..96] = [];
    var cursor = emden::select<MonsterRow>(game.world);
    var row = MonsterRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.health.hp > 0 && out.len < out.cap { out.push(found.entity); }
    }
    return out;
}

// The living awake-or-asleep monster on a tile, if any.
fn monster_at(game: const Game&, x: i32, y: i32) -> emden::Entity, bool {
    var cursor = emden::select<MonsterRow>(game.world);
    var row = MonsterRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.health.hp > 0 && row.pos.x == x && row.pos.y == y { return found.entity, true; }
    }
    return emden::Entity { .. }, false;
}

fn player_pos(game: const Game&) -> Pos { return pos_of(game, game.player); }

fn occupied(game: const Game&, x: i32, y: i32) -> bool {
    let p = player_pos(game);
    if p.x == x && p.y == y { return true; }
    let _, found = monster_at(game, x, y);
    return found;
}

fn standable(game: const Game&, x: i32, y: i32) -> bool {
    let t = tile_at(game, x, y);
    return t != WALL && t != ALTAR && t != ALTAR_SPENT;
}

fn dormant(game: const Game&, e: emden::Entity) -> bool { return emden::has(game.world, game.world.stores.dormant, e); }

fn can_see(game: const Game&, x: i32, y: i32) -> bool { return inside(x, y) && game.vis[at(x, y)] != 0; }

fn dir_x(i: i32) -> i32 { return match i { 0 => 1, 1 => 1, 2 => 0, 3 => -1, 4 => -1, 5 => -1, 6 => 0, _ => 1 }; }
fn dir_y(i: i32) -> i32 { return match i { 0 => 0, 1 => 1, 2 => 1, 3 => 1, 4 => 0, 5 => -1, 6 => -1, _ => -1 }; }

fn cheb(ax: i32, ay: i32, bx: i32, by: i32) -> i32 { return max(abs(ax - bx), abs(ay - by)); }
fn sign(v: i32) -> i32 { return if v > 0 { 1 } else if v < 0 { -1 } else { 0 }; }

fn roll(game: Game&, n: i32) -> i32 { return termcade::below(game.rng, max(1, n)); }
fn chance(game: Game&, percent: i32) -> bool { return termcade::below(game.rng, 100) < percent; }

// ---- messages ----

fn say(game: Game&, text: const u8[:], color: u32 = 0xdde3f5) {
    if game.log_count >= LOG_LINES {
        for i in 1..LOG_LINES { game.log[i - 1] = game.log[i]; }
        game.log_count = LOG_LINES - 1;
    }
    var line = LogLine { .. };
    let fit = if text.len > 108 { text[..108] } else { text };
    line.text.append(fit);
    line.color = color;
    game.log[game.log_count] = line;
    game.log_count++;
}

fn floater(game: Game&, x: i32, y: i32, text: const u8[:], color: u32) {
    var slot = 0;
    var oldest: i32 = -1;
    for i in game.floaters.len {
        if game.floaters[i].life == 0 || game.floaters[i].age >= game.floaters[i].life { slot = i; oldest = 999; break; }
        if game.floaters[i].age > oldest { oldest = game.floaters[i].age; slot = i; }
    }
    var f = Floater { x, y, [], color, 0, 46 };
    f.text.append(if text.len > 9 { text[..9] } else { text });
    game.floaters[slot] = f;
}

fn glow(game: Game&, x: i32, y: i32, radius: i32, color: u32, ttl: i32) {
    var slot = 0;
    for i in game.glows.len { if game.glows[i].ttl <= 0 { slot = i; break; } }
    game.glows[slot] = Glow { x, y, radius, color, ttl, ttl };
}

fn bolt(game: Game&, x0: i32, y0: i32, x1: i32, y1: i32, color: u32) {
    var slot = 0;
    for i in game.bolts.len { if game.bolts[i].ttl <= 0 { slot = i; break; } }
    game.bolts[slot] = Bolt { x0, y0, x1, y1, 7, color };
}

// World pixel centre of a tile (2 logical pixels per tile).
const TILE = 2;
fn center_px(t: i32) -> f64 { return t * TILE + 1.0; }
