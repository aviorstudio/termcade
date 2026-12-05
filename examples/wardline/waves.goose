namespace wardline;

import .model;
import termcade;
import emden;
import std;
import math;

// Enemy hit points grow 23% a wave and each wave after the fourth brings 10% more bodies.
const HP_RATIO:   i32 = 123;
const COUNT_STEP: i32 = 10;

fn hp_percent(wave: i32) -> i32 {
    var pct: i32 = 100;
    for _ in max(0, wave - 1) { pct = pct * HP_RATIO / 100; }
    return pct;
}

fn boss_hp(wave: i32) -> i32 { return 520 + wave * wave * 21; }

fn scaled_hp(kind: i32, wave: i32) -> i32 { return max(1, KINDS[kind].hp * hp_percent(wave) / 100); }

fn bounty_of(kind: i32, wave: i32) -> i32 { return max(1, KINDS[kind].bounty * (100 + 9 * wave) / 100); }

fn is_boss_wave(wave: i32) -> bool { return wave % 5 == 0; }

fn push_group(list: Group[..24]&, kind: i32, count: i32, gap: i32, delay: i32, hp: i32 = 0) {
    if count <= 0 || list.len >= list.cap { return; }
    list.push(Group { kind: kind, left: count, gap: max(1, gap), timer: delay, boss_hp: hp });
}

// The groups that make up a wave. Waves 1 to 4 teach the basics; every fifth wave is a boss
// with an escort; the rest rotate through themes that grow with the wave number.
fn sc(m: i32, n: i32) -> i32 { return n * m / 100; }

fn plan_wave(list: Group[..24]&, w: i32) {
    // Later waves also bring more bodies: +6% per wave after the fourth.
    let m: i32 = 100 + COUNT_STEP * max(0, w - 4);
    if is_boss_wave(w) {
        push_group(list, GRUNT, sc(m, 8 + 3 * w), 22, 120);
        push_group(list, SWARMER, sc(m, 5 * w), 4, 300);
        if w >= 10 { push_group(list, BRUTE, sc(m, w / 2), 80, 500); }
        if w >= 15 { push_group(list, FLYER, sc(m, w * 3 / 2), 30, 800); }
        push_group(list, BOSS, 1, 1, 900, if w >= FINAL_WAVE { boss_hp(w) * 14 / 10 } else { boss_hp(w) });
        return;
    }
    match (w - 1) % 5 {
        0 => {
            push_group(list, GRUNT, sc(m, 7 + 4 * w), 20, 0);
            if w >= 6 { push_group(list, FLYER, sc(m, 4 + w), 28, 400); }
            if w >= 11 { push_group(list, SWARMER, sc(m, 4 * w), 4, 700); }
        },
        1 => {
            push_group(list, SWARMER, sc(m, 14 + 8 * w), 4, 0);
            push_group(list, GRUNT, sc(m, 4 + 3 * w), 20, 240);
            if w >= 7 { push_group(list, BRUTE, sc(m, 2 + w / 2), 70, 500); }
        },
        2 => {
            if w >= 3 { push_group(list, SPLITTER, sc(m, 2 + w), 50, 0); }
            push_group(list, GRUNT, sc(m, 8 + 2 * w), 20, 120);
            if w >= 8 { push_group(list, FLYER, sc(m, 8 + 2 * w), 24, 500); }
            if w >= 13 { push_group(list, BRUTE, sc(m, w / 2), 80, 300); }
        },
        _ => {
            if w >= 4 { push_group(list, BRUTE, sc(m, 1 + w / 2), 90, 0); }
            push_group(list, SWARMER, sc(m, 16 + 7 * w), 4, 60);
            push_group(list, GRUNT, sc(m, 6 + 3 * w), 22, 300);
            if w >= 14 { push_group(list, SPLITTER, sc(m, w), 45, 600); }
        },
    }
}

// Enemies of the wave still to appear.
fn pending_spawns(groups: const Group[..24]&) -> i32 {
    var n: i32 = 0;
    for i in groups.len { n += groups[i].left; }
    return n;
}

fn foes_alive(g: const Game&) -> i64 { return emden::count(g.world.stores.foe); }

fn wave_busy(g: const Game&) -> bool { return g.run.groups.len > 0 || foes_alive(g) > 0; }

// How many enemies the wave brings.
fn wave_size(w: i32) -> i32 {
    var list: Group[..24] = [];
    plan_wave(list, w);
    return pending_spawns(list);
}

// Where the next wave starts counting from the end of the previous one's spawning.
fn gap_after(w: i32) -> i32 { return if w <= 2 { 780 } else if w < 10 { 660 } else { 540 }; }

