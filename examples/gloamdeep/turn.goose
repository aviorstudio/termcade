namespace gloamdeep;

import .ai;
import .build;
import .combat;
import .data;
import .dungeon;
import .fov;
import .items;
import .light;
import .state;
import .useitem;
import termcade;
import emden;
import std;

// Turn resolution: the player's action, then statuses, then every monster in order, then the
// queued world edits. Nothing here depends on wall-clock time.

fn apply_edit(world: emden::World<Stores>&, edit: Edit) -> emden::Outcome {
    return match edit {
        Despawn d => emden::Outcome { status: emden::despawn(world, d.entity), .. },
        Spawn s => emden::spawn(world, s.bundle),
        SpawnElite s => emden::spawn(world, s.bundle),
        SpawnItem s => emden::spawn(world, s.bundle),
    };
}

fn flush_edits(game: Game&) {
    let results = emden::flush(game.world, game.queue, apply_edit);
    game.pending_count = 0;
}

fn open_door(game: Game&, x: i32, y: i32) {
    game.tiles[at(x, y)] = DOOR_OPEN;
    game.opaque[at(x, y)] = 0;
    burst(game, x, y, 0x8a5a2b, 6, 0.4, 16);
}

fn pray(game: Game&, ax: i32, ay: i32) -> bool {
    if game.tiles[at(ax, ay)] != ALTAR {
        say(game, "The altar is cold and quiet now.", 0x8a93b8);
        return false;
    }
    game.tiles[at(ax, ay)] = ALTAR_SPENT;
    var h = health_of(game, game.player);
    h.max += 2;
    h.hp = h.max;
    set_health(game, game.player, h);
    var s = status_of(game, game.player);
    s.poison = 0;
    s.burn = 0;
    set_status(game, game.player, s);
    let p = player_pos(game);
    say(game, "The altar flares. Your wounds close and you stand taller (+2 max health).", 0xc9b6ff);
    glow(game, ax, ay, 9, 0xc9b6ff, 40);
    burst(game, ax, ay, 0xc9b6ff, 40, 1.2, 60, 0xffffff);
    floater_at(game, p.x, p.y - 1, "BLESSED", 0xc9b6ff);
    termcade::fx_flash(game.fx, 0xc9b6ff, 90, 20);
    return true;
}

// Cleave: the axe also hits every other adjacent monster.
fn player_attack(game: Game&, target: emden::Entity) {
    player_strike(game, target);
    if weapon_sub(game) != W_AXE { return; }
    let p = player_pos(game);
    for m in monsters(game) {
        if m == target || health_of(game, m).hp <= 0 { continue; }
        let q = pos_of(game, m);
        if cheb(q.x, q.y, p.x, p.y) == 1 && !dormant(game, m) { player_strike(game, m); }
    }
}

fn player_move(game: Game&, dx: i32, dy: i32) -> bool {
    let p = player_pos(game);
    let nx = p.x + dx;
    let ny = p.y + dy;
    var v = visual_of(game, game.player);
    if dx != 0 { v.face = dx; set_visual(game, game.player, v); }
    let target, hit = monster_at(game, nx, ny);
    if hit { player_attack(game, target); return true; }
    if weapon_sub(game) == W_SPEAR && tile_at(game, nx, ny) != WALL && !occupied(game, nx, ny) {
        let far, reach = monster_at(game, p.x + dx * 2, p.y + dy * 2);
        if reach && !dormant(game, far) && standable(game, nx, ny) { player_attack(game, far); return true; }
    }
    let t = tile_at(game, nx, ny);
    if t == WALL { return false; }
    if t == ALTAR || t == ALTAR_SPENT { return pray(game, nx, ny); }
    if t == DOOR_CLOSED { open_door(game, nx, ny); return true; }
    if !can_step(game, p.x, p.y, dx, dy) { return false; }
    set_pos(game, game.player, Pos { nx, ny });
    v = visual_of(game, game.player);
    v.ox = -dx * 30;
    v.oy = -dy * 30;
    set_visual(game, game.player, v);
    pickup_here(game);
    return true;
}

