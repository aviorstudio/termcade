namespace wardline;

import termcade from "..";
import loon from "nicodes/loon@25a305e3e68713dd0c5db98dcc2210e3bec3c631";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.wardline.model;
import termcade.examples.wardline.field;
import termcade.examples.wardline.waves;
import termcade.examples.wardline.sim;
import termcade.examples.wardline.commands;
import termcade.examples.wardline.ui;
import termcade.examples.wardline.game;
import termcade.examples.wardline.view;
import termcade.examples.wardline.bot;
import os;
import std;

fn idle(g: Game&, ticks: i32) { for _ in ticks { step(g, termcade::Input { .. }); } }

fn typed_input(c: i64) -> termcade::Input {
    var input = termcade::Input { .. };
    input.typed[0] = c;
    input.typed_count = 1;
    return input;
}

fn tap(button: termcade::Button) -> termcade::Input {
    return termcade::tick_input(termcade::bit(button), 0, termcade::Input { .. });
}

fn check_field() {
    var g = create(1, 1);
    let f .= g.run.field;
    // Open field: the straight route is about the width of the field.
    assert(f.dist[idx(0, GATE_Y0 + 1)] > 0 && f.dist[idx(0, GATE_Y0 + 1)] < INF);
    assert(f.length >= (FW - 2) * 10 && f.length < (FW + 4) * 10);
    assert(f.dist[idx(FW - 1, GATE_Y0)] == 0 && f.dist[idx(12, 7)] >= INF);
    // A wall that sits on the route lengthens or keeps it, never shortens it.
    let before = g.run.field.length;
    g.run.gold = 1000;
    assert(build(g, WALL, 14, 7) == N_NONE);
    assert(g.run.field.length >= before && g.run.field.blocked[idx(14, 7)]);
    // The gate, rocks and occupied tiles refuse.
    assert(build(g, WALL, 0, GATE_Y0) == N_ZONE);
    assert(build(g, WALL, 12, 7) == N_ROCK);
    assert(build(g, WALL, 14, 7) == N_OCCUPIED);
    assert(build(g, WALL, -1, 3) == N_NOTHING);
    // Sealing the route is refused: wall off column 8 apart from the last tile, then try the last.
    var sealed = create(2, 1);
    sealed.run.gold = 100000;
    for y: i32 in FH - 1 { assert(build(sealed, WALL, 7, y) == N_NONE); }
    assert(build(sealed, WALL, 7, FH - 1) == N_BLOCKED);
    assert(!sealed.run.field.blocked[idx(7, FH - 1)] && gate_open(sealed.run.field));
    assert(sealed.run.note == N_BLOCKED && sealed.run.bad_t > 0);
    // Selling reopens the tile and refunds 70%.
    let gold = sealed.run.gold;
    assert(sell(sealed, 7, 0) == N_NONE && sealed.run.gold == gold + 2 && !sealed.run.field.blocked[idx(7, 0)]);
    assert(sell(sealed, 7, 0) == N_NOTHING);
}

fn check_economy_and_towers() {
    var g = create(3, 1);
    assert(g.run.gold == START_GOLD);
    assert(build(g, BOLT, 5, 4) == N_NONE && g.run.gold == START_GOLD - build_cost(BOLT));
    g.run.gold = 3;
    assert(build(g, MORTAR, 6, 4) == N_GOLD);
    g.run.gold = 500;
    assert(upgrade(g, 5, 4) == N_NONE && g.run.gold == 500 - upgrade_cost(BOLT, 1));
    assert(upgrade(g, 5, 4) == N_NONE && upgrade(g, 5, 4) == N_NONE);
    assert(upgrade(g, 5, 4) == N_MAXED);
    var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    assert(tower_info(g, 5, 4, t) && t.level == MAX_LEVEL);
    assert(sell_value(t) == t.spent * 70 / 100);
    assert(tower_damage(BOLT, 4) > tower_damage(BOLT, 1) && tower_range(LANCE, 1) > tower_range(BOLT, 1));
    // A tower kills a lone grunt and pays its bounty.
    var f = create(4, 1);
    f.run.gold = 1000;
    assert(build(f, BOLT, 3, 7) == N_NONE);
    let before = f.run.gold;
    assert(spawn_at_gate(f, GRUNT, KINDS[GRUNT].hp));
    idle(f, 600);
    assert(f.run.kills == 1 && f.run.gold == before + bounty_of(GRUNT, 0) && foes_alive(f) == 0 && f.run.lives == START_LIVES);
    // An unopposed enemy walks the route and costs lives.
    var leak = create(5, 1);
    assert(spawn_at_gate(leak, BRUTE, 50));
    idle(leak, 1400);
    assert(leak.run.lives == START_LIVES - KINDS[BRUTE].leak && foes_alive(leak) == 0);
    // An enemy standing in a tile blocks building there.
    var crowd = create(6, 1);
    crowd.run.gold = 100;
    assert(spawn_foe(crowd, GRUNT, 3 * U + 40, 7 * U + 40, 14));
    idle(crowd, 1);
    assert(build(crowd, WALL, 3, 7) == N_ENEMY || build(crowd, WALL, 4, 7) == N_ENEMY);
}