fn roll(g: Game&, n: i32) -> i32 { return termcade::below(g.run.rng, n); }

fn announce(g: Game&, id: i32, ticks: i32) {
    g.run.banner_id = id;
    termcade::tween_start(g.run.banner, ticks);
}

// Add one enemy at a gate position (or, for flyers, anywhere along the west edge).
fn spawn_foe(g: Game&, kind: i32, x: i32, y: i32, hp: i32) -> bool {
    let k = KINDS[kind];
    let foe = Foe { kind: kind, hp: hp, max: hp, jx: roll(g, 61) - 30, jy: roll(g, 61) - 30, left: WORLD_W, seed: roll(g, 1024),
        timer: if kind == BOSS { 300 } else { 0 }, lane: roll(g, 256) };
    let o = emden::spawn(g.world, FoeRow { Body { x: x, y: y, vx: 0, vy: 0 }, foe });
    return o.status == emden::Status.Ok;
}

fn spawn_at_gate(g: Game&, kind: i32, hp: i32) -> bool {
    let k = KINDS[kind];
    if k.flies {
        return spawn_foe(g, kind, U / 5, U + roll(g, (FH - 2) * U), hp);
    }
    return spawn_foe(g, kind, U / 3, GATE_Y0 * U + U / 4 + roll(g, GATE_H * U - U / 2), hp);
}

// Release due enemies from the active groups.
fn run_groups(g: Game&) {
    let r .= g.run;
    var i: i32 = 0;
    while i < r.groups.len {
        let grp .= r.groups[i];
        grp.timer--;
        if grp.timer <= 0 && grp.left > 0 {
            let hp = if grp.kind == BOSS { grp.boss_hp } else { scaled_hp(grp.kind, r.wave) };
            if spawn_at_gate(g, grp.kind, hp) {
                grp.left--;
                grp.timer = grp.gap;
                if grp.kind == BOSS { announce(g, 3, 150); termcade::fx_shake(g.fx, 2.0, 40); }
            } else { grp.timer = 4; }
        }
        if grp.left <= 0 { r.groups[i] = r.groups[r.groups.len - 1]; r.groups.pop(); } else { i++; }
    }
}

fn start_wave(g: Game&) {
    let r .= g.run;
    if r.wave >= FINAL_WAVE { return; }
    r.wave++;
    r.wave_kills = 0;
    plan_wave(r.groups, r.wave);
    r.countdown = -1;
    announce(g, if is_boss_wave(r.wave) { 2 } else { 1 }, 110);
    termcade::cue(if is_boss_wave(r.wave) { CUE_BOSS } else { CUE_WAVE }, r.wave);
}

// Between waves: tick the countdown, start the next wave when it ends and pay out when a
// wave is cleared (enemies dead and nothing left to spawn).
fn run_waves(g: Game&) {
    let r .= g.run;
    run_groups(g);
    if r.wave > 0 && r.groups.len == 0 && r.countdown < 0 && r.wave < FINAL_WAVE { r.countdown = gap_after(r.wave); }
    if r.countdown > 0 {
        r.countdown--;
        if r.countdown == 0 { start_wave(g); }
    }
    if r.wave > r.cleared && r.groups.len == 0 && foes_alive(g) == 0 && r.wave > 0 {
        r.cleared = r.wave;
        let pay = 30 + 6 * r.wave + min(60, r.gold / 8);
        r.gold += pay;
        r.earned += pay;
        r.wave_pay = pay;
        if r.wave >= FINAL_WAVE { r.phase = Phase.Won; announce(g, 4, 200); termcade::tween_start(r.ended, 120); termcade::cue(CUE_WON); }
        else { announce(g, 5, 110); termcade::cue(CUE_WAVE_CLEAR, r.wave); }
    }
}

// Call the next wave now. During the countdown the unused time pays 2 gold per second.
fn call_wave(g: Game&) -> bool {
    let r .= g.run;
    if r.phase != Phase.Playing || r.wave >= FINAL_WAVE { return false; }
    if r.groups.len > 0 { r.note = N_SHUT; r.note_t = 90; return false; }
    var bonus: i32 = 0;
    if r.countdown > 0 { bonus = r.countdown / 30; }
    r.gold += bonus;
    r.earned += bonus;
    start_wave(g);
    r.note = N_EARLY;
    r.note_t = 90;
    return true;
}

// How many of each enemy a wave holds.
fn wave_counts(w: i32, out: i32[6]&) {
    var list: Group[..24] = [];
    plan_wave(list, w);
    for k: i32 in KIND_COUNT { out[k] = 0; }
    for i in list.len { out[list[i].kind] += list[i].left; }
}
