import termcade from "..";
import loon from "nicodes/loon@aaba7d3ae31c7530b1ee6b6d7e8d62ef8b24fceb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.coil.game;
import std;
import os;

struct Counter { ticks: i32 = 0, moves: i32 = 0 }

fn step(counter: Counter&, input: termcade::Input) {
    if input.action == termcade::Action.Tick { counter.ticks++; }
    if input.action == termcade::Action.Right && input.phase == termcade::Phase.Press { counter.moves++; }
}

fn result(counter: const Counter&) -> termcade::Result {
    return termcade::Result { score: counter.moves, complete: counter.moves == 2 };
}

fn main() {
    let info = termcade::GameInfo { name: "Fixture", controls: "Right", width: 10, height: 3, timing: termcade::Timing.Fixed };
    var input = termcade::Input { action: termcade::Action.Tick, .. };
    assert(termcade::event_input(loon_terminal::Key { code: loon_terminal::KeyCode.Right,
        action: loon_terminal::KeyAction.Release, .. }, input));
    assert(input.action == termcade::Action.Right && input.phase == termcade::Phase.Release);

    var app = termcade::Arcade<Counter> { info: info, game: Counter { .. }, seed: 42, screen: termcade::Screen.Playing, .. };
    for wake in 125 { termcade::tick(app, (wake + 1) * 8000000, result, step); }
    assert(app.game.ticks == 60);
    termcade::tick(app, 9000000000, result, step);
    assert(app.game.ticks == 65);

    var counter = Counter { .. };
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(counter, "right\ntick right right", report, offset, step, result));
    assert(report.complete && report.score == 2 && counter.ticks == 1);
    assert(!termcade::replay(counter, "right nope", report, offset, step, result));
    assert(offset == 6);

    var world = termcade::grid(1, 1);
    let entity = termcade::add(world, termcade::Position { 2, 3 });
    assert(entity.status == emden::Status.Ok);
    expect_move(world, entity.entity);
    assert(emden::reset(world, 2) == emden::Status.Ok);
    var position = termcade::Position { 0, 0 };
    assert(!termcade::position(world, entity.entity, position));
    check_queued_turns();
    write_stdout("Termcade unit checks passed\n");
}

fn expect_move(world: emden::World<termcade::GridStores>&, entity: emden::Entity) {
    var at = termcade::Position { 0, 0 };
    assert(termcade::position(world, entity, at) && at.x == 2 && at.y == 3);
    assert(termcade::move(world, entity, termcade::Position { 5, 3 }));
    assert(termcade::position(world, entity, at) && at.x == 5 && at.y == 3);
}

fn check_queued_turns() {
    var coil = coil_run::create(42, 1);
    coil_run::step(coil, termcade::Input { action: termcade::Action.Up, .. });
    coil_run::step(coil, termcade::Input { action: termcade::Action.Left, .. });
    for _ in 10 { coil_run::step(coil, termcade::Input { action: termcade::Action.Tick, .. }); }
    assert(coil.trail[0] == termcade::Position { 5, 4 });
    for _ in 10 { coil_run::step(coil, termcade::Input { action: termcade::Action.Tick, .. }); }
    assert(coil.trail[0] == termcade::Position { 4, 4 });
}
