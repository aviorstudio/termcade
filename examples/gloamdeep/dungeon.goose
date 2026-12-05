namespace gloamdeep;

import .fov;
import termcade;
import std;

// Floor layouts: rooms joined by corridors, doors where corridors enter rooms, and a handful
// of special room kinds. Generation is pure integer math driven by `termcade::Rng`, so a
// seed and a depth always give the same floor.

const MAP_W = 64;
const MAP_H = 40;
const MAP_SIZE = 2560;
const MAX_ROOMS = 16;
const DEPTHS = 9;

// Tile kinds.
const WALL = 0;
const FLOOR = 1;
const DOOR_CLOSED = 2;
const DOOR_OPEN = 3;
const STAIRS_DOWN = 4;
const STAIRS_UP = 5;
const ALTAR = 6;
const ALTAR_SPENT = 7;

// Room kinds.
const R_HALL = 0;
const R_BRAZIER = 1;
const R_FUNGUS = 2;
const R_SHRINE = 3;
const R_VAULT = 4;
const R_CRYPT = 5;
const R_ARENA = 6;
const R_ENTRY = 7;

struct Room {
    x:    i32,
    y:    i32,
    w:    i32,
    h:    i32,
    kind: i32 = 0,
}

struct Layout {
    tiles:   u8[2560]   = [0; 2560],
    rooms:   Room[..16] = [],
    start_x: i32        = 0,
    start_y: i32        = 0,
    exit_x:  i32        = 0,
    exit_y:  i32        = 0,
}

fn at(x: i32, y: i32) -> i64 { return y * MAP_W + x; }
fn inside(x: i32, y: i32) -> bool { return x >= 0 && y >= 0 && x < MAP_W && y < MAP_H; }

fn room_cx(room: Room) -> i32 { return room.x + room.w / 2; }
fn room_cy(room: Room) -> i32 { return room.y + room.h / 2; }

fn carve_room(layout: Layout&, room: Room) {
    for y: i32 in room.y..room.y + room.h {
        for x: i32 in room.x..room.x + room.w { layout.tiles[at(x, y)] = FLOOR; }
    }
}

fn carve_h(layout: Layout&, x0: i32, x1: i32, y: i32) {
    for x: i32 in min(x0, x1)..max(x0, x1) + 1 {
        if layout.tiles[at(x, y)] == WALL { layout.tiles[at(x, y)] = FLOOR; }
    }
}

fn carve_v(layout: Layout&, y0: i32, y1: i32, x: i32) {
    for y: i32 in min(y0, y1)..max(y0, y1) + 1 {
        if layout.tiles[at(x, y)] == WALL { layout.tiles[at(x, y)] = FLOOR; }
    }
}

fn join_rooms(layout: Layout&, rng: termcade::Rng&, a: Room, b: Room) {
    let ax = room_cx(a);
    let ay = room_cy(a);
    let bx = room_cx(b);
    let by = room_cy(b);
    if termcade::below(rng, 2) == 0 {
        carve_h(layout, ax, bx, ay);
        carve_v(layout, ay, by, bx);
    } else {
        carve_v(layout, ay, by, ax);
        carve_h(layout, ax, bx, by);
    }
}

fn room_at(layout: const Layout&, x: i32, y: i32) -> i32 {
    for i: i32 in 0..layout.rooms.len as i32 {
        let r = layout.rooms[i];
        if x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h { return i; }
    }
    return -1;
}

// Walkable-grid flood fill from (x, y). Returns the number of reached cells.
fn flood(layout: const Layout&, x: i32, y: i32, dist: i32[:]) -> i32 {
    var open: u8[2560] = [0; 2560];
    for i: i32 in 0..MAP_SIZE { open[i] = if layout.tiles[i] != WALL { 1 } else { 0 }; }
    distance_field(open[..], MAP_W, MAP_H, x, y, dist);
    var reached: i32 = 0;
    for i: i32 in 0..MAP_SIZE { if dist[i] >= 0 { reached++; } }
    return reached;
}

fn overlaps(layout: const Layout&, x: i32, y: i32, w: i32, h: i32) -> bool {
    for i: i32 in 0..layout.rooms.len as i32 {
        let r = layout.rooms[i];
        if x < r.x + r.w + 3 && x + w + 3 > r.x && y < r.y + r.h + 3 && y + h + 3 > r.y { return true; }
    }
    return false;
}

fn place_doors(layout: Layout&, rng: termcade::Rng&) {
    for y: i32 in 1..MAP_H - 1 {
        for x: i32 in 1..MAP_W - 1 {
            let xi = x;
            let yi = y;
            if layout.tiles[at(xi, yi)] != FLOOR || room_at(layout, xi, yi) >= 0 { continue; }
            let horizontal = layout.tiles[at(xi - 1, yi)] == WALL && layout.tiles[at(xi + 1, yi)] == WALL;
            let vertical = layout.tiles[at(xi, yi - 1)] == WALL && layout.tiles[at(xi, yi + 1)] == WALL;
            var enters: i32 = -1;
            if horizontal && room_at(layout, xi, yi - 1) >= 0 { enters = room_at(layout, xi, yi - 1); }
            if horizontal && room_at(layout, xi, yi + 1) >= 0 { enters = room_at(layout, xi, yi + 1); }
            if vertical && room_at(layout, xi - 1, yi) >= 0 { enters = room_at(layout, xi - 1, yi); }
            if vertical && room_at(layout, xi + 1, yi) >= 0 { enters = room_at(layout, xi + 1, yi); }
            if enters < 0 { continue; }
            let always = layout.rooms[enters].kind == R_VAULT;
            if always || termcade::below(rng, 100) < 55 { layout.tiles[at(xi, yi)] = DOOR_CLOSED; }
        }
    }
}