fn check_waves() {
    assert(wave_size(1) == 7 + 4 && wave_size(2) > wave_size(1));
    assert(is_boss_wave(5) && is_boss_wave(20) && !is_boss_wave(7));
    var counts: i32[6] = [0; 6];
    wave_counts(5, counts);
    assert(counts[BOSS] == 1);
    wave_counts(8, counts);
    assert(counts[FLYER] > 0 && counts[BOSS] == 0);
    assert(scaled_hp(GRUNT, 20) > 20 * scaled_hp(GRUNT, 1) / 2 && hp_percent(1) == 100);
    // The countdown starts the first wave and calling early pays for the time left.
    var g = create(7, 1);
    idle(g, 100);
    let left = g.run.countdown;
    let gold = g.run.gold;
    assert(call_wave(g) && g.run.wave == 1 && g.run.gold == gold + left / 30);
    assert(!call_wave(g));
    idle(g, 1);
    assert(g.run.groups.len > 0);
    // Clearing a wave pays interest; the final wave wins.
    var win = create(8, 1);
    win.run.god = true;
    win.run.wave = FINAL_WAVE - 1;
    win.run.cleared = FINAL_WAVE - 1;
    win.run.countdown = 1;
    idle(win, 2);
    assert(win.run.wave == FINAL_WAVE);
    idle(win, 60 * 60 * 5);
    assert(win.run.phase == Phase.Won || win.run.cleared == FINAL_WAVE);
}

fn check_input_and_pointer() {
    var g = create(9, 1);
    g.run.gold = 1000;
    let x = g.run.cx;
    step(g, tap(termcade::Button.Right));
    assert(g.run.cx == x + 1);
    step(g, typed_input('3'));
    assert(g.run.pick == 3);
    step(g, typed_input(9));
    assert(g.run.pick == 4);
    step(g, tap(termcade::Button.A));
    var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    assert(tower_info(g, g.run.cx, g.run.cy, t) && t.kind == FROST - 0);
    step(g, typed_input('u'));
    assert(tower_info(g, g.run.cx, g.run.cy, t) && t.level == 2);
    step(g, typed_input('x'));
    assert(!tower_info(g, g.run.cx, g.run.cy, t));
    // Mouse: hover moves the cursor and a click builds the picked tower on that tile.
    let l = layout(120, 68);
    var m = termcade::Input { .. };
    m.view_w = 120;
    m.view_h = 68;
    m.pointer_seen = true;
    m.pointer_inside = true;
    m.pointer_x = 9 * l.t + 1;
    m.pointer_y = 5 * l.t + 1;
    step(g, m);
    assert(g.run.cx == 9 && g.run.cy == 5);
    g.run.pick = ARC + 1;
    m.pointer_pressed = termcade::pointer_bit(termcade::PointerButton.Left);
    step(g, m);
    assert(tower_info(g, 9, 5, t) && t.kind == ARC);
    // A click on a palette row picks that tower, a right click clears the pick.
    var p = termcade::Input { .. };
    p.view_w = 120;
    p.view_h = 68;
    p.pointer_seen = true;
    p.pointer_inside = true;
    p.pointer_x = l.px + 3;
    p.pointer_y = (ROW_PICK + 6) * 2 + 1;
    p.pointer_pressed = termcade::pointer_bit(termcade::PointerButton.Left);
    step(g, p);
    assert(g.run.pick == 6);
    p.pointer_pressed = termcade::pointer_bit(termcade::PointerButton.Right);
    step(g, p);
    assert(g.run.pick == 0);
    // Pixel mapping accounts for the stage offset, zoom and half-cell rows.
    let px, py, inside = termcade::pointer_pixel(10, 6, 2, 1, 1, 100, 60);
    assert(px == 8 && py == 11 && inside);
    let zx, zy, zin = termcade::pointer_pixel(10, 6, 2, 1, 2, 100, 60);
    assert(zx == 4 && zy == 5 && zin);
    let ox, oy, oin = termcade::pointer_pixel(0, 0, 2, 1, 1, 100, 60);
    assert(ox == -2 && oy == -1 && !oin);
}

