namespace spark_run;

import termcade;
import emden;
import loon;
import std;

const WIDTH = 10;
const HEIGHT = 3;
const GOAL = 6;

struct Game {
    world:  emden::World<termcade::GridStores>,
    player: emden::Entity,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Spark Run", controls: "Left / Right or A / D move to the spark",
        width: WIDTH, height: HEIGHT, id: "spark-run", .. };
}

fn spawn_player(world: emden::World<termcade::GridStores>&) -> emden::Entity {
    let spawned = termcade::add(world, termcade::Position { 1, 1 });
    assert(spawned.status == emden::Status.Ok);
    return spawned.entity;
}

fn create(_seed: u64, owner: u64) -> Game {
    var game = Game { world: termcade::grid(owner, 1), player: emden::Entity { .. } };
    game.player = spawn_player(game.world);
    return game;
}

fn reset(game: Game&, _seed: u64, owner: u64) {
    assert(emden::reset(game.world, owner) == emden::Status.Ok);
    game.player = spawn_player(game.world);
}

fn player(game: const Game&) -> termcade::Position {
    var value = termcade::Position { 0, 0 };
    assert(termcade::position(game.world, game.player, value));
    return value;
}

fn step(game: Game&, input: termcade::Input) {
    if input.phase == termcade::Phase.Release { return; }
    var next = player(game);
    if next.x == GOAL { return; }
    match input.action {
        Left => { next.x = max(0, next.x - 1); },
        Right => { next.x = min(GOAL, next.x + 1); },
        _ => { return; },
    }
    assert(termcade::move(game.world, game.player, next));
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let at = player(game);
    for y: i32 in HEIGHT {
        for x: i32 in WIDTH { termcade::put(canvas, x, y, ".", loon::Style { dim: true, .. }); }
    }
    termcade::put(canvas, GOAL, 1, "*", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
    termcade::put(canvas, at.x, at.y, "@", loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. });
}

fn result(game: const Game&) -> termcade::Result {
    let won = player(game).x == GOAL;
    return termcade::Result { score: if won { 1 } else { 0 }, complete: won };
}
