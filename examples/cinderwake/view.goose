namespace cinderwake;

import .model;
import .game;
import termcade;
import loon;
import emden;
import math;
import std;

// Everything below draws into the pixel canvas at device resolution, one pixel per terminal
// column, so bigger terminals show more arena rather than bigger pixels. Labels go to the text layer.

struct Cam { x: i32, y: i32, scale: i32 }

fn cam_for(g: const Game&, c: termcade::Canvas&) -> Cam {
    let dx, dy = termcade::shake_offset(g.fx);
    // The simulation camera follows the player through an 80x44 window. A bigger terminal shows
    // more of the arena around the same centre, and a view wider than the arena centres it.
    let x = view_axis(g.run.cam_x + VIEW_W * FP / 2, c.width, WORLD_UW);
    let y = view_axis(g.run.cam_y + VIEW_H * FP / 2, c.height, WORLD_UH);
    return Cam { x: x * c.scale / FP - dx * c.scale, y: y * c.scale / FP - dy * c.scale, scale: c.scale };
}

// Left edge, in 1/FP pixels, of a `view`-pixel window centred on `center` and kept inside `world`.
fn view_axis(center: i32, view: i32, world: i32) -> i32 {
    let span = view * FP;
    if span >= world { return -(span - world) / 2; }
    return clamp(center - span / 2, 0, world - span);
}

fn screen_x(cam: Cam, wx: i32) -> i32 { return wx * cam.scale / FP - cam.x; }
fn screen_y(cam: Cam, wy: i32) -> i32 { return wy * cam.scale / FP - cam.y; }

// A w x h pixel rectangle centered on a world position.
fn blot(c: termcade::Canvas&, cam: Cam, wx: i32, wy: i32, w: i32, h: i32, color: loon::Pixel) {
    let s = cam.scale;
    termcade::fill_device(c, screen_x(cam, wx) - w * s / 2, screen_y(cam, wy) - h * s / 2, w * s, h * s, color);
}

fn on_screen(c: termcade::Canvas&, cam: Cam, wx: i32, wy: i32, margin: i32) -> bool {
    let x = screen_x(cam, wx);
    let y = screen_y(cam, wy);
    let m = margin * cam.scale;
    return x > -m && y > -m && x < c.width * cam.scale + m && y < c.height * cam.scale + m;
}

fn circle(c: termcade::Canvas&, cam: Cam, wx: i32, wy: i32, radius: i32, color: loon::Pixel) {
    let cx = screen_x(cam, wx);
    let cy = screen_y(cam, wy);
    let r = radius * cam.scale / FP;
    if r < 1 { return; }
    var px = cx + r;
    var py = cy;
    for k: i32 in 1..33 {
        let a = k * 8;
        let x = cx + cos_a(a) * r / 1024;
        let y = cy + sin_a(a) * r / 1024;
        loon::surface_line(c.surface, px, py, x, y, color);
        px = x;
        py = y;
    }
}

fn pix(hex: u32) -> loon::Pixel { return termcade::rgb(hex); }
fn pixa(hex: u32, alpha: i32) -> loon::Pixel { return termcade::rgba(hex, clamp(alpha, 0, 255) as u8); }

fn floor_layer(c: termcade::Canvas&, cam: Cam, ms: i64) {
    let s = cam.scale;
    let w = c.width * s;
    let h = c.height * s;
    termcade::fill_device(c, 0, 0, w, h, pix(0x04050d));
    let ax0 = screen_x(cam, 0);
    let ay0 = screen_y(cam, 0);
    let ax1 = screen_x(cam, WORLD_UW);
    let ay1 = screen_y(cam, WORLD_UH);
    let left = max(0, ax0);
    let top = max(0, ay0);
    let right = min(w, ax1);
    let bottom = min(h, ay1);
    if right <= left || bottom <= top { return; }
    // Arena floor with a faint vertical falloff and a world-aligned grid.
    for row in bottom - top {
        let t = (top + row) * 256 / max(1, h);
        termcade::fill_device(c, left, top + row, right - left, 1, termcade::mix(pix(0x10153a), pix(0x090c20), t));
    }
    for gx: i32 in 0..WORLD_W / 16 + 1 {
        let x = screen_x(cam, gx * 16 * FP);
        if x >= left && x < right { termcade::fill_device(c, x, top, 1, bottom - top, pixa(0x3a4590, if gx % 4 == 0 { 70 } else { 34 })); }
    }
    for gy: i32 in 0..WORLD_H / 16 + 1 {
        let y = screen_y(cam, gy * 16 * FP);
        if y >= top && y < bottom { termcade::fill_device(c, left, y, right - left, 1, pixa(0x3a4590, if gy % 4 == 0 { 70 } else { 34 })); }
    }
    // Arena wall.
    let wall = pix(0x6b78d8);
    if ax0 >= 0 && ax0 < w { termcade::fill_device(c, ax0 - s, top, s, bottom - top, wall); }
    if ax1 >= 0 && ax1 < w { termcade::fill_device(c, ax1, top, s, bottom - top, wall); }
    if ay0 >= 0 && ay0 < h { termcade::fill_device(c, left, ay0 - s, right - left, s, wall); }
    if ay1 >= 0 && ay1 < h { termcade::fill_device(c, left, ay1, right - left, s, wall); }
}

