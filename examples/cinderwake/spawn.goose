namespace cinderwake;

import .grid;
import .model;
import termcade;
import emden;
import std;
import math;

fn new_run(seed: u64, owner: u64) -> Run {
    var run = Run { rng: termcade::rng(seed), seed: seed, owner: owner, banner: termcade::Tween { .. }, ended: termcade::Tween { .. }, .. };
    run.lv[U_SPARK] = 1;
    return run;
}

fn new_world(owner: u64) -> emden::World<Stores> {
    return emden::world<Stores>(owner, MAX_ENT) { stores() };
}

fn create(seed: u64, owner: u64) -> Game {
    var game = Game { world: new_world(owner), fx: termcade::fx_create(seed, owner),
        grid: grid_new(WORLD_UW, WORLD_UH, 8 * FP, MAX_FOES as i32), run: new_run(seed, owner) };
    start(game);
    return game;
}

fn reset(g: Game&, seed: u64, owner: u64) {
    let god = g.run.god;
    assert(emden::reset(g.world, owner) == emden::Status.Ok);
    termcade::fx_reset(g.fx, seed, owner);
    g.run = new_run(seed, owner);
    g.run.god = god;
    start(g);
}

fn start(g: Game&) {
    let r .= g.run;
    r.cam_x = clamp(r.px - VIEW_W * FP / 2, 0, WORLD_UW - VIEW_W * FP);
    r.cam_y = clamp(r.py - VIEW_H * FP / 2, 0, WORLD_UH - VIEW_H * FP);
    announce(g, 5, 90);
}

// Banners: 0 none, 1 swarm, 2 warden, 3 crown, 4 magnet, 5 survive, 6 level up, 7 victory, 8 evolve.
fn announce(g: Game&, id: i32, ticks: i32) {
    g.run.banner_id = id;
    termcade::tween_start(g.run.banner, ticks);
}

fn roll(g: Game&, n: i32) -> i32 { return termcade::below(g.run.rng, n); }

fn scaled_hp(kind: i32, sec: i32) -> i32 {
    return max(1, KINDS[kind].hp * (100 + sec * 6 / 5 + sec * sec / 260) / 100);
}

// Add one enemy. Returns false when the world is full.
fn spawn_foe(g: Game&, kind: i32, x: i32, y: i32, vx: i32 = 0, vy: i32 = 0) -> bool {
    let sec = seconds(g);
    let hp = if kind == WARDEN { KINDS[kind].hp * (100 + 80 * g.run.elites) / 100 } else if kind == CROWN { KINDS[kind].hp } else { scaled_hp(kind, sec) };
    let foe = Foe { kind: kind, hp: hp, flash: 0, state: 0, timer: 30 + roll(g, 60), aim_x: 0, aim_y: 0,
        seed: roll(g, 1024), cool: 0 };
    let row = FoeRow { body: Body { x: clamp(x, 128, WORLD_UW - 128), y: clamp(y, 128, WORLD_UH - 128), vx: vx, vy: vy }, foe: foe };
    return emden::spawn(g.world, row).status == emden::Status.Ok;
}

fn spawn_spit(g: Game&, x: i32, y: i32, vx: i32, vy: i32, damage: i32) {
    let row = SpitRow { body: Body { x: x, y: y, vx: vx, vy: vy }, spit: Spit { life: 330, damage: damage } };
    emden::spawn(g.world, row);
}

fn spawn_pick(g: Game&, kind: i32, value: i32, x: i32, y: i32, vx: i32, vy: i32) {
    if kind == 0 && emden::count(g.world.stores.pick) >= MAX_PICKS - 40 { g.run.xp += value; return; }
    let row = PickRow { body: Body { x: x, y: y, vx: vx, vy: vy }, pick: Pick { kind: kind, value: value, pulled: 0 } };
    if emden::spawn(g.world, row).status != emden::Status.Ok && kind == 0 { g.run.xp += value; }
}

fn spawn_shot(g: Game&, kind: i32, x: i32, y: i32, vx: i32, vy: i32, damage: i32, life: i32, pierce: i32) -> bool {
    let row = ShotRow { body: Body { x: x, y: y, vx: vx, vy: vy },
        shot: Shot { kind: kind, damage: damage, life: life, pierce: pierce, last: -1 } };
    return emden::spawn(g.world, row).status == emden::Status.Ok;
}

