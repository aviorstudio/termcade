namespace signal_relay;

import termcade;
import emden;
import loon;
import std;

const WIDTH = 12;
const GOAL = 3;
const DURATION = 60 * 26;
const SHIFT_EVERY = 75;

struct Game {
    world:  emden::World<termcade::GridStores>,
    player: emden::Entity,
    beacon: emden::Entity,
    ticks:  i32 = 0,
    caught: i64 = 0,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Signal Relay", controls: "Left / Right move · Space catches the signal",
        width: WIDTH, height: 5, timing: termcade::Timing.Fixed, id: "signal-relay" };
}

fn populate(game: Game&, seed: u64) {
    let player = termcade::add(game.world, termcade::Position { 2, 1 });
    let beacon = termcade::add(game.world, termcade::Position { (seed % WIDTH) as i32, 1 });
    assert(player.status == emden::Status.Ok && beacon.status == emden::Status.Ok);
    game.player = player.entity;
    game.beacon = beacon.entity;
    game.ticks = 0;
    game.caught = 0;
}

fn create(seed: u64, owner: u64) -> Game {
    var game = Game { world: termcade::grid(owner, 2), player: emden::Entity { .. }, beacon: emden::Entity { .. }, .. };
    populate(game, seed);
    return game;
}

fn reset(game: Game&, seed: u64, owner: u64) {
    assert(emden::reset(game.world, owner) == emden::Status.Ok);
    populate(game, seed);
}

fn location(game: const Game&, entity: emden::Entity) -> termcade::Position {
    var at = termcade::Position { 0, 0 };
    assert(termcade::position(game.world, entity, at));
    return at;
}

fn shift(game: Game&, amount: i32) {
    var beacon = location(game, game.beacon);
    beacon.x = (beacon.x + amount) % WIDTH;
    assert(termcade::move(game.world, game.beacon, beacon));
}

fn step(game: Game&, input: termcade::Input) {
    if input.phase == termcade::Phase.Release || game.caught >= GOAL || game.ticks >= DURATION { return; }
    match input.action {
        Tick => {
            game.ticks++;
            if game.ticks % SHIFT_EVERY == 0 { shift(game, 1); }
        },
        Left, Right => {
            var player = location(game, game.player);
            player.x = clamp(player.x + (if input.action == termcade::Action.Right { 1 } else { -1 }), 0, WIDTH - 1);
            assert(termcade::move(game.world, game.player, player));
        },
        A => {
            if input.phase == termcade::Phase.Press && location(game, game.player).x == location(game, game.beacon).x {
                game.caught++;
                shift(game, 3);
            }
        },
        _ => {},
    }
}

fn draw(game: const Game&, canvas: termcade::Canvas&) {
    let player = location(game, game.player);
    let beacon = location(game, game.beacon);
    for x: i32 in WIDTH { termcade::put(canvas, x, 1, ".", loon::Style { dim: true, .. }); }
    termcade::put(canvas, beacon.x, 1, "*", loon::Style { fg: loon::Color.Indexed { 11 }, .. });
    termcade::put(canvas, player.x, 1, if player.x == beacon.x { "#" } else { "@" },
        loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. });
    termcade::put(canvas, 0, 3, str("Relay ", game.caught, "/", GOAL));
    termcade::put(canvas, 0, 4, str("Time ", (DURATION - game.ticks + 59) / 60, "s"));
}

fn result(game: const Game&) -> termcade::Result {
    return termcade::Result { score: game.caught, complete: game.caught >= GOAL || game.ticks >= DURATION };
}
