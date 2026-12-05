namespace gloamdeep;

import .ai;
import .build;
import .combat;
import .data;
import .dungeon;
import .items;
import .light;
import .render;
import .scene;
import .state;
import .turn;
import .ui;
import .useitem;
import termcade;
import emden;
import loon;
import math;
import std;

// Gloamdeep: a turn-based dungeon crawl by lantern light. The simulation advances only on
// player actions; everything else (animation, particles, flicker) runs on the 60 Hz tick.
//
// Logical resolution 80x44: at 1x it needs an 80x24 terminal (a 56x36 map view of 28x18
// two-pixel tiles, a labelled 24 pixel status column and a four line message log). From 160
// columns the same layout is drawn at 2x with pixel sprites and textured stone.

const WIDTH = 80;
const HEIGHT = 44;
const WALK_COOLDOWN = 4;

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Gloamdeep",
        controls: "Move ←↑↓→/WASD · Space Act/Rest · X Pack · 1-9 Use · Enter Auto-explore",
        width: WIDTH, height: HEIGHT, id: "gloamdeep", .. };
}

fn create(seed: u64, owner: u64) -> Game {
    let base = owner * 1000;
    return Game { seed: seed, owner: base, rng: termcade::rng(seed), world: make_world(base),
        queue: emden::queue<Edit>(QUEUE_CAPACITY), fx: termcade::fx_create(seed, base),
        banner: termcade::Tween { .. }, ended: termcade::Tween { .. }, .. };
}

fn drain_queue(game: Game&) {
    while true {
        match emden::dequeue(game.queue) {
            Item _ => {},
            Empty => { break; },
        }
    }
}

fn reset(game: Game&, seed: u64, owner: u64) {
    game.owner = max(game.owner + 1, owner * 1000);
    ok(emden::reset(game.world, game.owner));
    drain_queue(game);
    termcade::fx_reset(game.fx, seed, game.owner);
    game.seed = seed;
    game.rng = termcade::rng(seed);
    game.phase = PHASE_TITLE;
    game.ui = UI_MAP;
    game.title_ticks = 0;
    game.depth = 1;
    game.turn = 0;
    game.kills = 0;
    game.gold = 0;
    game.level = 1;
    game.xp = 0;
    game.log_count = 0;
    game.transition = 0;
    game.banner = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.win_timer = 0;
    game.boss_dead = false;
    game.cooldown = 0;
    game.buffered = Action { .. };
    game.pending_count = 0;
    game.hold = 0;
    for i in game.floaters.len { game.floaters[i] = Floater { .. }; }
    for i in game.glows.len { game.glows[i].ttl = 0; }
    for i in game.bolts.len { game.bolts[i].ttl = 0; }
}

// ---- input to action ----

fn trigger(input: termcade::Input, button: termcade::Button) -> bool {
    return termcade::pressed(input, button) || termcade::steps(input, button) > 0;
}

// The action the player is asking for this tick. `fresh` is true for a new press, false for a
// held-key repeat, so held movement is rate-limited while a quick tap is never lost.
fn read_action(game: Game&, input: termcade::Input) -> Action, bool {
    var held_any = false;
    var dx: i32 = 0;
    var dy: i32 = 0;
    var fresh = false;
    let buttons = [termcade::Button.Left, termcade::Button.Right, termcade::Button.Up, termcade::Button.Down];
    for b in buttons {
        if termcade::down(input, b) { held_any = true; }
        if !trigger(input, b) { continue; }
        if termcade::pressed(input, b) { fresh = true; }
        match b {
            Left => { dx -= 1; },
            Right => { dx += 1; },
            Up => { dy -= 1; },
            _ => { dy += 1; },
        }
    }
    game.hold = if held_any { game.hold + 1 } else { 0 };
    // Terminals that report key releases may not send repeat events, so fall back to timing.
    if dx == 0 && dy == 0 && game.hold > 16 && !input.inferred {
        if termcade::down(input, termcade::Button.Left) { dx -= 1; }
        if termcade::down(input, termcade::Button.Right) { dx += 1; }
        if termcade::down(input, termcade::Button.Up) { dy -= 1; }
        if termcade::down(input, termcade::Button.Down) { dy += 1; }
    }
    if termcade::typed(input, 'y') { dx = -1; dy = -1; fresh = true; }
    if termcade::typed(input, 'u') { dx = 1; dy = -1; fresh = true; }
    if termcade::typed(input, 'b') { dx = -1; dy = 1; fresh = true; }
    if termcade::typed(input, 'n') { dx = 1; dy = 1; fresh = true; }
    if dx != 0 || dy != 0 { return Action { ACT_MOVE, clamp(dx, -1, 1), clamp(dy, -1, 1), 0 }, fresh; }
    for d: i32 in 1..10 {
        if termcade::typed(input, '0' + d) { return Action { ACT_USE, 0, 0, d - 1 }, true; }
    }
    if trigger(input, termcade::Button.A) { return Action { ACT_INTERACT, 0, 0, 0 }, termcade::pressed(input, termcade::Button.A); }
    if trigger(input, termcade::Button.Start) { return Action { ACT_EXPLORE, 0, 0, 0 }, termcade::pressed(input, termcade::Button.Start); }
    return Action { .. }, false;
}