// A point just outside the view around the player, kept inside the world. Tries the opposite
// side when the first choice was squeezed against a wall.
fn ring_point(g: Game&, distance: i32) -> i32, i32 {
    let a = roll(g, 256);
    var best_x: i32 = g.run.px;
    var best_y: i32 = g.run.py;
    for attempt: i32 in 2 {
        let angle = a + attempt * 128;
        let x = g.run.px + cos_a(angle) * distance / 1024;
        let y = g.run.py + sin_a(angle) * distance / 1024 * 3 / 4;
        let cx = clamp(x, 256, WORLD_UW - 256);
        let cy = clamp(y, 256, WORLD_UH - 256);
        best_x = cx;
        best_y = cy;
        if cx == x && cy == y { break; }
    }
    return best_x, best_y;
}

fn spawn_flock(g: Game&, kind: i32, count: i32) {
    let x, y = ring_point(g, 52 * FP);
    for _ in count {
        let jx = (roll(g, 13) - 6) * FP;
        let jy = (roll(g, 13) - 6) * FP;
        if !spawn_foe(g, kind, x + jx, y + jy) { return; }
    }
}

// A ring of enemies around the player, for swarm surges and boss waves.
fn spawn_surge(g: Game&, kind: i32, count: i32, distance: i32) {
    let turn = roll(g, 256);
    for i: i32 in count {
        let angle = turn + i * 256 / count;
        let x = g.run.px + cos_a(angle) * distance / 1024;
        let y = g.run.py + sin_a(angle) * distance / 1024 * 3 / 4;
        if !spawn_foe(g, kind, x, y) { return; }
    }
}

// Gnats arrive at a rate that climbs with the clock, in hundredths of a gnat per tick, until
// `want_gnats` are alive. Kill them faster than they arrive and the field thins; fall behind
// and the swarm builds toward a thousand.
fn gnat_rate(sec: i32) -> i32 { return 2 + sec * 6 / 100 + sec * sec / 600; }
fn want_gnats(sec: i32) -> i32 { return min(1020, 30 + sec * sec / 100); }
fn want_rams(sec: i32) -> i32 { return clamp((sec - 60) / 12, 0, 26); }
fn want_spores(sec: i32) -> i32 { return clamp((sec - 90) / 16, 0, 16); }
fn want_spitters(sec: i32) -> i32 { return clamp((sec - 120) / 14, 0, 22); }

let SURGES:   i32[8] = [50, 110, 170, 230, 290, 350, 410, 470];
let ELITE_AT: i32[3] = [100, 250, 400];
const BOSS_AT: i32 = 540;

// Escalating spawns: base populations per kind follow the curves above, flocks arrive every few
// ticks, surges ring the player, wardens come at 1:40, 4:10 and 6:40 and the Crown at 9:00.
fn director(g: Game&) {
    let r .= g.run;
    let sec = seconds(g);
    let t = r.ticks;
    if t < 150 { return; }
    r.budget += gnat_rate(sec);
    if r.budget >= 600 && r.counts[GNAT] < want_gnats(sec) {
        let flock = min(r.budget / 100, 24);
        r.budget -= flock * 100;
        spawn_flock(g, GNAT, flock);
    }
    if r.budget > 3000 { r.budget = 3000; }
    if t % 90 == 0 && r.counts[RAM] < want_rams(sec) { spawn_flock(g, RAM, 1 + sec / 200); }
    if t % 140 == 0 && r.counts[SPORE] < want_spores(sec) { spawn_flock(g, SPORE, 1 + sec / 240); }
    if t % 150 == 0 && r.counts[SPITTER] < want_spitters(sec) { spawn_flock(g, SPITTER, 1 + sec / 220); }
    for i in 8 {
        if SURGES[i] * 60 - 150 == t { announce(g, 1, 120); }
        if SURGES[i] * 60 == t { spawn_surge(g, GNAT, 70 + sec / 3, 58 * FP); }
    }
    if r.elites < 3 && sec >= ELITE_AT[r.elites] {
        let x, y = ring_point(g, 56 * FP);
        spawn_foe(g, WARDEN, x, y);
        r.elites++;
        announce(g, 2, 140);
        termcade::fx_flash(g.fx, 0xff5577, 80, 24);
    }
    if r.boss == 0 && sec >= BOSS_AT {
        let x, y = ring_point(g, 56 * FP);
        spawn_foe(g, CROWN, x, y);
        r.boss = 1;
        announce(g, 3, 180);
        termcade::fx_flash(g.fx, 0xffd166, 120, 30);
        termcade::fx_shake(g.fx, 2.0, 40);
    }
}
