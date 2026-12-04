namespace drift_field;

import termcade;
import loon;
import std;

const WIDTH = 42;
const HEIGHT = 15;
const UNIT = 12;
const ROCKS = 7;
const SHOTS = 5;
let heading: termcade::Position[8] = [termcade::Position { 0, -1 }, termcade::Position { 1, -1 }, termcade::Position { 1, 0 }, termcade::Position { 1, 1 }, termcade::Position { 0, 1 }, termcade::Position { -1, 1 }, termcade::Position { -1, 0 }, termcade::Position { -1, -1 }];

struct Body {
    x:    i32 = 0,
    y:    i32 = 0,
    dx:   i32 = 0,
    dy:   i32 = 0,
    life: i32 = 0,
}

struct Game {
    ship:      Body    = Body { x: WIDTH / 2 * UNIT, y: HEIGHT / 2 * UNIT, life: 3, .. },
    rocks:     Body[7] = [Body { .. }; 7],
    shots:     Body[5] = [Body { .. }; 5],
    angle:     i32     = 0,
    cooldown:  i32     = 0,
    protected: i32     = 0,
    remaining: i32     = ROCKS,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Drift Field", controls: "Left / Right turn · Up thrust · Down brake · Space fires",
        width: WIDTH, height: HEIGHT + 1, timing: termcade::Timing.Fixed, id: "drift-field",
    };
}

fn create(seed: u64, _owner: u64) -> Game {
    var game = Game { .. };
    for i: i32 in ROCKS {
        let direction = heading[(i * 3 + (seed % 8) as i32) % 8];
        let y = if i % 2 == 0 { 1 + i / 2 } else { HEIGHT - 2 - i / 2 };
        game.rocks[i] = Body {
            x:  ((i * 11 + (seed % WIDTH) as i32) % WIDTH) * UNIT, y: y * UNIT,
            dx: direction.x, dy: direction.y, life: if i % 3 == 0 { 2 } else { 1 },
        };
    }
    game.rocks[0] = Body { x: game.ship.x, y: 1 * UNIT, dx: 0, dy: 0, life: 1 };
    return game;
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn finished(game: const Game&) -> bool { return game.remaining == 0 || game.ship.life == 0; }

fn travel(body: Body&) {
    body.x = (body.x + body.dx + WIDTH * UNIT) % (WIDTH * UNIT);
    body.y = (body.y + body.dy + HEIGHT * UNIT) % (HEIGHT * UNIT);
}

fn touches(a: const Body&, b: const Body&) -> bool {
    let x = abs(a.x - b.x);
    let y = abs(a.y - b.y);
    return min(x, WIDTH * UNIT - x) < UNIT && min(y, HEIGHT * UNIT - y) < UNIT;
}

fn fire(game: Game&, direction: termcade::Position) {
    if game.cooldown > 0 { return; }
    for i: i32 in SHOTS {
        if game.shots[i].life != 0 { continue; }
        game.shots[i] = Body { x: game.ship.x, y: game.ship.y, dx: direction.x * 6, dy: direction.y * 6, life: 30 };
        game.cooldown = 8;
        return;
    }
}

fn advance(game: Game&) {
    travel(game.ship);
    if game.cooldown > 0 { game.cooldown--; }
    if game.protected > 0 { game.protected--; }
    for i: i32 in ROCKS { if game.rocks[i].life > 0 { travel(game.rocks[i]); } }
    for shot: i32 in SHOTS {
        if game.shots[shot].life == 0 { continue; }
        travel(game.shots[shot]);
        game.shots[shot].life--;
        for rock: i32 in ROCKS {
            if game.rocks[rock].life == 0 || !touches(game.shots[shot], game.rocks[rock]) { continue; }
            game.shots[shot].life = 0;
            game.rocks[rock].life--;
            if game.rocks[rock].life == 0 { game.remaining--; }
            break;
        }
    }
    if game.protected > 0 { return; }
    for rock: i32 in ROCKS {
        if game.rocks[rock].life == 0 || !touches(game.ship, game.rocks[rock]) { continue; }
        game.ship.life--;
        game.protected = 75;
        game.ship.dx = -game.ship.dx;
        game.ship.dy = -game.ship.dy;
        return;
    }
}

fn step(game: Game&, input: termcade::Input) {
    if input.phase == termcade::Phase.Release || finished(game) { return; }
    let direction = heading[game.angle];
    match input.action {
        Left => { game.angle = (game.angle + 7) % 8; },
        Right => { game.angle = (game.angle + 1) % 8; },
        Up => {
            game.ship.dx = clamp(game.ship.dx + direction.x, -4, 4);
            game.ship.dy = clamp(game.ship.dy + direction.y, -4, 4);
        },
        Down => { game.ship.dx /= 2; game.ship.dy /= 2; },
        A => { fire(game, direction); },
        Tick => { advance(game); },
        _ => {},
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    for i: i32 in 24 { termcade::put(canvas, (i * 13 + 3) % WIDTH, (i * 7 + 2) % HEIGHT, "·", dim); }
    for rock in game.rocks {
        if rock.life > 0 {
            termcade::put(canvas, rock.x / UNIT, rock.y / UNIT, if rock.life == 2 { "◈" } else { "◇" },
                loon::Style { fg: loon::Color.Indexed { 13 }, .. });
        }
    }
    for shot in game.shots {
        if shot.life > 0 {
            termcade::put(canvas, shot.x / UNIT, shot.y / UNIT, "✦", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
        }
    }
    let ship = ["▲", "◥", "▶", "◢", "▼", "◣", "◀", "◤"];
    termcade::put(canvas, game.ship.x / UNIT, game.ship.y / UNIT, ship[game.angle],
        loon::Style { fg: loon::Color.Indexed { 14 }, dim: game.protected > 0 && game.protected % 8 < 4, .. });
    termcade::put(canvas, 0, HEIGHT, str("HULL ", game.ship.life, " · ROCKS ", game.remaining,
        if game.remaining == 0 { " · FIELD CLEAR" } else { "" }));
}

fn result(game: const Game&) -> termcade::Result { return termcade::Result { ROCKS - game.remaining, finished(game) }; }