fn draw_pickups(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::select<PickRow>(g.world);
    var row = PickRow { .. };
    let blink = ((c.ms / 140) % 2) as i32;
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        let x = row.body.x;
        let y = row.body.y;
        if !on_screen(c, cam, x, y, 3) { continue; }
        match row.pick.kind {
            0 => {
                // A small diamond shard that twinkles.
                let lit = blink == (row.pick.value & 1);
                blot(c, cam, x, y, 3, 1, pixa(if lit { 0x9ffff0 } else { 0x38d6c4 }, 150));
                blot(c, cam, x, y, 1, 3, pixa(if lit { 0x9ffff0 } else { 0x38d6c4 }, 150));
                blot(c, cam, x, y, 1, 1, pix(if lit { 0xe8fffb } else { 0x7ceee0 }));
            },
            1 => {
                blot(c, cam, x, y, 5, 5, pixa(0x05060f, 150));
                blot(c, cam, x, y, 3, 1, pix(0xff5c7a));
                blot(c, cam, x, y, 1, 3, pix(0xff5c7a));
                blot(c, cam, x, y, 1, 1, pix(0xffffff));
            },
            _ => {
                circle(c, cam, x, y, (3 + blink) * FP, pixa(0xffd166, 200));
                blot(c, cam, x, y, 3, 3, pix(0xffd166));
                blot(c, cam, x, y, 1, 1, pix(0xffffff));
            },
        }
    }
}

fn draw_mines(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        let x = row.body.x;
        let y = row.body.y;
        if row.shot.kind != 1 || !on_screen(c, cam, x, y, 4) { continue; }
        let armed = row.shot.life < 870;
        let pulse = ((c.ms / 220) % 2) as i32;
        if armed { circle(c, cam, x, y, (3 + pulse) * FP, pixa(0x9be86a, 110)); }
        blot(c, cam, x, y, 4, 4, pixa(0x05060f, 160));
        blot(c, cam, x, y, 3, 3, pix(if armed { 0xb8ff7a } else { 0x5b8a3a }));
        blot(c, cam, x, y, 1, 1, pix(0xffffff));
    }
}

