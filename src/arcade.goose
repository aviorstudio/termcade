namespace termcade;

import .input;
import .font;
import .canvas;
import .game;
import .scores;
import .sound;
import loon;
import loon.terminal;
import os;
import std;

enum Screen { Playing, Paused, Finished }

const GAME_TIMER = 1;
const CATEGORIES = 4;
const BACKGROUND = 0x090b14;
// The largest drawable area, in pixels. Terminals beyond it get the area centred.
const MAX_VIEW_W = 320;
const MAX_VIEW_H = 200;

struct Arcade<Game> {
    info:            GameInfo,
    game:            Game,
    seed:            u64,
    keys:            loon_terminal::KeyTracker&,
    surface:         loon::Surface&,
    scratch:         Scratch&,
    owner:           u64                = 1,
    screen:          Screen             = Screen.Playing,
    from_library:    bool               = false,
    back_to_library: bool               = false,
    size:            loon::TerminalSize = loon::TerminalSize { 80, 24 },
    previous_ns:     i64                = 0,
    started_ns:      i64                = 0,
    tick_remainder:  i64                = 0,
    clock_running:   bool               = false,
    focus_paused:    bool               = false,
    held:            u32                = 0,
    raw_held:        u64                = 0,
    confirmed:       u32                = 0,
    text:            Input              = Input { .. },
    highs:           HighScore[4]       = [HighScore { .. }; 4],
    loaded:          u32                = 0,
    recording:       bool               = false,
    run_count:       i64                = 0,
    run_held:        u32                = 0,
    pointer:         Pointer            = Pointer { .. },
}

// The mouse since the last tick. `col` and `row` are terminal cells; presses, releases and
// wheel turns accumulate until the next `sample` hands them to the game.
struct Pointer {
    col:      i32  = -1,
    row:      i32  = -1,
    seen:     bool = false,
    held:     u32  = 0,
    pressed:  u32  = 0,
    released: u32  = 0,
    wheel:    i32  = 0,
}

// Where the game's drawing area sits in the terminal, from the same rules the arcade paints with.
struct Stage { x0: i32, y0: i32, scale: i32, surface_w: i32, surface_h: i32, pixel_rows: i32 }

fn stage_for(info: GameInfo, width: i32, height: i32) -> Stage {
    var scale: i32 = 1;
    var surface_w = min(width, MAX_VIEW_W);
    var surface_h = min((height - 2) * 2, MAX_VIEW_H);
    if info.fit == Fit.Board {
        scale = clamp(pick_scale(info.width, info.height, width, height - 2, info.max_zoom), 1, max(1, info.max_zoom));
        surface_w = info.width * scale;
        surface_h = info.height * scale;
    }
    let pixel_rows = (surface_h + 1) / 2;
    return Stage { (width - surface_w) / 2, 1 + (height - 2 - pixel_rows) / 2, scale, surface_w, surface_h, pixel_rows };
}

// The latch for terminals that never report releases (see `loon_terminal::HeldTimeouts`). A key with no
// repeat is dropped after `initial_ns`, long enough to bridge most of the operating system's repeat delay so
// a held direction keeps moving, and once it repeats the release is noticed after `repeat_ns`. Games that
// repeat discrete actions use `holding` and `repeat`, which only trust a hold the system has repeated.
// Terminals with release reporting (kitty protocol, Windows) are exact and ignore these.
fn held_timeouts() -> loon_terminal::HeldTimeouts {
    return loon_terminal::HeldTimeouts { initial_ns: 216000000, repeat_ns: 116000000 };
}

fn quit_key(key: loon_terminal::Key) -> bool {
    return key.action == loon_terminal::KeyAction.Press && key.code == loon_terminal::KeyCode.Character
        && !key.modifiers.alt && !key.modifiers.super_key
        && (if key.modifiers.control { key.scalar == 'c' || key.scalar == 'C' }
            else { key.scalar == 'q' || key.scalar == 'Q' });
}

fn plain(key: loon_terminal::Key) -> bool { return !key.modifiers.control && !key.modifiers.alt && !key.modifiers.super_key; }

fn running<Game>(app: Arcade<Game>&) -> bool {
    return app.screen != Screen.Paused && fits(app.info, app.size);
}

