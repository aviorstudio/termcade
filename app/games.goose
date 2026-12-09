namespace termcade_library;

import termcade;
import termcade.verify.verify;
import loon;
import loon.terminal;
import std;
import termcade.examples.downstack.game;
import termcade.examples.glyphstorm.game;
import termcade.examples.hollowrun.game;
import termcade.examples.hollowrun.draw;
import termcade.examples.cinderwake.game;
import termcade.examples.cinderwake.view;
import termcade.examples.cinderwake.preview;
import termcade.examples.wardline.game;
import termcade.examples.wardline.view;
import termcade.examples.wardline.preview;
import termcade.examples.gravwell.game;
import termcade.examples.gravwell.view;
import termcade.examples.gravwell.preview;
import termcade.examples.silt.game;
import termcade.examples.silt.view;
import termcade.examples.silt.preview;

// The bundled games. Goose has no trait objects or stored function values, so a game is
// registered in this file only, in three adjacent places:
//   1. a row in `catalog` (what the Library shows, in display order),
//   2. a field in `Shelf` with its constructor in `shelf` (the game's live state),
//   3. one line each in `drive`, `paint` and `preview` (the game's functions).
// Everything else in the Library works from `COUNT` and the catalog.

const COUNT = 7;
const SEED: u64 = 42;
const MODES = 2;

struct Entry {
    game: termcade::GameInfo,
    // One line under the name, and a short description wrapped in the list column.
    summary: const u8[:],
    detail:  const u8[:],
    // Names of the two best-score categories shown for the game; "" hides a line.
    modes:  const u8[:][MODES],
    accent: u32,
}

fn catalog() -> Entry[COUNT] {
    return [
        Entry { downstack::info(), "Falling-block puzzle",
            "Stack, clear and chase combos in Marathon, or race 40 lines in Sprint.", ["Marathon", "Sprint"], 0xffb347 },
        Entry { glyphstorm::info(), "Typing defense",
            "Type the words falling on your base before they land. Streaks, shields, bosses.", ["Score", ""], 0x7ce8ff },
        Entry { hollowrun::info(), "Cave flyer",
            "Hop through endless caves on a three-hit hull, grab power-ups, graze the rock for multipliers and race the Daily ghost.", ["Score", "Daily"], 0x6dffb0 },
        Entry { cinderwake::info(), "Swarm survival",
            "Kite a swarm, evolve your weapons and bring down the Hollow Crown in ten minutes.", ["Survive", ""], 0xff5c7a },
        Entry { wardline::info(), "Tower defense",
            "Build towers on an open field: they are the maze. Slow, burn and chain every wave and break the boss.", ["Score", ""], 0x6dffb0 },
        Entry { gravwell::info(), "Space duel with gravity",
            "Two pilots, one keyboard, one hungry well. Bend shots around it, lay mines, risk a jump, or take on the CPU for a streak.", ["Normal", "Hard"], 0x9a7bff },
        Entry { silt::info(), "Falling-sand puzzles",
            "Every pixel is a material. Pour sand, water, oil, fire, acid and lava through twelve puzzles or play in the sandbox.", ["Stars", ""], 0xe0c068 },
    ];
}

// The ids of the bundled games, which installed games may not reuse.
fn builtin_ids() -> const u8[:][COUNT] {
    let entries = catalog();
    var ids: const u8[:][COUNT] = [""; COUNT];
    for i in COUNT { ids[i] = entries[i].game.id; }
    return ids;
}

struct Shelf {
    downstack:  termcade::Arcade<downstack::Game>,
    glyphstorm: termcade::Arcade<glyphstorm::Game>,
    hollowrun:  termcade::Arcade<hollowrun::Game>,
    cinderwake: termcade::Arcade<cinderwake::Game>,
    wardline:   termcade::Arcade<wardline::Game>,
    gravwell:   termcade::Arcade<gravwell::Game>,
    silt:       termcade::Arcade<silt::Game>,
}

fn shelf(size: loon::TerminalSize, keys: loon_terminal::KeyTracker&, surface: loon::Surface&, scratch: termcade::Scratch&) -> Shelf {
    return Shelf {
        downstack:  termcade::new_arcade<downstack::Game>(downstack::info(), SEED, true, size, keys, surface, scratch, downstack::create),
        glyphstorm: termcade::new_arcade<glyphstorm::Game>(glyphstorm::info(), SEED, true, size, keys, surface, scratch, glyphstorm::create),
        hollowrun:  termcade::new_arcade<hollowrun::Game>(hollowrun::info(), SEED, true, size, keys, surface, scratch, hollowrun::create_live),
        cinderwake: termcade::new_arcade<cinderwake::Game>(cinderwake::info(), SEED, true, size, keys, surface, scratch, cinderwake::create),
        wardline:   termcade::new_arcade<wardline::Game>(wardline::info(), SEED, true, size, keys, surface, scratch, wardline::create),
        gravwell:   termcade::new_arcade<gravwell::Game>(gravwell::info(), SEED, true, size, keys, surface, scratch, gravwell::create),
        silt:       termcade::new_arcade<silt::Game>(silt::info(), SEED, true, size, keys, surface, scratch, silt::create),
    };
}

