namespace gloamdeep;

import .data;
import .dungeon;
import .fov;
import .state;
import .turn;
import termcade;
import std;

// A heuristic bot. It plays with the same held-button masks and typed characters a person
// would send, one action every few ticks, and records them so `termcade::replay` can play the
// run back exactly. It fights what is adjacent, waits for what approaches, drinks potions when
// hurt, explores, and takes the stairs once nothing is left to see.

const FIXTURE_HEADER = "# Run played by examples/gloamdeep/autoplay.goose: fixed seed, explore, fight, descend.\n";
const GAP: i32 = 5;

struct Tick { mask: u32, typed: u8 }

fn feed(game: Game&, previous: u32&, tick: Tick, ticks: Tick[>..]&) {
    var text = termcade::Input { .. };
    if tick.typed != 0 { termcade::type_char(text, tick.typed); }
    let input = termcade::tick_input(tick.mask, previous, text);
    previous = tick.mask;
    step(game, input);
    ticks.push(tick);
}

fn idle(game: Game&, previous: u32&, count: i32, ticks: Tick[>..]&) {
    for _ in count { feed(game, previous, Tick { 0, 0 }, ticks); }
}

fn direction_tick(dx: i32, dy: i32) -> Tick {
    if dx != 0 && dy != 0 {
        return Tick { 0, if dx < 0 && dy < 0 { 'y' } else if dx > 0 && dy < 0 { 'u' } else if dx < 0 { 'b' } else { 'n' } };
    }
    let button = if dx < 0 { termcade::Button.Left } else if dx > 0 { termcade::Button.Right } else if dy < 0 { termcade::Button.Up } else { termcade::Button.Down };
    return Tick { termcade::bit(button), 0 };
}

// The first step of a shortest path from the player to (tx, ty) over every non-wall tile.
fn path_step(game: Game&, tx: i32, ty: i32) -> i32, i32 {
    let p = player_pos(game);
    for i: i32 in 0..MAP_SIZE { game.scratch[i] = if game.tiles[i] != WALL && game.tiles[i] != ALTAR && game.tiles[i] != ALTAR_SPENT { 1 } else { 0 }; }
    game.scratch[at(tx, ty)] = 1;
    distance_field(game.scratch[..], MAP_W, MAP_H, tx, ty, game.dist[..]);
    let here = game.dist[at(p.x, p.y)];
    if here <= 0 { return 0, 0; }
    for k: i32 in 0..8 {
        let nx = p.x + dir_x(k);
        let ny = p.y + dir_y(k);
        if !inside(nx, ny) { continue; }
        let d = game.dist[at(nx, ny)];
        if d >= 0 && d < here && !occupied(game, nx, ny) { return dir_x(k), dir_y(k); }
    }
    return 0, 0;
}

fn adjacent_hostile(game: const Game&) -> i32, i32, bool {
    let p = player_pos(game);
    for k: i32 in 0..8 {
        let m, found = monster_at(game, p.x + dir_x(k), p.y + dir_y(k));
        if found && !dormant(game, m) { return dir_x(k), dir_y(k), true; }
    }
    return 0, 0, false;
}

fn potion_slot(game: const Game&) -> i32 {
    let inv = inventory_of(game);
    for i: i32 in 0..PACK { if inv.slots[i].kind == I_POTION { return i; } }
    return -1;
}

fn decide(game: Game&, stuck_explore: bool&) -> Tick {
    let h = health_of(game, game.player);
    let slot = potion_slot(game);
    let ax, ay, adjacent = adjacent_hostile(game);
    if h.hp * 100 < h.max * 45 && slot >= 0 && (adjacent || hostile_in_view(game)) { return Tick { 0, (48 + 1 + slot) as! u8 }; }
    if adjacent { return direction_tick(ax, ay); }
    if hostile_in_view(game) { return Tick { termcade::bit(termcade::Button.A), 0 }; }
    if h.hp * 100 < h.max * 75 { return Tick { termcade::bit(termcade::Button.A), 0 }; }
    let p = player_pos(game);
    if game.tiles[at(p.x, p.y)] == STAIRS_DOWN && stuck_explore { return Tick { termcade::bit(termcade::Button.A), 0 }; }
    if !stuck_explore { return Tick { termcade::bit(termcade::Button.Start), 0 }; }
    let dx, dy = path_step(game, game.exit_x, game.exit_y);
    if dx == 0 && dy == 0 { return Tick { termcade::bit(termcade::Button.A), 0 }; }
    return direction_tick(dx, dy);
}

// Play from the title screen (fixed seed mode) until the run ends or `limit` actions pass.
fn autoplay(game: Game&, limit: i32, ticks: Tick[>..]&) {
    var previous: u32 = 0;
    feed(game, previous, Tick { termcade::bit(termcade::Button.Down), 0 }, ticks);
    idle(game, previous, 1, ticks);
    feed(game, previous, Tick { termcade::bit(termcade::Button.Start), 0 }, ticks);
    idle(game, previous, 2, ticks);
    var stuck = false;
    var depth = game.depth;
    for _ in limit {
        if game.phase != PHASE_PLAY { break; }
        if game.depth != depth { depth = game.depth; stuck = false; }
        if game.transition > 0 || game.boss_dead { idle(game, previous, 1, ticks); continue; }
        let before = game.turn;
        let tick = decide(game, stuck);
        feed(game, previous, tick, ticks);
        idle(game, previous, GAP, ticks);
        if game.turn == before && (tick.mask & termcade::bit(termcade::Button.Start)) != 0 { stuck = true; }
    }
    idle(game, previous, 1, ticks);
}

fn encode(ticks: const Tick[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    var typed: u8  = 0;
    for tick in ticks {
        if count > 0 && tick.mask == held && tick.typed == 0 && typed == 0 { count++; continue; }
        if count > 0 { var text: u8[2] = [typed, 0]; termcade::format_run(count, held, if typed != 0 { text[0..1] } else { text[0..0] }, out); }
        count = 1;
        held = tick.mask;
        typed = tick.typed;
    }
    if count > 0 { var text: u8[2] = [typed, 0]; termcade::format_run(count, held, if typed != 0 { text[0..1] } else { text[0..0] }, out); }
}
