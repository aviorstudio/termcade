namespace termcade_library;

import termcade;
import loon;
import loon.terminal;
import math;
import std;
import .games;
import .runtime;
import .splash;
import termcade.board.board;
import termcade.sound.session;
import termcade.src.install;
import termcade.examples.downstack.game;

const LIBRARY_TIMER = 2;
// The preview card grows with the terminal in fine pixels (one per column, two per row) up
// to these limits, so a big terminal shows a bigger scene and never bigger pixels.
const PREVIEW_MIN_WIDTH = 38;
const PREVIEW_MAX_WIDTH = 170;
const PREVIEW_MAX_HEIGHT = 110;
const INK = 0x090b14;
const INSTALLED_ACCENT = 0x9ad0ff;

struct Library {
    entries: Entry[COUNT],
    size:    loon::TerminalSize,
    shelf:   Shelf,
    surface: loon::Surface&,
    scratch: termcade::Scratch&,
    keys:    loon_terminal::KeyTracker&,
    sound:   termcade_sound::Session&,
    // The installed games, listed after the bundled ones; `selected` counts both (bundled first).
    installed: termcade_install::Installed&,
    selected:  i32 = 0,
    // The first row of the list that is shown when the list is longer than the screen has room for.
    top: i32 = 0,
    // The installed game to run once the loop hands the terminal over (-1 for none).
    launch:  i32  = -1,
    playing: bool = false,
    // 0 is the game list, 1 the Pixel detail screen, 2 the Sound screen.
    screen:     i32    = 0,
    started_ns: i64    = 0,
    bests:      i64[4] = [0; 4],
    // The start-up splash holds on its final frame until a key; the first key during the intro
    // only jumps to that frame (`splash_skip_ms` advances the timeline), the next starts the
    // hand-off (`splash_leave_ns`), after which the Library takes over.
    splash:          bool = false,
    splash_skip_ms:  i64  = 0,
    splash_leave_ns: i64  = 0,
    // The start-up sting plays once, when the logo locks.
    sting_played: bool = false,
    // The leaderboard screens drawn over the list or over a finished game: 0 none, 3 a board, 4 submitting a run.
    overlay:   i32  = 0,
    from_game: bool = false,
    // The board shown (an index of `termcade_verify::boards()`), and what the network step owes: 1 load it, 2 submit.
    board:   i32                  = 0,
    pending: i32                  = 0,
    view:    termcade_board::View = termcade_board::View { .. },
    // Submitting: 0 asking the player to sign in, 1 confirming, 2 sending, 3 the answer.
    stage:   i32                     = 0,
    receipt: termcade_board::Receipt = termcade_board::Receipt { .. },
    // The account: the Clerk client, and the account screen (a stage, what is being typed and the last answer). `acct_from_submit`
    // returns to the submit screen after a sign-in.
    account:          termcade_board::Account = termcade_board::Account { .. },
    acct_stage:       i32                     = 0,
    acct_entry:       u8[..128]               = [],
    acct_op:          i32                     = 0,
    acct_from_submit: bool                    = false,
    // The username stage changes the username of the signed-in account (true), or finishes a sign-up that needs one (false).
    acct_rename: bool                  = false,
    acct_reply:  termcade_board::Reply = termcade_board::Reply { .. },
    // What to tell the player about the last installed game they ran (shown until the next key). Last: it is resizable.
    notice: u8[>..] = [],
}

fn new_library(size: loon::TerminalSize, keys: loon_terminal::KeyTracker&, surface: loon::Surface&,
    game_surface: loon::Surface&, scratch: termcade::Scratch&, sound: termcade_sound::Session&,
    installed: termcade_install::Installed&) -> Library {
    var model = Library { entries: catalog(), size: size, shelf: shelf(size, keys, game_surface, scratch),
        surface: surface, scratch: scratch, keys: keys, sound: sound, installed: installed, started_ns: clock_ns(), .. };
    load_bests(model);
    return model;
}

fn now_ms() -> i64 { return clock_ns() / 1000000; }

fn ui_sound(model: Library&, cue: i32) { termcade_sound::ui(model.sound, cue, now_ms()); }

// What the footer and in-game status row say about sound.
fn sound_summary(model: Library&) -> u8[>..] {
    if model.sound.muted { return str("Muted"); }
    if !model.sound.open { return str(termcade::level_name(model.sound.level), " (no device)"); }
    return str(termcade::level_name(model.sound.level));
}

fn refresh_sound_note(model: Library&) {
    model.scratch.sound_note = if model.sound.muted { str("Muted · F2") } else { [] };
}

// F2 mutes and unmutes everything at once, in the Library and in every game, without changing the saved level.
fn toggle_mute(model: Library&) {
    model.sound.muted = !model.sound.muted;
    refresh_sound_note(model);
    if !model.sound.muted { ui_sound(model, termcade_sound::UI_UNMUTE); }
}

fn mute_key(key: loon_terminal::Key) -> bool {
    return key.action == loon_terminal::KeyAction.Press && key.code == loon_terminal::KeyCode.Function && key.number == 2
        && !key.modifiers.control && !key.modifiers.alt && !key.modifiers.super_key;
}

// How many games the list holds: the bundled ones, then the installed ones.
fn total(model: Library&) -> i32 { return COUNT + model.installed.items.len as i32; }

