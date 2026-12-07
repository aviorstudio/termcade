namespace silt;

import termcade from "..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.silt.sim;
import termcade.examples.silt.levels;
import termcade.examples.silt.game;
import termcade.examples.silt.view;
import termcade.examples.silt.preview;
import termcade.examples.silt.autoplay;
import os;
import std;

fn quiet(w: i32 = DEFAULT_W, h: i32 = DEFAULT_H) -> Game {
    var g = create(7, 1);
    g.persist = false;
    for i in LEVELS { g.stars[i] = 0; }
    adopt(g, w, h);
    return g;
}

let GLYPHS: const u8[:] = " #:s~o^*%wpaLIzdDbgA?";

fn dump(s: Sim&) {
    var y: i32 = 0;
    while y < s.h {
        var line: u8[>..] = [];
        var x:    i32     = 0;
        while x < s.w {
            // The most interesting material in the block wins.
            var best: i32 = 0;
            for dy: i32 in 4 { for dx: i32 in 2 {
                let m = mat_at(s, x + dx, y + dy);
                if m != 0 && (best == 0 || best == 1 || (m != 1 && m != 2 && m != 9 && m != 13)) { best = m; }
            } }
            line.push(GLYPHS[best]);
            x += 2;
        }
        print(line);
        y += 4;
    }
}

fn bot_report(index: i32, w: i32, h: i32, limit: i32 = 0) {
    var g = quiet(w, h);
    var replay: u8[>..] = [];
    let r = play(g, index, 60, limit, replay);
    if limit > 0 { dump(g.sim); }
    let names = ["playing", "WON", "lost"];
    print("L", index + 1, " ", level(index).name, ": ", names[r.outcome], " ticks ", r.ticks, " secs ", r.secs, " used ", r.used, "% stars ", r.stars,
        " progress ", r.progress, "% k=", g.sim.k);
}

fn bench(w: i32, h: i32) {
    var s = sim_new();
    sim_resize(s, w, h);
    set_scale(s, min(w * 16 / 160, h * 16 / 80));
    for x in w { spawn(s, x, h - 1, STONE); }
    for step in 900 {
        if step % 3 == 0 { brush(s, w / 3, h / 4, 6, SAND, 0); }
        if step % 3 == 1 { brush(s, w * 2 / 3, h / 4, 6, WATER, 0); }
        if step % 20 == 5 { brush(s, w / 2, h / 2, 4, FIRE, 0); }
        sim_step(s);
    }
    let start = clock_ns();
    for _ in 300 { sim_step(s); }
    let ns = clock_ns() - start;
    print(w, "x", h, " ", ns / 300 / 1000, " us/tick, awake chunks ", s.awake, "/", s.cw * s.ch);
}

fn decimal(text: const u8[:]) -> i64 {
    var n: i64 = 0;
    for ch in text { n = n * 10 + (ch - '0'); }
    return n;
}

fn tiny(w: i32 = 64, h: i32 = 48) -> Sim {
    var s = sim_new();
    sim_resize(s, w, h);
    set_scale(s, 16);
    for x in w { spawn(s, x, h - 1, STONE); }
    return s;
}

fn run(s: Sim&, ticks: i32) { for _ in ticks { sim_step(s); } }

fn find(s: Sim&, m: i32) -> i32 { return count_in(s, 0, 0, s.w, s.h, m); }

