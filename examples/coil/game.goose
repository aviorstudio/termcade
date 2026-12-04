namespace coil_run;

import termcade;
import loon;
import std;

const WIDTH = 24;
const HEIGHT = 11;
const GOAL = 12;
const LENGTH = 3 + GOAL;
const START_X = 5;
const START_Y = HEIGHT / 2;

struct Game {
    trail: termcade::Position[15] = [termcade::Position { 0, 0 }; 15],
    fruit: termcade::Position     = termcade::Position { 0, 0 },
    dx:    i32                    = 1,
    dy:    i32                    = 0,

    turns:   termcade::Position[2] = [termcade::Position { 0, 0 }; 2],
    queued:  i32                   = 0,
    length:  i32                   = 3,
    ticks:   i32                   = 0,
    order:   u64                   = 0,
    started: bool                  = false,
    ended:   bool                  = false,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Coil Run", controls: "Arrows steer · Collect 12 sparks · Avoid the trail",
        width: WIDTH + 2, height: HEIGHT + 3, timing: termcade::Timing.Fixed, id: "coil-run",
    };
}

fn create(seed: u64, _owner: u64) -> Game {
    var game = Game { fruit: termcade::Position { START_X + 3 + (seed % 3) as i32, START_Y }, order: seed % 2147483647, .. };
    for i: i32 in game.length { game.trail[i] = termcade::Position { START_X - i, START_Y }; }
    return game;
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn same(a: termcade::Position, b: termcade::Position) -> bool { return a.x == b.x && a.y == b.y; }

fn place_fruit(game: Game&) {
    game.order = (game.order * 48271 + 1) % 2147483647;
    let start = (game.order % (WIDTH * HEIGHT)) as i32;
    for offset: i32 in WIDTH * HEIGHT {
        let slot = (start + offset) % (WIDTH * HEIGHT);
        let point = termcade::Position { slot % WIDTH, slot / WIDTH };
        var used = false;
        for i: i32 in game.length { if same(point, game.trail[i]) { used = true; break; } }
        if !used { game.fruit = point; return; }
    }
}

fn advance(game: Game&) {
    if game.queued > 0 {
        game.dx = game.turns[0].x;
        game.dy = game.turns[0].y;
        game.turns[0] = game.turns[1];
        game.queued--;
    }
    let head = termcade::Position { game.trail[0].x + game.dx, game.trail[0].y + game.dy };
    if head.x < 0 || head.x >= WIDTH || head.y < 0 || head.y >= HEIGHT { game.ended = true; return; }
    let growing = same(head, game.fruit);
    if growing { game.length++; }
    for i: i32 in game.length - 1 {
        if same(head, game.trail[i]) { game.ended = true; return; }
    }
    for offset: i32 in game.length - 1 {
        let i = game.length - 1 - offset;
        game.trail[i] = game.trail[i - 1];
    }
    game.trail[0] = head;
    if game.length == LENGTH { game.ended = true; }
    else if growing { place_fruit(game); }
}

fn step(game: Game&, input: termcade::Input) {
    if game.ended || input.phase == termcade::Phase.Release { return; }
    if input.action == termcade::Action.Tick {
        if game.started {
            game.ticks++;
            if game.ticks >= max(5, 11 - game.length / 2) { game.ticks = 0; advance(game); }
        }
        return;
    }
    let direction = match input.action {
        Left => termcade::Position { -1, 0 },
        Right => termcade::Position { 1, 0 },
        Up => termcade::Position { 0, -1 },
        Down => termcade::Position { 0, 1 },
        _ => { return; },
    };
    let previous = if game.queued == 0 { termcade::Position { game.dx, game.dy } }
        else { game.turns[game.queued - 1] };
    if direction.x == -previous.x && direction.y == -previous.y { return; }
    game.started = true;
    if !same(direction, previous) && game.queued < game.turns.len {
        game.turns[game.queued] = direction;
        game.queued++;
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    termcade::put(canvas, 0, 0, "┌────────────────────────┐", dim);
    termcade::put(canvas, 0, HEIGHT + 1, "└────────────────────────┘", dim);
    for y: i32 in HEIGHT {
        termcade::put(canvas, 0, y + 1, "│", dim);
        termcade::put(canvas, WIDTH + 1, y + 1, "│", dim);
    }
    termcade::put(canvas, 1 + game.fruit.x, 1 + game.fruit.y, "✦", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
    for i: i32 in game.length {
        let p = game.trail[i];
        termcade::put(canvas, 1 + p.x, 1 + p.y, if i == 0 { "◆" } else { "▪" },
            loon::Style { fg: loon::Color.Indexed { if i == 0 { 14 } else { 10 } }, .. });
    }
    let status: u8[>..] = if !game.started { "Arrow keys to start" }
        else { str("SPARKS ", game.length - 3, "/", GOAL) };
    termcade::put(canvas, 0, HEIGHT + 2, status);
}

fn result(game: const Game&) -> termcade::Result { return termcade::Result { game.length - 3, game.ended }; }
