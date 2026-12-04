namespace brick_circuit;

import termcade;
import loon;
import std;

const WIDTH = 38;
const HEIGHT = 15;
const COLUMNS = 9;
const ROWS = 4;
const BOTTOM = HEIGHT - 2;

struct Game {
    bricks:    i32[36] = [0; 36],
    paddle:    i32     = WIDTH / 2,
    x:         i32     = WIDTH / 2,
    y:         i32     = BOTTOM - 1,
    dx:        i32     = 1,
    dy:        i32     = -1,
    ticks:     i32     = 0,
    remaining: i32     = ROWS * COLUMNS,
    lives:     i32     = 3,
    score:     i64     = 0,
    serving:   bool    = true,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Brick Circuit", controls: "Left / Right move · Space launches · Purple bricks take two hits",
        width: WIDTH, height: HEIGHT + 1, timing: termcade::Timing.Fixed, id: "brick-circuit",
    };
}

fn create(seed: u64, _owner: u64) -> Game {
    var game = Game { dx: if seed % 2 == 0 { 1 } else { -1 }, .. };
    for i: i32 in ROWS * COLUMNS {
        game.bricks[i] = if (i / COLUMNS + i % COLUMNS + (seed % 3) as i32) % 3 == 0 { 2 } else { 1 };
    }
    return game;
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn finished(game: const Game&) -> bool { return game.remaining == 0 || game.lives == 0; }

fn advance(game: Game&) {
    game.ticks++;
    if game.ticks < max(3, 6 - (game.score / 12) as i32) { return; }
    game.ticks = 0;
    if game.x + game.dx <= 0 || game.x + game.dx >= WIDTH - 1 { game.dx = -game.dx; }
    if game.y + game.dy < 0 { game.dy = 1; }
    let x = game.x + game.dx;
    let y = game.y + game.dy;

    if y > 0 && y <= ROWS {
        let brick = (y - 1) * COLUMNS + (x - 1) / 4;
        if game.bricks[brick] > 0 {
            game.bricks[brick]--;
            if game.bricks[brick] == 0 { game.remaining--; game.score++; }
            game.dy = -game.dy;
            return;
        }
    }
    if y == BOTTOM && abs(x - game.paddle) <= 3 {
        game.dy = -1;
        let aim = clamp(x - game.paddle, -1, 1);
        if aim != 0 { game.dx = aim; }
        return;
    }
    if y >= HEIGHT {
        game.lives--;
        game.serving = true;
        game.x = game.paddle;
        game.y = BOTTOM - 1;
        game.dy = -1;
        return;
    }
    game.x = x;
    game.y = y;
}

fn step(game: Game&, input: termcade::Input) {
    if input.phase == termcade::Phase.Release || finished(game) { return; }
    match input.action {
        Left, Right => {
            let direction: i32 = if input.action == termcade::Action.Left { -2 } else { 2 };
            game.paddle = clamp(game.paddle + direction, 4, WIDTH - 5);
            if game.serving { game.x = game.paddle; }
        },
        A, Start => { game.serving = false; },
        Tick => { if !game.serving { advance(game); } },
        _ => {},
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    for y: i32 in HEIGHT {
        termcade::put(canvas, 0, y, "│", dim);
        termcade::put(canvas, WIDTH - 1, y, "│", dim);
    }
    for i: i32 in ROWS * COLUMNS {
        let durability = game.bricks[i];
        if durability > 0 {
            termcade::put(canvas, 1 + i % COLUMNS * 4, 1 + i / COLUMNS,
                if durability == 2 { "▓▓▓▓" } else { "████" },
                loon::Style { fg: loon::Color.Indexed { if durability == 2 { 13 } else { (10 + i / COLUMNS) as u8 } }, .. });
        }
    }
    termcade::put(canvas, game.paddle - 3, BOTTOM, "╺━━━━━╸", loon::Style { fg: loon::Color.Indexed { 14 }, .. });
    termcade::put(canvas, game.x, game.y, "●", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
    termcade::put(canvas, 0, HEIGHT, str("BALLS ", game.lives, " · BRICKS ", game.remaining,
        if game.remaining == 0 { " · CLEAR" }
        else if game.serving && game.lives > 0 { " · SPACE TO LAUNCH" }
        else { "" }));
}

fn result(game: const Game&) -> termcade::Result { return termcade::Result { game.score, finished(game) }; }