fn load_bests(model: Library&) {
    if model.selected >= COUNT {
        let item = model.installed.items[model.selected - COUNT];
        let id = str(termcade_install::field(model.installed, item.id));
        for i in 4 { model.bests[i] = termcade::high_score(id, i as i32, (item.timed & (1 << i)) != 0).value; }
        return;
    }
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
            if key.code == loon_terminal::KeyCode.Character && (key.scalar == 'p' || key.scalar == 'P') {
                model.screen = 1;
                ui_sound(model, termcade_sound::UI_OPEN);
                return loon_terminal::LoopAction.Draw;
            }
            if key.code == loon_terminal::KeyCode.Character && (key.scalar == 's' || key.scalar == 'S') {
                model.screen = 2;
                ui_sound(model, termcade_sound::UI_OPEN);
                return loon_terminal::LoopAction.Draw;
            }
            if key.code == loon_terminal::KeyCode.Character && (key.scalar == 'l' || key.scalar == 'L') {
                open_board(model, context, false);
                return loon_terminal::LoopAction.Draw;
            }
            if key.code == loon_terminal::KeyCode.Character && (key.scalar == 'a' || key.scalar == 'A') {
                open_account(model, context, false);
                return loon_terminal::LoopAction.Draw;
            }
            let mask = termcade::key_mask(key);
            model.notice.clear();
            if (mask & termcade::bit(termcade::Button.Up)) != 0 { model.selected = (model.selected + total(model) - 1) % total(model); load_bests(model); ui_sound(model, termcade_sound::UI_MOVE); }
            else if (mask & termcade::bit(termcade::Button.Down)) != 0 { model.selected = (model.selected + 1) % total(model); load_bests(model); ui_sound(model, termcade_sound::UI_MOVE); }
            else if key.code == loon_terminal::KeyCode.Enter && key.action == loon_terminal::KeyAction.Press && model.selected >= COUNT {
                // An installed game is its own program: leave the loop so `open` can hand the terminal over.
                ui_sound(model, termcade_sound::UI_START);
                model.launch = model.selected - COUNT;
                return loon_terminal::LoopAction.Quit;
            } else if key.code == loon_terminal::KeyCode.Enter && key.action == loon_terminal::KeyAction.Press {
                ui_sound(model, termcade_sound::UI_START);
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

// The Pixel detail screen: Left and Right (or Up and Down) change the setting, which is saved
// at once. Esc, Enter or P go back to the list.
fn update_detail(model: Library&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Tick timer => { return if timer.id == LIBRARY_TIMER { loon_terminal::LoopAction.Draw } else { loon_terminal::LoopAction.Wait }; },
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release || !termcade::plain(key) && !termcade::quit_key(key) {
                return loon_terminal::LoopAction.Wait;
            }
            if termcade::quit_key(key) { return loon_terminal::LoopAction.Quit; }
            if key.code == loon_terminal::KeyCode.Escape || key.code == loon_terminal::KeyCode.Enter
                || (key.code == loon_terminal::KeyCode.Character && (key.scalar == 'p' || key.scalar == 'P')) {
                model.screen = 0;
                ui_sound(model, termcade_sound::UI_BACK);
                return loon_terminal::LoopAction.Draw;
            }
            let mask = termcade::key_mask(key);
            let back = (mask & (termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.Up))) != 0;
            let forward = (mask & (termcade::bit(termcade::Button.Right) | termcade::bit(termcade::Button.Down))) != 0;
            if !back && !forward { return loon_terminal::LoopAction.Wait; }
            model.scratch.detail = termcade::detail_step(model.scratch.detail, if forward { 1 } else { -1 });
            termcade::save_detail(model.scratch.detail);
            ui_sound(model, termcade_sound::UI_ADJUST);
            return loon_terminal::LoopAction.Draw;
        },
        Resize resize => { return loon_terminal::LoopAction.Draw; },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

// The Sound screen: Left and Right (or Up and Down) change the level, saved at once and heard at once. Esc,
// Enter or S go back to the list.
fn update_sound(model: Library&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Tick timer => { return if timer.id == LIBRARY_TIMER { loon_terminal::LoopAction.Draw } else { loon_terminal::LoopAction.Wait }; },
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release || !termcade::plain(key) && !termcade::quit_key(key) {
                return loon_terminal::LoopAction.Wait;
            }
            if termcade::quit_key(key) { return loon_terminal::LoopAction.Quit; }
            if key.code == loon_terminal::KeyCode.Escape || key.code == loon_terminal::KeyCode.Enter
                || (key.code == loon_terminal::KeyCode.Character && (key.scalar == 's' || key.scalar == 'S')) {
                model.screen = 0;
                ui_sound(model, termcade_sound::UI_BACK);
                return loon_terminal::LoopAction.Draw;
            }
            let mask = termcade::key_mask(key);
            let back = (mask & (termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.Up))) != 0;
            let forward = (mask & (termcade::bit(termcade::Button.Right) | termcade::bit(termcade::Button.Down))) != 0;
            if !back && !forward { return loon_terminal::LoopAction.Wait; }
            model.sound.level = termcade::level_step(model.sound.level, if forward { 1 } else { -1 });
            termcade::save_sound_level(model.sound.level);
            ui_sound(model, termcade_sound::UI_ADJUST);
            return loon_terminal::LoopAction.Draw;
        },
        Resize resize => { return loon_terminal::LoopAction.Draw; },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

const SPLASH_TIMER_MS = 40;

fn end_splash(model: Library&, context: loon_terminal::EventLoop&) {
    model.splash = false;
    loon_terminal::cancel_timer(context, LIBRARY_TIMER);
    loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
}

fn splash_ms(model: Library&) -> i64 { return (clock_ns() - model.started_ns) / 1000000 + model.splash_skip_ms; }

// Keys are consumed by the splash (Ctrl-C still quits); the Library never sees them.
fn update_splash(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release { return loon_terminal::LoopAction.Wait; }
            if key.modifiers.control && termcade::quit_key(key) { return loon_terminal::LoopAction.Quit; }
            if model.splash_leave_ns != 0 { return loon_terminal::LoopAction.Wait; }
            let shown = splash_ms(model);
            if shown < termcade_splash::HOLD_MS { model.splash_skip_ms += termcade_splash::HOLD_MS - shown; }
            else { model.splash_leave_ns = clock_ns(); ui_sound(model, termcade_sound::UI_CONFIRM); }
            return loon_terminal::LoopAction.Draw;
        },
        Tick timer => {
            if timer.id != LIBRARY_TIMER { return loon_terminal::LoopAction.Wait; }
            if !model.sting_played && splash_ms(model) >= termcade_splash::LOCK {
                model.sting_played = true;
                ui_sound(model, termcade_sound::UI_STING);
            }
            if model.splash_leave_ns != 0 && (clock_ns() - model.splash_leave_ns) / 1000000 >= termcade_splash::GLIDE_MS { end_splash(model, context); }
            return loon_terminal::LoopAction.Draw;
        },
        Resize resize => {
            if !termcade_splash::fits(resize.size.width, resize.size.height) { end_splash(model, context); }
            return loon_terminal::LoopAction.Draw;
        },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

fn update(model: Library&, context: loon_terminal::EventLoop&, terminal: loon_terminal::Event) -> loon_terminal::LoopAction {
    match terminal {
        Resize resize => { model.size = resize.size; },
        Key input => {
            if mute_key(input.key) { toggle_mute(model); return loon_terminal::LoopAction.Draw; }
        },
        _ => {},
    }
    if model.splash && !model.playing { return update_splash(model, context, terminal); }
    if model.overlay != 0 { return update_overlay(model, context, terminal); }
    if model.playing && key_of(terminal, 's', 'l') != 0 && finished(model.shelf, model.selected) && offers_board(model) {
        if key_of(terminal, 's', 'l') == 1 { open_submit(model, context); } else { open_board(model, context, true); }
        return loon_terminal::LoopAction.Draw;
    }
    if !model.playing && model.screen == 1 { return update_detail(model, terminal); }
    if !model.playing && model.screen == 2 { return update_sound(model, terminal); }
    if !model.playing { return update_menu(model, context, terminal); }
    var back = false;
    let action = drive(model.shelf, model.selected, false, model.size, context, terminal, back);
    // Sounds the game reported during this wake, in step order, before the next paint.
    termcade_sound::flush(model.sound, model.entries[model.selected].game.id, now_ms());
    if back {
        model.playing = false;
        ui_sound(model, termcade_sound::UI_BACK);
        load_bests(model);
        loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
        return loon_terminal::LoopAction.Draw;
    }
    return action;
}

// ---- Leaderboard ----

const OVERLAY_BOARD = 3;
const OVERLAY_SUBMIT = 4;
const OVERLAY_ACCOUNT = 5;
const STAGE_SIGNIN = 0;
const STAGE_CONFIRM = 1;
const STAGE_SENDING = 2;
const STAGE_RESULT = 3;

// 1 when `event` is a press of the letter `first`, 2 for `second`, otherwise 0 (either case).
fn key_of(event: loon_terminal::Event, first: i64, second: i64) -> i32 {
    match event {
        Key input => {
            let key = input.key;
            if key.action != loon_terminal::KeyAction.Press || !termcade::plain(key) || key.code != loon_terminal::KeyCode.Character { return 0; }
            if key.scalar == first || key.scalar == first - 32 { return 1; }
            if key.scalar == second || key.scalar == second - 32 { return 2; }
            return 0;
        },
        _ => { return 0; },
    }
}

// The leaderboard board of the finished run in the selected game, or -1.
fn finished_board(model: Library&) -> i32 {
    let result = outcome(model.shelf, model.selected);
    if !result.complete || !result.ranked { return -1; }
    return termcade_board::board_of(model.entries[model.selected].game.id, result.category);
}

fn offers_board(model: Library&) -> bool { return model.selected < COUNT && finished_board(model) >= 0; }