fn begin_session<Game>(app: Arcade<Game>&) {
    loon_terminal::tracker_release_all(app.keys);
    loon_terminal::tracker_end_frame(app.keys);
    app.keys.timeouts = held_timeouts();
    app.held = 0;
    app.confirmed = 0;
    app.raw_held = 0;
    app.text = Input { .. };
    app.pointer.pressed = 0;
    app.pointer.released = 0;
    app.pointer.wheel = 0;
    app.previous_ns = clock_ns();
    app.tick_remainder = 0;
    app.focus_paused = false;
}

fn set_screen<Game>(app: Arcade<Game>&, screen: Screen) {
    app.screen = screen;
    begin_session(app);
}

fn restart<Game, Reset>(app: Arcade<Game>&) {
    app.owner += 1;
    app.back_to_library = false;
    Reset(app.game, app.seed, app.owner);
    cues_clear();
    app.run_count = 0;
    app.run_held = 0;
    app.scratch.replay.clear();
    app.started_ns = clock_ns();
    set_screen(app, if fits(app.info, app.size) { Screen.Playing } else { Screen.Paused });
}

fn high<Game>(app: Arcade<Game>&, category: i32) -> HighScore& {
    let index = clamp(category, 0, CATEGORIES - 1);
    if (app.loaded & (1 << index)) == 0 {
        app.highs[index] = high_score(app.info.id, index, is_timed(app.info, index));
        app.loaded |= 1 << index;
    }
    return app.highs[index];
}

// Recording stores the per-tick held mask run-length encoded in the replay format.
fn record_flush<Game>(app: Arcade<Game>&) {
    if app.run_count > 0 { format_run(app.run_count, app.run_held, "", app.scratch.replay); }
    app.run_count = 0;
}

fn record_input<Game>(app: Arcade<Game>&, input: Input) {
    if !app.recording { return; }
    var text: u8[>..] = [];
    for i in input.typed_count {
        if input.typed[i] > ' ' && input.typed[i] < 127 { text.push(input.typed[i] as! u8); }
    }
    if text.len > 0 {
        record_flush(app);
        format_run(1, input.held, text, app.scratch.replay);
    } else if app.run_count > 0 && input.held == app.run_held {
        app.run_count++;
    } else {
        record_flush(app);
        app.run_count = 1;
        app.run_held = input.held;
    }
}

fn finish<Game, GameResult>(app: Arcade<Game>&) {
    let result = GameResult(app.game);
    // A game may start a fresh run itself (for example a retry key on its game over screen).
    if app.screen == Screen.Finished && !result.complete { app.screen = Screen.Playing; }
    if app.screen != Screen.Playing { return; }
    if result.complete {
        record_flush(app);
        let category = clamp(result.category, 0, CATEGORIES - 1);
        if result.ranked {
            record_score(high(app, category), app.info.id, result.score, category, is_timed(app.info, category));
        }
        app.screen = Screen.Finished;
    }
}

// One 60 Hz simulation step from the held keys and typed text collected since the last one.
fn sample<Game>(app: Arcade<Game>&, now: i64) -> Input {
    loon_terminal::tracker_tick(app.keys, now);
    let mask = tracker_mask(app.keys, true) & ~bit(Button.Pause);
    var input = tick_input(mask, app.held, app.text);
    input.inferred = !app.keys.release_keys;
    confirm_holds(app, input);
    fill_pointer(app, input);
    input.raw = tracker_raw(app.keys, true);
    input.raw_pressed = input.raw & ~app.raw_held;
    input.raw_events = app.text.raw_events;
    app.raw_held = input.raw;
    app.held = mask;
    app.text = Input { .. };
    loon_terminal::tracker_end_frame(app.keys);
    return input;
}

// Decide which held buttons are real holds. A key the terminal reports releases for is exact. Otherwise
// the hold is only a timing latch until the operating system repeats the key while it is already held,
// which proves it; the tick that happens on is `charged`. Releasing a button forgets the proof.
fn confirm_holds<Game>(app: Arcade<Game>&, input: Input&) {
    let held = input.held;
    let exact = tracker_exact(app.keys);
    var proven = app.confirmed & held;
    var charged: u32 = 0;
    for i in 8 {
        let button: u32 = 1 << i;
        if (held & button) == 0 || (exact & button) != 0 || (proven & button) != 0 { continue; }
        // An event on a button that was already held last tick is a repeat.
        if input.steps[i] > 0 && (app.held & button) != 0 { proven |= button; charged |= button; }
    }
    app.confirmed = proven;
    input.unconfirmed = held & ~exact & ~proven;
    input.charged = charged;
}