fn sort_rooms(layout: Layout&) {
    for i: i32 in 1..layout.rooms.len as i32 {
        var j = i;
        while j > 0 && room_cx(layout.rooms[j - 1]) > room_cx(layout.rooms[j]) {
            let held = layout.rooms[j];
            layout.rooms[j] = layout.rooms[j - 1];
            layout.rooms[j - 1] = held;
            j--;
        }
    }
}

// Pick which rooms become what. Room 0 is the entry, the farthest room holds the stairs.
fn assign_kinds(layout: Layout&, rng: termcade::Rng&, depth: i32, exit_room: i32) {
    layout.rooms[0].kind = R_ENTRY;
    var shrine = false;
    var vault = false;
    for i: i32 in 1..layout.rooms.len as i32 {
        let index = i;
        if index == exit_room { continue; }
        let r = layout.rooms[i];
        let roll = termcade::below(rng, 100);
        var kind: i32 = R_HALL;
        if !vault && depth >= 2 && r.w * r.h <= 36 && roll < 45 { kind = R_VAULT; vault = true; }
        else if !shrine && depth >= 2 && roll < 40 { kind = R_SHRINE; shrine = true; }
        else if roll < 30 { kind = R_BRAZIER; }
        else if depth >= 2 && roll < 55 { kind = R_FUNGUS; }
        else if depth >= 3 && roll < 70 { kind = R_CRYPT; }
        layout.rooms[i].kind = kind;
    }
}

fn layout_new(depth: i32, rng: termcade::Rng&) -> Layout {
    var layout = Layout { .. };
    if depth >= DEPTHS {
        layout.rooms.push(Room { 3, 16, 8, 8, R_ENTRY });
        layout.rooms.push(Room { 22, 8, 32, 24, R_ARENA });
        for r: i32 in 0..layout.rooms.len as i32 { carve_room(layout, layout.rooms[r]); }
        carve_h(layout, 8, 30, 20);
        // Four pillars frame the Warden's floor.
        for p: i32 in 0..4 {
            let px = 30 + (p % 2) * 14;
            let py = 13 + (p / 2) * 11;
            for dy: i32 in 0..2 { for dx: i32 in 0..2 { layout.tiles[at(px + dx, py + dy)] = WALL; } }
        }
        layout.start_x = 5;
        layout.start_y = 20;
        layout.tiles[at(layout.start_x, layout.start_y)] = STAIRS_UP;
        layout.exit_x = 38;
        layout.exit_y = 20;
        return layout;
    }
    let target = 8 + termcade::below(rng, 3) + min(3, depth / 3);
    var tries: i32 = 0;
    while layout.rooms.len < target && tries < 400 {
        tries++;
        let w = 5 + termcade::below(rng, 7);
        let h = 4 + termcade::below(rng, 5);
        let x = 2 + termcade::below(rng, MAP_W - w - 4);
        let y = 2 + termcade::below(rng, MAP_H - h - 4);
        if overlaps(layout, x, y, w, h) { continue; }
        layout.rooms.push(Room { x, y, w, h, R_HALL });
    }
    sort_rooms(layout);
    for i: i32 in 0..layout.rooms.len as i32 { carve_room(layout, layout.rooms[i]); }
    for i: i32 in 1..layout.rooms.len as i32 {
        join_rooms(layout, rng, layout.rooms[i - 1], layout.rooms[i]);
        if i >= 2 && termcade::below(rng, 100) < 30 { join_rooms(layout, rng, layout.rooms[i - 2], layout.rooms[i]); }
    }
    let first = layout.rooms[0];
    layout.start_x = room_cx(first);
    layout.start_y = room_cy(first);
    var dist: i32[2560] = [-1; 2560];
    flood(layout, layout.start_x, layout.start_y, dist[..]);
    var exit_room: i32 = layout.rooms.len as i32 - 1;
    var best:      i32 = -1;
    for i: i32 in 1..layout.rooms.len as i32 {
        let d = dist[at(room_cx(layout.rooms[i]), room_cy(layout.rooms[i]))];
        if d > best { best = d; exit_room = i; }
    }
    assign_kinds(layout, rng, depth, exit_room);
    place_doors(layout, rng);
    let far = layout.rooms[exit_room];
    layout.exit_x = far.x + 1 + termcade::below(rng, max(1, far.w - 2));
    layout.exit_y = far.y + 1 + termcade::below(rng, max(1, far.h - 2));
    layout.tiles[at(layout.exit_x, layout.exit_y)] = STAIRS_DOWN;
    layout.tiles[at(layout.start_x, layout.start_y)] = STAIRS_UP;
    for i: i32 in 0..layout.rooms.len as i32 {
        if layout.rooms[i].kind == R_SHRINE {
            let r = layout.rooms[i];
            layout.tiles[at(room_cx(r), room_cy(r))] = ALTAR;
        }
    }
    return layout;
}
