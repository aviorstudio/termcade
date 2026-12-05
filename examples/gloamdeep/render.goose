namespace gloamdeep;

import .build;
import .combat;
import .data;
import .dungeon;
import .items;
import .state;
import termcade;
import emden;
import loon;
import math;
import std;

// Drawing the world. A tile is 2x2 logical pixels. Every logical pixel is lit by bilinearly
// blending the light of the nearest tile centres, so light falls off smoothly even at 1x.
// At 1x creatures and items are letters on the text layer over a coloured chip; from 2x they
// become small pixel sprites, and walls and floors gain texture.

const VIEW_TILES_X = 28;
const VIEW_TILES_Y = 18;
const VIEW_W = 56;
const VIEW_H = 36;
const HUD_X = 56;

fn px(r: i32, g: i32, b: i32) -> loon::Pixel {
    return loon::Pixel { clamp(r, 0, 255) as! u8, clamp(g, 0, 255) as! u8, clamp(b, 0, 255) as! u8, 255 };
}

fn pxa(r: i32, g: i32, b: i32, a: i32) -> loon::Pixel {
    return loon::Pixel { clamp(r, 0, 255) as! u8, clamp(g, 0, 255) as! u8, clamp(b, 0, 255) as! u8, clamp(a, 0, 255) as! u8 };
}

fn tr(hex: u32, alpha: i32) -> loon::Pixel { return termcade::rgba(hex, clamp(alpha, 0, 255) as! u8); }

fn red_of(hex: u32) -> i32 { return ((hex >> 16) & 255) as i32; }
fn green_of(hex: u32) -> i32 { return ((hex >> 8) & 255) as i32; }
fn blue_of(hex: u32) -> i32 { return (hex & 255) as i32; }

// Firelight wobbles with a few overlaid waves; the lantern wobbles gently.
fn fire_flicker(ms: i64) -> i32 {
    let t = ms as f64;
    return 256 + (sin(t / 130.0) * 12.0 + sin(t / 53.0) * 9.0 + sin(t / 331.0) * 14.0) as! i32;
}

fn lantern_flicker(ms: i64) -> i32 {
    let t = ms as f64;
    return 256 + (sin(t / 210.0) * 7.0 + sin(t / 87.0) * 4.0) as! i32;
}

// ---- tile colors ----

fn tile_albedo(game: const Game&, x: i32, y: i32, u: i32, v: i32) -> loon::Pixel {
    let t = tile_at(game, x, y);
    let n:    i32 = (hash((x * 2 + u) * 131 + (y * 2 + v) * 977) % 100) as i32;
    let kind: i32 = if inside(x, y) { game.area[at(x, y)] as i32 - 1 } else { -1 };
    if t == WALL {
        let south = tile_at(game, x, y + 1) != WALL;
        let base: i32 = 74 + n / 10;
        if v == 0 && south { return px(base + 46, base + 42, base + 72); }
        if v == 1 && south { return px(base + 10, base + 6, base + 40); }
        return px(base - 30, base - 32, base - 12);
    }
    if t == DOOR_CLOSED { return if v == 1 { px(104, 66, 34) } else { px(138, 92, 46) }; }
    var r: i32 = 86 + n / 8;
    var g: i32 = 76 + n / 8;
    var b: i32 = 62 + n / 8;
    if kind == R_FUNGUS { r -= 24; g += 4; b -= 2; }
    if kind == R_CRYPT { r -= 8; g -= 6; b += 14; }
    if kind == R_VAULT { r += 18; g += 8; b -= 18; }
    if kind == R_BRAZIER { r += 10; g -= 2; b -= 8; }
    if kind == R_SHRINE { r -= 4; g -= 8; b += 22; }
    if kind == R_ARENA { r += 6; g -= 10; b -= 6; }
    if kind < 0 { r -= 14; g -= 14; b -= 12; }
    if t == DOOR_OPEN { return px(r - 30, g - 34, b - 36); }
    if t == STAIRS_DOWN {
        let step = (y * 2 + v) % 2;
        return if step == 0 { px(236, 206, 120) } else { px(150, 126, 70) };
    }
    if t == STAIRS_UP { return if v == 0 { px(130, 160, 210) } else { px(86, 108, 150) }; }
    if t == ALTAR { return if v == 0 { px(224, 214, 255) } else { px(150, 138, 196) }; }
    if t == ALTAR_SPENT { return if v == 0 { px(130, 128, 140) } else { px(88, 86, 98) }; }
    if (x + y) % 2 == 0 && n < 50 { return px(r + 4, g + 4, b + 4); }
    return px(r, g, b);
}