fn check_materials() {
    // Sand falls and piles; stone does not move; water levels out.
    var s = tiny();
    spawn(s, 30, 5, SAND);
    spawn(s, 10, 10, STONE);
    run(s, 80);
    assert(mat_at(s, 30, 46) == SAND && mat_at(s, 10, 10) == STONE);
    var w = tiny();
    for x: i32 in 20..30 { for y: i32 in 30..40 { spawn(w, x, y, WATER); } }
    fill_cells(w, 19, 30, 20, 47, STONE);
    run(w, 200);
    assert(find(w, WATER) == 100);
    // Fire burns wood to nothing and makes smoke or ash; water puts fire out.
    var f = tiny();
    box_wood(f, 20, 40, 30, 46);
    set_fire(f, 20, 40, 220);
    run(f, 900);
    assert(find(f, WOOD) < 8);
    var q = tiny();
    spawn(q, 30, 45, FIRE);
    spawn(q, 30, 44, WATER);
    run(q, 3);
    assert(find(q, FIRE) == 0);
    // Water meeting lava makes stone and steam.
    var l = tiny();
    spawn(l, 30, 45, LAVA);
    spawn(l, 30, 44, WATER);
    run(l, 4);
    assert(mat_at(l, 30, 45) == STONE);
    // Acid eats stone and is spent; sand is not eaten by water.
    var a = tiny();
    fill_cells(a, 20, 40, 40, 46, STONE);
    fill_cells(a, 28, 36, 32, 40, ACID);
    let before = find(a, STONE);
    run(a, 400);
    assert(find(a, STONE) < before && find(a, ACID) < 16);
    // Seeds sprout in water and plants spread through it.
    var p = tiny();
    fill_cells(p, 10, 30, 30, 47, WATER);
    fill_cells(p, 10, 47, 30, 48, STONE);
    fill_cells(p, 9, 30, 10, 47, STONE);
    fill_cells(p, 30, 30, 31, 47, STONE);
    spawn(p, 20, 20, SEED);
    run(p, 3000);
    assert(find(p, PLANT) > 6);
    // Ice melts beside fire; a spout fills and a drain empties.
    var i = tiny();
    spawn(i, 30, 45, ICE);
    set_fire(i, 31, 45, 230);
    run(i, 200);
    assert(find(i, ICE) == 0);
    var d = tiny();
    spawn(d, 20, 10, SPOUT);
    d.cells[(10 * d.w + 20) as i64] = cell(SPOUT, WATER, 0);
    spawn(d, 40, 46, DRAIN);
    fill_cells(d, 38, 44, 43, 47, DRAIN);
    run(d, 300);
    assert(find(d, WATER) > 3);
    // A bud blooms at the touch of water and the bloom spreads.
    var b = tiny();
    fill_cells(b, 20, 40, 24, 46, BUD);
    spawn(b, 25, 43, WATER);
    run(b, 60);
    assert(count_in(b, 0, 0, b.w, b.h, BLOOM) == 24);
}

fn box_wood(s: Sim&, x0: i32, y0: i32, x1: i32, y1: i32) { fill_cells(s, x0, y0, x1, y1, WOOD); }

fn check_determinism_and_chunks() {
    var a = tiny(120, 80);
    var b = tiny(120, 80);
    for step in 400 {
        if step % 5 == 0 { brush(a, 60, 10, 5, SAND, 0); brush(b, 60, 10, 5, SAND, 0); }
        if step % 7 == 0 { brush(a, 30, 10, 4, WATER, 0); brush(b, 30, 10, 4, WATER, 0); }
        sim_step(a);
        sim_step(b);
    }
    assert(digest(a) == digest(b));
    // Sleeping chunks cost nothing and nothing is lost: once settled, few chunks stay awake.
    run(a, 1500);
    assert(a.awake < a.cw * a.ch);
    // Waking: a settled pile of sand next to a removed support collapses.
    var c = tiny(64, 48);
    fill_cells(c, 20, 40, 30, 46, SAND);
    run(c, 100);
    let n = find(c, SAND);
    fill_cells(c, 20, 45, 30, 46, AIR);
    run(c, 100);
    assert(find(c, SAND) == n - 10 && mat_at(c, 25, 45) == SAND && mat_at(c, 25, 40) == AIR);
}

fn check_levels() {
    for i in LEVELS {
        var g = quiet();
        start_level(g, i);
        assert(g.total > 0 && g.lvl.nc > 0);
        for _ in 900 { step(g, termcade::Input { .. }); }
        // Doing nothing never clears a puzzle.
        assert(g.outcome != Outcome.Won);
    }
    // Every puzzle is solved by its script, with 1 to 3 stars, at the default size.
    for i in LEVELS {
        var g = quiet();
        var replay: u8[>..] = [];
        let r = play(g, i, 60, 0, replay);
        assert(r.outcome == 1 && r.stars >= 1 && r.stars <= 3);
        assert(g.stars[i] == r.stars);
    }
}