fn pack_input(game: Game&, input: termcade::Input) {
    if termcade::pressed(input, termcade::Button.B) || termcade::pressed(input, termcade::Button.Left) {
        game.ui = UI_MAP;
        return;
    }
    if trigger(input, termcade::Button.Up) { game.sel = (game.sel + PACK - 1) % PACK; }
    if trigger(input, termcade::Button.Down) { game.sel = (game.sel + 1) % PACK; }
    for d: i32 in 1..10 {
        if termcade::typed(input, '0' + d) { game.sel = d - 1; do_action(game, Action { ACT_USE, 0, 0, d - 1 }); }
    }
    if termcade::pressed(input, termcade::Button.A) || termcade::pressed(input, termcade::Button.Start) {
        do_action(game, Action { ACT_USE, 0, 0, game.sel });
    }
    if termcade::pressed(input, termcade::Button.Right) { do_action(game, Action { ACT_DROP, 0, 0, game.sel }); }
}

fn play_input(game: Game&, input: termcade::Input) {
    if termcade::pressed(input, termcade::Button.B) { game.ui = UI_PACK; game.sel = 0; return; }
    let want, fresh = read_action(game, input);
    if game.cooldown > 0 {
        game.cooldown--;
        if want.kind != ACT_NONE && fresh { game.buffered = want; }
        if game.cooldown > 0 { return; }
    }
    var act = want;
    if game.buffered.kind != ACT_NONE {
        act = game.buffered;
        game.buffered = if want.kind != ACT_NONE && fresh { want } else { Action { .. } };
    }
    if act.kind == ACT_NONE { return; }
    let spent = do_action(game, act);
    if spent { game.cooldown = WALK_COOLDOWN; }
}

fn start_run(game: Game&) {
    let seed: u64 = if game.choice == 0 { game.seed ^ ((game.title_ticks as u64 + 1) * 2654435761) ^ (game.fx.tick as u64 * 40503) }
        else { game.seed };
    begin_run(game, seed, game.choice);
    refresh_lighting(game);
    game.cam_x = -1000;
    update_camera(game);
    termcade::fx_flash(game.fx, 0xffd98a, 90, 20);
}

fn title_input(game: Game&, input: termcade::Input) {
    game.title_ticks++;
    if trigger(input, termcade::Button.Up) || trigger(input, termcade::Button.Down) { game.choice = 1 - game.choice; }
    if termcade::pressed(input, termcade::Button.Start) || termcade::pressed(input, termcade::Button.A) { start_run(game); }
}

// ---- cosmetic updates ----

fn decay(value: i32, by: i32) -> i32 {
    return if value > by { value - by } else if value < -by { value + by } else { 0 };
}

fn tick_visuals(game: Game&) {
    var cursor = emden::select<VisualRow>(game.world);
    var row = VisualRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.visual.ox == 0 && row.visual.oy == 0 && row.visual.flash == 0 { continue; }
        var v = row.visual;
        v.ox = decay(v.ox, 4);
        v.oy = decay(v.oy, 4);
        if v.flash > 0 { v.flash--; }
        ok(emden::replace(game.world, game.world.stores.visual, found.entity, v));
    }
}

fn ambient(game: Game&) {
    var cursor = emden::select<FixtureRow>(game.world);
    var row = FixtureRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if !can_see(game, row.pos.x, row.pos.y) { continue; }
        if row.fixture.kind == F_BRAZIER && termcade::unit(game.fx) < 0.18 {
            termcade::fx_emit(game.fx, center_px(row.pos.x), row.pos.y * TILE + 0.5,
                termcade::Burst { count: 1, color: 0xffb040, color2: 0xff5a20, speed: 0.12, scatter: 0.6, life: 38,
                    gravity: -0.012, size: 1.0, angle: -1.5708, arc: 1.2 });
        }
        if row.fixture.kind == F_FUNGUS && termcade::unit(game.fx) < 0.05 {
            termcade::fx_emit(game.fx, center_px(row.pos.x), row.pos.y * TILE + 0.5,
                termcade::Burst { count: 1, color: 0x70ffd0, color2: 0xc0fff0, speed: 0.06, scatter: 0.5, life: 60,
                    gravity: -0.004, size: 1.0, angle: -1.5708, arc: 3.0 });
        }
    }
    // Flames and poison on creatures.
    var burning = emden::select<BurnRow>(game.world);
    var burn = BurnRow { .. };
    while true {
        let found = emden::next(game.world, burning, burn);
        if found.status != emden::Status.Ok { break; }
        if !can_see(game, burn.pos.x, burn.pos.y) { continue; }
        if burn.status.burn > 0 && termcade::unit(game.fx) < 0.5 {
            termcade::fx_emit(game.fx, center_px(burn.pos.x), burn.pos.y * TILE + 1.0,
                termcade::Burst { count: 1, color: 0xffb040, color2: 0xff4a20, speed: 0.15, life: 22, gravity: -0.015,
                    angle: -1.5708, arc: 1.0 });
        }
        if burn.status.poison > 0 && termcade::unit(game.fx) < 0.15 {
            termcade::fx_emit(game.fx, center_px(burn.pos.x), burn.pos.y * TILE + 1.0,
                termcade::Burst { count: 1, color: 0x7be84a, speed: 0.08, life: 26, gravity: -0.01, angle: -1.5708, arc: 1.4 });
        }
    }
    let player = player_pos(game);
    let s = status_of(game, game.player);
    if s.burn > 0 && termcade::unit(game.fx) < 0.6 {
        termcade::fx_emit(game.fx, center_px(player.x), player.y * TILE + 1.0,
            termcade::Burst { count: 1, color: 0xffb040, color2: 0xff4a20, speed: 0.2, life: 22, gravity: -0.015,
                angle: -1.5708, arc: 1.0 });
    }
}