// The run-complete controls offer the leaderboard only when this run can be submitted.
fn refresh_finish_hint(model: Library&) {
    model.scratch.finish_hint.clear();
    if model.playing && model.selected < COUNT && finished(model.shelf, model.selected) && finished_board(model) >= 0 {
        model.scratch.finish_hint.append("S Submit score · L Leaderboard · ");
    }
}

fn start_overlay(model: Library&, context: loon_terminal::EventLoop&, overlay: i32) {
    model.overlay = overlay;
    ui_sound(model, termcade_sound::UI_OPEN);
    loon_terminal::set_timer(context, LIBRARY_TIMER, 50, true);
}

fn close_overlay(model: Library&, context: loon_terminal::EventLoop&) {
    model.overlay = 0;
    model.pending = 0;
    ui_sound(model, termcade_sound::UI_BACK);
    if model.playing { loon_terminal::cancel_timer(context, LIBRARY_TIMER); }
}

fn open_board(model: Library&, context: loon_terminal::EventLoop&, from_game: bool) {
    var index: i32 = -1;
    if from_game { index = finished_board(model); }
    else if model.selected < COUNT {
        let game = model.entries[model.selected].game.id;
        for i in termcade_verify::BOARDS { if index < 0 && termcade_board::board_game(i as i32) == game { index = i as i32; } }
    }
    if index < 0 {
        model.notice.clear();
        model.notice.append("This game has no leaderboard");
        return;
    }
    model.notice.clear();
    model.board = index;
    model.from_game = from_game;
    model.pending = 1;
    model.view = termcade_board::View { .. };
    start_overlay(model, context, OVERLAY_BOARD);
}

fn open_submit(model: Library&, context: loon_terminal::EventLoop&) {
    let index = finished_board(model);
    if index < 0 { return; }
    model.board = index;
    model.from_game = true;
    model.receipt = termcade_board::Receipt { .. };
    model.stage = if termcade_board::has_account(model.account) { STAGE_CONFIRM } else { STAGE_SIGNIN };
    start_overlay(model, context, OVERLAY_SUBMIT);
}

fn update_overlay(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event) -> loon_terminal::LoopAction {
    match event {
        Tick timer => {
            if timer.id != LIBRARY_TIMER { return loon_terminal::LoopAction.Wait; }
            // The network step runs on the tick after its screen was drawn, so "Loading" or "Sending" is on screen meanwhile.
            if model.pending == 1 {
                model.pending = 0;
                termcade_board::load_board(model.board, model.view);
            } else if model.pending == 2 {
                model.pending = 0;
                let replay = model.scratch.replay[..];
                termcade_board::submit(model.board, replay, model.account, model.receipt);
                model.stage = STAGE_RESULT;
                if model.receipt.ok { ui_sound(model, termcade_sound::UI_START); }
            } else if model.pending == 3 {
                model.pending = 0;
                run_account_step(model);
            }
            return loon_terminal::LoopAction.Draw;
        },
        Key input => {
            let key = input.key;
            if key.action == loon_terminal::KeyAction.Release || !termcade::plain(key) && !termcade::quit_key(key) {
                return loon_terminal::LoopAction.Wait;
            }
            if key.modifiers.control && termcade::quit_key(key) { return loon_terminal::LoopAction.Quit; }
            if model.overlay == OVERLAY_BOARD { return update_board(model, context, event, key); }
            if model.overlay == OVERLAY_ACCOUNT { return update_account(model, context, event, key); }
            return update_submit(model, context, event, key);
        },
        Resize resize => { return loon_terminal::LoopAction.Draw; },
        _ => {},
    }
    return loon_terminal::LoopAction.Wait;
}

fn update_board(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    if model.pending == 1 { return loon_terminal::LoopAction.Wait; }
    if key.code == loon_terminal::KeyCode.Escape || key.code == loon_terminal::KeyCode.Enter || termcade::quit_key(key) {
        close_overlay(model, context);
        return loon_terminal::LoopAction.Draw;
    }
    let mask = termcade::key_mask(key);
    let back = (mask & (termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.Up))) != 0;
    let forward = (mask & (termcade::bit(termcade::Button.Right) | termcade::bit(termcade::Button.Down))) != 0;
    if back || forward {
        let count = termcade_verify::BOARDS as i32;
        model.board = (model.board + count + (if forward { 1 } else { -1 })) % count;
        model.pending = 1;
        model.view = termcade_board::View { .. };
        ui_sound(model, termcade_sound::UI_MOVE);
        return loon_terminal::LoopAction.Draw;
    }
    if key_of(event, 'r', 'r') != 0 { model.pending = 1; model.view = termcade_board::View { .. }; return loon_terminal::LoopAction.Draw; }
    if model.from_game && key_of(event, 's', 's') != 0 {
        model.overlay = OVERLAY_SUBMIT;
        model.receipt = termcade_board::Receipt { .. };
        model.stage = if termcade_board::has_account(model.account) { STAGE_CONFIRM } else { STAGE_SIGNIN };
        return loon_terminal::LoopAction.Draw;
    }
    return loon_terminal::LoopAction.Wait;
}

fn name_char(key: loon_terminal::Key) -> bool {
    if key.code != loon_terminal::KeyCode.Character { return false; }
    let c = key.scalar;
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-';
}

fn update_submit(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    if model.stage == STAGE_SENDING { return loon_terminal::LoopAction.Wait; }
    let escape = key.code == loon_terminal::KeyCode.Escape;
    let enter = key.code == loon_terminal::KeyCode.Enter;
    if escape {
        close_overlay(model, context);
        return loon_terminal::LoopAction.Draw;
    }
    if model.stage == STAGE_SIGNIN {
        if enter || key_of(event, 'a', 'a') != 0 { open_account(model, context, true); return loon_terminal::LoopAction.Draw; }
        return loon_terminal::LoopAction.Wait;
    }
    if model.stage == STAGE_CONFIRM {
        if enter { model.stage = STAGE_SENDING; model.pending = 2; return loon_terminal::LoopAction.Draw; }
        if key_of(event, 'a', 'a') != 0 { open_account(model, context, true); return loon_terminal::LoopAction.Draw; }
        return loon_terminal::LoopAction.Wait;
    }
    // The answer.
    if model.receipt.ok {
        if enter { close_overlay(model, context); return loon_terminal::LoopAction.Draw; }
        if key_of(event, 'l', 'l') != 0 { model.overlay = OVERLAY_BOARD; model.pending = 1; model.view = termcade_board::View { .. }; return loon_terminal::LoopAction.Draw; }
        return loon_terminal::LoopAction.Wait;
    }
    if model.receipt.signin_problem {
        if enter || key_of(event, 'a', 'a') != 0 { open_account(model, context, true); return loon_terminal::LoopAction.Draw; }
        return loon_terminal::LoopAction.Wait;
    }
    if model.receipt.needs_username {
        // Onboarding: straight to the username field of the account screen, and back here to send the run.
        if enter || key_of(event, 'a', 'a') != 0 {
            open_account(model, context, true);
            model.acct_stage = AC_NAME;
            model.acct_rename = true;
            return loon_terminal::LoopAction.Draw;
        }
        return loon_terminal::LoopAction.Wait;
    }
    if enter || key_of(event, 't', 't') != 0 { model.stage = STAGE_SENDING; model.pending = 2; return loon_terminal::LoopAction.Draw; }
    if key_of(event, 'a', 'a') != 0 { open_account(model, context, true); return loon_terminal::LoopAction.Draw; }
    return loon_terminal::LoopAction.Wait;
}

// ---- The account screen ----

