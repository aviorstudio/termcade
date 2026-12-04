namespace paddle_rally;

import termcade;
import loon;
import std;

const WIDTH = 40;
const HEIGHT = 15;
const GOAL = 5;
const PADDLE = 2;

struct Game {
    player:  i32  = HEIGHT / 2,
    rival:   i32  = HEIGHT / 2,
    x:       i32  = WIDTH / 2,
    y:       i32  = HEIGHT / 2,
    dx:      i32  = -1,
    dy:      i32  = 1,
    wins:    i32  = 0,
    losses:  i32  = 0,
    ticks:   i32  = 0,
    serving: bool = true,
    returns: i64  = 0,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Paddle Rally", controls: "Up / Down move · Space serves · First to five wins",
        width: WIDTH, height: HEIGHT + 1, timing: termcade::Timing.Fixed, id: "paddle-rally",
    };
}

fn create(seed: u64, _owner: u64) -> Game {
    return Game { dy: if seed % 2 == 0 { 1 } else { -1 }, .. };
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn finished(game: const Game&) -> bool { return game.wins == GOAL || game.losses == GOAL; }

fn rally(game: Game&) {
    game.ticks++;
    if game.ticks % 12 == 0 {
        let target = if game.dx > 0 && game.x >= WIDTH / 2 { game.y } else { HEIGHT / 2 };
        game.rival = clamp(game.rival + clamp(target - game.rival, -1, 1), PADDLE, HEIGHT - PADDLE - 1);
    }
    if game.ticks % max(2, 4 - (game.returns / 4) as i32) != 0 { return; }
    if game.y + game.dy < 0 || game.y + game.dy >= HEIGHT { game.dy = -game.dy; }
    game.x += game.dx;
    game.y += game.dy;

    if game.x == 2 && game.dx < 0 && abs(game.y - game.player) <= PADDLE {
        game.dx = 1;
        game.dy = clamp(game.y - game.player, -1, 1);
        game.returns++;
    }
    if game.x == WIDTH - 3 && game.dx > 0 && abs(game.y - game.rival) <= PADDLE {
        game.dx = -1;
        game.dy = clamp(game.y - game.rival, -1, 1);
    }
    if game.x <= 0 || game.x >= WIDTH - 1 {
        if game.x <= 0 { game.losses++; }
        else { game.wins++; }
        game.x = WIDTH / 2;
        game.y = HEIGHT / 2;
        game.dx = -game.dx;
        game.dy = if (game.wins + game.losses) % 2 == 0 { 1 } else { -1 };
        game.serving = true;
    }
}

fn step(game: Game&, input: termcade::Input) {
    if input.phase == termcade::Phase.Release || finished(game) { return; }
    match input.action {
        Up => { game.player = max(PADDLE, game.player - 1); },
        Down => { game.player = min(HEIGHT - PADDLE - 1, game.player + 1); },
        A, Start => { game.serving = false; },
        Tick => { if !game.serving { rally(game); } },
        _ => {},
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    let player = loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. };
    let rival = loon::Style { fg: loon::Color.Indexed { 13 }, bold: true, .. };
    for y: i32 in HEIGHT {
        termcade::put(canvas, WIDTH / 2, y, "┆", dim);
        if abs(y - game.player) <= PADDLE { termcade::put(canvas, 1, y, "▐", player); }
        if abs(y - game.rival) <= PADDLE { termcade::put(canvas, WIDTH - 2, y, "▌", rival); }
    }
    termcade::put(canvas, game.x, game.y, "●", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
    termcade::put(canvas, 0, HEIGHT, str("YOU ", game.wins, " · CPU ", game.losses,
        if finished(game) { if game.wins == GOAL { "  MATCH WON" } else { "  MATCH LOST" } }
        else if game.serving { "  SPACE TO SERVE" } else { "  RALLY" }));
}

fn result(game: const Game&) -> termcade::Result {
    return termcade::Result { game.wins * 10 + game.returns, finished(game) };
}