fn update_camera(game: Game&) {
    let p = player_pos(game);
    if game.cam_x == -1000 {
        game.cam_tx = p.x - VIEW_TILES_X / 2;
        game.cam_ty = p.y - VIEW_TILES_Y / 2;
        game.cam_x = 0;
    }
    let mx: i32 = 8;
    let my: i32 = 5;
    if p.x - game.cam_tx < mx { game.cam_tx = p.x - mx; }
    if p.x - game.cam_tx > VIEW_TILES_X - 1 - mx { game.cam_tx = p.x - (VIEW_TILES_X - 1 - mx); }
    if p.y - game.cam_ty < my { game.cam_ty = p.y - my; }
    if p.y - game.cam_ty > VIEW_TILES_Y - 1 - my { game.cam_ty = p.y - (VIEW_TILES_Y - 1 - my); }
    game.cam_tx = clamp(game.cam_tx, 0, MAP_W - VIEW_TILES_X);
    game.cam_ty = clamp(game.cam_ty, 0, MAP_H - VIEW_TILES_Y);
}

fn tick_cosmetics(game: Game&) {
    var relight = false;
    for i in game.floaters.len { if game.floaters[i].age < game.floaters[i].life { game.floaters[i].age++; } }
    for i in game.glows.len {
        if game.glows[i].ttl > 0 { game.glows[i].ttl--; relight = true; }
    }
    for i in game.bolts.len { if game.bolts[i].ttl > 0 { game.bolts[i].ttl--; } }
    if game.hurt > 0 { game.hurt--; }
    termcade::tween_tick(game.banner);
    termcade::tween_tick(game.ended);
    let target = if game.phase == PHASE_TITLE { 0 } else { health_of(game, game.player).hp };
    if game.shown_hp < target { game.shown_hp++; }
    if game.shown_hp > target { game.shown_hp--; }
    if game.phase != PHASE_TITLE {
        tick_visuals(game);
        ambient(game);
        if relight { refresh_lighting(game); }
        update_camera(game);
    }
}

fn change_floor(game: Game&) {
    let health = health_of(game, game.player);
    let status = status_of(game, game.player);
    let inv = inventory_of(game);
    enter_floor(game, game.pending_depth, health, status, inv);
    refresh_lighting(game);
    update_camera(game);
    termcade::tween_start(game.banner, 110);
    game.explored_msg = false;
    say(game, str("Floor ", game.depth, ": ", floor_names[game.depth - 1], "."), 0xffd98a);
    if game.depth == DEPTHS { say(game, "A vast cold light waits in the dark ahead...", 0xfff0c0); }
}

fn step(game: Game&, input: termcade::Input) {
    termcade::fx_update(game.fx);
    game.tick++;
    if game.phase == PHASE_TITLE { title_input(game, input); return; }
    tick_cosmetics(game);
    if game.phase == PHASE_DEAD || game.phase == PHASE_WON {
        if termcade::tween_t(game.ended) > 0.55 && (termcade::pressed(input, termcade::Button.Start) || termcade::pressed(input, termcade::Button.A)) {
            let seed: u64 = if game.mode == 0 { game.run_seed * 6364136223846793005 + 1442695040888963407 } else { game.seed };
            begin_run(game, seed, game.mode);
            refresh_lighting(game);
            game.cam_x = -1000;
            update_camera(game);
        }
        return;
    }
    if game.transition > 0 {
        game.transition--;
        if game.transition == 18 { change_floor(game); }
        return;
    }
    if game.boss_dead {
        game.win_timer--;
        if game.win_timer <= 0 {
            game.phase = PHASE_WON;
            termcade::tween_start(game.ended, 150);
        }
        return;
    }
    if game.ui == UI_PACK { pack_input(game, input); } else { play_input(game, input); }
}

fn score_of(game: const Game&) -> i64 {
    return game.depth * 150 + game.kills * 10 + game.gold + game.level * 20 + (if game.phase == PHASE_WON { 3000 } else { 0 });
}

fn result(game: const Game&) -> termcade::Result {
    let category = if game.phase == PHASE_TITLE { game.choice } else { game.mode };
    return termcade::Result { score: if game.phase == PHASE_TITLE { 0 } else { score_of(game) },
        complete: game.phase == PHASE_DEAD || game.phase == PHASE_WON, category: category };
}
