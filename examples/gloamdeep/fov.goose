namespace gloamdeep;

import std;

// Generic grid helpers: recursive shadowcasting for field of view and breadth-first distance
// fields. They know nothing about the game: callers pass flat row-major byte grids.

// The eight octants as (xx, xy, yx, yy) transforms.
let octants: i32[4][8] = [
    [1, 0, 0, 1], [0, 1, 1, 0], [0, -1, 1, 0], [-1, 0, 0, 1],
    [-1, 0, 0, -1], [0, -1, -1, 0], [0, 1, -1, 0], [1, 0, 0, -1],
];

recursive fn fov_cast(opaque: const u8[:], seen: u8[:], width: i32, height: i32, ox: i32, oy: i32, radius: i32,
    row: i32, first: f64, last: f64, xx: i32, xy: i32, yx: i32, yy: i32) {
    if first < last { return; }
    var from = first;
    let reach = radius * radius;
    var j = row;
    while j <= radius {
        var dx = -j - 1;
        let dy = -j;
        var blocked = false;
        var next_from = 0.0;
        while dx <= 0 {
            dx++;
            let mx = ox + dx * xx + dy * xy;
            let my = oy + dx * yx + dy * yy;
            let left = (dx - 0.5) / (dy + 0.5);
            let right = (dx + 0.5) / (dy - 0.5);
            if from < right { continue; }
            if last > left { break; }
            if mx < 0 || my < 0 || mx >= width || my >= height { continue; }
            let at = (my * width + mx) as i64;
            if dx * dx + dy * dy <= reach { seen[at] = 1; }
            let wall = opaque[at] != 0;
            if blocked {
                if wall { next_from = right; continue; }
                blocked = false;
                from = next_from;
            } else if wall && j < radius {
                blocked = true;
                fov_cast(opaque, seen, width, height, ox, oy, radius, j + 1, from, left, xx, xy, yx, yy);
                next_from = right;
            }
        }
        if blocked { break; }
        j++;
    }
}

// Mark every cell within `radius` of (ox, oy) that has a clear line of sight. Walls that block
// the view are marked too (you see the wall you face). Marks are written as 1 into `seen`.
fn fov_compute(opaque: const u8[:], seen: u8[:], width: i32, height: i32, ox: i32, oy: i32, radius: i32) {
    if ox < 0 || oy < 0 || ox >= width || oy >= height { return; }
    seen[(oy * width + ox) as i64] = 1;
    for o in 8 {
        let t = octants[o];
        fov_cast(opaque, seen, width, height, ox, oy, radius, 1, 1.0, 0.0, t[0], t[1], t[2], t[3]);
    }
}

// True when no opaque cell lies strictly between the two cells on a Bresenham line.
fn line_clear(opaque: const u8[:], width: i32, x0: i32, y0: i32, x1: i32, y1: i32) -> bool {
    var x = x0;
    var y = y0;
    let dx = abs(x1 - x0);
    let dy = -abs(y1 - y0);
    let sx: i32 = if x0 < x1 { 1 } else { -1 };
    let sy: i32 = if y0 < y1 { 1 } else { -1 };
    var err = dx + dy;
    while x != x1 || y != y1 {
        let e2 = 2 * err;
        if e2 >= dy { err += dy; x += sx; }
        if e2 <= dx { err += dx; y += sy; }
        if x == x1 && y == y1 { break; }
        if opaque[(y * width + x) as i64] != 0 { return false; }
    }
    return true;
}

// Breadth-first step counts from (sx, sy) over cells where `passable` is nonzero, 8-connected
// without cutting corners through blocked cells. Unreached cells hold -1.
fn distance_field(passable: const u8[:], width: i32, height: i32, sx: i32, sy: i32, dist: i32[:], limit: i32 = 9999) {
    for i in dist.len { dist[i] = -1; }
    var queue: i32[>..] = [];
    dist[(sy * width + sx) as i64] = 0;
    queue.push(sy * width + sx);
    var head = 0;
    while head < queue.len {
        let at = queue[head];
        head++;
        let x = at % width;
        let y = at / width;
        let here = dist[at as i64];
        if here >= limit { continue; }
        for dy in -1..2 {
            for dx in -1..2 {
                if dx == 0 && dy == 0 { continue; }
                let nx = x + dx as i32;
                let ny = y + dy as i32;
                if nx < 0 || ny < 0 || nx >= width || ny >= height { continue; }
                let to = (ny * width + nx) as i64;
                if passable[to] == 0 || dist[to] >= 0 { continue; }
                if dx != 0 && dy != 0 {
                    if passable[(y * width + nx) as i64] == 0 || passable[(ny * width + x) as i64] == 0 { continue; }
                }
                dist[to] = here + 1;
                queue.push(ny * width + nx);
            }
        }
    }
}
