namespace termcade;

import .game;
import .platform;
import .scores;
import loon;
import os;
import std;

enum Screen { Arcade, Ready, Playing, Paused, Finished }
let controls = [Action.Left, Action.Right, Action.Up, Action.Down, Action.A, Action.B, Action.Start];
const GAME_TIMER = 1;

struct Arcade<Game> {
    info:            GameInfo,
    game:            Game,
    seed:            u64,
    owner:           u64 = 1,
    screen:          Screen,
    from_library:    bool               = false,
    back_to_library: bool               = false,
    size:            loon::TerminalSize = loon::TerminalSize { 80, 24 },
    previous_ns:     i64                = 0,
    tick_remainder:  i64                = 0,
    held:            bool[7]            = [false; 7],
    clock_running:   bool               = false,
    focus_paused:    bool               = false,
    high:            HighScore          = HighScore { .. },
}

fn event_input(key: loon_terminal::Key, input: Input&) -> bool {
    if key.modifiers.control || key.modifiers.alt || key.modifiers.super_key { return false; }
    let action = match key.code {
        Left => Action.Left,
        Right => Action.Right,
        Up => Action.Up,
        Down => Action.Down,
        Enter => Action.Start,
        Character => match key.scalar {
            'a', 'A' => Action.Left,
            'd', 'D' => Action.Right,
            'w', 'W' => Action.Up,
            's', 'S' => Action.Down,
            ' ', 'z', 'Z' => Action.A,
            'x', 'X' => Action.B,
            _ => { return false; },
        },
        _ => { return false; },
    };
    let phase = match key.action { Press => Phase.Press, Repeat => Phase.Repeat, Release => Phase.Release };
    input = Input { action, phase };
    return true;
}

fn quit_key(key: loon_terminal::Key) -> bool {
    return key.action == loon_terminal::KeyAction.Press && key.code == loon_terminal::KeyCode.Character
        && !key.modifiers.alt && !key.modifiers.super_key
        && (if key.modifiers.control { key.scalar == 'c' || key.scalar == 'C' }
            else { key.scalar == 'q' || key.scalar == 'Q' });
}

fn fits(info: GameInfo, size: loon::TerminalSize) -> bool {
    return size.width >= info.width + 2 && size.height >= info.height + 5;
}

fn set_screen<Game, Step>(app: Arcade<Game>&, screen: Screen) {
    if app.screen == Screen.Playing && app.info.timing == Timing.Fixed {
        for action, index in controls {
            if app.held[index] { Step(app.game, Input { action, Phase.Release }); }
        }
    }
    app.held = [false; 7];
    app.screen = screen;
    app.previous_ns = clock_ns();
    app.tick_remainder = 0;
    app.focus_paused = false;
}

fn restart<Game, Reset>(app: Arcade<Game>&) {
    app.owner += 1;
    app.back_to_library = false;
    Reset(app.game, app.seed, app.owner);
    app.held = [false; 7];
    app.screen = if app.from_library { Screen.Ready }
        else if fits(app.info, app.size) { Screen.Playing }
        else { Screen.Paused };
    app.previous_ns = clock_ns();
    app.tick_remainder = 0;
    app.focus_paused = false;
}

fn finish<Game, GameResult, Step>(app: Arcade<Game>&) {
    let result = GameResult(app.game);
    if result.complete {
        record_score(app.high, app.info.id, result.score);
        set_screen(app, Screen.Finished, Step);
    }
}

fn tick<Game, GameResult, Step>(app: Arcade<Game>&, now: i64) -> loon_terminal::LoopAction {
    if app.screen != Screen.Playing || app.info.timing != Timing.Fixed || !fits(app.info, app.size) {
        return loon_terminal::LoopAction.Wait;
    }
    // Keep exact 60 Hz time in fractional nanoseconds, with at most five steps per wake.
    let elapsed = clamp(now - app.previous_ns, 0, 100000000);
    app.previous_ns = now;
    let credit = app.tick_remainder + elapsed * 60;
    let count = min(5, credit / 1000000000);
    app.tick_remainder = credit % 1000000000;
    if count == 0 { return loon_terminal::LoopAction.Wait; }
    for _ in count {
        Step(app.game, Input { action: Action.Tick, .. });
        finish(app, GameResult, Step);
        if app.screen == Screen.Finished { break; }
    }
    return loon_terminal::LoopAction.Draw;
}