fn emissive(t: u8) -> i32 {
    return match t { STAIRS_DOWN => 70, ALTAR => 55, STAIRS_UP => 24, _ => 0 };
}

struct Flick { fire: i32, own: i32 }

fn flick(game: const Game&, ms: i64) -> Flick {
    let inv = inventory_of(game);
    let lamp = inv.equip[SLOT_LANTERN];
    let steady = lamp.kind == I_LANTERN && lantern_defs[lamp.sub].steady;
    return Flick { fire_flicker(ms), if steady { 256 } else { lantern_flicker(ms) } };
}

// Light per channel for tile (x, y) with this frame's flicker.
fn light_at(game: const Game&, fl: Flick, x: i32, y: i32, channel: i32) -> i32 {
    if !inside(x, y) { return 0; }
    let i = at(x, y) * 3 + channel;
    return game.light_base[i] + game.light_fire[i] * fl.fire / 256 + game.light_own[i] * fl.own / 256;
}

fn lit_pixel(base: loon::Pixel, lr: i32, lg: i32, lb: i32, glow_boost: i32 = 0) -> loon::Pixel {
    return px(base.red * lr * 7 / 1020 + glow_boost, base.green * lg * 7 / 1020 + glow_boost, base.blue * lb * 7 / 1020 + glow_boost);
}

// Tiles you have seen but cannot see now: the same shapes in a cool slate, about half as bright
// as a lit tile, so a map is easy to read and still plainly different from firelight.
fn remembered(base: loon::Pixel) -> loon::Pixel {
    return px(base.red * 120 / 255 + 20, base.green * 135 / 255 + 28, base.blue * 190 / 255 + 54);
}

fn sample(game: const Game&, fl: Flick, x: i32, y: i32, u: i32, v: i32, channel: i32) -> i32 {
    // Bilinear blend of light from the tile centres around logical pixel (u, v) of tile (x, y).
    let sx: i32 = if u == 0 { -1 } else { 1 };
    let sy: i32 = if v == 0 { -1 } else { 1 };
    let a = light_at(game, fl, x, y, channel);
    let b = light_at(game, fl, x + sx, y, channel);
    let c = light_at(game, fl, x, y + sy, channel);
    let d = light_at(game, fl, x + sx, y + sy, channel);
    return (a * 9 + b * 3 + c * 3 + d) / 16;
}

fn texture(c: termcade::Canvas&, game: const Game&, x: i32, y: i32, wx: i32, wy: i32, t: u8) {
    if c.scale < 2 { return; }
    let n = hash(x * 7919 + y * 104729);
    if t == WALL {
        if tile_at(game, x, y + 1) == WALL && tile_at(game, x, y - 1) == WALL { return; }
        termcade::fill_rect(c, wx, wy + 1, 2, 1, tr(0x000000, 70));
        termcade::fill_rect(c, wx + (n % 2) as i32, wy, 1, 1, tr(0x000000, 60));
        return;
    }
    if t == FLOOR || t == DOOR_OPEN {
        if n % 3 == 0 { termcade::fill_device(c, (wx + c.dx) * c.scale + (n % 3) as i32, (wy + c.dy) * c.scale + (n % 5) as i32 % 4, 1, 1, tr(0xffffff, 18)); }
        return;
    }
    if t == DOOR_CLOSED {
        termcade::fill_rect(c, wx + 1, wy, 1, 2, tr(0x3a2410, 120));
        termcade::fill_device(c, (wx + c.dx) * c.scale + c.scale, (wy + c.dy) * c.scale + c.scale, 1, 1, tr(0xffd070, 200));
    }
}

