namespace starter;

import termcade;
import loon;
import std;

const WIDTH = 64;
const HEIGHT = 36;
const GOAL = 6;
const SPEED = 24;
let orbs: i32[2][6] = [[10, 8], [54, 8], [54, 28], [10, 28], [32, 18], [32, 6]];

struct Game {
    fx:    termcade::Fx,
    x:     i32 = 30 * 16,
    y:     i32 = 16 * 16,
    taken: i32 = 0,
    ticks: i32 = 0,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Starter", controls: "Arrows / WASD move · collect every orb",
        width: WIDTH, height: HEIGHT, id: "starter", fit: termcade::Fit.Board, max_zoom: 2,
        // Layer 0 is the exact scene; layer 1 draws finer Braille sparks over it.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. }, termcade::LayerSpec { .. }, termcade::LayerSpec { .. }],
        layer_count: 2, pause_key: true };
}

fn create(seed: u64, owner: u64) -> Game { return Game { fx: termcade::fx_create(seed, owner), .. }; }
fn reset(game: Game&, seed: u64, owner: u64) {
    termcade::fx_reset(game.fx, seed, owner);
    game.x = 30 * 16;
    game.y = 16 * 16;
    game.taken = 0;
    game.ticks = 0;
}

fn step(game: Game&, input: termcade::Input) {
    if !termcade::fx_update(game.fx) || game.taken >= GOAL { return; }
    game.ticks++;
    // Positions are 1/16 pixel integers, so replays stay exact on every platform.
    if termcade::down(input, termcade::Button.Left) { game.x -= SPEED; }
    if termcade::down(input, termcade::Button.Right) { game.x += SPEED; }
    if termcade::down(input, termcade::Button.Up) { game.y -= SPEED; }
    if termcade::down(input, termcade::Button.Down) { game.y += SPEED; }
    game.x = clamp(game.x, 0, (WIDTH - 4) * 16);
    game.y = clamp(game.y, 0, (HEIGHT - 4) * 16);
    let orb = orbs[game.taken];
    if abs(game.x / 16 - orb[0]) < 4 && abs(game.y / 16 - orb[1]) < 4 {
        game.taken++;
        termcade::fx_emit(game.fx, orb[0] + 1.5, orb[1] + 1.5,
            termcade::Burst { count: 40, color: 0xffd166, speed: 1.4, life: 36, gravity: 0.03, .. });
        termcade::fx_shake(game.fx, 1.0, 8);
    }
}

fn draw(game: const Game&, c: termcade::Canvas&) {
    let dx, dy = termcade::shake_offset(game.fx);
    c.dx = dx;
    c.dy = dy;
    termcade::gradient(c, 0, 0, WIDTH, HEIGHT, termcade::rgb(0x141a33), termcade::rgb(0x0a0d1c));
    if game.taken < GOAL {
        let orb = orbs[game.taken];
        let pulse = ((c.ms / 120) % 2) as i32;
        termcade::fill_rect(c, orb[0] - pulse, orb[1] - pulse, 4 + pulse * 2, 4 + pulse * 2, termcade::rgba(0xffd166, 90));
        termcade::fill_rect(c, orb[0], orb[1], 4, 4, termcade::rgb(0xffd166));
    }
    termcade::fill_rect(c, game.x / 16 + 1, game.y / 16 + 1, 4, 4, termcade::rgba(0x000000, 120));
    termcade::fill_rect(c, game.x / 16, game.y / 16, 4, 4, termcade::rgb(0x7ce8ff));
    termcade::fill_rect(c, game.x / 16, game.y / 16, 4, 1, termcade::rgb(0xe6fbff));
    var sparks = termcade::layer(c, 1);
    termcade::fx_draw_particles(game.fx, sparks);
    c.dx = 0;
    c.dy = 0;
    termcade::text_px_shadow(c, 3, 3, str(game.taken), termcade::rgb(0xf4f6ff), termcade::rgb(0x000000), 2);
    termcade::label(c, 3, HEIGHT - 3, str("orbs ", game.taken, "/", GOAL), termcade::label_color(0x8a93b8));
    if game.taken >= GOAL { termcade::text_px_centered(c, WIDTH / 2, 14, "ALL CLEAR", termcade::rgb(0xffd166), 2); }
}

fn result(game: const Game&) -> termcade::Result {
    return termcade::Result { score: game.taken, complete: game.taken >= GOAL, .. };
}
