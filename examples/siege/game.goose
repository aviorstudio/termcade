namespace signal_siege;

import termcade;
import loon;
import std;

const WIDTH = 43;
const HEIGHT = 16;
const SHIP_Y = HEIGHT - 1;
const DRONES = 15;
const WAVES = 3;
const BOLTS = 6;

struct Bolt {
    x:  i32 = 0,
    y:  i32 = 0,
    dy: i32 = 0,
}

struct Game {
    drones:    bool[15] = [true; 15],
    bolts:     Bolt[6]  = [Bolt { .. }; 6],
    player:    i32      = WIDTH / 2,
    left:      i32      = 11,
    top:       i32      = 1,
    direction: i32      = 1,
    wave:      i32      = 1,
    hull:      i32      = 3,
    ticks:     i32      = 0,
    remaining: i32      = DRONES,
    order:     u64      = 0,
    score:     i64      = 0,
    ended:     bool     = false,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Signal Siege", controls: "Left / Right strafe · Space fires · Defend against three waves",
        width: WIDTH, height: HEIGHT + 1, timing: termcade::Timing.Fixed, id: "signal-siege",
    };
}

fn create(seed: u64, _owner: u64) -> Game {
    return Game { order: seed % 2147483647, .. };
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn drone(game: const Game&, i: i32) -> termcade::Position {
    let row = i / 5;
    return termcade::Position { game.left + i % 5 * 5 + (row % 2) * 2, game.top + row * 2 };
}

fn fire(game: Game&, x: i32, y: i32, dy: i32) {
    // Reserve two pulse slots for the player and four for the formation.
    let start = if dy < 0 { 0 } else { 2 };
    let count: i32 = if dy < 0 { 2 } else { BOLTS - 2 };
    for i: i32 in count {
        if game.bolts[start + i].dy == 0 {
            game.bolts[start + i] = Bolt { x, y, dy };
            return;
        }
    }
}

fn move_fleet(game: Game&) {
    for i: i32 in DRONES {
        if !game.drones[i] { continue; }
        let p = drone(game, i);
        if p.x + game.direction < 0 || p.x + game.direction >= WIDTH {
            game.direction = -game.direction;
            game.top++;
            return;
        }
    }
    game.left += game.direction;
}

fn fleet_fire(game: Game&) {
    game.order = (game.order * 48271 + 1) % 2147483647;
    let column = (game.order % 5) as i32;
    for offset: i32 in DRONES {
        let i = DRONES - 1 - offset;
        if i % 5 != column || !game.drones[i] { continue; }
        let p = drone(game, i);
        fire(game, p.x, p.y, 1);
        return;
    }
}

fn advance(game: Game&) {
    game.ticks++;
    if game.ticks % max(7, 27 - game.wave * 4 - (DRONES - game.remaining)) == 0 { move_fleet(game); }
    if game.ticks % (75 - 13 * game.wave) == 0 { fleet_fire(game); }
    if game.ticks % 3 == 0 {
        for i: i32 in BOLTS {
            var bolt = game.bolts[i];
            if bolt.dy == 0 { continue; }
            bolt.y += bolt.dy;
            if bolt.y < 0 || bolt.y > SHIP_Y { bolt.dy = 0; }
            else if bolt.dy > 0 && bolt.y == SHIP_Y && abs(bolt.x - game.player) <= 1 {
                game.hull = max(0, game.hull - 1);
                bolt.dy = 0;
            } else if bolt.dy < 0 {
                for enemy: i32 in DRONES {
                    if !game.drones[enemy] { continue; }
                    let p = drone(game, enemy);
                    if bolt.y == p.y && abs(bolt.x - p.x) <= 1 {
                        game.drones[enemy] = false;
                        game.remaining--;
                        game.score += game.wave;
                        bolt.dy = 0;
                        break;
                    }
                }
            }
            game.bolts[i] = bolt;
        }
    }
    if game.hull == 0 { game.ended = true; return; }
    if game.top + 4 >= SHIP_Y {
        for i: i32 in DRONES {
            if game.drones[i] && drone(game, i).y >= SHIP_Y { game.ended = true; return; }
        }
    }
    if game.remaining == 0 {
        if game.wave == WAVES { game.ended = true; return; }
        game.wave++;
        game.left = 11;
        game.top = game.wave;
        game.direction = 1;
        game.drones = [true; 15];
        game.remaining = DRONES;
        game.bolts = [Bolt { .. }; 6];
        game.ticks = 0;
    }
}

fn step(game: Game&, input: termcade::Input) {
    if game.ended || input.phase == termcade::Phase.Release { return; }
    match input.action {
        Left => { game.player = max(1, game.player - 1); },
        Right => { game.player = min(WIDTH - 2, game.player + 1); },
        A => { fire(game, game.player, SHIP_Y, -1); },
        Tick => { advance(game); },
        _ => {},
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    for x: i32 in WIDTH { termcade::put(canvas, x, SHIP_Y, "─", dim); }
    for i: i32 in DRONES {
        if !game.drones[i] { continue; }
        let p = drone(game, i);
        termcade::put(canvas, p.x, p.y, if i / 5 == 0 { "◈" } else { "⌄" },
            loon::Style { fg: loon::Color.Indexed { (13 - i / 5) as u8 }, bold: true, .. });
    }
    for bolt in game.bolts {
        if bolt.dy != 0 {
            termcade::put(canvas, bolt.x, bolt.y, if bolt.dy < 0 { "│" } else { "•" },
                loon::Style { fg: loon::Color.Indexed { if bolt.dy < 0 { 14 } else { 9 } }, .. });
        }
    }
    termcade::put(canvas, game.player - 1, SHIP_Y, "╾▲╼", loon::Style { fg: loon::Color.Indexed { 14 }, .. });
    termcade::put(canvas, 0, HEIGHT, str("WAVE ", game.wave, "/", WAVES, " · HULL ", game.hull,
        if game.ended && game.remaining == 0 { " · SIGNAL SECURE" } else { "" }));
}

fn result(game: const Game&) -> termcade::Result { return termcade::Result { game.score, game.ended }; }
