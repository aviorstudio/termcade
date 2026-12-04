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
    entries:  Entry[6],
    selected: i32  = 0,
    launch:   bool = false,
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

fn update(model: Library&, _context: loon_terminal::EventLoop&, event: loon_terminal::AppEvent<bool>,
    _text: const u8[:]) -> loon_terminal::LoopAction {
    match event {
        Effect _ => { return loon_terminal::LoopAction.Quit; },
        Terminal terminal => match terminal.event {
            Key input => {
                let key = input.key;
                if key.action == loon_terminal::KeyAction.Release { return loon_terminal::LoopAction.Wait; }
                if key.code == loon_terminal::KeyCode.Escape || (key.code == loon_terminal::KeyCode.Character &&
                    ((key.modifiers.control && key.scalar == 'c') ||
                        (!key.modifiers.control && (key.scalar == 'q' || key.scalar == 'Q')))) {
                    return loon_terminal::LoopAction.Quit;
                }
                var action = termcade::Input { action: termcade::Action.Tick, .. };
                if !termcade::event_input(key, action) { return loon_terminal::LoopAction.Wait; }
                match action.action {
                    Up => { model.selected = (model.selected + COUNT - 1) % COUNT; },
                    Down => { model.selected = (model.selected + 1) % COUNT; },
                    Start => {
                        if action.phase != termcade::Phase.Press { return loon_terminal::LoopAction.Wait; }
                        model.launch = true;
                        return loon_terminal::LoopAction.Quit;
                    },
                    _ => { return loon_terminal::LoopAction.Wait; },
                }
                return loon_terminal::LoopAction.Draw;
            },
            _ => {},
        },
    }
    return loon_terminal::LoopAction.Wait;
}

fn paint(model: Library&, frame: loon::Frame&) {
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

fn browse(session: loon_native::Session&) -> bool {
    const SEED: u64 = 42;
    var model = Library { entries: entries(), .. };
    while true {
        var context = loon_terminal::EventLoop { .. };
        model.launch = false;
        session.presentation.known = false;
        if !loon_terminal::run_effects<bool>(session, model, context, termcade::poll_shutdown, update, paint) {
            return false;
        }
        if !model.launch { return true; }
        let info = model.entries[model.selected].game;
        let exit = match model.selected {
            0 => termcade::run_game<paddle_rally::Game>(session, info, SEED, true, true,
                paddle_rally::create, paddle_rally::reset, paddle_rally::step, paddle_rally::draw, paddle_rally::result),
            1 => termcade::run_game<downstack::Game>(session, info, SEED, true, true,
                downstack::create, downstack::reset, downstack::step, downstack::draw, downstack::result),
            2 => termcade::run_game<coil_run::Game>(session, info, SEED, true, true,
                coil_run::create, coil_run::reset, coil_run::step, coil_run::draw, coil_run::result),
            3 => termcade::run_game<brick_circuit::Game>(session, info, SEED, true, true,
                brick_circuit::create, brick_circuit::reset, brick_circuit::step, brick_circuit::draw, brick_circuit::result),
            4 => termcade::run_game<drift_field::Game>(session, info, SEED, true, true,
                drift_field::create, drift_field::reset, drift_field::step, drift_field::draw, drift_field::result),
            _ => termcade::run_game<signal_siege::Game>(session, info, SEED, true, true,
                signal_siege::create, signal_siege::reset, signal_siege::step, signal_siege::draw, signal_siege::result),
        };
        if exit != termcade::GameExit.Back { return exit == termcade::GameExit.Quit; }
    }
    return true;
}

fn open() -> bool {
    termcade_platform::start_signals();
    let ok = loon_terminal::run(termcade::terminal_options()) { session =>
        browse(session)
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
