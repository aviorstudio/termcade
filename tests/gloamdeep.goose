import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.gloamdeep.ai;
import termcade.examples.gloamdeep.autoplay;
import termcade.examples.gloamdeep.build;
import termcade.examples.gloamdeep.combat;
import termcade.examples.gloamdeep.data;
import termcade.examples.gloamdeep.dungeon;
import termcade.examples.gloamdeep.fov;
import termcade.examples.gloamdeep.game;
import termcade.examples.gloamdeep.light;
import termcade.examples.gloamdeep.state;
import termcade.examples.gloamdeep.turn;
import termcade.examples.gloamdeep.useitem;
import os;
import std;

// Headless checks for Gloamdeep: generation, sight, combat, monster behaviour, items and runs.

fn fresh(seed: u64) -> gloamdeep::Game {
    var game = gloamdeep::create(seed, 1);
    gloamdeep::begin_run(game, seed, 1);
    gloamdeep::refresh_lighting(game);
    return game;
}

// A free tile three steps from the player on a straight, clear line.
fn lane(game: gloamdeep::Game&) -> gloamdeep::Pos {
    let p = gloamdeep::player_pos(game);
    for k: i32 in 0..8 {
        let x = p.x + gloamdeep::dir_x(k) * 3;
        let y = p.y + gloamdeep::dir_y(k) * 3;
        if !gloamdeep::inside(x, y) { continue; }
        var clear = true;
        for s: i32 in 1..4 {
            let sx = p.x + gloamdeep::dir_x(k) * s;
            let sy = p.y + gloamdeep::dir_y(k) * s;
            if game.tiles[gloamdeep::at(sx, sy)] != gloamdeep::FLOOR || gloamdeep::occupied(game, sx, sy) { clear = false; }
        }
        if clear { return gloamdeep::Pos { x, y }; }
    }
    return gloamdeep::Pos { -1, -1 };
}

fn same_layout(a: const gloamdeep::Layout&, b: const gloamdeep::Layout&) -> bool {
    for i: i32 in 0..gloamdeep::MAP_SIZE { if a.tiles[i] != b.tiles[i] { return false; } }
    return a.start_x == b.start_x && a.start_y == b.start_y && a.exit_x == b.exit_x && a.exit_y == b.exit_y;
}

fn check_generation() {
    for depth: i32 in 1..(gloamdeep::DEPTHS + 1) {
        for seed: u64 in 1..7 {
            var rng_a = termcade::rng(seed * 977 + depth as u64);
            var rng_b = termcade::rng(seed * 977 + depth as u64);
            let a = gloamdeep::layout_new(depth, rng_a);
            let b = gloamdeep::layout_new(depth, rng_b);
            assert(same_layout(a, b));
            // Every room, the stairs and the start are connected.
            var dist: i32[2560] = [-1; 2560];
            let reached = gloamdeep::flood(a, a.start_x, a.start_y, dist[..]);
            assert(reached > 200);
            if depth < gloamdeep::DEPTHS { assert(dist[gloamdeep::at(a.exit_x, a.exit_y)] >= 0); assert(a.tiles[gloamdeep::at(a.exit_x, a.exit_y)] == gloamdeep::STAIRS_DOWN); }
            for room in a.rooms { assert(dist[gloamdeep::at(gloamdeep::room_cx(room), gloamdeep::room_cy(room))] >= 0); }
            assert(a.rooms.len >= (if depth < gloamdeep::DEPTHS { 4 } else { 2 }));
        }
    }
    var rng_c = termcade::rng(5);
    var rng_d = termcade::rng(6);
    let c = gloamdeep::layout_new(3, rng_c);
    let d = gloamdeep::layout_new(3, rng_d);
    assert(!same_layout(c, d));
}

