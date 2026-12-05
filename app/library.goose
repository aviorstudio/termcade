namespace termcade_library;

import termcade;
import loon;
import math;
import std;
import .games;
import termcade.examples.downstack.game;

const LIBRARY_TIMER = 2;
const PREVIEW_WIDTH = 40;
const PREVIEW_HEIGHT = 24;
const INK = 0x090b14;

struct Library {
    entries:    Entry[COUNT],
    size:       loon::TerminalSize,
    shelf:      Shelf,
    surface:    loon::Surface&,
    scratch:    termcade::Scratch&,
    keys:       loon_terminal::KeyTracker&,
    selected:   i32    = 0,
    playing:    bool   = false,
    started_ns: i64    = 0,
    bests:      i64[4] = [0; 4],
}

fn new_library(size: loon::TerminalSize, keys: loon_terminal::KeyTracker&, surface: loon::Surface&,
    game_surface: loon::Surface&, scratch: termcade::Scratch&) -> Library {
    var model = Library { entries: catalog(), size: size, shelf: shelf(size, keys, game_surface, scratch),
        surface: surface, scratch: scratch, keys: keys, started_ns: clock_ns(), .. };
    load_bests(model);
    return model;
}

fn load_bests(model: Library&) {
    let game = model.entries[model.selected].game;
    for i in 4 { model.bests[i] = termcade::high_score(game.id, i as i32, termcade::is_timed(game, i as i32)).value; }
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
                var back = false;
                drive(model.shelf, model.selected, true, model.size, context, loon_terminal::Event.Idle, back);
                model.playing = true;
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
    var back = false;
    let action = drive(model.shelf, model.selected, false, model.size, context, terminal, back);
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

const MUTED = 0x8a93c8;
const BRIGHT = 0xdde3f5;
const SELECT_BG = 0x1a1f45;

fn row_style(hex: u32, bold: bool = false, background: u32 = INK) -> loon::Style {
    var base = termcade::label_color(hex, bold);
    base.bg = loon::Color.Rgb { ((background >> 16) & 255) as u8, ((background >> 8) & 255) as u8, (background & 255) as u8 };
    return base;
}

// Writes `words` wrapped to `column` characters from (x, row) and returns the row after the last line.
fn wrapped(frame: loon::Frame&, x: i32, row: i32, column: i32, words: const u8[:], style: loon::Style, limit: i32) -> i32 {
    var y = row;
    var start = 0;
    while start < words.len && y < limit {
        var end = min(words.len, start + column);
        if end < words.len { while end > start && words[end] != ' ' { end--; } if end == start { end = min(words.len, start + column); } }
        loon::text(frame, frame.area, x, y, words[start..end], style);
        y++;
        start = end;
        while start < words.len && words[start] == ' ' { start++; }
    }
    return y;
}

// Largest preview scale (1 to 3) that leaves room for the title, the list column and the footer.
fn preview_scale(width: i32, height: i32) -> i32 {
    var scale: i32 = 1;
    for s: i32 in 2..4 {
        if PREVIEW_WIDTH * s + 38 <= width && 8 + PREVIEW_HEIGHT * s / 2 + 4 <= height { scale = s; }
    }
    return scale;
}

fn paint_library(model: Library&, frame: loon::Frame&) {
    let width = frame.area.width;
    let height = frame.area.height;
    if width < 78 || height < 22 { compact(model, frame); return; }
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    loon::surface_resize(model.surface, width, height * 2);
    loon::surface_clear(model.surface, termcade::rgb(INK));
    let ms = (clock_ns() - model.started_ns) / 1000000;
    var chrome = termcade::Canvas { model.surface, model.scratch, 1, width, height * 2, ms, .. };
    let scale = preview_scale(width, height);
    let preview_w = PREVIEW_WIDTH * scale;
    let preview_h = PREVIEW_HEIGHT * scale / 2;
    let left: i32 = if width >= 116 { 4 } else { 2 };
    let px = (width - preview_w - 3) / scale * scale;
    var py: i32 = 8 + max(0, (height - 8 - 4 - preview_h) / 2);
    while (py * 2) % scale != 0 { py++; }
    // The card in device pixels (two per row). Previews draw first and anything they spill
    // outside the card is painted over before the backdrop goes on.
    let card = loon::Rect { px - 2, (py - 1) * 2, preview_w + 4, (preview_h + 2) * 2 };
    loon::surface_fill_rect(model.surface, card, termcade::rgb(0x12163a));
    var canvas = termcade::Canvas { model.surface, model.scratch, scale, PREVIEW_WIDTH, PREVIEW_HEIGHT, ms,
        px / scale, py * 2 / scale };
    let entry = model.entries[model.selected];
    preview(model.selected, canvas, ms);
    let ink = termcade::rgb(INK);
    loon::surface_fill_rect(model.surface, loon::Rect { 0, 0, width, card.y }, ink);
    loon::surface_fill_rect(model.surface, loon::Rect { 0, card.y + card.height, width, height * 2 - card.y - card.height }, ink);
    loon::surface_fill_rect(model.surface, loon::Rect { 0, card.y, card.x, card.height }, ink);
    loon::surface_fill_rect(model.surface, loon::Rect { card.x + card.width, card.y, width - card.x - card.width, card.height }, ink);
    // Backdrop stars.
    for i: i32 in 90 + (width * height) / 40 {
        let h = downstack::hash(i * 3);
        let level = if ((ms / 400 + h) % 6) == 0 { 150 } else { 60 };
        let sx = (h % width) as i32;
        let sy = ((h / 131) % (height * 2)) as i32;
        if sx >= card.x && sx < card.x + card.width && sy >= card.y && sy < card.y + card.height { continue; }
        termcade::plot(chrome, sx, sy, termcade::rgba(0xaab4ff, level as u8));
    }
    title(chrome, ms);
    loon::render_surface(frame, loon::Rect { 0, 0, width, height }, model.surface, loon::SurfaceMode.HalfBlock);

    // List column: every game, the selected one highlighted.
    let column = card.x - left - 3;
    let gap: i32 = if height >= 40 { 2 } else { 1 };
    var row: i32 = 7;
    loon::text(frame, frame.area, left, row, "Library", row_style(MUTED));
    row++;
    for i: i32 in COUNT {
        let chosen = i == model.selected;
        let background: u32 = if chosen { SELECT_BG } else { INK };
        let item = model.entries[i];
        loon::fill(frame, loon::Rect { left - 1, row, column + 2, 1 }, row_style(BRIGHT, false, background));
        loon::text(frame, frame.area, left, row, if chosen { "›" } else { " " }, row_style(0xffd166, true, background));
        loon::text(frame, frame.area, left + column - 1, row, "●", row_style(item.accent, false, background));
        loon::text(frame, frame.area, left + 2, row, item.game.name, row_style(if chosen { item.accent } else { MUTED }, chosen, background));
        row += gap;
    }
    row += if gap == 1 { 1 } else { 0 };
    let info = entry.game;
    loon::text(frame, frame.area, left, row, entry.summary, row_style(BRIGHT, true));
    row = wrapped(frame, left, row + 1, column, entry.detail, row_style(MUTED), height - 3);
    row++;
    for i in MODES {
        let name = entry.modes[i];
        if name.len == 0 { continue; }
        loon::text(frame, frame.area, left, row, str("Best ", name), row_style(MUTED));
        let best: u8[>..] = if model.bests[i] <= 0 { str("-") }
            else if termcade::is_timed(info, i as i32) { termcade::clock_text(model.bests[i]) }
            else { str(model.bests[i]) };
        loon::text(frame, frame.area, left + 16, row, best, row_style(0xf4f6ff, true));
        row++;
    }
    if height >= 40 {
        row++;
        loon::text(frame, frame.area, left, row, "CONTROLS", row_style(MUTED));
        row = wrapped(frame, left, row + 1, column, info.controls, row_style(MUTED), height - 4);
    }
    loon::text(frame, frame.area, 0, height - 1, "  ↑ ↓ Select   Enter Play   Esc Quit", row_style(MUTED));
}

fn paint_screen(model: Library&, frame: loon::Frame&) {
    if !model.playing { paint_library(model, frame); return; }
    paint(model.shelf, model.selected, frame);
}

fn open() -> bool {
    termcade_platform::start_signals();
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var game_surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    let ok = loon_terminal::run(termcade::terminal_options()) { session =>
        var model = new_library(session.options.size, keys, surface, game_surface, scratch);
        var context = loon_terminal::EventLoop { .. };
        loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
        loon_terminal::run_effects<bool>(session, model, context, termcade::poll_shutdown, update, paint_screen)
    };
    let stopped = termcade_platform::interrupted();
    termcade_platform::stop_signals();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