fn draw_tiles(c: termcade::Canvas&, game: const Game&, fl: Flick) {
    for ty: i32 in game.cam_ty..game.cam_ty + VIEW_TILES_Y + 1 {
        for tx: i32 in game.cam_tx..game.cam_tx + VIEW_TILES_X + 1 {
            if !inside(tx, ty) { continue; }
            let i = at(tx, ty);
            let wx = tx * TILE;
            let wy = ty * TILE;
            let t = game.tiles[i];
            if game.vis[i] != 0 {
                let boost = emissive(t);
                for v: i32 in 0..2 {
                    for u: i32 in 0..2 {
                        let base = tile_albedo(game, tx, ty, u, v);
                        let lit = lit_pixel(base, sample(game, fl, tx, ty, u, v, 0), sample(game, fl, tx, ty, u, v, 1),
                            sample(game, fl, tx, ty, u, v, 2), boost);
                        termcade::fill_rect(c, wx + u, wy + v, 1, 1, lit);
                    }
                }
                texture(c, game, tx, ty, wx, wy, t);
            } else if game.seen[i] != 0 {
                for v: i32 in 0..2 {
                    for u: i32 in 0..2 { termcade::fill_rect(c, wx + u, wy + v, 1, 1, remembered(tile_albedo(game, tx, ty, u, v))); }
                }
            }
        }
    }
}

// ---- sprites ----

let sprite_rat:         const u8[:][4] = [".ab.", "aaae", "aaaa", "b..b"];
let sprite_bat:         const u8[:][4] = ["b..b", "baab", ".aea", "..a."];
let sprite_gloop:       const u8[:][4] = ["....", ".hh.", "aeea", "aaaa"];
let sprite_gloop_small: const u8[:][4] = ["....", "....", ".ae.", "aaaa"];
let sprite_archer:      const u8[:][4] = [".hh.", "heeh", "aab.", ".b.b"];
let sprite_lurker:      const u8[:][4] = ["bbbb", "baab", "aeea", "a..a"];
let sprite_cantor:      const u8[:][4] = [".hh.", "heeh", "aaaa", "a..a"];
let sprite_imp:         const u8[:][4] = ["b..b", "aeea", ".aa.", ".bb."];
let sprite_brute:       const u8[:][4] = ["aaaa", "aeea", "aaaa", "b..b"];
let sprite_warden:      const u8[:][4] = ["hhhh", "heeh", "aaaa", "ab.a"];
let sprite_player:      const u8[:][4] = [".bb.", ".hb.", "wbab", ".b.b"];

fn sprite_of(kind: i32, size: i32) -> const u8[:][4] {
    return match kind {
        M_RAT => sprite_rat,
        M_BAT => sprite_bat,
        M_GLOOP => if size >= 2 { sprite_gloop } else { sprite_gloop_small },
        M_ARCHER => sprite_archer,
        M_LURKER => sprite_lurker,
        M_CANTOR => sprite_cantor,
        M_IMP => sprite_imp,
        M_BRUTE => sprite_brute,
        _ => sprite_warden,
    };
}

// A 4x4 sprite drawn into a tile whose top-left device pixel is (left, top).
fn draw_sprite(c: termcade::Canvas&, rows: const u8[:][4], left: i32, top: i32, size: i32, body: loon::Pixel,
    dark: loon::Pixel, high: loon::Pixel, eye: loon::Pixel, accent: loon::Pixel, flip: bool) {
    for ry: i32 in 0..4 {
        let line = rows[ry];
        for rx: i32 in 0..4 {
            let ch = line[if flip { 3 - rx } else { rx }];
            if ch == '.' { continue; }
            let color = match ch { 'a' => body, 'b' => dark, 'h' => high, 'e' => eye, _ => accent };
            let x0 = left + rx * size / 4;
            let x1 = left + (rx + 1) * size / 4;
            let y0 = top + ry * size / 4;
            let y1 = top + (ry + 1) * size / 4;
            termcade::fill_device(c, x0, y0, max(1, x1 - x0), max(1, y1 - y0), color);
        }
    }
}

fn scaled(hex: u32, lr: i32, lg: i32, lb: i32, floor_level: i32 = 70) -> loon::Pixel {
    return px(red_of(hex) * max(floor_level, lr) * 5 / 1020, green_of(hex) * max(floor_level, lg) * 5 / 1020,
        blue_of(hex) * max(floor_level, lb) * 5 / 1020);
}