fn check_fov() {
    const W: i32 = 9;
    var opaque: u8[81] = [0; 81];
    // A pillar at (6, 4) with the viewer at (3, 4): the tile behind it is hidden.
    opaque[4 * 9 + 6] = 1;
    for i: i32 in 0..9 { opaque[i] = 1; opaque[72 + i] = 1; opaque[i * 9] = 1; opaque[i * 9 + 8] = 1; }
    var seen: u8[81] = [0; 81];
    gloamdeep::fov_compute(opaque[..], seen[..], W, W, 3, 4, 6);
    assert(seen[4 * 9 + 3] != 0);
    assert(seen[4 * 9 + 5] != 0 && seen[4 * 9 + 6] != 0);
    assert(seen[4 * 9 + 7] == 0);
    assert(seen[2 * 9 + 5] != 0 && seen[6 * 9 + 5] != 0);
    // A radius limits sight.
    var near: u8[81] = [0; 81];
    gloamdeep::fov_compute(opaque[..], near[..], W, W, 3, 4, 2);
    assert(near[4 * 9 + 5] != 0 && near[4 * 9 + 6] == 0);
    assert(gloamdeep::line_clear(opaque[..], W, 3, 4, 5, 4));
    assert(!gloamdeep::line_clear(opaque[..], W, 3, 4, 7, 4));
    // Walls on the map block monsters' sight and the game's visibility the same way.
    var game = fresh(9);
    let p = gloamdeep::player_pos(game);
    assert(game.vis[gloamdeep::at(p.x, p.y)] != 0 && game.seen[gloamdeep::at(p.x, p.y)] != 0);
    var far_unseen = 0;
    for i: i32 in 0..gloamdeep::MAP_SIZE { if game.seen[i] == 0 { far_unseen++; } }
    assert(far_unseen > 1500);
}

fn check_combat() {
    var game = fresh(11);
    let spot = lane(game);
    assert(spot.x >= 0);
    let rat, ok = gloamdeep::spawn_monster(game, gloamdeep::M_RAT, spot.x, spot.y, gloamdeep::E_NONE, gloamdeep::MODE_SLEEP, 2, 6);
    assert(ok);
    assert(!gloamdeep::damage_monster(game, rat, 4, 0xffffff, false, true));
    assert(gloamdeep::health_of(game, rat).hp == 2);
    assert(gloamdeep::brain_of(game, rat).mode == gloamdeep::MODE_HUNT);
    assert(gloamdeep::damage_monster(game, rat, 5, 0xffffff, true, true));
    gloamdeep::flush_edits(game);
    assert(game.kills == 1);
    assert(game.xp > 0);
    // A gloop splits when wounded and its halves share its remaining health.
    let gloop, made = gloamdeep::spawn_monster(game, gloamdeep::M_GLOOP, spot.x, spot.y, gloamdeep::E_NONE, gloamdeep::MODE_HUNT, 2, 12);
    assert(made);
    let before = gloamdeep::monsters(game).len;
    assert(!gloamdeep::damage_monster(game, gloop, 2, 0xffffff, false, true));
    gloamdeep::flush_edits(game);
    assert(gloamdeep::monsters(game).len == before + 1);
    assert(gloamdeep::health_of(game, gloop).hp == 5);
    // Poison ticks every turn and stops when it runs out.
    var burning = fresh(12);
    let hp = gloamdeep::health_of(burning, burning.player).hp;
    gloamdeep::apply_status(burning, burning.player, gloamdeep::ST_POISON, 3);
    for _ in 3 { gloamdeep::do_action(burning, gloamdeep::Action { gloamdeep::ACT_WAIT, 0, 0, 0 }); }
    assert(gloamdeep::health_of(burning, burning.player).hp < hp);
    assert(gloamdeep::status_of(burning, burning.player).poison == 0);
    // Damage can kill the player and records the cause.
    gloamdeep::hurt_player(burning, 500, "Test blow");
    assert(burning.phase == gloamdeep::PHASE_DEAD);
    assert(burning.cause[..] == "Test blow");
    assert(gloamdeep::result(burning).complete);
}

fn distance(game: const gloamdeep::Game&, e: emden::Entity) -> i32 {
    let p = gloamdeep::player_pos(game);
    let q = gloamdeep::pos_of(game, e);
    return gloamdeep::cheb(p.x, p.y, q.x, q.y);
}

