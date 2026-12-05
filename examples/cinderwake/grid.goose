namespace cinderwake;

import std;

// A uniform spatial hash over integer coordinates. Insert every body once per tick, then walk
// the cells around a point: `grid_first` gives the head of a cell's chain and `link` the next id.
// Generic and product-agnostic, so it can move into the Termcade toolkit unchanged.
struct Grid {
    cell: i32,
    cols: i32,
    rows: i32,
    head: i32[..],
    link: i32[..],
}

fn grid_new(width: i32, height: i32, cell: i32, capacity: i32) -> Grid {
    let cols = (width + cell - 1) / cell;
    let rows = (height + cell - 1) / cell;
    var grid = Grid { cell: cell, cols: cols, rows: rows, head: [..cols * rows], link: [..capacity] };
    for _ in cols * rows { grid.head.push(-1); }
    for _ in capacity { grid.link.push(-1); }
    return grid;
}

fn grid_clear(grid: Grid&) { for i in grid.head.len { grid.head[i] = -1; } }

fn grid_column(grid: const Grid&, x: i32) -> i32 { return clamp(x / grid.cell, 0, grid.cols - 1); }
fn grid_row(grid: const Grid&, y: i32) -> i32 { return clamp(y / grid.cell, 0, grid.rows - 1); }

fn grid_add(grid: Grid&, id: i32, x: i32, y: i32) {
    let at = grid_row(grid, y) * grid.cols + grid_column(grid, x);
    grid.link[id] = grid.head[at];
    grid.head[at] = id;
}

// First id in the cell at column `cx`, row `cy`, or -1.
fn grid_first(grid: const Grid&, cx: i32, cy: i32) -> i32 {
    if cx < 0 || cy < 0 || cx >= grid.cols || cy >= grid.rows { return -1; }
    return grid.head[cy * grid.cols + cx];
}

// Integer sine and cosine over 256 steps per turn, scaled by 1024. Exact on every platform.
let SIN: i32[256] = [
    0, 25, 50, 75, 100, 125, 150, 175, 200, 224, 249, 273, 297, 321, 345, 369,
    392, 415, 438, 460, 483, 505, 526, 548, 569, 590, 610, 630, 650, 669, 688, 706,
    724, 742, 759, 775, 792, 807, 822, 837, 851, 865, 878, 891, 903, 915, 926, 936,
    946, 955, 964, 972, 980, 987, 993, 999, 1004, 1009, 1013, 1016, 1019, 1021, 1023, 1024,
    1024, 1024, 1023, 1021, 1019, 1016, 1013, 1009, 1004, 999, 993, 987, 980, 972, 964, 955,
    946, 936, 926, 915, 903, 891, 878, 865, 851, 837, 822, 807, 792, 775, 759, 742,
    724, 706, 688, 669, 650, 630, 610, 590, 569, 548, 526, 505, 483, 460, 438, 415,
    392, 369, 345, 321, 297, 273, 249, 224, 200, 175, 150, 125, 100, 75, 50, 25,
    0, -25, -50, -75, -100, -125, -150, -175, -200, -224, -249, -273, -297, -321, -345, -369,
    -392, -415, -438, -460, -483, -505, -526, -548, -569, -590, -610, -630, -650, -669, -688, -706,
    -724, -742, -759, -775, -792, -807, -822, -837, -851, -865, -878, -891, -903, -915, -926, -936,
    -946, -955, -964, -972, -980, -987, -993, -999, -1004, -1009, -1013, -1016, -1019, -1021, -1023, -1024,
    -1024, -1024, -1023, -1021, -1019, -1016, -1013, -1009, -1004, -999, -993, -987, -980, -972, -964, -955,
    -946, -936, -926, -915, -903, -891, -878, -865, -851, -837, -822, -807, -792, -775, -759, -742,
    -724, -706, -688, -669, -650, -630, -610, -590, -569, -548, -526, -505, -483, -460, -438, -415,
    -392, -369, -345, -321, -297, -273, -249, -224, -200, -175, -150, -125, -100, -75, -50, -25,
];

fn sin_a(angle: i32) -> i32 { return SIN[angle & 255]; }
fn cos_a(angle: i32) -> i32 { return SIN[(angle + 64) & 255]; }
