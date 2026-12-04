namespace termcade;

import .game;
import .platform;
import .scores;
import loon;
import os;
import std;

enum Screen { Arcade, Playing, Paused, Finished }
enum GameExit { Back, Quit, Failed }
let controls = [Action.Left, Action.Right, Action.Up, Action.Down, Action.A, Action.B, Action.Start];

struct Arcade<Game> {
    info:            GameInfo,
    game:            Game,
    seed:            u64,
    owner:           u64 = 1,
    screen:          Screen,
    from_library:    bool      = false,
    back_to_library: bool      = false,
    previous_ns:     i64       = 0,
    tick_remainder:  i64       = 0,
    held:            bool[7]   = [false; 7],
    high:            HighScore = HighScore { .. },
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
}

fn restart<Game, Reset>(app: Arcade<Game>&) {
    app.owner += 1;
    Reset(app.game, app.seed, app.owner);
    app.held = [false; 7];
    app.screen = Screen.Playing;
    app.previous_ns = clock_ns();
    app.tick_remainder = 0;
}

fn finish<Game, GameResult, Step>(app: Arcade<Game>&) {
    let result = GameResult(app.game);
    if result.complete {
        record_score(app.high, app.info.id, result.score);
        set_screen(app, Screen.Finished, Step);
    }
}

fn tick<Game, GameResult, Step>(app: Arcade<Game>&, now: i64) -> loon_terminal::LoopAction {
    if app.screen != Screen.Playing || app.info.timing != Timing.Fixed { return loon_terminal::LoopAction.Wait; }
    // Keep exact 60 Hz time in fractional nanoseconds, with at most five steps
    // per wake even after a slow game frame or a suspended terminal.
    let elapsed = clamp(now - app.previous_ns, 0, 100000000);
    app.previous_ns = now;
    let credit = app.tick_remainder + elapsed * 60;
    let count = min(5, credit / 1000000000);
    app.tick_remainder = credit % 1000000000;
    for _ in count {
        Step(app.game, Input { action: Action.Tick, .. });
        finish(app, GameResult, Step);
        if app.screen == Screen.Finished { break; }
    }
    return if count > 0 { loon_terminal::LoopAction.Draw } else { loon_terminal::LoopAction.Wait };
}

fn handle_key<Game, Reset, Step, GameResult>(app: Arcade<Game>&, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    let press = key.action == loon_terminal::KeyAction.Press;
    if press && key.code == loon_terminal::KeyCode.Character {
        if key.modifiers.control && key.scalar == 'c' { return loon_terminal::LoopAction.Quit; }
        if !key.modifiers.control && !key.modifiers.alt {
            if key.scalar == 'q' || key.scalar == 'Q' { return loon_terminal::LoopAction.Quit; }
            if app.screen != Screen.Arcade && (key.scalar == 'r' || key.scalar == 'R') {
                restart(app, Reset);
                return loon_terminal::LoopAction.Draw;
            }
        }
    }
    if press && key.code == loon_terminal::KeyCode.Escape {
        match app.screen {
            Arcade => { return loon_terminal::LoopAction.Quit; },
            Playing => { set_screen(app, Screen.Paused, Step); },
            Paused, Finished => {
                if app.from_library {
                    app.back_to_library = true;
                    return loon_terminal::LoopAction.Quit;
                }
                set_screen(app, Screen.Arcade, Step);
            },
        }
        return loon_terminal::LoopAction.Draw;
    }
    if press && key.code == loon_terminal::KeyCode.Enter {
        match app.screen {
            Arcade, Finished => { restart(app, Reset); return loon_terminal::LoopAction.Draw; },
            Paused => { set_screen(app, Screen.Playing, Step); return loon_terminal::LoopAction.Draw; },
            Playing => {},
        }
    }
    if app.screen != Screen.Playing { return loon_terminal::LoopAction.Wait; }
    var input = Input { action: Action.Tick, .. };
    if !event_input(key, input) { return loon_terminal::LoopAction.Wait; }
    if app.info.timing == Timing.Turn && input.phase == Phase.Release { return loon_terminal::LoopAction.Wait; }
    for action, index in controls {
        if action == input.action { app.held[index] = input.phase != Phase.Release; break; }
    }
    Step(app.game, input);
    finish(app, GameResult, Step);
    return loon_terminal::LoopAction.Draw;
}