fn draw_foe(c: termcade::Canvas&, cam: Cam, body: Body, foe: Foe, ms: i64) {
    let x = body.x;
    let y = body.y;
    let white = foe.flash > 0;
    match foe.kind {
        GNAT => {
            // A flapping gnat: wings out as a plus, then folded as an X, around a pale core.
            let body = pix(if white { 0xffffff } else if (foe.seed & 1) == 0 { 0xe8506c } else { 0xc43a58 });
            if ((ms / 130 + foe.seed) & 1) == 0 {
                blot(c, cam, x, y, 3, 1, body);
                blot(c, cam, x, y, 1, 3, body);
            } else {
                blot(c, cam, x - FP, y - FP, 1, 1, body);
                blot(c, cam, x + FP, y - FP, 1, 1, body);
                blot(c, cam, x - FP, y + FP, 1, 1, body);
                blot(c, cam, x + FP, y + FP, 1, 1, body);
            }
            blot(c, cam, x, y, 1, 1, pix(if white { 0xffffff } else { 0xffd0d8 }));
        },
        BUD => {
            blot(c, cam, x, y, 3, 3, pix(if white { 0xffffff } else { 0xff9a5c }));
            blot(c, cam, x, y, 1, 1, pix(0xffe3c4));
        },
        RAM => {
            let telegraph = foe.state == 1;
            let flicker = telegraph && ((foe.timer / 3) % 2) == 0;
            if telegraph {
                let ex = x + foe.aim_x * 24 * FP / 1024;
                let ey = y + foe.aim_y * 24 * FP / 1024;
                loon::surface_line(c.surface, screen_x(cam, x), screen_y(cam, y), screen_x(cam, ex), screen_y(cam, ey),
                    pixa(0xff3050, if foe.timer > 12 { 90 } else { 200 }));
            }
            blot(c, cam, x, y, 5, 5, pixa(0x05060f, 120));
            blot(c, cam, x, y, 4, 4, pix(if white || flicker { 0xffffff } else if foe.state == 2 { 0xffd166 } else { 0xff7a2f }));
            blot(c, cam, x - 2 * FP, y - 2 * FP, 1, 1, pix(0xffd166));
            blot(c, cam, x + 2 * FP, y - 2 * FP, 1, 1, pix(0xffd166));
        },
        SPORE => {
            let swell = ((ms / 260 + foe.seed) % 2) as i32;
            blot(c, cam, x, y, 6 + swell, 6 + swell, pixa(0x7fe05a, 70));
            blot(c, cam, x, y, 5, 5, pix(if white { 0xffffff } else { 0x6fcf4a }));
            blot(c, cam, x, y, 3, 3, pix(if white { 0xffffff } else { 0xc4ff9a }));
        },
        SPITTER => {
            let charge = foe.state == 1;
            let flicker = charge && ((foe.timer / 3) % 2) == 0;
            if charge { circle(c, cam, x, y, (3 + foe.timer / 8) * FP, pixa(0xff7acb, 160)); }
            blot(c, cam, x, y, 4, 4, pixa(0x05060f, 120));
            blot(c, cam, x, y, 3, 3, pix(if white || flicker { 0xffffff } else { 0xb86bff }));
            blot(c, cam, x, y, 5, 1, pix(if white { 0xffffff } else { 0xe0b8ff }));
            blot(c, cam, x, y, 1, 5, pix(if white { 0xffffff } else { 0xe0b8ff }));
        },
        WARDEN => {
            let warn = foe.state == 1 || foe.state == 2;
            let flicker = warn && ((foe.timer / 3) % 2) == 0;
            if foe.state == 2 {
                circle(c, cam, x, y, (9 + foe.timer / 4) * FP, pixa(0xff3050, 200));
            }
            blot(c, cam, x, y, 12, 12, pixa(0x05060f, 140));
            blot(c, cam, x, y, 10, 10, pix(if white || flicker { 0xffffff } else { 0xffd166 }));
            blot(c, cam, x, y, 8, 8, pix(if white { 0xffffff } else { 0x6a2a14 }));
            blot(c, cam, x, y, 4, 4, pix(if white { 0xffffff } else { 0xff5c7a }));
            blot(c, cam, x - 4 * FP, y - 5 * FP, 2, 2, pix(0xffd166));
            blot(c, cam, x + 4 * FP, y - 5 * FP, 2, 2, pix(0xffd166));
        },
        _ => {
            let angry = foe.hp * 3 < KINDS[CROWN].hp;
            blot(c, cam, x, y, 21, 21, pixa(0x05060f, 150));
            blot(c, cam, x, y, 18, 18, pix(if white { 0xffffff } else { 0xffd166 }));
            blot(c, cam, x, y, 14, 14, pix(if white { 0xffffff } else { 0x40101c }));
            blot(c, cam, x, y, 8, 8, pix(if white { 0xffffff } else if angry { 0xff3050 } else { 0xff7acb }));
            for k: i32 in 5 {
                blot(c, cam, x + (k - 2) * 4 * FP, y - 11 * FP, 2, 4, pix(0xffd166));
            }
        },
    }
}

fn draw_foes(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    var late = [FoeRow { .. }; 8];
    var held: i32 = 0;
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if !on_screen(c, cam, row.body.x, row.body.y, 14) { continue; }
        // Large foes draw last so a swarm never hides them.
        if row.foe.kind >= SPORE && row.foe.kind != BUD && held < 8 { late[held] = row; held++; continue; }
        draw_foe(c, cam, row.body, row.foe, c.ms);
    }
    for i in held { draw_foe(c, cam, late[i].body, late[i].foe, c.ms); }
}