const AC_HOME = 0;
const AC_IDENT = 1;
const AC_EMAIL = 2;
const AC_CODE = 3;
const AC_NAME = 4;
const AC_WORK = 5;
const AC_DONE = 6;

const OP_SIGN_IN = 1;
const OP_SIGN_UP = 2;
const OP_CODE = 3;
const OP_USERNAME = 4;
const OP_RESEND = 5;
const OP_SIGN_OUT = 6;
const OP_RENAME = 7;

fn open_account(model: Library&, context: loon_terminal::EventLoop&, from_submit: bool) {
    model.acct_from_submit = from_submit;
    model.acct_stage = AC_HOME;
    model.acct_entry.clear();
    model.acct_reply = termcade_board::Reply { .. };
    termcade_board::account_load(model.account);
    if model.overlay == 0 { start_overlay(model, context, OVERLAY_ACCOUNT); } else { model.overlay = OVERLAY_ACCOUNT; ui_sound(model, termcade_sound::UI_OPEN); }
}

// Leaves the account screen: back to the submit screen it came from (now signed in, ready to send), or out.
fn leave_account(model: Library&, context: loon_terminal::EventLoop&) {
    if model.acct_from_submit {
        model.overlay = OVERLAY_SUBMIT;
        model.stage = if termcade_board::has_account(model.account) { STAGE_CONFIRM } else { STAGE_SIGNIN };
        model.receipt = termcade_board::Receipt { .. };
        return;
    }
    close_overlay(model, context);
}

fn begin_work(model: Library&, op: i32) {
    model.acct_op = op;
    model.acct_stage = AC_WORK;
    model.pending = 3;
}

// Runs the network step the player asked for, on the tick after "Working" was drawn.
fn run_account_step(model: Library&) {
    var reply = termcade_board::Reply { .. };
    let entry = str(model.acct_entry[..]);
    let op = model.acct_op;
    if op == OP_SIGN_IN { termcade_board::sign_in_begin(model.account, entry[..], reply); }
    else if op == OP_SIGN_UP { termcade_board::sign_up_begin(model.account, entry[..], reply); }
    else if op == OP_CODE { termcade_board::code_submit(model.account, entry[..], reply); }
    else if op == OP_USERNAME { termcade_board::username_submit(model.account, entry[..], reply); }
    else if op == OP_RESEND { termcade_board::code_resend(model.account, reply); }
    else if op == OP_RENAME { termcade_board::username_change(model.account, entry[..], reply); }
    else { termcade_board::sign_out(model.account, reply); }
    model.acct_reply = reply;
    let answer = reply.answer;
    if answer == termcade_board::Answer.CodeSent {
        model.acct_stage = AC_CODE;
        if op != OP_RESEND { model.acct_entry.clear(); }
        model.acct_reply.message.clear();
        model.acct_reply.message.append(if op == OP_RESEND { "A new code is on its way." } else { "A code was sent to your email address." });
    } else if answer == termcade_board::Answer.NeedsUsername {
        model.acct_stage = AC_NAME;
        model.acct_rename = false;
        model.acct_entry.clear();
    } else if answer == termcade_board::Answer.ChooseUsername {
        // Signed in, with no username yet: onboarding. The message above the field says why.
        model.acct_stage = AC_NAME;
        model.acct_rename = true;
        model.acct_entry.clear();
    } else if answer == termcade_board::Answer.SignedIn || answer == termcade_board::Answer.SignedOut || answer == termcade_board::Answer.NameSet {
        model.acct_stage = AC_DONE;
        ui_sound(model, termcade_sound::UI_START);
    } else if op == OP_SIGN_IN || op == OP_SIGN_UP {
        model.acct_stage = AC_DONE;
    } else {
        // A wrong code or a taken username can be retried where it was typed.
        model.acct_stage = if op == OP_USERNAME || op == OP_RENAME { AC_NAME } else if op == OP_SIGN_OUT { AC_DONE } else { AC_CODE };
    }
}