fn tile_light(game: const Game&, fl: Flick, x: i32, y: i32, channel: i32) -> i32 {
    return light_at(game, fl, x, y, channel);
}

fn flash_mix(color: loon::Pixel, flash: i32) -> loon::Pixel {
    return if flash > 0 { termcade::lighten(color, min(240, flash * 40)) } else { color };
}

// Letters on the text layer carry the entity at 1x; a chip under them gives it a body.
fn draw_chip(c: termcade::Canvas&, wx: i32, wy: i32, color: loon::Pixel) {
    termcade::fill_rect(c, wx, wy, 2, 2, color);
}

fn draw_creature(c: termcade::Canvas&, game: const Game&, fl: Flick, e: emden::Entity, ms: i64) {
    let pos = pos_of(game, e);
    let brain = brain_of(game, e);
    let def = monster_defs[brain.kind];
    let v = visual_of(game, e);
    let lr = tile_light(game, fl, pos.x, pos.y, 0);
    let lg = tile_light(game, fl, pos.x, pos.y, 1);
    let lb = tile_light(game, fl, pos.x, pos.y, 2);
    let elite = elite_of(game, e);
    let dormant_now = dormant(game, e);
    let bob: i32 = if brain.kind == M_BAT { ((ms / 120) % 2) as i32 } else { 0 };
    let wx = pos.x * TILE + v.ox / 16;
    let wy = pos.y * TILE + v.oy / 16 - bob / 1;
    var body = scaled(def.color, lr, lg, lb);
    var dark = scaled(def.dark, lr, lg, lb);
    if elite != E_NONE {
        body = termcade::mix(body, termcade::rgb(elite_colors[elite]), 70);
    }
    if v.flash > 0 { body = flash_mix(body, v.flash); dark = flash_mix(dark, v.flash); }
    if dormant_now {
        body = termcade::mix(body, termcade::rgb(0x0b0e1a), 150);
        dark = termcade::mix(dark, termcade::rgb(0x0b0e1a), 150);
    }
    let high = termcade::lighten(body, 90);
    let eye = if brain.mode == MODE_SLEEP { termcade::rgb(0x40485a) } else { px(255, 240, 200) };
    if c.scale < 2 {
        draw_chip(c, wx, wy, body);
        if v.flash <= 0 { termcade::fill_rect(c, wx, wy + 1, 2, 1, dark); }
        let size = max(1, brain.size);
        let glyph: u8 = if brain.kind == M_GLOOP && size < 2 { 'o' } else { def.glyph };
        var ink = loon::Style { fg: loon::Color.Rgb { 12, 10, 20 }, bold: true, .. };
        if elite != E_NONE { ink = loon::Style { fg: loon::Color.Rgb { 0xff, 0xff, 0xff }, bold: true, .. }; }
        let g: u8[1] = [if brain.kind == M_GLOOP && size < 2 { 'o' } else { glyph }];
        termcade::label(c, wx + v.ox * 0, pos.y * TILE, g[..], ink);
    } else {
        let tile = TILE * c.scale;
        let left = (wx + c.dx) * c.scale;
        let top = (wy + c.dy) * c.scale;
        draw_sprite(c, sprite_of(brain.kind, brain.size), left, top, tile, body, dark, high, eye, body, v.face < 0);
        if elite != E_NONE {
            termcade::fill_device(c, left, top - 1, tile, 1, tr(elite_colors[elite], 200));
        }
    }
    let status = status_of(game, e);
    if status.stun > 0 { termcade::plot(c, wx, wy - 1, termcade::rgb(0xffe060)); termcade::plot(c, wx + 1, wy - 1, termcade::rgb(0xffe060)); }
    if status.poison > 0 { termcade::plot(c, wx, wy + 1, termcade::rgb(0x7be84a)); }
    if brain.mode == MODE_WIND || brain.mode == MODE_AIM {
        let on = (ms / 90) % 2 == 0;
        termcade::fill_rect(c, wx, wy - 2, 2, 1, if on { termcade::rgb(0xff5060) } else { termcade::rgb(0xffe060) });
    }
}