fn draw_spits(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::select<SpitRow>(g.world);
    var row = SpitRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if !on_screen(c, cam, row.body.x, row.body.y, 3) { continue; }
        blot(c, cam, row.body.x, row.body.y, 5, 5, pixa(0x05060f, 200));
        blot(c, cam, row.body.x, row.body.y, 4, 4, pix(0xff2fa8));
        blot(c, cam, row.body.x, row.body.y, 2, 2, pix(0xfff0fa));
    }
}

fn draw_bolts(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if row.shot.kind != 0 || !on_screen(c, cam, row.body.x, row.body.y, 3) { continue; }
        let x = row.body.x;
        let y = row.body.y;
        loon::surface_line(c.surface, screen_x(cam, x), screen_y(cam, y), screen_x(cam, x - row.body.vx / 2), screen_y(cam, y - row.body.vy / 2),
            pixa(0xfff1a8, 140));
        blot(c, cam, x, y, 2, 2, pix(0xfff7d0));
    }
}

fn draw_player(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    let r .= g.run;
    let x = r.px;
    let y = r.py;
    if r.phase == Phase.Dead { return; }
    let blink = r.iframes > 0 && r.dash_t == 0 && ((r.ticks / 3) % 2) == 0;
    // A dark disc and a bright rim keep the player readable inside any swarm.
    blot(c, cam, x, y, 11, 11, pixa(0x05060f, 150));
    blot(c, cam, x, y, 9, 9, pixa(0x05060f, 120));
    circle(c, cam, x, y, 6 * FP, pixa(0x7ce8ff, if r.dash_t > 0 { 255 } else { 150 }));
    // Halo blades.
    if r.lv[U_HALO] > 0 {
        let evolved = r.lv[U_HALO + U_EVOLVE] > 0;
        let blades = if evolved { 8 } else { 1 + r.lv[U_HALO] };
        let radius = (12 + r.lv[U_HALO] + 2 * r.lv[U_REACH] + (if evolved { 6 } else { 0 })) * FP;
        circle(c, cam, x, y, radius, pixa(0xffd166, 36));
        for b: i32 in blades {
            let a = (r.halo_a >> 4) + b * 256 / blades;
            let bx = x + cos_a(a) * radius / 1024;
            let by = y + sin_a(a) * radius / 1024;
            blot(c, cam, bx, by, 5, 5, pixa(0xff8a3d, 90));
            blot(c, cam, bx, by, 3, 3, pix(if evolved { 0xffd166 } else { 0xffe9a8 }));
            blot(c, cam, bx, by, 1, 1, pix(0xffffff));
        }
    }
    let flash = r.hurt > 8;
    let body: u32 = if flash { 0xff6677 } else if blink { 0x7ce8ff } else { 0xeafcff };
    blot(c, cam, x, y, 7, 7, pix(if flash { 0xff6677 } else { 0xffffff }));
    blot(c, cam, x, y, 5, 5, pix(body));
    blot(c, cam, x, y, 3, 3, pix(if flash { 0xffd0d8 } else { 0x7ce8ff }));
    blot(c, cam, x + r.face_x * 2 * FP, y + r.face_y * 2 * FP, 1, 1, pix(0xffffff));
}

fn draw_effects(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    let r .= g.run;
    for i in r.zaps.len {
        let z = r.zaps[i];
        let a = 120 + z.ttl * 14;
        let x0 = screen_x(cam, z.x0);
        let y0 = screen_y(cam, z.y0);
        let x1 = screen_x(cam, z.x1);
        let y1 = screen_y(cam, z.y1);
        let mx = (x0 + x1) / 2 + ((z.ttl * 7 + i as i32 * 3) % 5 - 2) * cam.scale;
        let my = (y0 + y1) / 2 + ((z.ttl * 5 + i as i32) % 5 - 2) * cam.scale;
        loon::surface_line(c.surface, x0, y0, mx, my, pixa(0x8fd8ff, a));
        loon::surface_line(c.surface, mx, my, x1, y1, pixa(0xffffff, a));
    }
    for i in r.rings.len {
        let ring = r.rings[i];
        circle(c, cam, ring.x, ring.y, ring.radius, pixa(ring.color, ring.ttl * 255 / ring.total));
    }
}