fn handle_key<Game, Reset, Step, GameResult>(app: Arcade<Game>&, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    if quit_key(key) { return loon_terminal::LoopAction.Quit; }
    let press = key.action == loon_terminal::KeyAction.Press
        && !key.modifiers.control && !key.modifiers.alt && !key.modifiers.super_key;
    if press && key.code == loon_terminal::KeyCode.Escape {
        match app.screen {
            Arcade => { return loon_terminal::LoopAction.Quit; },
            Playing => { set_screen(app, Screen.Paused, Step); },
            Ready, Paused, Finished => {
                if app.from_library {
                    app.back_to_library = true;
                    return loon_terminal::LoopAction.Quit;
                }
                set_screen(app, Screen.Arcade, Step);
            },
        }
        return loon_terminal::LoopAction.Draw;
    }
    if press && key.code == loon_terminal::KeyCode.Character && app.screen != Screen.Arcade
        && (key.scalar == 'r' || key.scalar == 'R') {
        restart(app, Reset);
        return loon_terminal::LoopAction.Draw;
    }
    if press && key.code == loon_terminal::KeyCode.Enter {
        match app.screen {
            Arcade, Finished => { restart(app, Reset); return loon_terminal::LoopAction.Draw; },
            Paused => {
                if !fits(app.info, app.size) { return loon_terminal::LoopAction.Wait; }
                set_screen(app, Screen.Playing, Step);
                return loon_terminal::LoopAction.Draw;
            },
            Ready, Playing => {},
        }
    }
    if (app.screen != Screen.Playing && app.screen != Screen.Ready) || !fits(app.info, app.size) {
        return loon_terminal::LoopAction.Wait;
    }
    var input = Input { action: Action.Tick, .. };
    if !event_input(key, input) { return loon_terminal::LoopAction.Wait; }
    if input.phase == Phase.Release && (app.screen == Screen.Ready || app.info.timing == Timing.Turn) {
        return loon_terminal::LoopAction.Wait;
    }
    let starting = app.screen == Screen.Ready;
    if starting { set_screen(app, Screen.Playing, Step); }
    for action, index in controls {
        if action == input.action { app.held[index] = input.phase != Phase.Release; break; }
    }
    Step(app.game, input);
    finish(app, GameResult, Step);
    if starting || app.screen == Screen.Finished || app.info.timing == Timing.Turn { return loon_terminal::LoopAction.Draw; }
    // The fixed timer paints the next frame after any queued gameplay inputs.
    return loon_terminal::LoopAction.Wait;
}

fn update_game<Game, Reset, Step, GameResult>(app: Arcade<Game>&, context: loon_terminal::EventLoop&,
    event: loon_terminal::Event) -> loon_terminal::LoopAction {
    var action = loon_terminal::LoopAction.Wait;
    match event {
        Key key => { action = handle_key(app, key.key, Reset, Step, GameResult); },
        Tick _ => { action = tick(app, clock_ns(), GameResult, Step); },
        Resize resize => {
            app.size = resize.size;
            if app.screen == Screen.Playing && !fits(app.info, app.size) { set_screen(app, Screen.Paused, Step); }
            action = loon_terminal::LoopAction.Draw;
        },
        Focus focus => {
            if !focus.focused && app.screen == Screen.Playing {
                set_screen(app, Screen.Paused, Step);
                app.focus_paused = true;
                action = loon_terminal::LoopAction.Draw;
            }
        },
        _ => {},
    }
    let running = action != loon_terminal::LoopAction.Quit && app.screen == Screen.Playing
        && app.info.timing == Timing.Fixed && fits(app.info, app.size);
    if running != app.clock_running {
        if running {
            app.previous_ns = clock_ns();
            loon_terminal::set_timer(context, GAME_TIMER, 8, true);
        } else { loon_terminal::cancel_timer(context, GAME_TIMER); }
        app.clock_running = running;
    }
    return action;
}