fn draw_player(c: termcade::Canvas&, game: const Game&, ms: i64) {
    let pos = player_pos(game);
    let v = visual_of(game, game.player);
    let wx = pos.x * TILE + v.ox / 16;
    let wy = pos.y * TILE + v.oy / 16;
    let hex: u32 = 0xfff0c8;
    var body = px(255, 238, 200);
    var dark = px(150, 120, 90);
    if game.phase == PHASE_DEAD {
        let t = termcade::tween_t(game.ended);
        body = termcade::mix(body, termcade::rgb(0x501020), (min(1.0, t * 3.0) * 256.0) as! i32);
        dark = termcade::mix(dark, termcade::rgb(0x300810), 200);
    }
    if v.flash > 0 { body = flash_mix(body, v.flash); }
    if c.scale < 2 {
        draw_chip(c, wx, wy, body);
        termcade::fill_rect(c, wx, wy + 1, 2, 1, dark);
        let g: u8[1] = ['@'];
        termcade::label(c, wx, pos.y * TILE, g[..], loon::Style { fg: loon::Color.Rgb { 20, 12, 8 }, bold: true, .. });
    } else {
        let tile = TILE * c.scale;
        let lamp = termcade::rgb(0xffc060);
        draw_sprite(c, sprite_player, (wx + c.dx) * c.scale, (wy + c.dy) * c.scale, tile, body, dark,
            termcade::lighten(body, 60), termcade::rgb(0xffffff), lamp, v.face < 0);
    }
}

fn draw_floor_item(c: termcade::Canvas&, game: const Game&, fl: Flick, it: ItemData, pos: Pos, ms: i64) {
    let lr = tile_light(game, fl, pos.x, pos.y, 0);
    let lg = tile_light(game, fl, pos.x, pos.y, 1);
    let lb = tile_light(game, fl, pos.x, pos.y, 2);
    let hex = item_color(game, it);
    let wx = pos.x * TILE;
    let wy = pos.y * TILE;
    let sparkle = (hash(pos.x * 31 + pos.y * 17) + ms / 140) % 9 == 0;
    if c.scale < 2 {
        let g: u8[1] = [item_glyph(it)];
        var style = termcade::label_color(hex, true);
        if sparkle { style = termcade::label_color(0xffffff, true); }
        termcade::label(c, wx, wy, g[..], style);
        termcade::fill_rect(c, wx + 1, wy + 1, 1, 1, scaled(hex, lr, lg, lb, 120));
    } else {
        let body = scaled(hex, lr, lg, lb, 110);
        let dark = termcade::darken(body, 110);
        let high = if sparkle { termcade::rgb(0xffffff) } else { termcade::lighten(body, 100) };
        var rows = [".bb.", ".hh.", "haah", ".aa."];
        if it.kind == I_SCROLL { rows = ["....", "hhhh", "haah", "bbbb"]; }
        if it.kind == I_WEAPON { rows = ["...h", "..h.", ".b..", "b..."]; }
        if it.kind == I_ARMOR { rows = ["h..h", "haah", "aaaa", ".bb."]; }
        if it.kind == I_LANTERN { rows = [".bb.", "hhhh", "haah", ".bb."]; }
        if it.kind == I_CHARM { rows = [".hh.", "h..h", "h..h", ".hh."]; }
        if it.kind == I_GOLD { rows = ["....", ".hh.", "haah", ".bb."]; }
        draw_sprite(c, rows, (wx + c.dx) * c.scale, (wy + c.dy) * c.scale, TILE * c.scale, body, dark, high, high, body, false);
    }
}