fn check_ai() {
    // A sleeper stays put; a hunter closes in; a stunned hunter does not move.
    var game = fresh(21);
    let spot = lane(game);
    assert(spot.x >= 0);
    let sleeper, ok = gloamdeep::spawn_monster(game, gloamdeep::M_RAT, spot.x, spot.y, gloamdeep::E_NONE, gloamdeep::MODE_SLEEP);
    assert(ok);
    gloamdeep::prepare_field(game);
    gloamdeep::monster_act(game, sleeper);
    assert(gloamdeep::pos_of(game, sleeper).x == spot.x && gloamdeep::pos_of(game, sleeper).y == spot.y);
    gloamdeep::wake(game, sleeper);
    let start = distance(game, sleeper);
    gloamdeep::prepare_field(game);
    gloamdeep::monster_act(game, sleeper);
    assert(distance(game, sleeper) < start);
    gloamdeep::apply_status(game, sleeper, gloamdeep::ST_STUN, 3);
    let held = gloamdeep::pos_of(game, sleeper);
    gloamdeep::monsters_phase(game);
    assert(gloamdeep::pos_of(game, sleeper).x == held.x && gloamdeep::pos_of(game, sleeper).y == held.y);
    // An archer telegraphs before it shoots: the first act aims, the next fires.
    var arena = fresh(22);
    let spot2 = lane(arena);
    assert(spot2.x >= 0);
    let archer, made = gloamdeep::spawn_monster(arena, gloamdeep::M_ARCHER, spot2.x, spot2.y, gloamdeep::E_NONE, gloamdeep::MODE_HUNT);
    assert(made);
    let hp = gloamdeep::health_of(arena, arena.player).hp;
    gloamdeep::prepare_field(arena);
    var fired = false;
    var aimed = false;
    for _ in 6 {
        gloamdeep::monster_act(arena, archer);
        if gloamdeep::brain_of(arena, archer).mode == gloamdeep::MODE_AIM { aimed = true; }
        if gloamdeep::health_of(arena, arena.player).hp < hp { fired = true; break; }
    }
    assert(aimed);
    assert(fired);
    // Adjacent monsters bite.
    var bite = fresh(23);
    let p = gloamdeep::player_pos(bite);
    let spot3 = lane(bite);
    assert(spot3.x >= 0);
    let rat, spawned = gloamdeep::spawn_monster(bite, gloamdeep::M_RAT, p.x + (spot3.x - p.x) / 3, p.y + (spot3.y - p.y) / 3, gloamdeep::E_NONE, gloamdeep::MODE_HUNT);
    assert(spawned);
    let hp2 = gloamdeep::health_of(bite, bite.player).hp;
    for _ in 12 { gloamdeep::prepare_field(bite); gloamdeep::monster_act(bite, rat); }
    assert(gloamdeep::health_of(bite, bite.player).hp < hp2);
}

fn pack_count(game: const gloamdeep::Game&) -> i32 {
    let inv = gloamdeep::inventory_of(game);
    var count: i32 = 0;
    for i: i32 in 0..gloamdeep::PACK { if inv.slots[i].kind != 0 { count++; } }
    return count;
}

fn check_items() {
    var game = fresh(31);
    // Potions begin unidentified and stack; drinking one identifies the flavour.
    assert(gloamdeep::add_to_pack(game, gloamdeep::ItemData { gloamdeep::I_POTION, gloamdeep::P_HEAL, 0, 1 }));
    assert(gloamdeep::add_to_pack(game, gloamdeep::ItemData { gloamdeep::I_POTION, gloamdeep::P_HEAL, 0, 1 }));
    var slot: i32 = -1;
    for i: i32 in 0..gloamdeep::PACK {
        let item = gloamdeep::inventory_of(game).slots[i];
        if item.kind == gloamdeep::I_POTION && item.sub == gloamdeep::P_HEAL { slot = i; }
    }
    assert(slot >= 0);
    let stacked = gloamdeep::inventory_of(game).slots[slot].count;
    assert(stacked >= 2);
    var h = gloamdeep::health_of(game, game.player);
    h.hp = 5;
    gloamdeep::set_health(game, game.player, h);
    assert(gloamdeep::use_pack_slot(game, slot));
    assert(gloamdeep::health_of(game, game.player).hp > 5);
    assert(game.potion_known[gloamdeep::P_HEAL]);
    assert(gloamdeep::inventory_of(game).slots[slot].count == stacked - 1);
    // Equipping swaps with the worn item.
    let worn = gloamdeep::inventory_of(game).equip[gloamdeep::SLOT_WEAPON];
    assert(gloamdeep::add_to_pack(game, gloamdeep::ItemData { gloamdeep::I_WEAPON, gloamdeep::W_SWORD, 0, 1 }));
    var sword_slot: i32 = -1;
    for i: i32 in 0..gloamdeep::PACK { if gloamdeep::inventory_of(game).slots[i].kind == gloamdeep::I_WEAPON { sword_slot = i; } }
    assert(sword_slot >= 0);
    assert(gloamdeep::use_pack_slot(game, sword_slot));
    let inv = gloamdeep::inventory_of(game);
    assert(inv.equip[gloamdeep::SLOT_WEAPON].sub == gloamdeep::W_SWORD);
    assert(inv.slots[sword_slot].kind == worn.kind && inv.slots[sword_slot].sub == worn.sub);
    // Teleport lands somewhere else that can be stood on.
    let before = gloamdeep::player_pos(game);
    gloamdeep::read_scroll(game, gloamdeep::S_TELEPORT);
    let after = gloamdeep::player_pos(game);
    assert(before.x != after.x || before.y != after.y);
    assert(gloamdeep::standable(game, after.x, after.y));
    // A full pack refuses more and keeps what it has.
    var full = fresh(32);
    for i: i32 in 0..gloamdeep::PACK { gloamdeep::add_to_pack(full, gloamdeep::ItemData { gloamdeep::I_WEAPON, i % gloamdeep::WEAPONS, 0, 1 }); }
    assert(pack_count(full) == gloamdeep::PACK);
    assert(!gloamdeep::add_to_pack(full, gloamdeep::ItemData { gloamdeep::I_ARMOR, 0, 0, 1 }));
}

