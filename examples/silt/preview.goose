namespace silt;

import .sim;
import .levels;
import .game;
import .view;
import termcade;
import loon;
import std;

// The Library card: a small live world. It keeps its own grid (rebuilt when the card's resolution
// changes and every twenty seconds so it never silts up), stepped to follow the wall clock.
var attract = sim_new();
var attract_stamp: i64 = -1;
var attract_epoch: i64 = -1;

fn attract_build(w: i32, h: i32, ms: i64) {
    sim_resize(attract, w, h);
    let m = map_for(w, h);
    set_scale(attract, m.k);
    build_scene(attract, m);
    // Start part way through so the card is never empty.
    for _ in 360 { sim_step(attract); }
    attract_epoch = ms / 24000;
}

fn preview(c: termcade::Canvas&, ms: i64) {
    let hud = termcade::layer(c, 1);
    let w = c.surface.width;
    let h = c.surface.height;
    if w < 8 || h < 8 { return; }
    if attract.w != clamp(w, 8, MAX_W) || attract.h != clamp(h, 8, MAX_H) || attract_epoch != ms / 24000 { attract_build(w, h, ms); attract_stamp = ms; }
    let due = clamp((ms - attract_stamp) * 60 / 1000, 0, 4);
    if due > 0 { attract_stamp = ms; for _ in due { sim_step(attract); } }
    shade_world(attract, c.surface, (ms / 16) as i32);
    let logo = "SILT";
    let top = c.height / 2 - 8;
    termcade::text_px_shadow(c, 3, 3, logo, loon::pixel(0xe0c068), loon::pixel(0x05060c), 2);
    if hud.index != c.index {
        let y = hud.height - HUD_ROWS * 2;
        termcade::fill_rect(hud, 0, y, hud.width, HUD_ROWS * 2, loon::pixel(0x0b0e1c));
        termcade::label_centered(hud, hud.width / 2, y + 2, "12 puzzles  ·  sandbox", lc(0xdde3f5, true));
        termcade::label_centered(hud, hud.width / 2, y + 4, "sand water oil fire acid lava ice", lc(0x8a93b8));
    }
}