fn draw_fixture(c: termcade::Canvas&, game: const Game&, fl: Flick, kind: i32, pos: Pos, lit: bool, ms: i64) {
    let wx = pos.x * TILE;
    let wy = pos.y * TILE;
    let lr = if lit { tile_light(game, fl, pos.x, pos.y, 0) } else { 40 };
    let lg = if lit { tile_light(game, fl, pos.x, pos.y, 1) } else { 40 };
    let lb = if lit { tile_light(game, fl, pos.x, pos.y, 2) } else { 60 };
    let wave = ((ms / 90 + pos.x * 3 + pos.y) % 4) as i32;
    if c.scale < 2 {
        if kind == F_BRAZIER {
            let ember: u32 = if lit { if wave % 2 == 0 { 0xffb040 } else { 0xff7a30 } } else { 0x4a4048 };
            termcade::fill_rect(c, wx, wy, 2, 1, scaled(ember, 255, 255, 255));
            termcade::fill_rect(c, wx, wy + 1, 2, 1, scaled(0x5a4a40, lr, lg, lb, 60));
            let g: u8[1] = ['^'];
            termcade::label(c, wx, wy, g[..], loon::Style { fg: loon::Color.Rgb { 0xff, 0xf0, 0xa0 }, bold: true, .. });
        } else if kind == F_FUNGUS {
            let g: u8[1] = ['"'];
            termcade::label(c, wx, wy, g[..], termcade::label_color(if lit { 0x70ffd0 } else { 0x2a6a58 }, true));
        } else {
            let g: u8[1] = ['%'];
            termcade::label(c, wx, wy, g[..], termcade::label_color(if lit { 0xc8c8b8 } else { 0x50504c }));
        }
        return;
    }
    let left = (wx + c.dx) * c.scale;
    let top = (wy + c.dy) * c.scale;
    let tile = TILE * c.scale;
    if kind == F_BRAZIER {
        let flame = if wave % 2 == 0 { px(255, 190, 70) } else { px(255, 120, 40) };
        let rows = [".o..", "ooo.", ".bb.", "bbbb"];
        let hot = if lit { flame } else { px(70, 62, 70) };
        draw_sprite(c, if wave < 2 { rows } else { ["..o.", ".ooo", ".bb.", "bbbb"] }, left, top, tile, hot,
            scaled(0x4a3a30, lr, lg, lb, 60), termcade::lighten(hot, 80), hot, hot, false);
    } else if kind == F_FUNGUS {
        let body = scaled(if lit { 0x50f0c0 } else { 0x286a58 }, 255, 255, 255);
        let bright = if wave < 2 { body } else { termcade::lighten(body, 50) };
        draw_sprite(c, [".h..", "hah.", ".b.h", "...."], left, top, tile, body, termcade::darken(body, 90), bright, bright, body, false);
    } else {
        let body = scaled(0xc8c8b8, lr, lg, lb, 50);
        draw_sprite(c, ["....", "h.hh", ".hh.", "h..h"], left, top, tile, body, termcade::darken(body, 100), body, body, body, false);
    }
}

fn in_view(game: const Game&, x: i32, y: i32) -> bool {
    return x >= game.cam_tx && y >= game.cam_ty && x < game.cam_tx + VIEW_TILES_X && y < game.cam_ty + VIEW_TILES_Y;
}

fn draw_entities(c: termcade::Canvas&, game: const Game&, fl: Flick, ms: i64) {
    var items = emden::select<ItemRow>(game.world);
    var item_row = ItemRow { .. };
    while true {
        let found = emden::next(game.world, items, item_row);
        if found.status != emden::Status.Ok { break; }
        if can_see(game, item_row.pos.x, item_row.pos.y) && in_view(game, item_row.pos.x, item_row.pos.y) { draw_floor_item(c, game, fl, item_row.item, item_row.pos, ms); }
    }
    var fixtures = emden::select<FixtureRow>(game.world);
    var fixture_row = FixtureRow { .. };
    while true {
        let found = emden::next(game.world, fixtures, fixture_row);
        if found.status != emden::Status.Ok { break; }
        let seen_now = can_see(game, fixture_row.pos.x, fixture_row.pos.y);
        if in_view(game, fixture_row.pos.x, fixture_row.pos.y) && (seen_now || game.seen[at(fixture_row.pos.x, fixture_row.pos.y)] != 0) {
            draw_fixture(c, game, fl, fixture_row.fixture.kind, fixture_row.pos, seen_now, ms);
        }
    }
    var visible = emden::select<MonsterRow>(game.world, DormantFilter { emden::Presence.Without });
    var row = MonsterRow { .. };
    while true {
        let found = emden::next(game.world, visible, row);
        if found.status != emden::Status.Ok { break; }
        if row.health.hp > 0 && can_see(game, row.pos.x, row.pos.y) && in_view(game, row.pos.x, row.pos.y) { draw_creature(c, game, fl, found.entity, ms); }
    }
    // Dormant creatures only show under a revealing light.
    let inv = inventory_of(game);
    let lamp = inv.equip[SLOT_LANTERN];
    let reveals = status_of(game, game.player).glow > 0 || (lamp.kind == I_LANTERN && lamp.sub == L_GLOW);
    if reveals {
        let player = player_pos(game);
        var hidden = emden::select<MonsterRow>(game.world, DormantFilter { emden::Presence.With });
        while true {
            let found = emden::next(game.world, hidden, row);
            if found.status != emden::Status.Ok { break; }
            if row.health.hp > 0 && can_see(game, row.pos.x, row.pos.y) && in_view(game, row.pos.x, row.pos.y) && cheb(row.pos.x, row.pos.y, player.x, player.y) <= 5 {
                draw_creature(c, game, fl, found.entity, ms);
            }
        }
    }
    draw_player(c, game, ms);
}