// Particles are Emden entities in the Fx world; draw them through the camera.
fn draw_particles(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    var cursor = emden::join(g.fx.world, g.fx.world.stores.motion, g.fx.world.stores.look);
    while true {
        let row = emden::next(g.fx.world, cursor, g.fx.world.stores.motion, g.fx.world.stores.look);
        if row.status != emden::Status.Ok { break; }
        var motion = termcade::Motion { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
        var look = termcade::Look { 0, 0, 0, 0.0 };
        emden::read(g.fx.world, g.fx.world.stores.motion, row.entity, motion);
        emden::read(g.fx.world, g.fx.world.stores.look, row.entity, look);
        let alpha = clamp(look.life * 512 / look.total, 0, 255) as u8;
        let size = max(1, (look.size * cam.scale) as! i32);
        termcade::fill_device(c, (motion.x * cam.scale) as! i32 - cam.x, (motion.y * cam.scale) as! i32 - cam.y, size, size,
            termcade::rgba(look.color, alpha));
    }
}

fn draw_pops(g: const Game&, c: termcade::Canvas&, cam: Cam) {
    let r .= g.run;
    for i in r.pops.len {
        let p = r.pops[i];
        let text = str(p.value);
        let x = screen_x(cam, p.x) / cam.scale - termcade::text_width_px(text) / 2;
        let y = screen_y(cam, p.y) / cam.scale;
        let fade = clamp(p.ttl * 14, 0, 255);
        let sc = c.scale;
        // Pixel font at logical scale: draw with fill_device for sub-pixel smooth rise.
        let tw = termcade::text_width_px(text);
        for ch, at in text {
            let rows = termcade::font_rows[termcade::glyph_index(ch)];
            for row: i32 in 5 {
                let bits = rows[row as i64] - '0';
                for col: i32 in 3 {
                    if (bits & (4 >> col)) != 0 {
                        let ox = screen_x(cam, p.x) - tw * sc / 2 + (at as i32 * 4 + col) * sc;
                        let oy = screen_y(cam, p.y) + row * sc;
                        termcade::fill_device(c, ox + sc, oy + sc, sc, sc, pixa(0x05060f, fade));
                        termcade::fill_device(c, ox, oy, sc, sc, pixa(p.color, fade));
                    }
                }
            }
        }
    }
}

fn vignette(c: termcade::Canvas&, r: const Run&) {
    let pct = r.hp * 100 / max(1, r.max_hp);
    if pct >= 40 || r.phase == Phase.Dead { return; }
    let pulse:    i32 = 60 + (if ((c.ms / 260) % 2) == 0 { 30 } else { 0 });
    let strength: i32 = (40 - pct) * pulse / 40;
    let s = c.scale;
    let w = c.width * s;
    let h = c.height * s;
    for band: i32 in 0..7 {
        let a: i32 = strength * (7 - band) / 7;
        let t = band * s;
        termcade::fill_device(c, 0, t, w, s, pixa(0xff1030, a));
        termcade::fill_device(c, 0, h - t - s, w, s, pixa(0xff1030, a));
        termcade::fill_device(c, t, 0, s, h, pixa(0xff1030, a));
        termcade::fill_device(c, w - t - s, 0, s, h, pixa(0xff1030, a));
    }
}

fn label_style(hex: u32, bold: bool = false) -> loon::Style { return termcade::label_color(hex, bold); }

// Right aligned label whose right edge is at logical x.
fn label_right(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], style: loon::Style) {
    let columns = loon::text_width(text) as i32;
    termcade::label(c, x - (columns + c.scale - 1) / c.scale, y, text, style);
}

fn clock(ticks: i32) -> u8[>..] {
    let sec = ticks / TICKS_PER_SECOND;
    return str(sec / 60, ":", if sec % 60 < 10 { "0" } else { "" }, sec % 60);
}

