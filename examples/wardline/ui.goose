namespace wardline;

import .model;
import .field;
import .waves;
import .sim;
import .commands;
import termcade;
import emden;
import std;

// Where everything sits on the canvas, from its size alone. `draw` and the mouse handling
// both call `layout`, so what is drawn is what a click lands on.
struct Layout {
    w:  i32,
    h:  i32,
    t:  i32,
    fw: i32,
    fh: i32,
    px: i32,
    pw: i32,
    // First cell row below the field.
    below: i32,
}

const PANEL_MIN: i32 = 19;

fn layout(w: i32, h: i32) -> Layout {
    let t = clamp(min((w - PANEL_MIN - 1) / FW, (h - 8) / FH), 2, 5);
    let fw = FW * t;
    let fh = FH * t;
    return Layout { w: w, h: h, t: t, fw: fw, fh: fh, px: fw + 1, pw: max(PANEL_MIN, min(w - fw - 1, 72)), below: (fh + 1) / 2 };
}

// Panel cell rows.
const ROW_WAVE:  i32 = 0;
const ROW_GOLD:  i32 = 1;
const ROW_LIVES: i32 = 2;
const ROW_CALL:  i32 = 4;
const ROW_PICK:  i32 = 6;
const ROW_INFO:  i32 = 14;
const ROW_UP:    i32 = 19;
const ROW_SELL:  i32 = 20;

// The tile under canvas pixel (px, py), or -1 outside the field.
fn tile_under(l: Layout, px: i32, py: i32) -> i32, i32 {
    if px < 0 || py < 0 || px >= l.fw || py >= l.fh { return -1, -1; }
    return px / l.t, py / l.t;
}

fn panel_row(l: Layout, px: i32, py: i32) -> i32 {
    if px < l.px || px >= l.px + l.pw || py < 0 || py >= l.h { return -1; }
    return py / 2;
}

fn clamp_cursor(g: Game&) {
    g.run.cx = clamp(g.run.cx, 0, FW - 1);
    g.run.cy = clamp(g.run.cy, 0, FH - 1);
}

// One cursor step per tap, then a fast repeat while held. Terminals without key releases repeat per event.
fn axis(input: const termcade::Input&, held: i32&, negative: termcade::Button, positive: termcade::Button) -> i32 {
    var moved: i32 = 0;
    if input.inferred {
        moved = min(2, termcade::steps(input, positive)) - min(2, termcade::steps(input, negative));
        return moved;
    }
    var dir: i32 = 0;
    if termcade::down(input, positive) { dir = 1; } else if termcade::down(input, negative) { dir = -1; }
    if dir == 0 { held = 0; return 0; }
    let pressed = termcade::pressed(input, if dir > 0 { positive } else { negative });
    if pressed { held = 0; return dir; }
    held++;
    if held >= 13 && (held - 13) % 3 == 0 { return dir; }
    return 0;
}

fn pick_tower(g: Game&, kind: i32) {
    g.run.pick = ((kind % (TOWER_KINDS + 1)) + TOWER_KINDS + 1) % (TOWER_KINDS + 1);
}

// Do the main action on the cursor tile: build the picked tower, or upgrade the one that is there.
fn act_here(g: Game&) {
    let r .= g.run;
    var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    if tower_info(g, r.cx, r.cy, t) { upgrade(g, r.cx, r.cy); return; }
    if r.pick == 0 { refuse(g, N_NOTHING, r.cx, r.cy); return; }
    build(g, r.pick - 1, r.cx, r.cy);
}

fn handle_pointer(g: Game&, input: termcade::Input) {
    let r .= g.run;
    if !input.pointer_seen { return; }
    let l = layout(max(input.view_w, 80), max(input.view_h, 44));
    let moved = input.pointer_x != r.last_px || input.pointer_y != r.last_py;
    r.last_px = input.pointer_x;
    r.last_py = input.pointer_y;
    let tx, ty = tile_under(l, input.pointer_x, input.pointer_y);
    let in_field = input.pointer_inside && tx >= 0;
    if moved && in_field { r.cx = tx; r.cy = ty; r.mouse = true; }
    if input.wheel != 0 { pick_tower(g, r.pick - input.wheel); }
    if termcade::pointer_pressed(input, termcade::PointerButton.Right) { r.pick = 0; }
    if !termcade::pointer_pressed(input, termcade::PointerButton.Left) || !input.pointer_inside { return; }
    r.mouse = true;
    if in_field {
        r.cx = tx;
        r.cy = ty;
        var t = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
        if !tower_info(g, tx, ty, t) && r.pick > 0 { build(g, r.pick - 1, tx, ty); }
        return;
    }
    let row = panel_row(l, input.pointer_x, input.pointer_y);
    if row >= ROW_PICK && row < ROW_PICK + TOWER_KINDS + 1 { r.pick = row - ROW_PICK; }
    else if row == ROW_CALL { call_wave(g); }
    else if row == ROW_UP { upgrade(g, r.cx, r.cy); }
    else if row == ROW_SELL { sell(g, r.cx, r.cy); }
}

fn handle_input(g: Game&, input: termcade::Input) {
    let r .= g.run;
    for k: i32 in 7 { if termcade::typed(input, '0' + k) { r.pick = k; } }
    if input.typed_count > 0 {
        for i in input.typed_count { if input.typed[i] == 9 { pick_tower(g, r.pick + 1); } }
    }
    if termcade::typed(input, 'n') { call_wave(g); }
    if termcade::typed(input, 'u') { upgrade(g, r.cx, r.cy); }
    if termcade::typed(input, 'x') { sell(g, r.cx, r.cy); }
    let mx = axis(input, r.held_l, termcade::Button.Left, termcade::Button.Right);
    let my = axis(input, r.held_u, termcade::Button.Up, termcade::Button.Down);
    if mx != 0 || my != 0 { r.cx += mx; r.cy += my; r.mouse = false; clamp_cursor(g); }
    if termcade::pressed(input, termcade::Button.A) || termcade::pressed(input, termcade::Button.Start) { act_here(g); }
    handle_pointer(g, input);
}