// Hand the accumulated mouse state to the tick's input and clear the edges.
fn fill_pointer<Game>(app: Arcade<Game>&, input: Input&) {
    let p .= app.pointer;
    let stage = stage_for(app.info, app.size.width, app.size.height);
    input.view_w = stage.surface_w / stage.scale;
    input.view_h = stage.surface_h / stage.scale;
    if !p.seen { return; }
    let x, y, inside = pointer_pixel(p.col, p.row, stage.x0, stage.y0, stage.scale, stage.surface_w / stage.scale, stage.surface_h / stage.scale);
    input.pointer_x = x;
    input.pointer_y = y;
    input.pointer_inside = inside;
    input.pointer_seen = true;
    input.pointer_held = p.held;
    input.pointer_pressed = p.pressed;
    input.pointer_released = p.released;
    input.wheel = p.wheel;
    p.pressed = 0;
    p.released = 0;
    p.wheel = 0;
}

// Track a mouse report. Position and held buttons always update; edges and wheel turns are
// kept only while the game is running, so clicks on a pause or results screen do nothing.
fn note_mouse<Game>(app: Arcade<Game>&, mouse: loon_terminal::Mouse) {
    let p .= app.pointer;
    p.col = mouse.x;
    p.row = mouse.y;
    p.seen = true;
    let bit = pointer_button_of(mouse.button);
    let live = app.screen == Screen.Playing;
    match mouse.action {
        Press => { p.held |= bit; if live { p.pressed |= bit; } },
        Release => { p.held &= ~bit; if live { p.released |= bit; } },
        Move => {},
        Scroll => {
            if live {
                if mouse.button == loon_terminal::MouseButton.WheelUp { p.wheel++; }
                else if mouse.button == loon_terminal::MouseButton.WheelDown { p.wheel--; }
            }
        },
    }
}

fn tick<Game, Step, GameResult>(app: Arcade<Game>&, now: i64) -> loon_terminal::LoopAction {
    if app.info.timing != Timing.Fixed || !running(app) { return loon_terminal::LoopAction.Wait; }
    // Keep exact 60 Hz time in fractional nanoseconds, with at most five steps per wake.
    let elapsed = clamp(now - app.previous_ns, 0, 100000000);
    app.previous_ns = now;
    let credit = app.tick_remainder + elapsed * 60;
    let count = min(5, credit / 1000000000);
    app.tick_remainder = credit % 1000000000;
    if count == 0 { return loon_terminal::LoopAction.Wait; }
    for _ in count {
        let input = sample(app, now);
        record_input(app, input);
        Step(app.game, input);
        cue_end_step();
        finish(app, GameResult);
    }
    return loon_terminal::LoopAction.Draw;
}

// Turn timing: every key press is one input.
fn turn<Game, Step, GameResult>(app: Arcade<Game>&, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    if key.action == loon_terminal::KeyAction.Release || !plain(key) { return loon_terminal::LoopAction.Wait; }
    let mask = key_mask(key) & ~bit(Button.Pause);
    var input = Input { held: mask, pressed: mask, .. };
    let scalar = typed_scalar(key);
    if scalar != 0 { type_char(input, scalar); }
    if mask == 0 && input.typed_count == 0 { return loon_terminal::LoopAction.Wait; }
    if app.recording {
        var text: u8[>..] = [];
        for i in input.typed_count { if input.typed[i] > ' ' && input.typed[i] < 127 { text.push(input.typed[i] as! u8); } }
        format_run(1, mask, text, app.scratch.replay);
    }
    Step(app.game, input);
    cue_end_step();
    finish(app, GameResult);
    return loon_terminal::LoopAction.Draw;
}

// Feed a key event to the held-key tracker and count it for the next tick. The tracker owns the held-key
// policy (exact with key releases, inferred from repeat timing without them, see `held_timeouts`).
fn note_key<Game>(app: Arcade<Game>&, event: loon_terminal::Event, key: loon_terminal::Key, now: i64) {
    loon_terminal::tracker_event(app.keys, event, now);
    if key.action == loon_terminal::KeyAction.Release { return; }
    let mask = key_mask(key) & ~bit(Button.Pause);
    for i in 8 {
        if (mask & (1 << i)) != 0 && app.text.steps[i] < 255 { app.text.steps[i]++; }
    }
    app.text.raw_events |= raw_key(key);
    let scalar = typed_scalar(key);
    if scalar != 0 { type_char(app.text, scalar); }
}