fn paint_arcade<Game, Paint, GameResult>(app: Arcade<Game>&, frame: loon::Frame&) {
    let area = loon::panel(frame, frame.area, " Termcade ", loon::Style { fg: loon::Color.Indexed { 6 }, .. });
    let accent = loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. };
    if app.screen == Screen.Arcade {
        loon::text(frame, area, area.x, area.y, "Local arcade", accent);
        loon::text(frame, area, area.x, area.y + 2, str("Enter  Play ", app.info.name));
        loon::text(frame, area, area.x, area.y + 3, "Q      Quit");
        loon::text(frame, area, area.x, area.y + 5, "Build a game with termcade dev new <game>");
        return;
    }
    let state = GameResult(app.game);
    let headline = str(app.info.name, "  Score ", state.score);
    loon::text(frame, area, area.x, area.y, headline, accent);
    if loon::text_width(headline) + 25 <= area.width {
        let record: u8[>..] = if app.high.failed { "Score save unavailable" } else { str("Best ", app.high.value) };
        loon::text(frame, area, area.x + area.width - 24, area.y, record);
    }
    if area.height < 5 {
        loon::text(frame, area, area.x, area.y + 1, str("Playfield ", app.info.width, "x", app.info.height, " · resize to play"));
        loon::text(frame, area, area.x, area.y + 2, "Q quit");
        return;
    }
    let playfield = loon::Rect { area.x, area.y + 2, min(area.width, app.info.width), min(max(0, area.height - 4), app.info.height) };
    if playfield.width > 0 && playfield.height > 0 {
        var canvas = Canvas { playfield, frame };
        Paint(app.game, canvas);
    }
    if playfield.width < app.info.width || playfield.height < app.info.height {
        loon::text(frame, area, area.x, area.y + 1, str("Playfield ", app.info.width, "x", app.info.height, " · resize to see all cells"));
    }
    let bottom = area.y + max(0, area.height - 2);
    let guidance = match app.screen {
        Paused => if app.from_library { "Paused · Enter resume · Esc library · Q quit" }
            else { "Paused · Enter resume · Esc arcade · Q quit" },
        Finished => if app.from_library { "Game complete · R replay · Esc library · Q quit" }
            else { "Game complete · R replay · Esc arcade · Q quit" },
        _ => "Esc pause · R restart · Q quit",
    };
    loon::text(frame, area, area.x, bottom, guidance, accent);
    loon::text(frame, area, area.x, bottom + 1, app.info.controls);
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

fn run_game<Game, Create, Reset, Step, Paint, GameResult>(session: loon_native::Session&,
    info: GameInfo, seed: u64, open_game: bool, from_library: bool) -> GameExit {
    if !valid(info) { write_stderr("Invalid game name, controls, or playfield size\n"); return GameExit.Failed; }
    var app = Arcade<Game> { info: info, game: Create(seed, 1), seed: seed, from_library: from_library,
        screen: if open_game { Screen.Playing } else { Screen.Arcade }, previous_ns: clock_ns(), high: high_score(info.id), .. };
    var context = loon_terminal::EventLoop { .. };
    if info.timing == Timing.Fixed { loon_terminal::set_timer(context, 1, 8, true); }
    fn update(app: Arcade<Game>&, _context: loon_terminal::EventLoop&, event: loon_terminal::AppEvent<bool>,
        _text: const u8[:]) -> loon_terminal::LoopAction {
        match event {
            Effect _ => { return loon_terminal::LoopAction.Quit; },
            Terminal input => match input.event {
                Key key => { return handle_key(app, key.key, Reset, Step, GameResult); },
                Tick _ => { return tick(app, clock_ns(), GameResult, Step); },
                Focus focus => {
                    if !focus.focused && app.screen == Screen.Playing {
                        set_screen(app, Screen.Paused, Step);
                        return loon_terminal::LoopAction.Draw;
                    }
                },
                _ => {},
            },
        }
        return loon_terminal::LoopAction.Wait;
    }
    fn paint(app: Arcade<Game>&, frame: loon::Frame&) { paint_arcade(app, frame, Paint, GameResult); }
    session.presentation.known = false;
    if !loon_terminal::run_effects<bool>(session, app, context, poll_shutdown, update, paint) { return GameExit.Failed; }
    return if app.back_to_library { GameExit.Back } else { GameExit.Quit };
}

fn play<Game, Create, Reset, Step, Paint, GameResult>(info: GameInfo, seed: u64, open_game: bool) -> bool {
    termcade_platform::start_signals();
    let ok = loon_terminal::run(terminal_options()) { session =>
        run_game<Game>(session, info, seed, open_game, false, Create, Reset, Step, Paint, GameResult) != GameExit.Failed
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