fn adjacent_altar(game: const Game&) -> Pos, bool {
    let p = player_pos(game);
    for step: i32 in 0..8 {
        let t = tile_at(game, p.x + dir_x(step), p.y + dir_y(step));
        if t == ALTAR { return Pos { p.x + dir_x(step), p.y + dir_y(step) }, true; }
    }
    return Pos { .. }, false;
}

fn begin_descent(game: Game&) {
    if game.depth >= DEPTHS { return; }
    game.transition = 36;
    game.pending_depth = game.depth + 1;
    let p = player_pos(game);
    burst(game, p.x, p.y, 0xffd98a, 14, 0.7, 30);
    say(game, "You step onto the stairs and descend.", 0xffd98a);
}

// Interact: stairs, altar, floor items, else rest.
fn player_interact(game: Game&) -> bool {
    let p = player_pos(game);
    if game.tiles[at(p.x, p.y)] == STAIRS_DOWN { begin_descent(game); return false; }
    let altar, near = adjacent_altar(game);
    if near && game.tiles[at(altar.x, altar.y)] == ALTAR { return pray(game, altar.x, altar.y); }
    if pickup_here(game) { return true; }
    // Resting is a turn that also mends a little faster.
    game.regen += 1;
    return true;
}

// ---- auto-explore ----

fn hostile_in_view(game: const Game&) -> bool {
    for m in monsters(game) {
        let q = pos_of(game, m);
        if dormant(game, m) { continue; }
        if can_see(game, q.x, q.y) && brain_of(game, m).mode != MODE_SLEEP { return true; }
    }
    return false;
}

fn frontier(game: const Game&, x: i32, y: i32) -> bool {
    for step: i32 in 0..8 {
        let nx = x + dir_x(step);
        let ny = y + dir_y(step);
        if inside(nx, ny) && game.seen[at(nx, ny)] == 0 && game.tiles[at(nx, ny)] != WALL { return true; }
    }
    return false;
}

fn auto_explore(game: Game&) -> bool {
    if hostile_in_view(game) { say(game, "Enemies are close. You cannot explore now.", 0xff9d6b); return false; }
    let p = player_pos(game);
    // A frontier we are standing on that stays unresolved is a dead end.
    if frontier(game, p.x, p.y) { game.skip[at(p.x, p.y)] = 1; }
    for i: i32 in 0..MAP_SIZE {
        let t = game.tiles[i];
        game.scratch[i] = if game.seen[i] != 0 && t != WALL && t != ALTAR && t != ALTAR_SPENT { 1 } else { 0 };
    }
    game.scratch[at(p.x, p.y)] = 1;
    distance_field(game.scratch[..], MAP_W, MAP_H, p.x, p.y, game.dist[..]);
    var best: i32 = 100000;
    var bx:   i32 = -1;
    var by:   i32 = -1;
    var items = emden::select<ItemRow>(game.world);
    var row = ItemRow { .. };
    while true {
        let found = emden::next(game.world, items, row);
        if found.status != emden::Status.Ok { break; }
        if row.pos.x == p.x && row.pos.y == p.y { game.skip[at(p.x, p.y)] = 1; }
        if game.skip[at(row.pos.x, row.pos.y)] != 0 { continue; }
        let d = game.dist[at(row.pos.x, row.pos.y)];
        if d > 0 && d < best && game.seen[at(row.pos.x, row.pos.y)] != 0 { best = d; bx = row.pos.x; by = row.pos.y; }
    }
    for y: i32 in 0..MAP_H {
        for x: i32 in 0..MAP_W {
            let d = game.dist[at(x, y)];
            if d > 0 && d < best && game.skip[at(x, y)] == 0 && frontier(game, x, y) { best = d; bx = x; by = y; }
        }
    }
    if bx < 0 {
        if game.dist[at(game.exit_x, game.exit_y)] > 0 && game.depth < DEPTHS {
            bx = game.exit_x;
            by = game.exit_y;
        } else {
            if !game.explored_msg {
                say(game, if game.tiles[at(p.x, p.y)] == STAIRS_DOWN { "Explored. Press Space to descend." } else { "Nothing left to explore here." }, 0x8a93b8);
                game.explored_msg = true;
            }
            return false;
        }
    }
    game.explored_msg = false;
    // Walk the distance field back from the target to the step next to the player.
    var cx = bx;
    var cy = by;
    while game.dist[at(cx, cy)] > 1 {
        var moved = false;
        for step: i32 in 0..8 {
            let nx = cx + dir_x(step);
            let ny = cy + dir_y(step);
            if inside(nx, ny) && game.dist[at(nx, ny)] == game.dist[at(cx, cy)] - 1 { cx = nx; cy = ny; moved = true; break; }
        }
        if !moved { return false; }
    }
    return player_move(game, cx - p.x, cy - p.y);
}