fn handle_key<Game, Reset, Step, GameResult>(app: Arcade<Game>&, event: loon_terminal::Event,
    key: loon_terminal::Key) -> loon_terminal::LoopAction {
    if quit_key(key) && (key.modifiers.control || app.screen != Screen.Playing) { return loon_terminal::LoopAction.Quit; }
    let press = key.action == loon_terminal::KeyAction.Press && plain(key);
    let pause_p = press && app.info.pause_key && key.code == loon_terminal::KeyCode.Character && (key.scalar == 'p' || key.scalar == 'P');
    // A game that sets `pause_key` lets P pause and resume as well (it is not for typing games).
    if pause_p && app.screen == Screen.Paused && fits(app.info, app.size) {
        set_screen(app, Screen.Playing);
        return loon_terminal::LoopAction.Draw;
    }
    if (press && key.code == loon_terminal::KeyCode.Escape) || (pause_p && app.screen == Screen.Playing) {
        match app.screen {
            Playing => { set_screen(app, Screen.Paused); },
            Paused, Finished => {
                if app.from_library { app.back_to_library = true; }
                return loon_terminal::LoopAction.Quit;
            },
        }
        return loon_terminal::LoopAction.Draw;
    }
    if press && app.screen != Screen.Playing && key.code == loon_terminal::KeyCode.Character
        && (key.scalar == 'r' || key.scalar == 'R') {
        restart(app, Reset);
        return loon_terminal::LoopAction.Draw;
    }
    if press && key.code == loon_terminal::KeyCode.Enter && app.screen == Screen.Paused {
        if !fits(app.info, app.size) { return loon_terminal::LoopAction.Wait; }
        set_screen(app, Screen.Playing);
        return loon_terminal::LoopAction.Draw;
    }
    if app.screen == Screen.Paused || !fits(app.info, app.size) { return loon_terminal::LoopAction.Wait; }
    if app.info.timing == Timing.Turn { return turn(app, key, Step, GameResult); }
    if !plain(key) { return loon_terminal::LoopAction.Wait; }
    note_key(app, event, key, clock_ns());
    // The fixed timer paints the next frame after any queued gameplay inputs.
    return loon_terminal::LoopAction.Wait;
}

fn update_game<Game, Reset, Step, GameResult>(app: Arcade<Game>&, context: loon_terminal::EventLoop&,
    event: loon_terminal::Event) -> loon_terminal::LoopAction {
    var action = loon_terminal::LoopAction.Wait;
    match event {
        Key key => { action = handle_key(app, event, key.key, Reset, Step, GameResult); },
        Mouse mouse => { note_mouse(app, mouse.mouse); },
        Tick timer => { if timer.id == GAME_TIMER { action = tick(app, clock_ns(), Step, GameResult); } },
        Resize resize => {
            app.size = resize.size;
            if app.screen == Screen.Playing && !fits(app.info, app.size) { set_screen(app, Screen.Paused); }
            action = loon_terminal::LoopAction.Draw;
        },
        Focus focus => {
            if !focus.focused && app.screen == Screen.Playing {
                set_screen(app, Screen.Paused);
                app.focus_paused = true;
                action = loon_terminal::LoopAction.Draw;
            }
        },
        _ => {},
    }
    let ticking = action != loon_terminal::LoopAction.Quit && app.info.timing == Timing.Fixed && running(app);
    if ticking != app.clock_running {
        if ticking {
            app.previous_ns = clock_ns();
            loon_terminal::set_timer(context, GAME_TIMER, 8, true);
        } else { loon_terminal::cancel_timer(context, GAME_TIMER); }
        app.clock_running = ticking;
    }
    return action;
}

fn text_style(hex: u32, bold: bool = false) -> loon::Style {
    var style = label_color(hex, bold);
    style.bg = loon::Color.Rgb { ((BACKGROUND >> 16) & 255), ((BACKGROUND >> 8) & 255), (BACKGROUND & 255) };
    return style;
}

fn put(frame: loon::Frame&, x: i32, y: i32, text: const u8[:], style: loon::Style) {
    loon::text(frame, frame.area, x, y, text, style);
}

