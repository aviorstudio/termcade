namespace downstack;

import termcade;
import loon;
import std;

const WIDTH = 10;
const HEIGHT = 16;
const PIECES = 6;
const GOAL = 8;
let pieces: termcade::Position[4][6] = [
    [termcade::Position { -1, 0 }, termcade::Position { 0, 0 }, termcade::Position { 1, 0 }, termcade::Position { 2, 0 }],
    [termcade::Position { -1, 0 }, termcade::Position { 0, 0 }, termcade::Position { 0, 1 }, termcade::Position { 1, 1 }],
    [termcade::Position { 0, 0 }, termcade::Position { 1, 0 }, termcade::Position { 0, 1 }, termcade::Position { 1, 1 }],
    [termcade::Position { -1, 0 }, termcade::Position { 0, 0 }, termcade::Position { 1, 0 }, termcade::Position { 0, 1 }],
    [termcade::Position { -1, 0 }, termcade::Position { 0, 0 }, termcade::Position { 1, 0 }, termcade::Position { 1, 1 }],
    [termcade::Position { 0, 0 }, termcade::Position { 1, 0 }, termcade::Position { 0, 1 }, termcade::Position { 0, 0 }],
];
let colors: u8[6] = [14, 12, 11, 13, 9, 10];

struct Game {
    board: i32[160] = [0; 160],
    x:     i32      = WIDTH / 2 - 1,
    y:     i32      = 0,
    turn:  i32      = 0,
    piece: i32      = 0,
    next:  i32      = 1,
    order: u64      = 0,
    ticks: i32      = 0,
    lines: i32      = 0,
    score: i64      = 0,
    ended: bool     = false,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo {
        name:  "Downstack", controls: "Left / Right move · Up or X rotate · Down soft drop · Space drop",
        width: 39, height: HEIGHT + 2, timing: termcade::Timing.Fixed, id: "downstack",
    };
}

fn roll(game: Game&) -> i32 {
    game.order = (game.order * 48271 + 1) % 2147483647;
    return (game.order % PIECES) as i32;
}

fn create(seed: u64, _owner: u64) -> Game {
    var game = Game { order: seed % 2147483647, .. };
    game.piece = roll(game);
    game.next = roll(game);
    return game;
}

fn reset(game: Game&, seed: u64, owner: u64) { game = create(seed, owner); }

fn cell(piece: i32, turn: i32, index: i32) -> termcade::Position {
    let p = pieces[piece][index];
    if piece == 2 { return p; }
    return match turn {
        1 => termcade::Position { -p.y, p.x },
        2 => termcade::Position { -p.x, -p.y },
        3 => termcade::Position { p.y, -p.x },
        _ => p,
    };
}

fn count(piece: i32) -> i32 { return if piece == 5 { 3 } else { 4 }; }

fn fits(game: const Game&, x: i32, y: i32, turn: i32) -> bool {
    for i: i32 in count(game.piece) {
        let p = cell(game.piece, turn, i);
        let column = x + p.x;
        let row = y + p.y;
        if column < 0 || column >= WIDTH || row >= HEIGHT { return false; }
        if row >= 0 && game.board[row * WIDTH + column] != 0 { return false; }
    }
    return true;
}

fn clear_lines(game: Game&) -> i32 {
    var cleared: i32 = 0;
    var target:  i32 = HEIGHT - 1;
    for offset: i32 in HEIGHT {
        let row = HEIGHT - 1 - offset;
        var full = true;
        for x: i32 in WIDTH { if game.board[row * WIDTH + x] == 0 { full = false; break; } }
        if full { cleared++; continue; }
        for x: i32 in WIDTH { game.board[target * WIDTH + x] = game.board[row * WIDTH + x]; }
        target--;
    }
    while target >= 0 {
        for x: i32 in WIDTH { game.board[target * WIDTH + x] = 0; }
        target--;
    }
    return cleared;
}