// Whether any leaderboard board belongs to the game `id`.
fn has_board(id: const u8[:]) -> bool {
    let all = termcade_verify::boards();
    for i in termcade_verify::BOARDS { if all[i].game == id { return true; } }
    return false;
}

// Starts a fresh run when `start`, otherwise forwards `event`. `back` reports that the game
// handed control back to the Library.
fn run<Game, Reset, Step, GameResult>(app: termcade::Arcade<Game>&, start: bool, size: loon::TerminalSize,
    context: loon_terminal::EventLoop&, event: loon_terminal::Event, back: bool&) -> loon_terminal::LoopAction {
    if start {
        app.size = size;
        app.loaded = 0;
        // Runs of games that have a leaderboard are recorded, so a finished one can be submitted.
        app.recording = has_board(app.info.id);
        termcade::restart(app, Reset);
        return loon_terminal::LoopAction.Draw;
    }
    let action = termcade::update_game(app, context, event, Reset, Step, GameResult);
    back = app.back_to_library;
    return action;
}

fn drive(shelf: Shelf&, index: i32, start: bool, size: loon::TerminalSize, context: loon_terminal::EventLoop&,
    event: loon_terminal::Event, back: bool&) -> loon_terminal::LoopAction {
    if index == 0 { return run(shelf.downstack, start, size, context, event, back, downstack::reset, downstack::step, downstack::result); }
    if index == 1 { return run(shelf.glyphstorm, start, size, context, event, back, glyphstorm::reset, glyphstorm::step, glyphstorm::result); }
    if index == 2 { return run(shelf.hollowrun, start, size, context, event, back, hollowrun::reset, hollowrun::step, hollowrun::result); }
    if index == 3 { return run(shelf.cinderwake, start, size, context, event, back, cinderwake::reset, cinderwake::step, cinderwake::result); }
    if index == 4 { return run(shelf.wardline, start, size, context, event, back, wardline::reset, wardline::step, wardline::result); }
    if index == 5 { return run(shelf.gravwell, start, size, context, event, back, gravwell::reset, gravwell::step, gravwell::result); }
    return run(shelf.silt, start, size, context, event, back, silt::reset, silt::step, silt::result);
}

fn paint(shelf: Shelf&, index: i32, frame: loon::Frame&) {
    if index == 0 { termcade::paint_arcade(shelf.downstack, frame, downstack::draw, downstack::result); }
    else if index == 1 { termcade::paint_arcade(shelf.glyphstorm, frame, glyphstorm::draw, glyphstorm::result); }
    else if index == 2 { termcade::paint_arcade(shelf.hollowrun, frame, hollowrun::draw, hollowrun::result); }
    else if index == 3 { termcade::paint_arcade(shelf.cinderwake, frame, cinderwake::draw, cinderwake::result); }
    else if index == 4 { termcade::paint_arcade(shelf.wardline, frame, wardline::draw, wardline::result); }
    else if index == 5 { termcade::paint_arcade(shelf.gravwell, frame, gravwell::draw, gravwell::result); }
    else { termcade::paint_arcade(shelf.silt, frame, silt::draw, silt::result); }
}

// The animated card in the Library: a 40x24 logical attract scene.
fn preview(index: i32, c: termcade::Canvas&, ms: i64) {
    if index == 0 { downstack::preview(c, ms); }
    else if index == 1 { glyphstorm::preview(c, ms); }
    else if index == 2 { hollowrun::preview(c, ms); }
    else if index == 3 { cinderwake::preview(c, ms); }
    else if index == 4 { wardline::preview(c, ms); }
    else if index == 5 { gravwell::preview(c, ms); }
    else { silt::preview(c, ms); }
}

// Whether the game at `index` is on its run-complete screen.
fn finished(shelf: Shelf&, index: i32) -> bool {
    if index == 0 { return shelf.downstack.screen == termcade::Screen.Finished; }
    if index == 1 { return shelf.glyphstorm.screen == termcade::Screen.Finished; }
    if index == 2 { return shelf.hollowrun.screen == termcade::Screen.Finished; }
    if index == 3 { return shelf.cinderwake.screen == termcade::Screen.Finished; }
    if index == 4 { return shelf.wardline.screen == termcade::Screen.Finished; }
    if index == 5 { return shelf.gravwell.screen == termcade::Screen.Finished; }
    return shelf.silt.screen == termcade::Screen.Finished;
}

// The result of the run in the game at `index`.
fn outcome(shelf: Shelf&, index: i32) -> termcade::Result {
    if index == 0 { return downstack::result(shelf.downstack.game); }
    if index == 1 { return glyphstorm::result(shelf.glyphstorm.game); }
    if index == 2 { return hollowrun::result(shelf.hollowrun.game); }
    if index == 3 { return cinderwake::result(shelf.cinderwake.game); }
    if index == 4 { return wardline::result(shelf.wardline.game); }
    if index == 5 { return gravwell::result(shelf.gravwell.game); }
    return silt::result(shelf.silt.game);
}