// Quiet star dots in the margins around a Board game, so a roomy terminal looks framed
// rather than empty. They are a function of the cell, so they never move.
fn backdrop(frame: loon::Frame&, x0: i32, y0: i32, board_w: i32, board_rows: i32) {
    for row: i32 in 1..frame.area.height - 1 {
        for column: i32 in 0..frame.area.width {
            if column >= x0 - 1 && column <= x0 + board_w && row >= y0 - 1 && row <= y0 + board_rows { continue; }
            let h = ((column * 7919 + row * 104729 + 12345) as u64 * 2654435761) % 4294967296;
            if (h >> 8) % 37 != 0 { continue; }
            put(frame, column, row, if (h >> 3) % 3 == 0 { "+" } else { "·" }, text_style(if (h >> 5) % 2 == 0 { 0x2a3156 } else { 0x1c2140 }));
        }
    }
}

fn paint_arcade<Game, Paint, GameResult>(app: Arcade<Game>&, frame: loon::Frame&) {
    let width = frame.area.width;
    let height = frame.area.height;
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, text_style(0xdde3f5));
    let state = GameResult(app.game);
    let timed = is_timed(app.info, state.category);
    let headline = if timed { str(app.info.name, "  Time ", clock_text(state.score)) } else { str(app.info.name, "  Score ", state.score) };
    put(frame, 0, 0, headline, text_style(0x7ce8ff, true));
    let record = high(app, state.category);
    let best: u8[>..] = if record.failed { "Score save unavailable" }
        else if timed { str("Best ", if record.value > 0 { clock_text(record.value) } else { str("--") }) }
        else { str("Best ", record.value) };
    let best_width = loon::text_width(best) as i32;
    if loon::text_width(headline) as i32 + best_width + 3 <= width {
        put(frame, width - best_width, 0, best, text_style(0x8a93b8));
    }

    let back: const u8[:] = if app.from_library { "Esc library" } else { "Esc quit" };
    let need = cells_needed(app.info);
    var hint: u8[>..] = [];
    if !fits(app.info, app.size) {
        hint = str("Esc ", back[4..], "   Ctrl+C Quit");
        let line1 = str("Terminal too small · need ", need.width, "×", need.height);
        let line2 = str("have ", width, "×", height, " · resize to play");
        put(frame, max(0, (width - loon::text_width(line1) as i32) / 2), height / 2 - 1, line1, text_style(0xffd166, true));
        put(frame, max(0, (width - loon::text_width(line2) as i32) / 2), height / 2, line2, text_style(0x8a93b8));
    } else {
        let stage = stage_for(app.info, width, height);
        let scale = stage.scale;
        let surface_w = stage.surface_w;
        let surface_h = stage.surface_h;
        let pixel_rows = stage.pixel_rows;
        let x0 = stage.x0;
        let y0 = stage.y0;
        if app.info.fit == Fit.Board { backdrop(frame, x0, y0, surface_w, pixel_rows); }
        // The arcade clears each layer, calls the game, then composites the layers bottom-up.
        var canvas = begin_canvas(app.info, app.scratch, app.surface, scale, surface_w, surface_h,
            (clock_ns() - app.started_ns) / 1000000, rgb(BACKGROUND));
        for i in CATEGORIES { canvas.bests[i] = high(app, i as i32).value; }
        Paint(app.game, canvas);
        if app.screen == Screen.Paused {
            app.scratch.labels.clear();
            app.scratch.text.clear();
            canvas.dx = 0;
            canvas.dy = 0;
            if app.info.layer_count == 0 {
                loon::surface_fill_rect(app.surface, loon::Rect { 0, 0, app.surface.width, app.surface.height }, rgba(0x05060c, 190));
                text_px_centered(canvas, canvas.width / 2, canvas.height / 2 - 3, "PAUSED", rgb(0xf4f6ff), 1);
            } else {
                for i in canvas.layers.count { if canvas.layers.slots[i].target == i { dim_surface(layer_surface(i), rgb(0x05060c), 190); } }
                // The pause text is drawn on its own transparent overlay so every layer mode is dimmed alike.
                let overlay = layer_surface(OVERLAY_LAYER);
                loon::surface_resize(overlay, surface_w, pixel_rows * 2);
                loon::surface_clear(overlay);
                var banner = Canvas { overlay, app.scratch, scale, canvas.width, canvas.height, canvas.ms, .. };
                text_px_centered(banner, banner.width / 2, banner.height / 2 - 3, "PAUSED", rgb(0xf4f6ff), 1);
            }
        }
        render_layers(frame, x0, y0, canvas);
        if app.screen == Screen.Paused && app.info.layer_count > 0 {
            loon::render_surface(frame, loon::Rect { x0, y0, surface_w, pixel_rows }, layer_surface(OVERLAY_LAYER), loon::SurfaceMode.HalfBlock);
        }
        flush_labels(frame, app.scratch, x0, y0);
        hint = match app.screen {
            Playing => str(app.info.controls),
            Paused => str(if app.focus_paused { "Paused · Focus lost · " } else { "Paused · " }, "Enter resume · R restart · ", back),
            Finished => str("Run complete · ", app.scratch.finish_hint[..], "R restart · ", back),
        };
    }
    put(frame, 0, height - 1, hint, text_style(0x8a93b8));
    // The host's sound note (for example "Muted · F2") sits at the right edge when it fits.
    let note = app.scratch.sound_note;
    if note.len > 0 && loon::text_width(hint) as i32 + loon::text_width(note) as i32 + 3 <= width {
        put(frame, width - loon::text_width(note) as i32, height - 1, note, text_style(0x8a93b8));
    }
}

