namespace termcade_library;

import termcade;
import loon;
import math;
import std;
import termcade.examples.downstack.game;
import termcade.examples.cinderwake.game;
import termcade.examples.cinderwake.view;
import termcade.examples.cinderwake.preview;

const COUNT = 2;
const LIBRARY_TIMER = 2;
const PREVIEW_WIDTH = 40;
const PREVIEW_HEIGHT = 24;
const INK = 0x090b14;

struct Entry {
    game:    termcade::GameInfo,
    summary: const u8[:],
    detail:  const u8[:],
    modes:   const u8[:][2],
    accent:  u32,
}

struct Library {
    entries:    Entry[2],
    size:       loon::TerminalSize,
    downstack:  termcade::Arcade<downstack::Game>,
    swarm:      termcade::Arcade<cinderwake::Game>,
    surface:    loon::Surface&,
    scratch:    termcade::Scratch&,
    keys:       loon_terminal::KeyTracker&,
    selected:   i32    = 0,
    playing:    bool   = false,
    started_ns: i64    = 0,
    bests:      i64[4] = [0; 4],
}

fn entries() -> Entry[2] {
    return [Entry { downstack::info(), "Falling-block puzzle", "Stack, clear and chase combos in Marathon or race 40 lines in Sprint.",
        ["Marathon", "Sprint"], 0xffb347 },
        Entry { cinderwake::info(), "Swarm survival", "Kite a swarm of a thousand, build a weapon set, outlast the wardens and bring down the Hollow Crown in ten minutes.",
            ["Survive", ""], 0xff5c7a }];
}

fn load_bests(model: Library&) {
    let game = model.entries[model.selected].game;
    for i in 4 { model.bests[i] = termcade::high_score(game.id, i as i32, termcade::is_timed(game, i as i32)).value; }
}

fn enter(model: Library&) {
    if model.selected == 1 {
        model.swarm.size = model.size;
        model.swarm.loaded = 0;
        termcade::restart(model.swarm, cinderwake::reset);
    } else {
        model.downstack.size = model.size;
        model.downstack.loaded = 0;
        termcade::restart(model.downstack, downstack::reset);
    }
    model.playing = true;
}

fn update_menu(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Tick timer => { return if timer.id == LIBRARY_TIMER { loon_terminal::LoopAction.Draw } else { loon_terminal::LoopAction.Wait }; },
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release || !termcade::plain(key) && !termcade::quit_key(key) {
                return loon_terminal::LoopAction.Wait;
            }
            if termcade::quit_key(key) || key.code == loon_terminal::KeyCode.Escape { return loon_terminal::LoopAction.Quit; }
            let mask = termcade::key_mask(key);
            if (mask & termcade::bit(termcade::Button.Up)) != 0 { model.selected = (model.selected + COUNT - 1) % COUNT; load_bests(model); }
            else if (mask & termcade::bit(termcade::Button.Down)) != 0 { model.selected = (model.selected + 1) % COUNT; load_bests(model); }
            else if key.code == loon_terminal::KeyCode.Enter && key.action == loon_terminal::KeyAction.Press {
                enter(model);
                loon_terminal::cancel_timer(context, LIBRARY_TIMER);
            } else { return loon_terminal::LoopAction.Wait; }
            return loon_terminal::LoopAction.Draw;
        },
        Resize resize => { return loon_terminal::LoopAction.Draw; },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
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
    if !model.playing { return update_menu(model, context, terminal); }
    var action = loon_terminal::LoopAction.Wait;
    var back = false;
    if model.selected == 1 {
        action = termcade::update_game(model.swarm, context, terminal, cinderwake::reset, cinderwake::step, cinderwake::result);
        back = model.swarm.back_to_library;
    } else {
        action = termcade::update_game(model.downstack, context, terminal, downstack::reset, downstack::step, downstack::result);
        back = model.downstack.back_to_library;
    }
    if back {
        model.playing = false;
        load_bests(model);
        loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
        return loon_terminal::LoopAction.Draw;
    }
    return action;
}

fn style(hex: u32, bold: bool = false) -> loon::Style {
    var base = termcade::label_color(hex, bold);
    base.bg = loon::Color.Rgb { (INK >> 16) & 255, (INK >> 8) & 255, INK & 255 };
    return base;
}

fn compact(model: Library&, frame: loon::Frame&) {
    let area = loon::panel(frame, frame.area, " Termcade ", loon::Style { fg: loon::Color.Indexed { 6 }, .. });
    let accent = loon::Style { fg: loon::Color.Indexed { 14 }, bold: true, .. };
    loon::text(frame, area, area.x, area.y, "Library", accent);
    if area.height <= 1 { return; }
    for i: i32 in COUNT {
        let selected = i == model.selected;
        if area.height > 2 + i {
            loon::text(frame, area, area.x, area.y + 2 + i, str(if selected { "› " } else { "  " }, model.entries[i].game.name),
                if selected { accent } else { loon::Style { .. } });
        }
    }
    loon::text(frame, area, area.x, area.y + area.height - 1, "↑ ↓ Select   Enter Play   Esc Quit", loon::Style { dim: true, .. });
}

