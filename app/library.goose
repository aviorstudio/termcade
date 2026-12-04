namespace termcade_library;

import termcade;
import loon;
import termcade.examples.paddle.game;
import termcade.examples.downstack.game;
import termcade.examples.coil.game;
import termcade.examples.brick.game;
import termcade.examples.drift.game;
import termcade.examples.siege.game;

const COUNT = 6;

struct Entry {
    game:    termcade::GameInfo,
    summary: const u8[:],
}

struct Library {
    entries:   Entry[6],
    size:      loon::TerminalSize,
    paddle:    termcade::Arcade<paddle_rally::Game>,
    downstack: termcade::Arcade<downstack::Game>,
    coil:      termcade::Arcade<coil_run::Game>,
    brick:     termcade::Arcade<brick_circuit::Game>,
    drift:     termcade::Arcade<drift_field::Game>,
    siege:     termcade::Arcade<signal_siege::Game>,
    selected:  i32  = 0,
    playing:   bool = false,
}

fn entries() -> Entry[6] {
    return [
        Entry { paddle_rally::info(), "Paddle duel against the CPU" },
        Entry { downstack::info(), "Clear eight rows of falling blocks" },
        Entry { coil_run::info(), "Collect sparks and avoid your trail" },
        Entry { brick_circuit::info(), "Break a wall of reinforced bricks" },
        Entry { drift_field::info(), "Clear a drifting rock field" },
        Entry { signal_siege::info(), "Defend against three drone waves" },
    ];
}

fn choose<Game, Reset>(arcade: termcade::Arcade<Game>&, size: loon::TerminalSize) {
    arcade.size = size;
    arcade.high = termcade::high_score(arcade.info.id);
    termcade::restart(arcade, Reset);
}

fn enter(model: Library&) {
    match model.selected {
        0 => { choose(model.paddle, model.size, paddle_rally::reset); },
        1 => { choose(model.downstack, model.size, downstack::reset); },
        2 => { choose(model.coil, model.size, coil_run::reset); },
        3 => { choose(model.brick, model.size, brick_circuit::reset); },
        4 => { choose(model.drift, model.size, drift_field::reset); },
        _ => { choose(model.siege, model.size, signal_siege::reset); },
    }
    model.playing = true;
}

fn update_menu(model: Library&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release { return loon_terminal::LoopAction.Wait; }
            if termcade::quit_key(key) || (key.code == loon_terminal::KeyCode.Escape && key.action == loon_terminal::KeyAction.Press) {
                return loon_terminal::LoopAction.Quit;
            }
            var action = termcade::Input { action: termcade::Action.Tick, .. };
            if !termcade::event_input(key, action) { return loon_terminal::LoopAction.Wait; }
            match action.action {
                Up => { model.selected = (model.selected + COUNT - 1) % COUNT; },
                Down => { model.selected = (model.selected + 1) % COUNT; },
                Start => {
                    if action.phase != termcade::Phase.Press { return loon_terminal::LoopAction.Wait; }
                    enter(model);
                },
                _ => { return loon_terminal::LoopAction.Wait; },
            }
            return loon_terminal::LoopAction.Draw;
        },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

fn update_active<Game, Reset, Step, GameResult>(arcade: termcade::Arcade<Game>&,
    context: loon_terminal::EventLoop&, event: loon_terminal::Event, back: bool&) -> loon_terminal::LoopAction {
    let action = termcade::update_game(arcade, context, event, Reset, Step, GameResult);
    back = arcade.back_to_library;
    return action;
}