// ---- end of turn ----

fn tick_monster_statuses(game: Game&) {
    for e in monsters(game) {
        var s = status_of(game, e);
        if s.poison > 0 {
            s.poison--;
            set_status(game, e, s);
            damage_monster(game, e, 1, 0x9bff6a, false, true);
        }
        if health_of(game, e).hp <= 0 { continue; }
        s = status_of(game, e);
        if s.burn > 0 {
            s.burn--;
            set_status(game, e, s);
            let q = pos_of(game, e);
            burst(game, q.x, q.y, 0xff8a30, 5, 0.5, 20, 0xffe060);
            damage_monster(game, e, 2, 0xffa040, false, true);
        }
    }
}

fn tick_player_statuses(game: Game&) {
    var s = status_of(game, game.player);
    let p = player_pos(game);
    if s.poison > 0 {
        s.poison--;
        set_status(game, game.player, s);
        hurt_player(game, 1, "Died of poison", 0x9bff6a);
        s = status_of(game, game.player);
    }
    if s.burn > 0 && game.phase == PHASE_PLAY {
        s.burn--;
        set_status(game, game.player, s);
        burst(game, p.x, p.y, 0xff8a30, 6, 0.6, 22, 0xffe060);
        hurt_player(game, 2, "Burned to death", 0xffa040);
        s = status_of(game, game.player);
    }
    var changed = false;
    if s.might > 0 { s.might--; changed = true; }
    if s.skin > 0 { s.skin--; changed = true; }
    if s.dark > 0 { s.dark--; changed = true; }
    if s.glow > 0 { s.glow--; changed = true; }
    if s.haste > 0 { s.haste--; }
    set_status(game, game.player, s);
    if changed { recalc_player(game); }
}

fn regenerate(game: Game&) {
    let s = status_of(game, game.player);
    if s.poison > 0 { return; }
    let inv = inventory_of(game);
    var period: i32 = max(6, 15 - game.level);
    if inv.equip[SLOT_ARMOR].kind == I_ARMOR && inv.equip[SLOT_ARMOR].sub == A_PLATE { period = period * 2; }
    if has_charm(inv, C_REGEN) { period = max(4, period / 2); }
    game.regen++;
    if game.regen >= period {
        game.regen = 0;
        var h = health_of(game, game.player);
        if h.hp < h.max {
            h.hp++;
            set_health(game, game.player, h);
        }
    }
}

fn end_turn(game: Game&) {
    game.pending_count = 0;
    flush_edits(game);
    game.turn++;
    tick_player_statuses(game);
    if game.phase == PHASE_PLAY {
        tick_monster_statuses(game);
        let s = status_of(game, game.player);
        var skip = false;
        if s.haste > 0 {
            skip = !game.haste_free;
            game.haste_free = !game.haste_free;
        }
        if !skip { monsters_phase(game); }
        regenerate(game);
    }
    flush_edits(game);
    // Hostile light sources nearby warm the player's camera shake etc. are cosmetic; refresh sight.
    refresh_lighting(game);
}

// Resolve one player action. Returns true if a turn passed.
fn do_action(game: Game&, action: Action) -> bool {
    if game.phase != PHASE_PLAY { return false; }
    var spent = false;
    match action.kind {
        ACT_MOVE => { spent = player_move(game, action.dx, action.dy); },
        ACT_WAIT => { game.regen += 1; spent = true; },
        ACT_INTERACT => { spent = player_interact(game); },
        ACT_USE => { spent = use_pack_slot(game, action.slot); },
        ACT_DROP => { spent = drop_pack_slot(game, action.slot); },
        ACT_EXPLORE => { spent = auto_explore(game); },
        _ => {},
    }
    if spent { end_turn(game); }
    return spent;
}