fn paint_arcade<Game, Paint, GameResult>(app: Arcade<Game>&, frame: loon::Frame&) {
    let area = loon::panel(frame, frame.area, " Termcade ", loon::Style { fg: loon::Color.Indexed { 6 }, .. });
    let accent = loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. };
    let muted = loon::Style { dim: true, .. };
    if app.screen == Screen.Arcade {
        loon::text(frame, area, area.x, area.y, app.info.name, accent);
        loon::text(frame, area, area.x, area.y + 2, "Enter Play   Q Quit");
        return;
    }

    let state = GameResult(app.game);
    let headline = str(app.info.name, "  Score ", state.score);
    let width = min(area.width, max(app.info.width, 68));
    let height = app.info.height + 3;
    let x = area.x + (area.width - width) / 2;
    let y = area.y + max(0, (area.height - height) / 2);
    loon::text(frame, area, x, y, headline, accent);
    let record: u8[>..] = if app.high.failed { "Score save unavailable" } else { str("Best ", app.high.value) };
    let record_width = loon::text_width(record) as i32;
    if loon::text_width(headline) + record_width + 3 <= width {
        loon::text(frame, area, x + width - record_width, y, record, muted);
    }
    if !fits(app.info, loon::TerminalSize { frame.area.width, frame.area.height }) {
        loon::text(frame, area, x, y + 1, str("Resize to ", app.info.width + 2, "×", app.info.height + 5, " to play"), accent);
        loon::text(frame, area, x, y + 2, "Esc Back   Q Quit", muted);
        return;
    }

    let back: const u8[:] = if app.from_library { "Esc library" } else { "Esc back" };
    let status: u8[>..] = match app.screen {
        Ready => str("Ready · Use a game key to start · ", back),
        Paused => str(if app.focus_paused { "Paused · Focus lost · " } else { "Paused · " },
            "Enter resume · ", back),
        Finished => str("Game complete · R replay · ", back),
        _ => str("Esc pause · R restart · Q quit"),
    };
    loon::text(frame, area, x, y + 1, status, if app.screen == Screen.Playing { muted } else { accent });
    let playfield = loon::Rect { x, y + 2, app.info.width, app.info.height };
    var canvas = Canvas { playfield, frame };
    Paint(app.game, canvas);
    loon::text(frame, area, x, y + app.info.height + 2, app.info.controls);
}

fn terminal_options() -> loon::TerminalOptions {
    var options = loon_terminal::options();
    options.input = loon::InputModes { focus: true, extended_keys: true, .. };
    return options;
}

fn poll_shutdown() -> loon_terminal::EffectCompletion<bool> {
    return if termcade_platform::interrupted() { loon_terminal::EffectCompletion<bool>.Ready { true } }
        else { loon_terminal::EffectCompletion<bool>.Pending };
}

fn new_arcade<Game, Create>(info: GameInfo, seed: u64, screen: Screen, from_library: bool, size: loon::TerminalSize) -> Arcade<Game> {
    return Arcade<Game> { info: info, game: Create(seed, 1), seed: seed,
        screen: screen, from_library: from_library, size: size, previous_ns: clock_ns(), high: (if from_library { HighScore { .. } } else { high_score(info.id) }), .. };
}

fn play<Game, Create, Reset, Step, Paint, GameResult>(info: GameInfo, seed: u64, open_game: bool) -> bool {
    if !valid(info) { write_stderr("Invalid game name, controls, or playfield size\n"); return false; }
    fn update(app: Arcade<Game>&, context: loon_terminal::EventLoop&, event: loon_terminal::AppEvent<bool>,
        _text: const u8[:]) -> loon_terminal::LoopAction {
        return match event {
            Effect _ => loon_terminal::LoopAction.Quit,
            Terminal input => update_game(app, context, input.event, Reset, Step, GameResult),
        };
    }
    fn paint(app: Arcade<Game>&, frame: loon::Frame&) { paint_arcade(app, frame, Paint, GameResult); }
    termcade_platform::start_signals();
    let ok = loon_terminal::run(terminal_options()) { session =>
        let screen = if !open_game { Screen.Arcade }
                     else if fits(info, session.options.size) { Screen.Playing }
                     else { Screen.Paused };
        var app = new_arcade<Game>(info, seed, screen, false, session.options.size, Create);
        var context = loon_terminal::EventLoop { .. };
        update_game(app, context, loon_terminal::Event.Idle, Reset, Step, GameResult);
        loon_terminal::run_effects<bool>(session, app, context, poll_shutdown, update, paint)
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