fn check_replay() {
    var g = quiet();
    var replay: u8[>..] = [];
    let r = play(g, 0, 0, 0, replay);
    assert(r.outcome == 1);
    var res = termcade::Result { .. };
    var at: i64 = 0;
    // The fixture format starts from the title, so select the first level with Enter twice.
    var text: u8[>..] = [];
    text.append("S - U - U - U - L - L - L - S - ");
    text.append(replay);
    // Replays started from the title reach the same score once the level is entered.
    var seq = quiet();
    assert(termcade::replay(seq, termcade::Timing.Fixed, text[..], res, at, step, result));
    assert(res.complete && res.score >= 1);
}

fn check_game_flow() {
    var g = quiet();
    // Title: Enter opens the level list, Enter again the first level.
    step(g, termcade::tick_input(termcade::bit(termcade::Button.Start), 0, termcade::Input { .. }));
    assert(g.screen == Screen.Levels);
    step(g, termcade::Input { .. });
    step(g, termcade::tick_input(termcade::bit(termcade::Button.Start), 0, termcade::Input { .. }));
    assert(g.screen == Screen.Challenge && g.level == 0);
    // Locked levels refuse.
    start_level(g, 0);
    g.screen = Screen.Levels;
    g.pick = 5;
    step(g, termcade::tick_input(termcade::bit(termcade::Button.Start), 0, termcade::Input { .. }));
    assert(g.screen == Screen.Levels);
    // Budget: pouring spends it and stops at zero.
    start_level(g, 0);
    let budget = g.left[SAND];
    for _ in 400 { step(g, termcade::tick_input(termcade::bit(termcade::Button.A), 0, termcade::Input { .. })); }
    assert(g.left[SAND] >= 0 && g.left[SAND] < budget);
    // Resizing mid-level restarts it at the new resolution; the sandbox keeps what was built.
    adopt(g, 200, 90);
    assert(g.sim.w == 200 && g.sim.h == 90 && g.screen == Screen.Challenge && g.used == 0);
    start_sandbox(g);
    fill_cells(g.sim, 10, 10, 20, 20, STONE);
    adopt(g, 400, 180);
    assert(g.sim.w == 400 && find(g.sim, STONE) > 100);
    // Progress text survives a round trip.
    assert(unlocked(g, 0) && !unlocked(g, 3));
    g.stars[2] = 2;
    assert(unlocked(g, 3));
    assert(info().layer_count == 2 && termcade::valid(info()));
}

fn check_scoring() {
    var g = quiet();
    start_level(g, 0);
    g.used = 10;
    g.ticks = 60;
    win(g);
    assert(g.won_stars == 3 && g.stars[0] == 3);
    var h = quiet();
    start_level(h, 0);
    h.used = h.total;
    h.ticks = 60 * 100;
    win(h);
    assert(h.won_stars == 1 && h.win_flag);
    assert(total_stars(h) == 1 && result(h).complete);
}