fn hud(g: const Game&, c: termcade::Canvas&) {
    let r .= g.run;
    let w = c.width;
    termcade::fill_rect(c, 0, 0, w, 5, pixa(0x05060f, 175));
    let bottom = c.height - 4;
    termcade::fill_rect(c, 0, bottom, w, 4, pixa(0x05060f, 175));
    // Health.
    let pct = clamp(r.hp * 100 / max(1, r.max_hp), 0, 100);
    let hp_color: u32 = if pct > 55 { 0x5ce87a } else if pct > 28 { 0xffd166 } else { 0xff4466 };
    termcade::label(c, 1, 0, str("HP ", max(0, r.hp), "/", r.max_hp), label_style(hp_color, true));
    termcade::fill_rect(c, 1, 2, 26, 2, pix(0x1a1d3a));
    termcade::fill_rect(c, 1, 2, 26 * pct / 100, 2, pix(hp_color));
    // Clock (counts toward the 10:00 finish) and kills.
    let time = str("TIME ", clock(r.ticks), " / 10:00");
    termcade::label_centered(c, w / 2, 0, time, label_style(0xdde3f5, true));
    label_right(c, w - 1, 0, str("KILLS ", r.kills), label_style(0xffd166, true));
    label_right(c, w - 1, 2, str("FOES ", total_foes(g)), label_style(0x9aa4d6));
    // Experience bar with level.
    let need = xp_need(r.level);
    termcade::fill_rect(c, 0, bottom + 1, w, 1, pix(0x1d2250));
    termcade::fill_rect(c, 0, bottom + 1, w * min(r.xp, need) / need, 1, pix(0x3fb8d8));
    termcade::label(c, 1, bottom + 2, str("LV ", r.level, "  XP ", r.xp, "/", need), label_style(0x7ce8ff, true));
    // Dash.
    let dash_text: u8[>..] = if r.dash_cd == 0 { str("DASH READY") } else { str("DASH ", (r.dash_cd + 59) / 60, "s") };
    termcade::label_centered(c, w / 2 + 6, bottom + 2, dash_text, label_style(if r.dash_cd == 0 { 0x5ce87a } else { 0x8a93b8 }, r.dash_cd == 0));
    // Build.
    var build: u8[>..] = [];
    for i in 4 {
        if r.lv[i] > 0 {
            if build.len > 0 { build.push(' '); }
            build.append(if r.lv[i + U_EVOLVE] > 0 { UP_SHORT[i + U_EVOLVE] } else { UP_SHORT[i] });
            build.append(str(" ", r.lv[i]));
        }
    }
    label_right(c, w - 1, bottom + 2, build, label_style(0xdde3f5));
}

fn banner(g: const Game&, c: termcade::Canvas&) {
    let r .= g.run;
    if !termcade::tween_active(r.banner) { return; }
    let t = termcade::tween_t(r.banner);
    let names = ["", "SWARM INCOMING", "WARDEN", "THE HOLLOW CROWN", "MAGNET", "SURVIVE", "LEVEL UP", "VICTORY", "EVOLVED"];
    let colors: u32[9] = [0, 0xff5c7a, 0xff5c7a, 0xffd166, 0x7ce8ff, 0xffffff, 0xffd166, 0xffd166, 0xff7acb];
    let name = names[r.banner_id];
    let rise = (termcade::ease_out_back(min(1.0, t * 4.0)) * 5.0) as! i32;
    let alpha = if t > 0.7 { 1.0 - (t - 0.7) / 0.3 } else { 1.0 };
    let size: i32 = if name.len > 12 { 1 } else { 2 };
    let y = 8 - rise + 3;
    let width = termcade::text_width_px(name, size);
    termcade::fill_rect(c, 0, y - 2, c.width, 5 * size + 4, pixa(0x05060f, (alpha * 120.0) as! i32));
    termcade::text_px(c, c.width / 2 - width / 2 + size, y + size, name, pixa(0x05060f, (alpha * 220.0) as! i32), size);
    termcade::text_px(c, c.width / 2 - width / 2, y, name, pixa(colors[r.banner_id], (alpha * 255.0) as! i32), size);
}

fn boss_bar(g: const Game&, c: termcade::Canvas&) {
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if row.foe.kind < WARDEN { continue; }
        let full = KINDS[row.foe.kind].hp * (if row.foe.kind == WARDEN { 100 + 70 * (g.run.elites - 1) } else { 100 }) / 100;
        let pct = clamp(row.foe.hp * 100 / max(1, full), 0, 100);
        let name: const u8[:] = if row.foe.kind == WARDEN { "WARDEN" } else { "THE HOLLOW CROWN" };
        termcade::label_centered(c, c.width / 2, 6, name, label_style(0xff7a90, true));
        let bar = c.width / 2 - 26;
        termcade::fill_rect(c, bar, 9, 52, 2, pix(0x2a0f1c));
        termcade::fill_rect(c, bar, 9, 52 * pct / 100, 2, pix(if row.foe.kind == WARDEN { 0xff5c7a } else { 0xffd166 }));
        break;
    }
}