// Title letters sweep through the palette while a highlight scans across.
fn title(c: termcade::Canvas&, ms: i64) {
    let text = "TERMCADE";
    let size: i32 = 2;
    let x0 = c.width / 2 - termcade::text_width_px(text, size) / 2;
    for i in text.len {
        let hue = (i as i32 + (ms / 220) as i32) % 7;
        let x = x0 + i as i32 * 4 * size;
        termcade::text_px(c, x + 1, 3, text[i..i + 1], termcade::rgb(0x05060f), size);
        termcade::text_px(c, x, 2, text[i..i + 1], termcade::rgb(downstack::color_of(hue)), size);
    }
    let sweep = ((ms / 25) % (c.width + 20)) as i32 - 10;
    for dx: i32 in -3..4 {
        termcade::fill_rect(c, sweep + dx, 2, 1, 2 * 5, termcade::rgba(0xffffff, (60 - abs(dx) * 16) as u8));
    }
}

fn paint_library(model: Library&, frame: loon::Frame&) {
    let width = frame.area.width;
    let height = frame.area.height;
    if width < 78 || height < 22 { compact(model, frame); return; }
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(0xdde3f5));
    loon::surface_resize(model.surface, width, height * 2);
    loon::surface_clear(model.surface, termcade::rgb(INK));
    let ms = (clock_ns() - model.started_ns) / 1000000;
    var chrome = termcade::Canvas { model.surface, model.scratch, 1, width, height * 2, ms, .. };
    // Backdrop stars.
    for i: i32 in 90 {
        let h = downstack::hash(i * 3);
        let level = if ((ms / 400 + h) % 6) == 0 { 150 } else { 60 };
        termcade::plot(chrome, (h % width) as i32, ((h / 131) % (height * 2)) as i32, termcade::rgba(0xaab4ff, level as u8));
    }
    title(chrome, ms);
    let scale: i32 = if width >= 116 && height >= 40 { 2 } else { 1 };
    let preview_w = PREVIEW_WIDTH * scale;
    let preview_h = PREVIEW_HEIGHT * scale / 2;
    let left: i32 = 3;
    let px = width - preview_w - 3;
    let top: i32 = 9;
    let py = top + 1 + max(0, (height - 2 - top - 2 - preview_h) / 2);
    let card = loon::Rect { px - 2, py - 1, preview_w + 4, preview_h + 2 };
    loon::surface_fill_rect(model.surface, loon::Rect { card.x, card.y * 2, card.width, card.height * 2 }, termcade::rgb(0x12163a));
    var preview = termcade::Canvas { model.surface, model.scratch, scale, PREVIEW_WIDTH, PREVIEW_HEIGHT, ms,
        px / scale, py * 2 / scale };
    let entry = model.entries[model.selected];
    if model.selected == 1 { cinderwake::preview(preview, ms); } else { downstack::preview(preview, ms); }
    loon::render_surface(frame, loon::Rect { 0, 0, width, height }, model.surface, loon::SurfaceMode.HalfBlock);

    termcade::label_centered(chrome, width / 2, 14, "Library", style(0x8a93c8));
    let info = entry.game;
    loon::text(frame, frame.area, left, 9, "› ", style(0xffd166, true));
    loon::text(frame, frame.area, left + 2, 9, info.name, style(entry.accent, true));
    loon::text(frame, frame.area, left + 2, 10, entry.summary, style(0xdde3f5));
    var row: i32 = 12;
    let words = entry.detail;
    // Wrap the description to the left column.
    let column = px - left - 6;
    var start = 0;
    while start < words.len {
        var end = min(words.len, start + column);
        if end < words.len { while end > start && words[end] != ' ' { end--; } if end == start { end = min(words.len, start + column); } }
        loon::text(frame, frame.area, left + 2, row, words[start..end], style(0x8a93c8));
        row++;
        start = end;
        while start < words.len && words[start] == ' ' { start++; }
    }
    row++;
    for i in 2 {
        let name = entry.modes[i];
        if name.len == 0 { continue; }
        loon::text(frame, frame.area, left + 2, row, str("Best ", name), style(0x8a93c8));
        let best: u8[>..] = if model.bests[i] <= 0 { str("-") }
            else if termcade::is_timed(entry.game, i as i32) { termcade::clock_text(model.bests[i]) }
            else { str(model.bests[i]) };
        loon::text(frame, frame.area, left + 16, row, best, style(0xf4f6ff, true));
        row++;
    }
    loon::text(frame, frame.area, left + 2, row + 1, "Enter to play", style(0xffd166, true));
    termcade::flush_labels(frame, model.scratch, 0, 0);
    loon::text(frame, frame.area, 0, height - 1, "  ↑ ↓ Select   Enter Play   Esc Quit", style(0x8a93c8));
}

fn paint(model: Library&, frame: loon::Frame&) {
    if !model.playing { paint_library(model, frame); return; }
    if model.selected == 1 { termcade::paint_arcade(model.swarm, frame, cinderwake::draw, cinderwake::result); return; }
    termcade::paint_arcade(model.downstack, frame, downstack::draw, downstack::result);
}

fn open() -> bool {
    termcade_platform::start_signals();
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var game_surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    let ok = loon_terminal::run(termcade::terminal_options()) { session =>
        const SEED: u64 = 42;
        let size = session.options.size;
        let catalog = entries();
        var model = Library {
            entries:    catalog, size: size,
            downstack:  termcade::new_arcade<downstack::Game>(catalog[0].game, SEED, true, size, keys, game_surface, scratch, downstack::create),
            swarm:      termcade::new_arcade<cinderwake::Game>(catalog[1].game, SEED, true, size, keys, game_surface, scratch, cinderwake::create),
            surface:    surface, scratch: scratch, keys: keys,
            started_ns: clock_ns(),
            .. };
        load_bests(model);
        var context = loon_terminal::EventLoop { .. };
        loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
        loon_terminal::run_effects<bool>(session, model, context, termcade::poll_shutdown, update, paint)
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
