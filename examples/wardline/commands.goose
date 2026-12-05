namespace wardline;

import .model;
import .field;
import .waves;
import .sim;
import termcade;
import emden;
import std;

// The things a player can do. Each returns the note explaining a refusal, or N_NONE on success,
// and leaves the same note on the message line.

fn refuse(g: Game&, note: i32, tx: i32, ty: i32) -> i32 {
    g.run.note = note;
    g.run.note_t = 100;
    g.run.bad_x = tx;
    g.run.bad_y = ty;
    g.run.bad_t = 20;
    termcade::cue(CUE_DENIED);
    return note;
}

fn recompute(g: Game&) {
    compute_field(g.run.terrain, g.run.field);
    rebuild_tower_index(g);
}

fn build(g: Game&, kind: i32, tx: i32, ty: i32) -> i32 {
    let r .= g.run;
    if r.phase != Phase.Playing { return N_NOTHING; }
    if kind < 0 || kind >= TOWER_KINDS { return refuse(g, N_NOTHING, tx, ty); }
    let why = check_place(g, kind, tx, ty);
    if why != N_NONE { return refuse(g, why, tx, ty); }
    let o = emden::spawn(g.world, TowerRow { Body { x: center_x(tx), y: center_x(ty), vx: 0, vy: 0 }, Tower { kind: kind, level: 1, tx: tx, ty: ty, spent: build_cost(kind) } });
    if o.status != emden::Status.Ok { return refuse(g, N_NOTHING, tx, ty); }
    r.gold -= build_cost(kind);
    r.built++;
    r.field.blocked[idx(tx, ty)] = true;
    recompute(g);
    burst(g, center_x(tx), center_x(ty), 8, TOWER_COLORS[kind], 0xffffff, 0.09, 16);
    add_ring(g, center_x(tx), center_x(ty), U, 10, TOWER_COLORS[kind]);
    termcade::cue(CUE_BUILD, kind);
    r.note = N_BUILT;
    r.note_t = 40;
    return N_NONE;
}

fn upgrade(g: Game&, tx: i32, ty: i32) -> i32 {
    let r .= g.run;
    if r.phase != Phase.Playing { return N_NOTHING; }
    let o = tower_at(g, tx, ty);
    if o.status != emden::Status.Ok { return refuse(g, N_NOTHING, tx, ty); }
    var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    assert(emden::read(g.world, g.world.stores.tower, o.entity, t) == emden::Status.Ok);
    if t.kind == WALL || t.level >= MAX_LEVEL { return refuse(g, N_MAXED, tx, ty); }
    let cost = upgrade_cost(t.kind, t.level);
    if r.gold < cost { return refuse(g, N_GOLD, tx, ty); }
    r.gold -= cost;
    t.level++;
    t.spent += cost;
    t.flash = 14;
    assert(emden::replace(g.world, g.world.stores.tower, o.entity, t) == emden::Status.Ok);
    burst(g, center_x(tx), center_x(ty), 12, TOWER_COLORS[t.kind], 0xffffff, 0.11, 22);
    add_ring(g, center_x(tx), center_x(ty), U * 3 / 2, 14, 0xffffff);
    termcade::cue(CUE_UPGRADE, t.kind);
    r.note = N_UPGRADED;
    r.note_t = 40;
    return N_NONE;
}

fn sell(g: Game&, tx: i32, ty: i32) -> i32 {
    let r .= g.run;
    if r.phase != Phase.Playing { return N_NOTHING; }
    let o = tower_at(g, tx, ty);
    if o.status != emden::Status.Ok { return refuse(g, N_NOTHING, tx, ty); }
    var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    assert(emden::read(g.world, g.world.stores.tower, o.entity, t) == emden::Status.Ok);
    r.gold += sell_value(t);
    assert(emden::despawn(g.world, o.entity) == emden::Status.Ok);
    r.field.blocked[idx(tx, ty)] = false;
    recompute(g);
    burst(g, center_x(tx), center_x(ty), 10, 0xffd166, 0xffffff, 0.1, 20);
    termcade::cue(CUE_SELL);
    r.note = N_SOLD;
    r.note_t = 40;
    return N_NONE;
}

// The tower on a tile, if any.
fn tower_info(g: const Game&, tx: i32, ty: i32, t: Tower&) -> bool {
    let o = tower_at(g, tx, ty);
    if o.status != emden::Status.Ok { return false; }
    return emden::read(g.world, g.world.stores.tower, o.entity, t) == emden::Status.Ok;
}