fn draw_world(g: const Game&, c: termcade::Canvas&) {
    let cam = cam_for(g, c);
    floor_layer(c, cam, c.ms);
    draw_pickups(g, c, cam);
    draw_mines(g, c, cam);
    draw_foes(g, c, cam);
    draw_spits(g, c, cam);
    draw_player(g, c, cam);
    draw_bolts(g, c, cam);
    draw_effects(g, c, cam);
    draw_particles(g, c, cam);
    draw_pops(g, c, cam);
    vignette(c, g.run);
}

// ---- level-up cards ----

let ICONS: const u8[:][5][17] = [
    ["...##", "..##.", ".####", "..##.", ".##.."],
    [".###.", "#...#", "#.#.#", "#...#", ".###."],
    ["..#..", ".#...", "..##.", "...#.", ".#..."],
    [".....", "..#..", ".###.", "#####", ".###."],
    ["#.#..", ".#.#.", "..#.#", ".#.#.", "#.#.."],
    ["..#..", ".###.", "#####", ".###.", "..#.."],
    ["#...#", ".#.#.", "..#..", ".#.#.", "#...#"],
    ["#...#", "#...#", "#...#", ".###.", "..#.."],
    [".#.#.", "#####", "#####", ".###.", "..#.."],
    ["..#..", ".##..", "####.", ".##..", "..#.."],
    ["#.#.#", ".###.", "#####", ".###.", "#.#.#"],
    ["..#..", "..#..", "#####", "..#..", "..#.."],
    ["...##", "..##.", ".####", "..##.", ".##.."],
    [".###.", "#...#", "#.#.#", "#...#", ".###."],
    ["..#..", ".#...", "..##.", "...#.", ".#..."],
    [".....", "..#..", ".###.", "#####", ".###."],
    ["..#..", "..#..", "#####", "..#..", "..#.."],
];

fn accent_of(id: i32) -> u32 {
    if id >= U_EVOLVE && id < U_EVOLVE + 4 { return 0xff7acb; }
    if id == U_HEAL { return 0x5ce87a; }
    return if id < 4 { 0xffd166 } else { 0x7ce8ff };
}

fn icon(c: termcade::Canvas&, id: i32, x: i32, y: i32, size: i32, color: u32) {
    for row: i32 in 5 {
        let line = ICONS[id][row];
        for col: i32 in 5 {
            if line[col as i64] == '#' { termcade::fill_rect(c, x + col * size, y + row * size, size, size, pix(color)); }
        }
    }
}

fn card(g: const Game&, c: termcade::Canvas&, index: i32, x: i32, y0: i32) {
    let r .= g.run;
    let id = r.choice[index];
    let selected = r.picked == index;
    let w: i32 = 24;
    let h: i32 = 25;
    let y = if selected { y0 - 1 } else { y0 };
    let accent = accent_of(id);
    let pulse: i32 = if selected { 150 + (if ((c.ms / 180) % 2) == 0 { 60 } else { 0 }) } else { 0 };
    if selected { termcade::fill_rect(c, x - 2, y - 2, w + 4, h + 4, pixa(accent, 90 + pulse / 3)); }
    termcade::fill_rect(c, x - 1, y - 1, w + 2, h + 2, pix(if selected { 0xffffff } else { 0x4a5399 }));
    termcade::fill_rect(c, x, y, w, h, pix(0x0b0e26));
    termcade::fill_rect(c, x, y, w, 3, pix(accent));
    icon(c, id, x + w / 2 - 5, y + 4, 2, accent);
    let name = UP_NAMES[id];
    termcade::label_centered(c, x + w / 2, y + 14, name, label_style(accent, true));
    let level = if id >= U_EVOLVE && id < U_EVOLVE + 4 { 99 } else { r.lv[id] };
    let tag: u8[>..] = if id == U_HEAL { str("HEAL") }
        else if level == 99 { str("EVOLUTION") }
        else if level == 0 { str(if id < 4 { "NEW WEAPON" } else { "NEW STAT" }) }
        else { str("LV ", level, " > ", level + 1) };
    termcade::label_centered(c, x + w / 2, y + 16, tag, label_style(0xffffff, true));
    for line: i32 in 3 {
        termcade::label_centered(c, x + w / 2, y + 18 + line * 2, UP_INFO[id][line], label_style(0x9aa4d6));
    }
    termcade::label(c, x + 1, y, str(index + 1), label_style(0x05060f, true));
}

