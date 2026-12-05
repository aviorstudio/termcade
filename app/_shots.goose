import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.silt.sim;
import termcade.examples.silt.levels;
import termcade.examples.silt.game;
import termcade.examples.silt.view;
import termcade.examples.silt.autoplay;
import .library;
import os;
import std;

fn color_text(color: loon::Color) -> u8[>..] {
    return match color {
        Rgb v => str(v.red, ",", v.green, ",", v.blue),
        _ => str("-"),
    };
}

fn dump(frame: loon::Frame&, path: const u8[:]) {
    var out: u8[>..] = [];
    format(out, frame.area.width, " ", frame.area.height, "\n");
    for y: i32 in 0..frame.area.height {
        for x: i32 in 0..frame.area.width {
            let cell, _ = loon::cell_at(frame, x, y);
            let glyph = loon::glyph_at(frame, x, y);
            format(out, if glyph.len == 0 { " " } else { glyph }, "\t", color_text(cell.style.fg), "\t", color_text(cell.style.bg), "\t", if cell.style.bold { "b" } else { "n" }, "\n");
        }
    }
    assert(write_file_atomic(path, out));
}

fn paint(app: termcade::Arcade<silt::Game>&, cols: i32, rows: i32, path: const u8[:]) {
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, cols, rows));
    termcade::paint_arcade(app, frame, silt::draw, silt::result);
    if path.len > 0 { dump(frame, path); }
}

fn scenes(dir: const u8[:], cols: i32, rows: i32, tag: const u8[:], detail: termcade::Detail) {
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    scratch.detail = detail;
    let size = loon::TerminalSize { cols, rows };
    var app = termcade::new_arcade<silt::Game>(silt::info(), 42, true, size, keys, surface, scratch, silt::create);
    app.game.persist = false;
    paint(app, cols, rows, "");
    let g .= app.game;
    for _ in 200 { silt::step(g, termcade::Input { .. }); }
    paint(app, cols, rows, str(dir, "/title-", tag, ".txt"));
    g.screen = silt::Screen.Levels;
    g.stars[0] = 3; g.stars[1] = 2; g.stars[2] = 1; g.stars[3] = 2;
    g.pick = 4;
    for _ in 30 { silt::step(g, termcade::Input { .. }); }
    paint(app, cols, rows, str(dir, "/levels-", tag, ".txt"));
    var replay: u8[>..] = [];
    // Early and late in a few puzzles, and the end screens.
    silt::play(g, 0, 0, 80, replay);
    paint(app, cols, rows, str(dir, "/early-first-pour-", tag, ".txt"));
    replay.clear();
    silt::play(g, 2, 0, 520, replay);
    paint(app, cols, rows, str(dir, "/mid-bridge-out-", tag, ".txt"));
    replay.clear();
    silt::play(g, 7, 0, 150, replay);
    paint(app, cols, rows, str(dir, "/mid-magma-moat-", tag, ".txt"));
    replay.clear();
    silt::play(g, 9, 0, 600, replay);
    paint(app, cols, rows, str(dir, "/late-slick-", tag, ".txt"));
    replay.clear();
    silt::play(g, 8, 0, 1300, replay);
    paint(app, cols, rows, str(dir, "/late-climb-", tag, ".txt"));
    replay.clear();
    silt::play(g, 3, 40, 0, replay);
    for _ in 70 { silt::step(g, termcade::Input { .. }); }
    paint(app, cols, rows, str(dir, "/results-", tag, ".txt"));
    // A failure: nothing poured in the fire drill.
    silt::start_level(g, 5);
    silt::lose(g, 1);
    for _ in 40 { silt::step(g, termcade::Input { .. }); }
    paint(app, cols, rows, str(dir, "/failed-", tag, ".txt"));
    // Sandbox with a bit of everything.
    silt::start_sandbox(g);
    let s .= g.sim;
    let m = silt::map_for(s.w, s.h);
    silt::box(s, m, silt::STONE, 20, 60, 120, 17);
    silt::box(s, m, silt::LAVA, 60, 52, 20, 8);
    silt::box(s, m, silt::WATER, 85, 50, 30, 10);
    silt::box(s, m, silt::WOOD, 30, 40, 20, 20);
    silt::box(s, m, silt::PLANT, 120, 40, 6, 20);
    silt::spout(s, m, 70, 6, 6, 3, silt::SAND);
    silt::spout(s, m, 100, 6, 6, 3, silt::OIL);
    silt::ignite(s, m, 30, 40, 5, 20);
    g.cx = silt::mx(m, 50) * 256;
    g.cy = silt::my(m, 20) * 256;
    g.sel = 3;
    for _ in 500 { silt::step(g, termcade::Input { .. }); }
    paint(app, cols, rows, str(dir, "/sandbox-", tag, ".txt"));
}

fn library_shot(index: i32, cols: i32, rows: i32, path: const u8[:], seconds: i64) {
    var keys = loon_terminal::KeyTracker { .. };
    var surface = loon::Surface { .. };
    var game_surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    scratch.detail = termcade::Detail.Octant;
    var model = termcade_library::new_library(loon::TerminalSize { cols, rows }, keys, surface, game_surface, scratch);
    model.selected = index;
    termcade_library::load_bests(model);
    model.started_ns = clock_ns() - seconds * 1000000000;
    var frame = loon::Frame { .. };
    assert(loon::begin(frame, cols, rows));
    termcade_library::paint_screen(model, frame);
    dump(frame, path);
}

fn main() {
    var dirb: u8[>..] = [];
    dirb.append(args()[1]);
    let dir = dirb[..];
    let widths:  i32[3] = [80, 120, 200];
    let heights: i32[3] = [24, 36, 56];
    for size: i32 in 3 {
        let tag = str(widths[size], "x", heights[size]);
        scenes(dir, widths[size], heights[size], tag, termcade::Detail.Octant);
        library_shot(4, widths[size], heights[size], str(dir, "/library-", tag, ".txt"), 6);
    }
    scenes(dir, 120, 36, "120x36-sextant", termcade::Detail.Sextant);
    scenes(dir, 120, 36, "120x36-exact", termcade::Detail.Exact);
}