fn update(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::AppEvent<bool>,
    _text: const u8[:]) -> loon_terminal::LoopAction {
    var terminal = loon_terminal::Event.Idle;
    match event {
        Effect _ => { return loon_terminal::LoopAction.Quit; },
        Terminal input => { terminal = input.event; },
    }
    match terminal {
        Resize resize => { model.size = resize.size; },
        _ => {},
    }
    if !model.playing { return update_menu(model, terminal); }
    var back = false;
    let action = match model.selected {
        0 => update_active(model.paddle, context, terminal, back, paddle_rally::reset, paddle_rally::step, paddle_rally::result),
        1 => update_active(model.downstack, context, terminal, back, downstack::reset, downstack::step, downstack::result),
        2 => update_active(model.coil, context, terminal, back, coil_run::reset, coil_run::step, coil_run::result),
        3 => update_active(model.brick, context, terminal, back, brick_circuit::reset, brick_circuit::step, brick_circuit::result),
        4 => update_active(model.drift, context, terminal, back, drift_field::reset, drift_field::step, drift_field::result),
        _ => update_active(model.siege, context, terminal, back, signal_siege::reset, signal_siege::step, signal_siege::result),
    };
    if back {
        model.playing = false;
        return loon_terminal::LoopAction.Draw;
    }
    return action;
}

fn paint_menu(model: Library&, frame: loon::Frame&) {
    let border = loon::Style { fg: loon::Color.Indexed { 6 }, .. };
    let accent = loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. };
    let dim = loon::Style { dim: true, .. };
    let area = loon::panel(frame, frame.area, " Termcade ", border);
    loon::text(frame, area, area.x, area.y, "Library", accent);
    if area.height <= 1 { return; }
    if area.height <= 3 {
        loon::text(frame, area, area.x, area.y + 1, str("› ", model.entries[model.selected].game.name), accent);
        return;
    }
    let visible = min(COUNT, area.height - 3 - (if area.height >= COUNT + 5 { 2 } else { 0 }));
    let start = clamp(model.selected - visible + 1, 0, COUNT - visible);
    for i: i32 in visible {
        let index = start + i;
        let selected = index == model.selected;
        loon::text(frame, area, area.x, area.y + 2 + i,
            str(if selected { "› " } else { "  " }, model.entries[index].game.name),
            if selected { accent } else { loon::Style { .. } });
    }
    if area.height >= COUNT + 5 {
        loon::text(frame, area, area.x, area.y + COUNT + 3, model.entries[model.selected].summary, dim);
    }
    loon::text(frame, area, area.x, area.y + area.height - 1, "↑ ↓ Select   Enter Play   Q Quit", dim);
}

fn paint(model: Library&, frame: loon::Frame&) {
    if !model.playing { paint_menu(model, frame); return; }
    match model.selected {
        0 => { termcade::paint_arcade(model.paddle, frame, paddle_rally::draw, paddle_rally::result); },
        1 => { termcade::paint_arcade(model.downstack, frame, downstack::draw, downstack::result); },
        2 => { termcade::paint_arcade(model.coil, frame, coil_run::draw, coil_run::result); },
        3 => { termcade::paint_arcade(model.brick, frame, brick_circuit::draw, brick_circuit::result); },
        4 => { termcade::paint_arcade(model.drift, frame, drift_field::draw, drift_field::result); },
        _ => { termcade::paint_arcade(model.siege, frame, signal_siege::draw, signal_siege::result); },
    }
}

fn open() -> bool {
    termcade_platform::start_signals();
    let ok = loon_terminal::run(termcade::terminal_options()) { session =>
        const SEED: u64 = 42;
        let size = session.options.size;
        let catalog = entries();
        let ready = termcade::Screen.Ready;
        var model = Library {
            entries:   catalog, size: size,
            paddle:    termcade::new_arcade<paddle_rally::Game>(catalog[0].game, SEED, ready, true, size, paddle_rally::create),
            downstack: termcade::new_arcade<downstack::Game>(catalog[1].game, SEED, ready, true, size, downstack::create),
            coil:      termcade::new_arcade<coil_run::Game>(catalog[2].game, SEED, ready, true, size, coil_run::create),
            brick:     termcade::new_arcade<brick_circuit::Game>(catalog[3].game, SEED, ready, true, size, brick_circuit::create),
            drift:     termcade::new_arcade<drift_field::Game>(catalog[4].game, SEED, ready, true, size, drift_field::create),
            siege:     termcade::new_arcade<signal_siege::Game>(catalog[5].game, SEED, ready, true, size, signal_siege::create),
            .. };

        var context = loon_terminal::EventLoop { .. };
        loon_terminal::run_effects<bool>(session, model, context, termcade::poll_shutdown, update, paint)
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
