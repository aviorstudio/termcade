namespace termcade;

import emden;
import loon;
import os;
import std;

enum Action { Left, Right, Up, Down, A, B, Start, Tick }
enum Phase { Press, Repeat, Release }
enum Timing { Turn, Fixed }

struct Input { action: Action, phase: Phase = Phase.Press }
struct Result { score: i64 = 0, complete: bool = false }
struct GameInfo {
    name:     const u8[:],
    controls: const u8[:],
    width:    i32,
    height:   i32,
    timing:   Timing      = Timing.Turn,
    id:       const u8[:] = "",
}

struct Canvas {
    area:  loon::Rect,
    frame: loon::Frame&,
}

fn valid(info: GameInfo) -> bool {
    if info.id.len > 48 { return false; }
    for byte in info.id {
        if (byte < 'a' || byte > 'z') && (byte < '0' || byte > '9') && byte != '-' { return false; }
    }
    return info.name.len > 0 && info.name.len <= 80 && info.controls.len <= 160
        && info.width > 0 && info.width <= 200 && info.height > 0 && info.height <= 120;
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

fn put(canvas: Canvas&, x: i32, y: i32, glyph: const u8[:], style: loon::Style = loon::Style { .. }) {
    if x < 0 || y < 0 || x >= canvas.area.width || y >= canvas.area.height { return; }
    loon::text(canvas.frame, canvas.area, canvas.area.x + x, canvas.area.y + y, glyph, style);
}

// A small Emden world for games that only need position components. Games
// with more components can declare an Emden schema of their own.
struct Position { x: i32, y: i32 }
struct GridStores { position: emden::Store<Position> }

fn grid(owner: u64, capacity: i32) -> emden::World<GridStores> {
    return emden::world<GridStores>(owner, capacity) {
        GridStores { emden::store<Position>(capacity, capacity) }
    };
}

fn add(world: emden::World<GridStores>&, position: Position) -> emden::Outcome {
    return emden::spawn(world, GridStoresInit { position });
}

struct GridStoresInit { position: Position }

fn position(world: const emden::World<GridStores>&, entity: emden::Entity, value: Position&) -> bool {
    return emden::read(world, world.stores.position, entity, value) == emden::Status.Ok;
}

fn move(world: emden::World<GridStores>&, entity: emden::Entity, next: Position) -> bool {
    return emden::replace(world, world.stores.position, entity, next) == emden::Status.Ok;
}

fn action(token: const u8[:], value: Action&) -> bool {
    let names = ["left", "right", "up", "down", "a", "b", "start", "tick"];
    let actions = [Action.Left, Action.Right, Action.Up, Action.Down, Action.A, Action.B, Action.Start, Action.Tick];
    for name, index in names {
        if name == token { value = actions[index]; return true; }
    }
    return false;
}

fn replay<Game, Step, GameResult>(game: Game&, input: const u8[:], result: Result&, error_at: i64&) -> bool {
    var start = 0;
    while start < input.len {
        if input[start] <= ' ' { start++; continue; }
        var end = start + 1;
        while end < input.len && input[end] > ' ' { end++; }
        var next = Action.Tick;
        if !action(input[start..end], next) { error_at = start; return false; }
        if !GameResult(game).complete { Step(game, Input { action: next, .. }); }
        start = end;
    }
    result = GameResult(game);
    return true;
}
