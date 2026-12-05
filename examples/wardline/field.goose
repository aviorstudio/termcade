namespace wardline;

import .model;
import termcade;
import emden;
import std;

// Neighbours: four straight, then four diagonal. A diagonal needs both straight tiles free.
let DX: i32[8] = [1, 0, -1, 0, 1, -1, -1, 1];
let DY: i32[8] = [0, 1, 0, -1, 1, 1, -1, -1];

fn is_gate_row(y: i32) -> bool { return y >= GATE_Y0 && y < GATE_Y0 + GATE_H; }

fn passable(terrain: const u8[480], field: const Field&, x: i32, y: i32) -> bool {
    return in_field(x, y) && terrain[idx(x, y)] != ROCK && !field.blocked[idx(x, y)];
}

// The fixed ground: gate and keep columns with their openings, and a few boulders that shape
// the open field.
fn build_terrain(terrain: u8[480]&) {
    for i: i32 in TILES { terrain[i] = OPEN; }
    for y: i32 in FH {
        let open = is_gate_row(y);
        terrain[idx(0, y)] = if open { ZONE } else { ROCK };
        terrain[idx(FW - 1, y)] = if open { ZONE } else { ROCK };
    }
    let rocks: i32[32] = [12, 7, 12, 8, 20, 4, 21, 4, 20, 5, 8, 12, 9, 12, 22, 11, 23, 11, 22, 12, 15, 2, 16, 14, 17, 14, 5, 3, 4, 3, 26, 8];
    for i in rocks.len / 2 { terrain[idx(rocks[i * 2], rocks[i * 2 + 1])] = ROCK; }
}

// Shortest distances from the keep over the passable tiles, in tenths of a tile (10 straight,
// 14 diagonal), then each tile's next step toward it and the route from the middle of the gate.
fn compute_field(terrain: const u8[480], field: Field&) {
    for i: i32 in TILES { field.dist[i] = INF; field.step[i] = 8; field.route[i] = false; }
    var queue:  i32[4096] = [0; 4096];
    var queued: bool[480] = [false; 480];
    var head:   i32       = 0;
    var tail:   i32       = 0;
    for y: i32 in FH {
        if is_gate_row(y) && passable(terrain, field, FW - 1, y) {
            field.dist[idx(FW - 1, y)] = 0;
            queue[tail & 4095] = idx(FW - 1, y);
            tail++;
            queued[idx(FW - 1, y)] = true;
        }
    }
    while head < tail {
        let at = queue[head & 4095];
        head++;
        queued[at] = false;
        let x = at % FW;
        let y = at / FW;
        for d: i32 in 8 {
            let nx = x + DX[d];
            let ny = y + DY[d];
            if !passable(terrain, field, nx, ny) { continue; }
            if d >= 4 && (!passable(terrain, field, x + DX[d], y) || !passable(terrain, field, x, y + DY[d])) { continue; }
            let cost: i32 = if d >= 4 { 14 } else { 10 };
            let n = idx(nx, ny);
            if field.dist[at] + cost < field.dist[n] {
                field.dist[n] = field.dist[at] + cost;
                if !queued[n] { queue[tail & 4095] = n; tail++; queued[n] = true; }
            }
        }
    }
    for at: i32 in TILES {
        if field.dist[at] >= INF || field.dist[at] == 0 { continue; }
        let x = at % FW;
        let y = at / FW;
        var best = INF;
        for d: i32 in 8 {
            let nx = x + DX[d];
            let ny = y + DY[d];
            if !passable(terrain, field, nx, ny) { continue; }
            if d >= 4 && (!passable(terrain, field, x + DX[d], y) || !passable(terrain, field, x, y + DY[d])) { continue; }
            let n = idx(nx, ny);
            let total = field.dist[n] + (if d >= 4 { 14 } else { 10 });
            if field.dist[n] < INF && total < best { best = total; field.step[at] = d as u8; }
        }
    }
    // The route a walker from the middle of the gate would take.
    var at = idx(0, GATE_Y0 + GATE_H / 2);
    field.length = if field.dist[at] >= INF { 0 } else { field.dist[at] };
    for _: i32 in 400 {
        field.route[at] = true;
        let d = field.step[at];
        if d >= 8 || field.dist[at] == 0 { break; }
        at = idx(at % FW + DX[d], at / FW + DY[d]);
    }
}

// Whether every gate tile can still reach the keep.
fn gate_open(field: const Field&) -> bool {
    for y: i32 in FH { if is_gate_row(y) && field.dist[idx(0, y)] >= INF { return false; } }
    return true;
}

fn tile_of(v: i32) -> i32 { return clamp(v / U, 0, 1000); }

// The foes standing on a tile (ground foes only): the tile where an enemy is blocks building.
fn ground_foe_in_tile(g: const Game&, tx: i32, ty: i32) -> bool {
    var cursor = emden::spatial_area(g.foes, tx * U, ty * U, tx * U + U - 1, ty * U + U - 1);
    while true {
        let hit = emden::spatial_next(g.world, g.foes, cursor);
        if hit.status != emden::Status.Ok { break; }
        var foe = Foe { kind: 0, hp: 0, max: 0 };
        if emden::read(g.world, g.world.stores.foe, hit.entity, foe) == emden::Status.Ok && !KINDS[foe.kind].flies { return true; }
    }
    return false;
}

// Every ground enemy must still have a way out of where it stands.
fn foes_have_a_way(g: const Game&, field: const Field&) -> bool {
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if KINDS[row.foe.kind].flies { continue; }
        if field.dist[idx(clamp(row.body.x / U, 0, FW - 1), clamp(row.body.y / U, 0, FH - 1))] >= INF { return false; }
    }
    return true;
}

// Why a tower of `kind` cannot go on the tile, or N_NONE when it can.
fn check_place(g: const Game&, kind: i32, tx: i32, ty: i32) -> i32 {
    let r .= g.run;
    if !in_field(tx, ty) { return N_NOTHING; }
    let terrain = r.terrain[idx(tx, ty)];
    if terrain == ROCK { return N_ROCK; }
    if terrain == ZONE { return N_ZONE; }
    if r.field.blocked[idx(tx, ty)] { return N_OCCUPIED; }
    if r.gold < build_cost(kind) { return N_GOLD; }
    if ground_foe_in_tile(g, tx, ty) { return N_ENEMY; }
    var trial = r.field;
    trial.blocked[idx(tx, ty)] = true;
    compute_field(r.terrain, trial);
    if !gate_open(trial) || !foes_have_a_way(g, trial) { return N_BLOCKED; }
    return N_NONE;
}

fn rebuild_tower_index(g: Game&) {
    emden::spatial_clear(g.towers);
    var cursor = emden::select<TowerRow>(g.world);
    var row = TowerRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        emden::spatial_insert(g.towers, o.entity, row.tower.tx, row.tower.ty);
    }
}

// The tower on a tile, if any.
fn tower_at(g: const Game&, tx: i32, ty: i32) -> emden::Outcome {
    return emden::spatial_at(g.world, g.towers, tx, ty);
}