fn fingerprint(g: const Game&) -> i64 {
    let r .= g.run;
    return r.kills as i64 * 1000003 + r.gold * 7919 + r.lives * 101 + foes_alive(g) * 13 + emden::count(g.world.stores.shot) + r.field.length;
}

fn check_determinism_and_limits() {
    var a = create(11, 1);
    var b = create(11, 1);
    let rep = autoplay(a, 0, false, 6000);
    autoplay(b, 0, false, 6000);
    assert(fingerprint(a) == fingerprint(b) && rep.towers > 3);
    // A different seed plays differently.
    var c = create(12, 1);
    autoplay(c, 0, false, 6000);
    assert(fingerprint(c) != fingerprint(a));
    // A reset gives a fresh run; entities never exceed their caps under a huge wave.
    reset(a, 11, 5);
    assert(a.run.ticks == 0 && foes_alive(a) == 0 && emden::count(a.world.stores.tower) == 0);
    for _ in 1400 { spawn_at_gate(a, SWARMER, 5); }
    idle(a, 60);
    assert(foes_alive(a) <= MAX_FOES as i64 && foes_alive(a) > 500);
}

fn check_rendering() {
    var g = create(13, 1);
    autoplay(g, 0, false, 4000);
    for size: i32 in 3 {
        let widths:  i32[3] = [80, 120, 200];
        let heights: i32[3] = [44, 68, 108];
        let cols = widths[size];
        let rows = heights[size];
        var surface = loon::Surface { .. };
        var scratch = termcade::Scratch { .. };
        var c = termcade::begin_canvas(info(), scratch, surface, 1, cols, rows, 3000, termcade::rgb(0x090b14));
        draw(g, c);
        let l = layout(cols, rows);
        assert(l.fw + l.pw + 1 <= cols + 1 && l.t >= 2 && l.t <= 5);
    }
    g.run.phase = Phase.Won;
    termcade::tween_start(g.run.ended, 120);
    idle(g, 80);
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    var c = termcade::begin_canvas(info(), scratch, surface, 1, 80, 44, 3000, termcade::rgb(0x090b14));
    draw(g, c);
    assert(termcade::valid(info()) && termcade::fits(info(), loon::TerminalSize { 80, 24 }));
}

const FIXTURE_TICKS: i32 = 7200;

fn check_fixture(record: const u8[:]) {
    var game = create(42, 1);
    var keys: Key[>..] = [];
    keyboard_play(game, FIXTURE_TICKS, keys);
    var encoded: u8[>..] = [];
    encoded.append(FIXTURE_HEADER);
    encode_keys(keys[..], encoded);
    encoded.push('\n');
    if record.len > 0 { assert(write_file_atomic(record, encoded)); }
    var text: u8[>..] = [];
    assert(read_file("examples/wardline/replay.txt", text));
    var played = create(42, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(played, termcade::Timing.Fixed, text, report, offset, step, result));
    assert(report.score == result(game).score && fingerprint(played) == fingerprint(game) && game.run.built >= 5);
    assert(encoded == text);
    if record.len > 0 { print("Score ", report.score, " Complete ", report.complete, " ticks ", played.run.ticks, " towers ", game.run.built); }
}