fn choose_screen(g: const Game&, c: termcade::Canvas&) {
    let r .= g.run;
    termcade::fill_rect(c, 0, 0, c.width, c.height, pixa(0x03040a, 200));
    // The cards are laid out for 80x44 pixels and centred in whatever space there is.
    c.dx += (c.width - VIEW_W) / 2;
    c.dy += (c.height - VIEW_H) / 2;
    termcade::text_px_centered(c, VIEW_W / 2 + 1, 3, "LEVEL UP", pix(0x7a4a00), 2);
    termcade::text_px_centered(c, VIEW_W / 2, 2, "LEVEL UP", pix(0xffd166), 2);
    termcade::label_centered(c, VIEW_W / 2, 13, str("Reached level ", r.level, if r.pending > 1 { str("  ·  ", r.pending, " upgrades waiting") } else { str("") }),
        label_style(0xdde3f5));
    for i: i32 in r.choices { card(g, c, i, 2 + i * 26, 17); }
    termcade::label_centered(c, VIEW_W / 2, 43, "← → choose   Enter pick   or press 1 2 3", label_style(0x9aa4d6));
}

// ---- results ----

fn final_screen(g: const Game&, c: termcade::Canvas&) {
    let r .= g.run;
    let won = r.phase == Phase.Won;
    let t = termcade::tween_t(r.ended);
    termcade::fill_rect(c, 0, 0, c.width, c.height, pixa(0x03040a, (190.0 * min(1.0, t * 2.0)) as! i32));
    if t < 0.25 { return; }
    c.dx += (c.width - VIEW_W) / 2;
    c.dy += (c.height - VIEW_H) / 2;
    let accent: u32 = if won { 0xffd166 } else { 0xff5c7a };
    let x:      i32 = 8;
    let w:      i32 = 64;
    termcade::fill_rect(c, x - 1, 4, w + 2, 36, pix(accent));
    termcade::fill_rect(c, x, 5, w, 34, pix(0x0b0e26));
    termcade::text_px_centered(c, VIEW_W / 2 + 1, 8, if won { "VICTORY" } else { "FALLEN" }, pix(0x3a0f1a), 2);
    termcade::text_px_centered(c, VIEW_W / 2, 7, if won { "VICTORY" } else { "FALLEN" }, pix(accent), 2);
    let center = VIEW_W / 2;
    termcade::label_centered(c, center, 18, str("Survived  ", clock(r.ticks), if won { "  · Crown defeated" } else { "" }), label_style(0xffffff, true));
    termcade::label_centered(c, center, 20, str("Kills  ", r.kills, "     Level  ", r.level), label_style(0xdde3f5));
    let score = run_score(g);
    termcade::label_centered(c, center, 22, str("Score  ", score), label_style(0xffd166, true));
    let best = c.bests[0];
    let best_text: u8[>..] = if best > 0 && best == score { str("NEW BEST") } else { str("Best  ", best) };
    termcade::label_centered(c, center, 24, best_text,
        label_style(if best > 0 && best == score { 0x7ce8ff } else { 0x9aa4d6 }, best > 0 && best == score));
    termcade::label_centered(c, center, 27, "BUILD", label_style(0x6f78a8, true));
    var row: i32 = 29;
    for i in 4 {
        if r.lv[i] == 0 { continue; }
        let evolved = r.lv[i + U_EVOLVE] > 0;
        termcade::label_centered(c, center, row, str(UP_NAMES[i], "  Lv ", r.lv[i], if evolved { str("  > ", UP_NAMES[i + U_EVOLVE]) } else { str("") }),
            label_style(if evolved { 0xff7acb } else { 0xffd166 }, evolved));
        row += 2;
    }
    var stats: u8[>..] = [];
    for i in 4..12 {
        if r.lv[i] > 0 { if stats.len > 0 { stats.append("  "); } stats.append(str(UP_SHORT[i], " ", r.lv[i])); }
    }
    termcade::label_centered(c, center, 35, stats, label_style(0x7ce8ff));
    termcade::label_centered(c, center, 37, "Enter retry    R restart    Esc library", label_style(0xffffff, true));
}

fn draw(g: const Game&, c: termcade::Canvas&) {
    draw_world(g, c);
    if g.run.phase == Phase.Playing {
        hud(g, c);
        boss_bar(g, c);
        banner(g, c);
    }
    if g.run.phase == Phase.Choosing { choose_screen(g, c); }
    if g.run.phase == Phase.Dead || g.run.phase == Phase.Won { final_screen(g, c); }
    termcade::fx_draw_flash(g.fx, c);
}
