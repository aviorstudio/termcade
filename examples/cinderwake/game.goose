namespace cinderwake;

import .grid;
import .model;
import .spawn;
import .combat;
import .player;
import termcade;
import loon;
import emden;
import std;
import math;

// Sound cues the game reports each step (see `termcade::cue`). Dense events are summed into one cue per step.
// arg: enemies hit this step.
const CUE_HIT = 1;
// arg: enemies killed this step.
const CUE_KILL = 2;
// arg: damage taken.
const CUE_HURT = 3;
// arg: xp shards collected this step.
const CUE_XP = 4;
// arg: the new level. The upgrade choice opens.
const CUE_LEVEL = 5;
const CUE_CHOOSE = 6;
const CUE_EVOLVE = 7;
const CUE_DASH = 8;
const CUE_WARDEN = 9;
const CUE_BOSS = 10;
const CUE_BOSS_HIT = 11;
const CUE_BOSS_DOWN = 12;
const CUE_OVER = 13;
const CUE_WIN = 14;

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Cinderwake", controls: "Move: arrows/WASD · Dash: Space/X · Level-up: ←→ Enter or 1-3",
        width: VIEW_W, height: VIEW_H, id: "cinderwake", layer_count: 3,
        // The arena prefers Sextant (crisper, smaller sprites), sparks are Braille dots, and the HUD
        // stays exact HalfBlock on top. Under Exact all three share one surface, as before.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.Sextant, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 2, .. }, termcade::LayerSpec { .. }] };
}

fn age_effects(g: Game&) {
    let r .= g.run;
    var keep: i32 = 0;
    for i in r.zaps.len {
        let z .= r.zaps[i];
        z.ttl--;
        if z.ttl > 0 { r.zaps[keep] = z; keep++; }
    }
    r.zaps.resize(keep);
    keep = 0;
    for i in r.rings.len {
        let ring .= r.rings[i];
        ring.ttl--;
        ring.radius += ring.grow;
        if ring.ttl > 0 { r.rings[keep] = ring; keep++; }
    }
    r.rings.resize(keep);
    keep = 0;
    for i in r.pops.len {
        let pop .= r.pops[i];
        pop.ttl--;
        pop.y -= 16;
        if pop.ttl > 0 { r.pops[keep] = pop; keep++; }
    }
    r.pops.resize(keep);
}

fn follow_camera(g: Game&) {
    let r .= g.run;
    let tx = clamp(r.px + r.pvx * 9 - VIEW_W * FP / 2, 0, WORLD_UW - VIEW_W * FP);
    let ty = clamp(r.py + r.pvy * 9 - VIEW_H * FP / 2, 0, WORLD_UH - VIEW_H * FP);
    r.cam_x += (tx - r.cam_x) / 7;
    r.cam_y += (ty - r.cam_y) / 7;
}

fn sim(g: Game&, input: termcade::Input) {
    let r .= g.run;
    r.ticks++;
    move_player(g, input);
    director(g);
    gather(g);
    think(g);
    nova(g);
    weapons(g);
    update_shots(g);
    update_spits(g);
    contact(g);
    settle(g);
    update_picks(g);
    follow_camera(g);
    r.peak = max(r.peak, total_foes(g));
    if r.phase == Phase.Dead { return; }
    if r.boss_dead { win(g); return; }
    check_level(g);
}

// The Crown fell: every remaining enemy bursts and the run is won.
fn win(g: Game&) {
    let r .= g.run;
    gather(g);
    let n = r.mobs.len as i32;
    for i in n {
        let m .= r.mobs[i];
        if i % 4 == 0 { burst(g, m.b.x, m.b.y, 3, 0xffd166, 0xffffff, 1.0, 30); }
        assert(emden::despawn(g.world, m.e) == emden::Status.Ok);
    }
    r.phase = Phase.Won;
    announce(g, 7, 200);
    termcade::tween_start(r.ended, 120);
}

fn retry(g: Game&) {
    let retries = g.run.retries + 1;
    reset(g, g.run.seed + 1, g.run.owner + 1000003);
    g.run.retries = retries;
}

fn finale(g: Game&, input: termcade::Input) {
    if tapped(input, termcade::Button.Start) && g.run.ended.time > 50 { retry(g); }
}

fn step(g: Game&, input: termcade::Input) {
    if !termcade::fx_update(g.fx) { return; }
    let r .= g.run;
    termcade::tween_tick(r.banner);
    termcade::tween_tick(r.ended);
    age_effects(g);
    let before_phase = r.phase;
    let before_dash = r.dash_t;
    let before_elites = r.elites;
    let before_boss = r.boss;
    r.step_hits = 0;
    r.step_crown = 0;
    r.step_shards = 0;
    r.step_hurt = 0;
    let before_kills = r.kills;
    match r.phase {
        Playing => { sim(g, input); },
        Choosing => { choose(g, input); },
        _ => { finale(g, input); },
    }
    if r.dash_t > before_dash { termcade::cue(CUE_DASH); }
    if r.step_hurt > 0 { termcade::cue(CUE_HURT, r.step_hurt); }
    if r.step_crown > 0 { termcade::cue(CUE_BOSS_HIT); }
    else if r.step_hits > 0 { termcade::cue(CUE_HIT, min(r.step_hits, 30)); }
    if r.kills > before_kills { termcade::cue(CUE_KILL, min(r.kills - before_kills, 30)); }
    if r.step_shards > 0 { termcade::cue(CUE_XP, min(r.step_shards, 30)); }
    if r.elites > before_elites { termcade::cue(CUE_WARDEN); }
    if r.boss > before_boss { termcade::cue(CUE_BOSS); }
    if before_phase != Phase.Won && r.phase == Phase.Won { termcade::cue(CUE_BOSS_DOWN); termcade::cue(CUE_WIN); }
    if before_phase != Phase.Dead && r.phase == Phase.Dead { termcade::cue(CUE_OVER); }
}

fn run_score(g: const Game&) -> i64 {
    let r .= g.run;
    let bonus: i64 = if r.phase == Phase.Won { 30000 } else { 0 };
    return r.kills * 10 + seconds(g) * 8 + r.level * 120 + bonus;
}

fn result(g: const Game&) -> termcade::Result {
    return termcade::Result { score: run_score(g), complete: g.run.phase == Phase.Dead || g.run.phase == Phase.Won, .. };
}