fn land(game: Game&) {
    for i: i32 in count(game.piece) {
        let p = cell(game.piece, game.turn, i);
        if game.y + p.y < 0 { game.ended = true; return; }
    }
    for i: i32 in count(game.piece) {
        let p = cell(game.piece, game.turn, i);
        game.board[(game.y + p.y) * WIDTH + game.x + p.x] = game.piece + 1;
    }
    let cleared = clear_lines(game);
    game.lines += cleared;
    game.score += 1 + (cleared * cleared * 10) as i64;
    game.piece = game.next;
    game.next = roll(game);
    game.x = WIDTH / 2 - 1;
    game.y = 0;
    game.turn = 0;
    game.ticks = 0;
    game.ended = game.lines >= GOAL || !fits(game, game.x, game.y, game.turn);
}

fn lower(game: Game&) {
    if fits(game, game.x, game.y + 1, game.turn) { game.y++; }
    else { land(game); }
}

fn step(game: Game&, input: termcade::Input) {
    if game.ended || input.phase == termcade::Phase.Release { return; }
    match input.action {
        Left, Right => {
            let direction: i32 = if input.action == termcade::Action.Left { -1 } else { 1 };
            let x = game.x + direction;
            if fits(game, x, game.y, game.turn) { game.x = x; }
        },
        Up, B => {
            let turn = (game.turn + 1) % 4;
            let kicks: i32[5] = [0, -1, 1, -2, 2];
            for nudge in kicks {
                if fits(game, game.x + nudge, game.y, turn) {
                    game.x += nudge;
                    game.turn = turn;
                    break;
                }
            }
        },
        Down => { lower(game); },
        A => {
            if input.phase != termcade::Phase.Press { return; }
            while fits(game, game.x, game.y + 1, game.turn) { game.y++; }
            land(game);
        },
        Tick => {
            game.ticks++;
            if game.ticks >= max(8, 34 - 3 * game.lines) { game.ticks = 0; lower(game); }
        },
        _ => {},
    }
}

fn tile(canvas: termcade::Canvas&, x: i32, y: i32, piece: i32) {
    termcade::put(canvas, x, y, "██", loon::Style { fg: loon::Color.Indexed { colors[piece] }, .. });
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let dim = loon::Style { dim: true, .. };
    for y: i32 in HEIGHT {
        termcade::put(canvas, 0, y, "│", dim);
        termcade::put(canvas, WIDTH * 2 + 1, y, "│", dim);
        for x: i32 in WIDTH {
            let piece = game.board[y * WIDTH + x];
            if piece > 0 { tile(canvas, 1 + x * 2, y, piece - 1); }
            else { termcade::put(canvas, 1 + x * 2, y, "· ", dim); }
        }
    }
    if !game.ended {
        var ghost = game.y;
        while fits(game, game.x, ghost + 1, game.turn) { ghost++; }
        for i: i32 in count(game.piece) {
            let p = cell(game.piece, game.turn, i);
            termcade::put(canvas, 1 + (game.x + p.x) * 2, ghost + p.y, "░░", dim);
            tile(canvas, 1 + (game.x + p.x) * 2, game.y + p.y, game.piece);
        }
    }
    termcade::put(canvas, 24, 1, "NEXT", dim);
    for i: i32 in count(game.next) {
        let p = cell(game.next, 0, i);
        tile(canvas, 26 + p.x * 2, 3 + p.y, game.next);
    }
    termcade::put(canvas, 24, 7, str("LINES ", game.lines, "/", GOAL));
    if game.ended {
        termcade::put(canvas, 24, 9, if game.lines >= GOAL { "STACK CLEAR" } else { "TOPPED OUT" });
    }
    termcade::put(canvas, 0, HEIGHT, "└────────────────────┘", dim);
}

fn result(game: const Game&) -> termcade::Result { return termcade::Result { game.score, game.ended }; }