// ---- telegraphs, bolts, floaters ----

fn draw_telegraphs(c: termcade::Canvas&, game: const Game&, ms: i64) {
    let pulse = 70 + ((ms / 60) % 4) as i32 * 22;
    var cursor = emden::select<MonsterRow>(game.world);
    var row = MonsterRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.health.hp <= 0 || !can_see(game, row.pos.x, row.pos.y) { continue; }
        if row.brain.mode == MODE_WIND {
            let reach: i32 = if row.brain.kind == M_WARDEN { 2 } else { 0 };
            for dy: i32 in -reach..reach + 1 {
                for dx: i32 in -reach..reach + 1 {
                    let tx = row.brain.tx + dx;
                    let ty = row.brain.ty + dy;
                    if tile_at(game, tx, ty) == WALL || !can_see(game, tx, ty) { continue; }
                    termcade::fill_rect(c, tx * TILE, ty * TILE, 2, 2, tr(0xff3040, pulse));
                    termcade::outline(c, tx * TILE, ty * TILE, 2, 2, tr(0xffb0b8, 150));
                }
            }
        }
        if row.brain.mode == MODE_AIM {
            let x0 = row.pos.x * TILE + 1;
            let y0 = row.pos.y * TILE + 1;
            let x1 = row.brain.tx * TILE + 1;
            let y1 = row.brain.ty * TILE + 1;
            termcade::line(c, x0, y0, x1, y1, tr(0xff5060, 130));
            termcade::fill_rect(c, row.brain.tx * TILE, row.brain.ty * TILE, 2, 2, tr(0xff3040, pulse));
        }
    }
}

fn draw_bolts(c: termcade::Canvas&, game: const Game&) {
    for b in game.bolts {
        if b.ttl <= 0 { continue; }
        let t = 1.0 - b.ttl / 7.0;
        let x0 = b.x0 * TILE + 1.0;
        let y0 = b.y0 * TILE + 1.0;
        let x1 = b.x1 * TILE + 1.0;
        let y1 = b.y1 * TILE + 1.0;
        let hx = (x0 + (x1 - x0) * t) as! i32;
        let hy = (y0 + (y1 - y0) * t) as! i32;
        let tx = (x0 + (x1 - x0) * max(0.0, t - 0.25)) as! i32;
        let ty = (y0 + (y1 - y0) * max(0.0, t - 0.25)) as! i32;
        termcade::line(c, tx, ty, hx, hy, tr(b.color, 150));
        termcade::fill_rect(c, hx, hy, 1, 1, termcade::rgb(0xffffff));
    }
}

fn draw_floaters(c: termcade::Canvas&, game: const Game&) {
    for f in game.floaters {
        if f.life == 0 || f.age >= f.life { continue; }
        let rise = f.age * 6 / 10;
        let alpha: i32 = if f.age > f.life - 12 { (f.life - f.age) * 255 / 12 } else { 255 };
        let y = f.y - rise;
        termcade::text_px(c, f.x + 1, y + 1, f.text[..], tr(0x05060f, alpha / 2));
        termcade::text_px(c, f.x, y, f.text[..], tr(f.color, alpha));
    }
}