// Whether the key is a character for the field being typed.
fn entry_char(model: Library&, key: loon_terminal::Key) -> bool {
    if key.code != loon_terminal::KeyCode.Character { return false; }
    let c = key.scalar;
    if model.acct_stage == AC_CODE { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
    if model.acct_stage == AC_NAME { return name_char(key); }
    return c > 32 && c < 127;
}

fn update_account(model: Library&, context: loon_terminal::EventLoop&, event: loon_terminal::Event, key: loon_terminal::Key) -> loon_terminal::LoopAction {
    let stage = model.acct_stage;
    if stage == AC_WORK { return loon_terminal::LoopAction.Wait; }
    let escape = key.code == loon_terminal::KeyCode.Escape;
    let enter = key.code == loon_terminal::KeyCode.Enter;
    if stage == AC_HOME || stage == AC_DONE {
        if escape || (stage == AC_DONE && enter) {
            if stage == AC_DONE && !escape { model.acct_stage = AC_HOME; model.acct_reply = termcade_board::Reply { .. }; if model.acct_from_submit && termcade_board::has_account(model.account) { leave_account(model, context); } return loon_terminal::LoopAction.Draw; }
            leave_account(model, context);
            return loon_terminal::LoopAction.Draw;
        }
        if key_of(event, 'i', 'i') != 0 { model.acct_stage = AC_IDENT; model.acct_entry.clear(); model.acct_reply = termcade_board::Reply { .. }; return loon_terminal::LoopAction.Draw; }
        if key_of(event, 'u', 'u') != 0 { model.acct_stage = AC_EMAIL; model.acct_entry.clear(); model.acct_reply = termcade_board::Reply { .. }; return loon_terminal::LoopAction.Draw; }
        if key_of(event, 'o', 'o') != 0 && termcade_board::has_account(model.account) { begin_work(model, OP_SIGN_OUT); return loon_terminal::LoopAction.Draw; }
        if stage == AC_HOME && key_of(event, 'n', 'n') != 0 && termcade_board::has_account(model.account) {
            model.acct_stage = AC_NAME;
            model.acct_rename = true;
            model.acct_entry.clear();
            model.acct_reply = termcade_board::Reply { .. };
            return loon_terminal::LoopAction.Draw;
        }
        return loon_terminal::LoopAction.Wait;
    }
    if escape {
        termcade_board::flow_cancel(model.account);
        model.acct_stage = AC_HOME;
        model.acct_entry.clear();
        model.acct_reply = termcade_board::Reply { .. };
        return loon_terminal::LoopAction.Draw;
    }
    if enter && model.acct_entry.len > 0 {
        begin_work(model, if stage == AC_IDENT { OP_SIGN_IN } else if stage == AC_EMAIL { OP_SIGN_UP } else if stage == AC_CODE { OP_CODE } else if model.acct_rename { OP_RENAME } else { OP_USERNAME });
        return loon_terminal::LoopAction.Draw;
    }
    // The code can be asked for again with Tab (letters are part of a code).
    if stage == AC_CODE && key.code == loon_terminal::KeyCode.Tab { begin_work(model, OP_RESEND); return loon_terminal::LoopAction.Draw; }
    if key.code == loon_terminal::KeyCode.Backspace && model.acct_entry.len > 0 { model.acct_entry.pop(); return loon_terminal::LoopAction.Draw; }
    if entry_char(model, key) && model.acct_entry.len < 120 { model.acct_entry.push(key.scalar as! u8); return loon_terminal::LoopAction.Draw; }
    return loon_terminal::LoopAction.Wait;
}

fn paint_account(model: Library&, frame: loon::Frame&) {
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    let left: i32 = 2;
    loon::text(frame, frame.area, left, 1, "Account", row_style(0x7ce8ff, true));
    let who = termcade_board::account_label(model.account);
    let signed = termcade_board::has_account(model.account);
    let as_who = if who.len > 0 { str(" as ", who[..]) } else { str("") };
    let status = if signed { str("Signed in", as_who[..]) } else { str("Not signed in") };
    loon::text(frame, frame.area, left, 2, status[..], row_style(if signed { 0x6dffb0 } else { MUTED }, signed));
    var controls = "";
    let stage = model.acct_stage;
    if stage == AC_HOME {
        loon::text(frame, frame.area, left, 4, "An account puts your verified scores on the leaderboard under your username.", row_style(MUTED));
        loon::text(frame, frame.area, left, 5, "You sign in with an email code: no password is kept. Your scores stay on this computer either way.", row_style(MUTED));
        if signed {
            let name = termcade_board::account_name();
            let shown = if name.len > 0 { str("Username: ", name[..]) } else { str("Username: not chosen yet") };
            loon::text(frame, frame.area, left, 3, shown[..], row_style(BRIGHT));
        }
        controls = if signed { "  N Change username   I Sign in   U Sign up   O Sign out   Esc Back" } else { "  I Sign in   U Sign up   Esc Back" };
    } else if stage == AC_IDENT || stage == AC_EMAIL {
        loon::text(frame, frame.area, left, 4, if stage == AC_IDENT { "Your email address or username:" } else { "Your email address:" }, row_style(MUTED));
        loon::text(frame, frame.area, left, 6, str(model.acct_entry[..], "_")[..], row_style(0xffd166, true));
        loon::text(frame, frame.area, left, 8, "Clerk emails you a code. Nothing else is asked.", row_style(MUTED));
        controls = "  Type   Enter Send a code   Esc Cancel";
    } else if stage == AC_CODE {
        loon::text(frame, frame.area, left, 4, "Enter the code from the email:", row_style(MUTED));
        loon::text(frame, frame.area, left, 6, str("Code: ", model.acct_entry[..], "_")[..], row_style(0xffd166, true));
        controls = "  Type   Enter Submit   Tab Send a new code   Esc Cancel";
    } else if stage == AC_NAME {
        loon::text(frame, frame.area, left, 4, if model.acct_rename { "Choose your username: 3 to 20 letters, digits, _ or -." } else { "Choose a username for the leaderboard: letters, digits, _ or -." }, row_style(MUTED));
        if model.acct_rename { loon::text(frame, frame.area, left, 5, "It is your Clerk username too, and the name shown on the leaderboard.", row_style(MUTED)); }
        loon::text(frame, frame.area, left, 6, str("Username: ", model.acct_entry[..], "_")[..], row_style(0xffd166, true));
        controls = "  Type   Enter Continue   Esc Cancel";
    } else if stage == AC_WORK {
        loon::text(frame, frame.area, left, 4, "Working…", row_style(MUTED));
    } else {
        let ok = model.acct_reply.answer == termcade_board::Answer.SignedIn || model.acct_reply.answer == termcade_board::Answer.SignedOut || model.acct_reply.answer == termcade_board::Answer.NameSet;
        let text = if model.acct_reply.answer == termcade_board::Answer.NameSet { str("Your username is now ", termcade_board::account_name()[..], ".") }
            else if model.acct_reply.answer == termcade_board::Answer.SignedIn { str("You are signed in", as_who[..], ".") }
            else if model.acct_reply.answer == termcade_board::Answer.SignedOut { str("You are signed out.") }
            else { str(model.acct_reply.message[..]) };
        loon::text(frame, frame.area, left, 4, text[..], row_style(if ok { 0x6dffb0 } else { 0xffd166 }, true));
        controls = "  Enter Continue   Esc Back";
    }
    let notice_row: i32 = if stage == AC_CODE || stage == AC_NAME { 8 } else { 10 };
    if stage != AC_DONE && stage != AC_HOME && stage != AC_WORK && model.acct_reply.message.len > 0 {
        loon::text(frame, frame.area, left, notice_row, model.acct_reply.message[..], row_style(0xffd166));
    }
    loon::text(frame, frame.area, 0, frame.area.height - 1, controls, row_style(MUTED));
}

fn board_title(model: Library&) -> u8[>..] {
    let game = termcade_board::board_game(model.board);
    var name = str(game);
    for i in COUNT { if model.entries[i].game.id == game { name = str(model.entries[i].game.name); } }
    return str(name, " · ", termcade_board::board_mode(model.board));
}

fn paint_board(model: Library&, frame: loon::Frame&) {
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    let left: i32 = 2;
    loon::text(frame, frame.area, left, 1, str("Leaderboard · ", board_title(model)[..])[..], row_style(0x7ce8ff, true));
    let timed = termcade_board::board_timed(model.board);
    loon::text(frame, frame.area, left, 2, str(if timed { "Fastest first" } else { "Highest first" }, " · simulation ", termcade::SIM_VERSION, " · ", termcade_board::base_url()[..])[..], row_style(MUTED));
    if model.pending == 1 {
        loon::text(frame, frame.area, left, 4, "Loading…", row_style(MUTED));
    } else if !model.view.ok {
        loon::text(frame, frame.area, left, 4, model.view.message[..], row_style(0xffd166));
    } else if model.view.rows.len == 0 {
        loon::text(frame, frame.area, left, 4, "No runs on this board yet. Finish a run and press S to submit it.", row_style(MUTED));
    } else {
        var row: i32 = 4;
        for i in model.view.rows.len {
            if i as i32 == model.view.gap_at { loon::text(frame, frame.area, left + 4, row, "…", row_style(MUTED)); row++; }
            let entry = model.view.rows[i];
            let background: u32 = if entry.me { SELECT_BG } else { INK };
            let line = str("#", entry.rank, "  ", entry.name[..], "  ", termcade_board::score_text(model.board, entry.score)[..]);
            loon::fill(frame, loon::Rect { left, row, 40, 1 }, row_style(BRIGHT, false, background));
            loon::text(frame, frame.area, left, row, line[..], row_style(if entry.me { 0xffd166 } else { BRIGHT }, entry.me, background));
            row++;
            if row >= frame.area.height - 2 { break; }
        }
    }
    let controls = if model.from_game { "  ← → Other board   R Refresh   S Submit score   Esc Back" } else { "  ← → Other board   R Refresh   Esc Back" };
    loon::text(frame, frame.area, 0, frame.area.height - 1, controls, row_style(MUTED));
}

fn paint_submit(model: Library&, frame: loon::Frame&) {
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    let left: i32 = 2;
    let result = outcome(model.shelf, model.selected);
    loon::text(frame, frame.area, left, 1, str("Submit score · ", board_title(model)[..])[..], row_style(0x7ce8ff, true));
    loon::text(frame, frame.area, left, 2, str("This run: ", termcade_board::score_text(model.board, result.score)[..])[..], row_style(BRIGHT));
    var controls = "  Esc Cancel";
    if model.stage == STAGE_SIGNIN {
        loon::text(frame, frame.area, left, 4, "Sign in to put this score on the leaderboard.", row_style(BRIGHT));
        loon::text(frame, frame.area, left, 5, "Your score is already saved on this computer. An account only adds it to the shared board.", row_style(MUTED));
        controls = "  A Sign in or sign up   Esc Cancel";
    } else if model.stage == STAGE_CONFIRM {
        let who = termcade_board::account_label(model.account);
        let as_name = if who.len > 0 { str(who[..]) } else { str("your account") };
        loon::text(frame, frame.area, left, 4, str("Send this run as ", as_name[..], " to ", termcade_board::base_url()[..], "?")[..], row_style(BRIGHT));
        loon::text(frame, frame.area, left, 5, "The score is checked by replaying the run, so the replay of this run is uploaded with your account name.", row_style(MUTED));
        loon::text(frame, frame.area, left, 6, "A short-lived session token proves it is you; nothing else is sent.", row_style(MUTED));
        controls = "  Enter Submit   A Account   Esc Cancel";
    } else if model.stage == STAGE_SENDING {
        loon::text(frame, frame.area, left, 4, "Sending…", row_style(MUTED));
        controls = "";
    } else if model.receipt.ok {
        loon::text(frame, frame.area, left, 4, str("Accepted: rank #", model.receipt.rank, " with ", termcade_board::score_text(model.board, model.receipt.best)[..],
            if model.receipt.new_best { " (a new best)" } else { " (your best is unchanged)" })[..], row_style(0x6dffb0, true));
        controls = "  Enter Done   L Leaderboard";
    } else {
        loon::text(frame, frame.area, left, 4, model.receipt.message[..], row_style(0xffd166, true));
        controls = if model.receipt.signin_problem { "  Enter Sign in   Esc Cancel" } else if model.receipt.needs_username { "  Enter Choose a username   Esc Cancel" } else { "  Enter Try again   A Account   Esc Cancel" };
    }
    loon::text(frame, frame.area, 0, frame.area.height - 1, controls, row_style(MUTED));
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
    // The list scrolls to keep the selection in view; installed games follow the bundled ones.
    let rows = max(1, area.height - 3);
    let first = max(0, min(model.selected - rows + 1, total(model) - rows));
    for i: i32 in total(model) {
        let selected = i == model.selected;
        if i >= first && i < first + rows {
            let name = if i < COUNT { str(model.entries[i].game.name) }
                else { str(termcade_install::field(model.installed, model.installed.items[i - COUNT].name)) };
            loon::text(frame, area, area.x, area.y + 2 + i - first, str(if selected { "› " } else { "  " }, name),
                if selected { accent } else { loon::Style { .. } });
        }
    }
    loon::text(frame, area, area.x, area.y + area.height - 1, "↑ ↓ Select   Enter Play   L Board   A Account   P Pixels   S Sound   Esc Quit", loon::Style { dim: true, .. });
}

// The card of an installed game, which has no preview of its own: its name in the pixel font and where it came from.
fn installed_card(c: termcade::Canvas&, name: const u8[:], source: const u8[:], ms: i64) {
    let size: i32 = if termcade::text_width_px(name, 2) <= c.width - 4 { 2 } else { 1 };
    let fit = max(1, (c.width - 4) / (4 * size));
    let shown = name[..min(name.len, fit)];
    let x = c.width / 2 - termcade::text_width_px(shown, size) / 2;
    let y = c.height / 2 - 6;
    termcade::text_px(c, x + 1, y + 1, shown, termcade::rgb(0x05060f), size);
    termcade::text_px(c, x, y, shown, termcade::rgb(INSTALLED_ACCENT), size);
    let tail = source[..min(source.len, max(1, (c.width - 4) / 4))];
    termcade::text_px(c, c.width / 2 - termcade::text_width_px(tail, 1) / 2, y + 7 * size + 3, tail, termcade::rgb(MUTED), 1);
    let sweep = ((ms / 30) % (c.width + 12)) as i32 - 6;
    for dx: i32 in -2..3 { termcade::fill_rect(c, sweep + dx, y - 2, 1, 7 * size + 2, termcade::rgba(0xffffff, (40 - abs(dx) * 14) as u8)); }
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
    let left: i32 = if width >= 116 { 4 } else { 2 };
    let preview_w = clamp(width - 44, PREVIEW_MIN_WIDTH, PREVIEW_MAX_WIDTH);
    let preview_h = clamp((height - 12) * 2, 24, PREVIEW_MAX_HEIGHT) / 2 * 2;
    let px = width - preview_w - 3;
    let py: i32 = 8 + max(0, (height - 8 - 4 - preview_h / 2) / 2);
    // The card in device pixels (two per row). Previews draw first and anything they spill
    // outside the card is painted over before the backdrop goes on.
    let card = loon::Rect { px - 2, (py - 1) * 2, preview_w + 4, preview_h + 4 };
    loon::surface_fill_rect(model.surface, card, termcade::rgb(0x12163a));
    var canvas = termcade::Canvas { model.surface, model.scratch, 1, preview_w, preview_h, ms, px, py * 2 };
    let on_installed = model.selected >= COUNT;
    let entry = model.entries[min(model.selected, COUNT - 1)];
    // A game with declared layers previews into its own layer surfaces over the card (the same
    // modes it plays with); the others draw straight into the Library's HalfBlock pixels. An
    // installed game is a separate program with no preview, so its card shows its name.
    let layered = !on_installed && entry.game.layer_count > 0;
    var card_layers = termcade::Canvas { model.surface, model.scratch, 1, preview_w, preview_h, ms, 0, 0 };
    if layered {
        card_layers = termcade::begin_canvas(entry.game, model.scratch, model.surface, 1, preview_w, preview_h, ms, termcade::rgb(0x12163a));
        preview(model.selected, card_layers, ms);
    } else if on_installed {
        let item = model.installed.items[model.selected - COUNT];
        installed_card(canvas, termcade_install::field(model.installed, item.name),
            str(termcade_install::field(model.installed, item.repo), "@", termcade_install::field(model.installed, item.tag)), ms);
    } else {
        preview(model.selected, canvas, ms);
    }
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
    if layered { termcade::render_layers(frame, px, py, card_layers); }

    // List column: every game, the selected one highlighted. Installed games follow the bundled ones under an
    // "Installed" heading; when the list is longer than the screen has room for it scrolls.
    let column = card.x - left - 3;
    let extra = model.installed.items.len as i32;
    let gap: i32 = if height >= 40 && extra == 0 { 2 } else { 1 };
    let list_rows = if extra > 0 { COUNT + extra + 1 } else { COUNT };
    let visible = if extra == 0 { COUNT } else { min(list_rows, COUNT + max(0, (height - 24) / 2)) };
    let chosen_row = if model.selected >= COUNT { model.selected + 1 } else { model.selected };
    if chosen_row < model.top || chosen_row == COUNT + 1 && model.top > COUNT { model.top = if chosen_row == COUNT + 1 { COUNT } else { chosen_row }; }
    if chosen_row >= model.top + visible { model.top = chosen_row - visible + 1; }
    model.top = clamp(model.top, 0, list_rows - visible);
    var row: i32 = 7;
    let heading: u8[>..] = if extra > 0 { str("Library (", extra, " installed below)") } else { str("Library") };
    loon::text(frame, frame.area, left, row, heading, row_style(MUTED));
    if model.top > 0 { loon::text(frame, frame.area, left + column - 3, row, "▲", row_style(MUTED)); }
    if model.top + visible < list_rows { loon::text(frame, frame.area, left + column - 1, row, "▼", row_style(MUTED)); }
    row++;
    for line: i32 in model.top..model.top + visible {
        if extra > 0 && line == COUNT {
            loon::text(frame, frame.area, left, row, str("Installed (", extra, ")"), row_style(MUTED));
            row += gap;
            continue;
        }
        let i = if extra > 0 && line > COUNT { line - 1 } else { line };
        let chosen = i == model.selected;
        let background: u32     = if chosen { SELECT_BG } else { INK };
        let name:       u8[>..] = if i < COUNT { str(model.entries[i].game.name) }
            else { str(termcade_install::field(model.installed, model.installed.items[i - COUNT].name)) };
        let accent: u32 = if i < COUNT { model.entries[i].accent } else { INSTALLED_ACCENT };
        loon::fill(frame, loon::Rect { left - 1, row, column + 2, 1 }, row_style(BRIGHT, false, background));
        loon::text(frame, frame.area, left, row, if chosen { "›" } else { " " }, row_style(0xffd166, true, background));
        loon::text(frame, frame.area, left + column - 1, row, "●", row_style(accent, false, background));
        loon::text(frame, frame.area, left + 2, row, name[..min(name.len, column - 4)], row_style(if chosen { accent } else { MUTED }, chosen, background));
        row += gap;
    }
    row += if gap == 1 && height >= 30 && extra == 0 { 1 } else { 0 };
    let info = entry.game;
    if on_installed {
        let item = model.installed.items[model.selected - COUNT];
        loon::text(frame, frame.area, left, row, "Installed game", row_style(BRIGHT, true));
        row = wrapped(frame, left, row + 1, column,
            str(termcade_install::field(model.installed, item.repo), "@", termcade_install::field(model.installed, item.tag)), row_style(MUTED), height - 3);
        row++;
        for i in 4 {
            if i > 0 && model.bests[i] <= 0 { continue; }
            let label: u8[>..] = if i == 0 { str("Best") } else { str("Best mode ", i) };
            loon::text(frame, frame.area, left, row, label, row_style(MUTED));
            let best: u8[>..] = if model.bests[i] <= 0 { str("-") }
                else if (item.timed & (1 << i)) != 0 { termcade::clock_text(model.bests[i]) }
                else { str(model.bests[i]) };
            loon::text(frame, frame.area, left + 16, row, best, row_style(0xf4f6ff, true));
            row++;
        }
        if height >= 40 {
            row++;
            loon::text(frame, frame.area, left, row, "CONTROLS", row_style(MUTED));
            row = wrapped(frame, left, row + 1, column, termcade_install::field(model.installed, item.controls), row_style(MUTED), height - 4);
        }
    } else {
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
    }
    if model.notice.len > 0 {
        loon::text(frame, frame.area, 0, height - 2, str("  ", model.notice[..min(model.notice.len, width - 4)]), row_style(0xffb347));
    }
    loon::text(frame, frame.area, 0, height - 1,
        str("  ↑↓ Move  Enter Play  L Board  P Pixel detail: ", detail_summary(model), "  S Sound: ", sound_summary(model), "  Esc Quit"), row_style(MUTED));
}

// "Auto (Sextant)" or the chosen name, for the footer.
fn detail_summary(model: Library&) -> u8[>..] {
    let setting = model.scratch.detail;
    if setting == termcade::Detail.Auto {
        return str("Auto (", termcade::detail_name(termcade::resolve_detail(setting, model.scratch.auto_detail)), ")");
    }
    return str(termcade::detail_name(setting));
}

const PANEL_COUNT = 5;

// The test pattern for one mode, in logical units so every mode draws the same picture at its
// own resolution: crossing diagonals, small circles, a three colour edge and a line of tiny text.
fn detail_pattern(c: termcade::Canvas&) {
    let w = c.width;
    let h = c.height;
    let white = termcade::rgb(0xf4f6ff);
    // Diagonals of different slopes in the top left.
    let dw = w * 0.46;
    let dh = h * 0.32;
    termcade::line_f(c, 1.0, 1.0, dw, dh, white);
    termcade::line_f(c, 1.0, dh, dw, 1.0, termcade::rgb(0xffd166));
    termcade::line_f(c, 1.0, dh * 0.5, dw, dh * 0.7, termcade::rgb(0x7ce8ff));
    // Small circles in the top right.
    let cx = w * 0.74;
    termcade::ring(c, cx, h * 0.15, h * 0.11, white);
    termcade::fill_circle(c, cx, h * 0.15, 1.2, termcade::rgb(0xff7acb));
    termcade::fill_circle(c, w * 0.62, h * 0.30, 1.0, termcade::rgb(0x6dffb0));
    termcade::fill_circle(c, w * 0.84, h * 0.30, 1.6, termcade::rgb(0xffb347));
    // A three colour edge: three bands side by side, and a diagonal split between two more.
    let top = (h * 0.38) as! i32;
    let line_y = h - 6;
    let band = max(1, w / 6);
    let height = clamp(line_y - 1 - top, 3, 6);
    termcade::fill_rect(c, 0, top, band, height, termcade::rgb(0xff4d6d));
    termcade::fill_rect(c, band, top, band, height, termcade::rgb(0x4ee1a0));
    termcade::fill_rect(c, band * 2, top, band, height, termcade::rgb(0x4d7cff));
    let sx = w / 2 + 1;
    let sw = w - sx - 1;
    termcade::fill_rect(c, sx, top, sw, height, termcade::rgb(0xffa050));
    let y0 = termcade::dev_y(c, top);
    let rows = termcade::dev_y(c, top + height) - y0;
    let x0 = termcade::dev_x(c, sx);
    let cols = termcade::dev_x(c, sx + sw) - x0;
    for v in rows { termcade::fill_device(c, x0 + cols * v / max(1, rows), y0 + v, cols - cols * v / max(1, rows), 1, termcade::rgb(0x2fb8d8)); }
    // A one pixel line and tiny text.
    termcade::fill_rect(c, 1, line_y, w - 2, 1, white);
    let sample = "AB12C3D4E5F6";
    termcade::text_px(c, 1, h - 5, sample[..min(sample.len, (w - 1) / 4)], white);
}

fn detail_panel(model: Library&, frame: loon::Frame&, index: i32, x: i32, y: i32, columns: i32, rows: i32, ms: i64) {
    let modes = [loon::SurfaceMode.HalfBlock, loon::SurfaceMode.Quadrant, loon::SurfaceMode.Sextant, loon::SurfaceMode.Octant,
        loon::SurfaceMode.Braille];
    let names = ["Exact", "Quadrant", "Sextant", "Octant", "Braille"];
    let mode = modes[index];
    let pw, ph = loon::surface_cell_size(mode);
    let allowed = termcade::resolve_detail(model.scratch.detail, model.scratch.auto_detail);
    let used = termcade::effective_mode(mode, allowed) == mode;
    let surface = termcade::layer_surface(index);
    var c = termcade::mode_canvas(surface, model.scratch, mode, columns, rows, ms,
        if mode == loon::SurfaceMode.Braille { loon::Pixel { .. } } else { termcade::rgb(0x0b0e26) });
    detail_pattern(c);
    loon::fill(frame, loon::Rect { x, y, columns, rows }, row_style(BRIGHT));
    loon::render_surface(frame, loon::Rect { x, y, columns, rows }, surface, mode);
    loon::text(frame, frame.area, x, y + rows, names[index], row_style(if used { BRIGHT } else { MUTED }, used));
    loon::text(frame, frame.area, x, y + rows + 1, str(pw, "x", ph, " per cell"), row_style(MUTED));
    loon::text(frame, frame.area, x, y + rows + 2, if used { "in use" } else { "steps down" },
        row_style(if used { 0x6dffb0 } else { 0xffb347 }));
}

fn paint_detail(model: Library&, frame: loon::Frame&) {
    let width = frame.area.width;
    let height = frame.area.height;
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    let ms = (clock_ns() - model.started_ns) / 1000000;
    let setting = model.scratch.detail;
    let left: i32 = 2;
    loon::text(frame, frame.area, left, 1, "Pixel detail", row_style(0x7ce8ff, true));
    loon::text(frame, frame.area, left, 2, "How finely games draw pixels. Finer modes need a terminal font with the matching block glyphs.", row_style(MUTED));
    // The five settings in a row, the current one highlighted.
    var x = left;
    for candidate in [termcade::Detail.Auto, termcade::Detail.Exact, termcade::Detail.Quadrant, termcade::Detail.Sextant, termcade::Detail.Octant] {
        let name = termcade::detail_name(candidate);
        let chosen = candidate == setting;
        loon::fill(frame, loon::Rect { x, 4, name.len as i32 + 2, 1 }, row_style(BRIGHT, false, if chosen { SELECT_BG } else { INK }));
        loon::text(frame, frame.area, x + 1, 4, name, row_style(if chosen { 0xffd166 } else { MUTED }, chosen, if chosen { SELECT_BG } else { INK }));
        x += name.len as i32 + 3;
    }
    let note: u8[>..] = if setting == termcade::Detail.Auto {
        str("Auto: ", termcade::detail_name(termcade::resolve_detail(setting, model.scratch.auto_detail)),
            " on this terminal (never Octant)")
    } else if setting == termcade::Detail.Exact { str("Exact: HalfBlock everywhere, one exact colour per pixel") }
        else { str(termcade::detail_name(setting), ": finer layers step down to this") };
    loon::text(frame, frame.area, left, 5, note, row_style(MUTED));
    if width < 78 || height < 22 {
        loon::text(frame, frame.area, left, 7, "Make the terminal at least 78x22 to see the test pattern.", row_style(0xffb347));
    } else {
        let gap: i32 = 2;
        let columns = clamp((width - left * 2 - gap * (PANEL_COUNT - 1)) / PANEL_COUNT, 12, 26);
        let rows: i32 = if height >= 36 { 12 } else { 8 };
        let total = columns * PANEL_COUNT + gap * (PANEL_COUNT - 1);
        let start = max(1, (width - total) / 2);
        let y: i32 = if height >= 36 { 8 } else { 7 };
        for i: i32 in PANEL_COUNT { detail_panel(model, frame, i, start + i * (columns + gap), y, columns, rows, ms); }
        let help = y + rows + 4;
        if help + 2 < height {
            loon::text(frame, frame.area, left, help, "Pick the finest mode whose diagonals, circles and colour edges look clean and clear.", row_style(MUTED));
            loon::text(frame, frame.area, left, help + 1, "Smeared colours at the edge or missing glyphs mean the terminal does not draw that mode well.", row_style(MUTED));
        }
    }
    loon::text(frame, frame.area, 0, height - 1, "  ← → Change setting   Esc Back", row_style(MUTED));
}

// Sound level names as a row, the current one highlighted, then a note about the mute key.
fn paint_sound(model: Library&, frame: loon::Frame&) {
    loon::hide_cursor(frame);
    loon::fill(frame, frame.area, style(BRIGHT));
    let left: i32 = 2;
    loon::text(frame, frame.area, left, 1, "Sound", row_style(0x7ce8ff, true));
    loon::text(frame, frame.area, left, 2, "Short synthesized cues for the Library and every game. No audio files are involved.", row_style(MUTED));
    var x = left;
    for candidate in [termcade::SoundLevel.Off, termcade::SoundLevel.Low, termcade::SoundLevel.Medium, termcade::SoundLevel.High] {
        let name = termcade::level_name(candidate);
        let chosen = candidate == model.sound.level;
        loon::fill(frame, loon::Rect { x, 4, name.len as i32 + 2, 1 }, row_style(BRIGHT, false, if chosen { SELECT_BG } else { INK }));
        loon::text(frame, frame.area, x + 1, 4, name, row_style(if chosen { 0xffd166 } else { MUTED }, chosen, if chosen { SELECT_BG } else { INK }));
        x += name.len as i32 + 3;
    }
    let status: u8[>..] = if !model.sound.open { str("No audio output is available, so Termcade stays silent.") }
        else if model.sound.muted { str("Muted for this run (--mute, TERMCADE_MUTE or F2). F2 turns sound back on.") }
        else if model.sound.level == termcade::SoundLevel.Off { str("Sound is off.") }
        else { str("Press F2 at any time, in the Library or a game, to mute or unmute without changing this setting.") };
    loon::text(frame, frame.area, left, 6, status, row_style(MUTED));
    loon::text(frame, frame.area, 0, frame.area.height - 1, "  ← → Change level   Esc Back", row_style(MUTED));
}

fn paint_screen(model: Library&, frame: loon::Frame&) {
    if model.splash && !model.playing {
        let leave = if model.splash_leave_ns == 0 { -1 } else { (clock_ns() - model.splash_leave_ns) / 1000000 };
        termcade_splash::paint(frame, model.scratch, splash_ms(model), (clock_ns() - model.started_ns) / 1000000, leave);
        return;
    }
    if model.overlay == 3 { paint_board(model, frame); return; }
    if model.overlay == 4 { paint_submit(model, frame); return; }
    if model.overlay == 5 { paint_account(model, frame); return; }
    if !model.playing && model.screen == 1 { paint_detail(model, frame); return; }
    if !model.playing && model.screen == 2 { paint_sound(model, frame); return; }
    if !model.playing { paint_library(model, frame); return; }
    refresh_finish_hint(model);
    paint(model.shelf, model.selected, frame);
}

fn open(splash: bool, mute: bool) -> bool {
    // Aukio takes the signals first, so an interruption is recorded from here on whatever threads the mixer starts.
    // The mixer opens before the terminal session and closes after Loon restores the terminal. If there is no device
    // the arcade simply stays silent.
    termcade_runtime::begin();
    var sound = termcade_sound::open_session(termcade::load_sound_level(), mute || termcade::mute_from_environment());
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var game_surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    scratch.detail = termcade::load_detail();
    var installed = termcade_install::Installed {};
    termcade_install::load(installed);
    let ok = loon_terminal::run(termcade::terminal_options()) { session =>
        var model = new_library(session.options.size, keys, surface, game_surface, scratch, sound, installed);
        refresh_sound_note(model);
        var context = loon_terminal::EventLoop { .. };
        var decoder = loon_terminal::EventDecoder { .. };
        var display = loon::Frame { .. };
        termcade::negotiate_terminal(session, decoder, keys, scratch);
        model.splash = splash && termcade_splash::fits(model.size.width, model.size.height);
        loon_terminal::set_timer(context, LIBRARY_TIMER, if model.splash { SPLASH_TIMER_MS } else { 50 }, true);
        let source = termcade_runtime::attach();
        defer { termcade_runtime::detach(source); }
        var result = true;
        while true {
            result = termcade_runtime::drive(session, model, context, decoder, display, update, paint_screen);
            if !result || model.launch < 0 { break; }
            // An installed game runs as its own program in this terminal. The session is suspended for it and
            // resumed afterwards, with the next frame repainted in full.
            let item = model.installed.items[model.launch];
            let program = termcade_install::executable(model.installed, model.launch);
            let name = str(termcade_install::field(model.installed, item.name));
            model.launch = -1;
            let status = loon_terminal::run_process(session, program);
            model.notice.clear();
            if status == -1 { result = false; break; }
            if status == 127 { model.notice.append(str("Could not start ", name, "; reinstall it with termcade install")); }
            else if status != 0 { model.notice.append(str(name, " exited with status ", status)); }
            load_bests(model);
        }
        result
    };
    termcade_sound::close_session(sound);
    // The signals stay with Aukio until the terminal is restored and the mixer is closed.
    termcade_runtime::finish();
    let stopped = loon_terminal::interrupted();
    if !ok && !stopped { write_stderr("Termcade could not open or use this terminal\n"); }
    return ok || stopped;
}