fn terminal_options() -> loon::TerminalOptions {
    var options = loon_terminal::options();
    // Motion reporting gives hover; games that ignore the pointer never see it. Shift-drag still
    // selects text in most terminals.
    options.input = loon::InputModes { mouse: loon::MouseMode.Motion, focus: true, extended_keys: true, all_keys: true, .. };
    return options;
}

fn poll_shutdown() -> loon_terminal::EffectCompletion<bool> {
    return if loon_terminal::interrupted() { loon_terminal::EffectCompletion<bool>.Ready { true } }
        else { loon_terminal::EffectCompletion<bool>.Pending };
}

fn new_arcade<Game, Create>(info: GameInfo, seed: u64, from_library: bool, size: loon::TerminalSize,
    keys: loon_terminal::KeyTracker&, surface: loon::Surface&, scratch: Scratch&) -> Arcade<Game> {
    var app = Arcade<Game> { info: info, game: Create(seed, 1), seed: seed, keys: keys, surface: surface, scratch: scratch,
        from_library: from_library, size: size, previous_ns: clock_ns(), started_ns: clock_ns(), .. };
    app.screen = if fits(info, size) { Screen.Playing } else { Screen.Paused };
    app.keys.timeouts = held_timeouts();
    return app;
}

// Run one game on its own, for `dev play`. Returns whether the terminal ran cleanly. When
// `record_path` is set the played inputs are written there in the replay format on exit.
fn play<Game, Create, Reset, Step, Paint, GameResult>(info: GameInfo, seed: u64, record_path: const u8[:]) -> bool {
    if !valid(info) { write_stderr("Invalid game name, controls, or playfield size\n"); return false; }
    fn update(app: Arcade<Game>&, context: loon_terminal::EventLoop&, event: loon_terminal::AppEvent<bool>,
        _text: const u8[:]) -> loon_terminal::LoopAction {
        return match event {
            Effect _ => loon_terminal::LoopAction.Quit,
            Terminal input => update_game(app, context, input.event, Reset, Step, GameResult),
        };
    }
    fn paint(app: Arcade<Game>&, frame: loon::Frame&) { paint_arcade(app, frame, Paint, GameResult); }
    loon_terminal::interrupt_trap();
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = Scratch { .. };
    scratch.detail = load_detail();
    let recording = record_path.len > 0;
    var target: u8[>..] = [];
    target.append(record_path);
    let ok = loon_terminal::run(terminal_options()) { session =>
        var app = new_arcade<Game>(info, seed, false, session.options.size, keys, surface, scratch, Create);
        app.recording = recording;
        var context = loon_terminal::EventLoop { .. };
        var decoder = loon_terminal::EventDecoder { .. };
        var display = loon::Frame { .. };
        negotiate_terminal(session, decoder, keys, scratch);
        update_game(app, context, loon_terminal::Event.Idle, Reset, Step, GameResult);
        let clean = loon_terminal::run_effects<bool>(session, app, context, decoder, display, 500, poll_shutdown, update, paint);
        record_flush(app);
        clean
    };
    let stopped = loon_terminal::interrupted();
    loon_terminal::interrupt_release();
    if recording && !write_file_atomic(target, str(scratch.replay, "\n")) {
        write_stderr(str("Could not write replay: ", target, "\n"));
    }
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
