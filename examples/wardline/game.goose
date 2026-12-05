namespace wardline;

import .model;
import .field;
import .waves;
import .sim;
import .commands;
import .ui;
import termcade;
import loon;
import emden;
import std;

// Sound cues the game reports each step (see `termcade::cue`). `arg` is noted where used. Kinds are tower kinds
// (0 Wall, 1 Bolt, 2 Mortar, 3 Frost, 4 Arc, 5 Lance).
// arg: tower kind.
const CUE_BUILD = 1;
// arg: tower kind.
const CUE_UPGRADE = 2;
const CUE_SELL = 3;
// A refused action (no gold, blocked route, nothing there).
const CUE_DENIED = 4;
// The build menu selection changed. arg: the pick (0 none, 1 to 6 tower kinds plus one).
const CUE_PICK = 5;
// A tower fired this step; at most one per tower kind per step. arg: tower kind.
const CUE_SHOT = 6;
// Enemies destroyed this step. arg: how many.
const CUE_KILL = 7;
// Lives lost this step. arg: lives.
const CUE_LEAK = 8;
// A wave began. arg: wave number.
const CUE_WAVE = 9;
const CUE_WAVE_CLEAR = 10;
// A boss wave began. arg: wave number.
const CUE_BOSS = 11;
const CUE_BOSS_DOWN = 12;
const CUE_LOST = 13;
const CUE_WON = 14;

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Wardline", controls: "Move: arrows/WASD · 1-6 pick · Space build/upgrade · X sell · N call wave · mouse optional",
        width: 80, height: 44, id: "wardline", layer_count: 3, pause_key: true,
        // The field prefers Sextant for finer shapes, projectiles and sparks are Braille dots, and the
        // panel stays exact HalfBlock on top. Under Exact all three share one surface.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.Sextant, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 1, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 2, .. }, termcade::LayerSpec { .. }] };
}

fn new_run(seed: u64, owner: u64) -> Run {
    var run = Run { rng: termcade::rng(seed), seed: seed, owner: owner, banner: termcade::Tween { .. }, ended: termcade::Tween { .. }, .. };
    build_terrain(run.terrain);
    compute_field(run.terrain, run.field);
    return run;
}

fn create(seed: u64, owner: u64) -> Game {
    var game = Game { world: new_world(owner), fx: termcade::fx_create(seed, owner),
        foes: emden::spatial(WORLD_W, WORLD_H, U * 3 / 2, MAX_FOES), towers: emden::spatial(FW, FH, 4, MAX_TOWERS),
        run: new_run(seed, owner), .. };
    start(game);
    return game;
}

fn reset(g: Game&, seed: u64, owner: u64) {
    let god = g.run.god;
    assert(emden::reset(g.world, owner) == emden::Status.Ok);
    termcade::fx_reset(g.fx, seed, owner);
    emden::spatial_clear(g.foes);
    emden::spatial_clear(g.towers);
    g.dead.clear();
    g.gone.clear();
    g.kids.clear();
    g.born.clear();
    g.run = new_run(seed, owner);
    g.run.god = god;
    start(g);
}

fn start(g: Game&) {
    announce(g, 9, 150);
}

fn retry(g: Game&) {
    let retries = g.run.seed + 1;
    reset(g, retries, g.run.owner + 1000003);
}

fn step(g: Game&, input: termcade::Input) {
    if !termcade::fx_update(g.fx) { return; }
    let r .= g.run;
    termcade::tween_tick(r.banner);
    termcade::tween_tick(r.ended);
    if r.phase == Phase.Playing {
        let picked = r.pick;
        handle_input(g, input);
        if r.pick != picked { termcade::cue(CUE_PICK, r.pick); }
        simulate(g);
    } else {
        age_effects(g);
        if (termcade::pressed(input, termcade::Button.Start) || termcade::pressed(input, termcade::Button.A)) && r.ended.time > 50 { retry(g); }
    }
}

fn run_score(g: const Game&) -> i64 {
    let r .= g.run;
    let bonus: i64 = if r.phase == Phase.Won { 4000 + r.lives * 100 } else { 0 };
    return r.cleared * 500 + r.kills * 5 + r.lives * 40 + bonus;
}

fn result(g: const Game&) -> termcade::Result {
    return termcade::Result { score: run_score(g), complete: g.run.phase != Phase.Playing, .. };
}