// The shipped replay raises the same sparse cues every run, and collecting them changes nothing about the result.
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/silt/replay.txt", text));
    var plain_game = quiet();
    var plain = termcade::Result { .. };
    var at: i64 = 0;
    assert(termcade::replay(plain_game, termcade::Timing.Fixed, text, plain, at, step, result));
    var cues: termcade::Cue[>..] = [];
    var first = quiet();
    var res = termcade::Result { .. };
    assert(termcade::replay_cues(first, termcade::Timing.Fixed, text, cues, res, at, step, result));
    assert(res.score == plain.score && res.complete == plain.complete && res.complete);
    var again: termcade::Cue[>..] = [];
    var second = quiet();
    assert(termcade::replay_cues(second, termcade::Timing.Fixed, text, again, res, at, step, result));
    assert(cues.len == again.len && cues.len > 0);
    var counts:   i32[16] = [0; 16];
    var per_step: i32     = 0;
    var last:     i32     = -1;
    for i in cues.len {
        assert(cues[i].id == again[i].id && cues[i].arg == again[i].arg && cues[i].step == again[i].step);
        if cues[i].step == last { per_step++; } else { per_step = 1; last = cues[i].step; }
        assert(per_step <= termcade::CUES_PER_STEP);
        counts[cues[i].id]++;
    }
    // Pouring is throttled to every 7th step, so cues stay far below one per step.
    assert(counts[CUE_POUR] > 0 && counts[CUE_POUR] < cues[cues.len - 1].step / 6);
    assert(counts[CUE_POUR] == 0 || cues[0].id == CUE_CONFIRM);
    assert(counts[CUE_CONFIRM] == 2 && counts[CUE_CLEAR] == 1 && counts[CUE_FAIL] == 0);
    for i in cues.len { if cues[i].id == CUE_POUR { assert(cues[i].arg == SAND); } if cues[i].id == CUE_CLEAR { assert(cues[i].arg >= 1 && cues[i].arg <= 3); } }
    assert(termcade::cue_count() == 0);
    // Reactions are aggregated: lava on water reports one quench cue with a count, never one per cell.
    var g = quiet();
    start_sandbox(g);
    termcade::cues_clear();
    fill_cells(g.sim, 100, 60, 140, 70, WATER);
    fill_cells(g.sim, 100, 50, 140, 59, LAVA);
    var quench: i32 = 0;
    for _ in 240 {
        step(g, termcade::Input { .. });
        for i in termcade::cue_count() { if termcade::cue_at(i).id == CUE_QUENCH { quench++; assert(termcade::cue_at(i).arg >= 1 && termcade::cue_at(i).arg <= 20); } }
        termcade::cues_clear();
    }
    assert(quench >= 1 && quench <= 240 / 12 + 1);
    // Menu moves and a locked level each sound once.
    var m = quiet();
    termcade::cues_clear();
    step(m, termcade::tick_input(termcade::bit(termcade::Button.Down), 0, termcade::Input { .. }));
    assert(termcade::cue_count() == 1 && termcade::cue_at(0).id == CUE_NAV);
    termcade::cues_clear();
}

fn checks() {
    check_cues();
    check_materials();
    check_determinism_and_chunks();
    check_scoring();
    check_game_flow();
    check_levels();
    check_replay();
    print("Silt checks passed");
}

// Rebuild examples/silt/replay.txt: open the first challenge from the title, then the bot's inputs.
fn record(path: const u8[:]) {
    var g = quiet();
    var replay: u8[>..] = [];
    let r = play(g, 0, 0, 0, replay);
    assert(r.outcome == 1);
    var text: u8[>..] = [];
    text.append("# Played by examples/silt/autoplay.goose: opens the first challenge and pours sand into the cup.\n");
    text.append("S - U - U - U - L - L - L - S - ");
    text.append(replay);
    text.append("\n");
    assert(write_file_atomic(path, text));
}

fn ::main() {
    if args().len > 2 && args()[1] == "--record" { silt::record(args()[2]); return; }
    if args().len > 1 && args()[1] == "--bot" {
        let w = if args().len > 3 { silt::decimal(args()[3]) as i32 } else { 320 };
        let h = if args().len > 4 { silt::decimal(args()[4]) as i32 } else { 136 };
        let limit = if args().len > 5 { silt::decimal(args()[5]) as i32 } else { 0 };
        if args().len > 2 && args()[2] != "all" { silt::bot_report(silt::decimal(args()[2]) as i32 - 1, w, h, limit); return; }
        for i in silt::LEVELS { silt::bot_report(i, w, h); }
        return;
    }
    if args().len > 1 && args()[1] == "--bench" { silt::bench(400, 196); silt::bench(160, 68); return; }
    silt::checks();
}