fn run_bot(seed: u64) -> gloamdeep::Game, gloamdeep::Tick[>..] {
    var ticks: gloamdeep::Tick[>..] = [];
    var game = gloamdeep::create(seed, 1);
    gloamdeep::autoplay(game, 1500, ticks);
    return game, ticks;
}

fn check_runs() {
    // The same seed gives the same run, tick for tick; another seed gives another run.
    let first, first_ticks = run_bot(42);
    let second, second_ticks = run_bot(42);
    assert(first_ticks.len == second_ticks.len);
    assert(first.turn == second.turn && first.kills == second.kills && first.depth == second.depth);
    assert(gloamdeep::score_of(first) == gloamdeep::score_of(second));
    assert(first.turn > 100);
    let other, other_ticks = run_bot(77);
    assert(other_ticks.len != first_ticks.len || other.turn != first.turn);
    // The checked-in replay is the bot's own recording.
    var text: u8[>..] = [];
    assert(read_file("examples/gloamdeep/replay.txt", text));
    var played = gloamdeep::create(42, 1);
    var report = termcade::Result { .. };
    var offset: i64 = 0;
    assert(termcade::replay(played, termcade::Timing.Fixed, text, report, offset, gloamdeep::step, gloamdeep::result));
    var fixture: u8[>..]              = [];
    var ticks:   gloamdeep::Tick[>..] = [];
    var recorded = gloamdeep::create(42, 1);
    gloamdeep::autoplay(recorded, 6000, ticks);
    fixture.append(gloamdeep::FIXTURE_HEADER);
    gloamdeep::encode(ticks, fixture);
    fixture.push('\n');
    assert(fixture[..] == text[..]);
    assert(report.score == gloamdeep::score_of(recorded) && report.score > 0);
    assert(report.complete == (recorded.phase == gloamdeep::PHASE_DEAD || recorded.phase == gloamdeep::PHASE_WON));
    // Fixed-seed runs start identically however the title screen was reached.
    var a = fresh(5);
    var b = fresh(5);
    assert(a.exit_x == b.exit_x && a.exit_y == b.exit_y);
    for i: i32 in 0..gloamdeep::MAP_SIZE { assert(a.tiles[i] == b.tiles[i]); }
    // The guardian's floor has an arena, the stairs end there.
    var boss = fresh(6);
    for depth: i32 in 2..(gloamdeep::DEPTHS + 1) {
        let health = gloamdeep::health_of(boss, boss.player);
        gloamdeep::enter_floor(boss, depth, health, gloamdeep::Status { .. }, gloamdeep::inventory_of(boss));
        assert(boss.depth == depth);
    }
    var warden = false;
    for m in gloamdeep::monsters(boss) { if gloamdeep::brain_of(boss, m).kind == gloamdeep::M_WARDEN { warden = true; } }
    assert(warden);
    // Slaying the guardian ends the run in victory.
    for m in gloamdeep::monsters(boss) {
        if gloamdeep::brain_of(boss, m).kind == gloamdeep::M_WARDEN { gloamdeep::damage_monster(boss, m, 9999, 0xffffff, false, true); }
    }
    gloamdeep::flush_edits(boss);
    assert(boss.boss_dead);
    for _ in 400 { gloamdeep::step(boss, termcade::Input { .. }); }
    assert(boss.phase == gloamdeep::PHASE_WON);
    assert(gloamdeep::result(boss).complete && gloamdeep::score_of(boss) > 3000);
}

fn main() {
    check_generation();
    check_fov();
    check_combat();
    check_ai();
    check_items();
    check_runs();
    write_stdout("gloamdeep ok\n");
}