// Sound cues are output of the simulation: the shipped replay raises the same ones every run, the result is the
// same as without collecting them, and every cue sits on the step that caused it.
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/wardline/replay.txt", text));
    var quiet = create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(quiet, termcade::Timing.Fixed, text, plain, offset, step, result));
    var game = create(42, 1);
    var cues: termcade::Cue[>..] = [];
    var report = termcade::Result { .. };
    assert(termcade::replay_cues(game, termcade::Timing.Fixed, text, cues, report, offset, step, result));
    assert(report.score == plain.score && fingerprint(game) == fingerprint(quiet));
    var again = create(42, 1);
    var cues_again: termcade::Cue[>..] = [];
    assert(termcade::replay_cues(again, termcade::Timing.Fixed, text, cues_again, report, offset, step, result));
    assert(cues.len > 0 && cues.len == cues_again.len);
    var counts:      i32[16] = [0; 16];
    var per_step:    i32     = 0;
    var last_step:   i32     = -1;
    var first_build: i32     = -1;
    var first_wave:  i32     = -1;
    for i in cues.len {
        let c = cues[i];
        assert(c.id == cues_again[i].id && c.arg == cues_again[i].arg && c.step == cues_again[i].step);
        assert(c.step >= last_step);
        per_step = if c.step == last_step { per_step + 1 } else { 1 };
        assert(per_step <= termcade::CUES_PER_STEP);
        last_step = c.step;
        counts[c.id]++;
        if c.id == CUE_BUILD && first_build < 0 { first_build = c.step; }
        if c.id == CUE_WAVE && first_wave < 0 { first_wave = c.step; assert(c.arg == 1); }
    }
    assert(counts[CUE_BUILD] == game.run.built);
    assert(counts[CUE_WAVE] + counts[CUE_BOSS] == game.run.wave);
    assert(counts[CUE_SHOT] > 0);
    assert(first_build >= 0 && first_wave > first_build);
    assert(first_build == 9 && first_wave == 1499 && counts[CUE_KILL] > 0);
    assert(termcade::cue_count() == 0);
    // A refused build and a menu change each raise exactly one cue.
    var g = create(42, 1);
    termcade::cues_clear();
    step(g, typed_input('3'));
    assert(termcade::cue_count() == 1 && termcade::cue_at(0).id == CUE_PICK && termcade::cue_at(0).arg == 3);
    termcade::cues_clear();
    g.run.gold = 0;
    build(g, 1, 6, 8);
    assert(termcade::cue_count() == 1 && termcade::cue_at(0).id == CUE_DENIED);
    termcade::cues_clear();
}

fn checks() {
    if args().len > 2 && args()[1] == "--record" { check_fixture(args()[2]); return; }
    if args().len > 1 && args()[1] == "--bot" {
        var seed:  u64 = 42;
        var skill: i32 = 1;
        if args().len > 2 { termcade::seed_value(args()[2], seed); }
        if args().len > 3 { skill = args()[3].len as i32 - 1; }
        let start = clock_ns();
        var g = create(seed, 1);
        let rep = autoplay(g, skill, args().len > 4, 60 * 60 * 20, args().len > 5);
        print("ticks ", rep.ticks, " wave ", rep.wave, " lives ", rep.lives, " gold ", rep.gold, " kills ", rep.kills, " peak ", rep.peak,
            " towers ", rep.towers, " walls ", rep.walls, " won ", rep.won, " lost ", rep.lost, " ms ", (clock_ns() - start) / 1000000);
        return;
    }
    if args().len > 1 && args()[1] == "--probe" {
        var g = create(42, 1);
        let idle = termcade::Input { .. };
        for t: i32 in 3000 {
            step(g, idle);
            if t % 300 == 0 {
                var cursor = emden::select<FoeRow>(g.world);
                var row = FoeRow { .. };
                let o = emden::next(g.world, cursor, row);
                print("t ", t, " wave ", g.run.wave, " countdown ", g.run.countdown, " foes ", foes_alive(g), " lives ", g.run.lives, " first ", row.body.x, ",", row.body.y, " left ", row.foe.left, " groups ", g.run.groups.len);
            }
        }
        return;
    }
    check_field();
    check_economy_and_towers();
    check_waves();
    check_input_and_pointer();
    check_determinism_and_limits();
    check_rendering();
    check_fixture("");
    check_cues();
    print("Wardline checks passed");
}

fn ::main() { wardline::checks(); }
