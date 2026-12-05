namespace gloamdeep;

import .data;
import .dungeon;
import .render;
import .state;
import termcade;
import loon;
import math;
import std;

// A small stateless attract scene used on the title screen and in the Library preview: a hero
// with a lantern fights a rat and a splitting gloop in a brazier-lit room. Everything is a
// function of the clock, so it loops without any state.

const SCENE_CYCLE = 8200;

struct Source { x: f64, y: f64, radius: f64, color: u32, strength: i32 }

fn scene_light(sources: const Source[:], x: i32, y: i32, channel: i32, ms: i64) -> i32 {
    var total: i32 = 0;
    for s in sources {
        let dx = x + 0.5 - s.x;
        let dy = y + 0.5 - s.y;
        let reach = s.radius * s.radius;
        let d2 = dx * dx + dy * dy;
        if d2 >= reach { continue; }
        var k = (256.0 - d2 * 256.0 / reach) as! i32;
        k = k * k / 256 * s.strength / 256;
        let hex = s.color;
        let part = if channel == 0 { red_of(hex) } else if channel == 1 { green_of(hex) } else { blue_of(hex) };
        total += part * k / 256;
    }
    return total;
}

fn scene_albedo(tx: i32, ty: i32, u: i32, v: i32, tw: i32, th: i32) -> loon::Pixel {
    let n: i32 = (hash((tx * 2 + u) * 131 + (ty * 2 + v) * 977) % 100) as i32;
    if ty == 0 || ty == th - 1 || tx == 0 || tx == tw - 1 {
        let base: i32 = 52 + n / 12;
        return if ty == 0 && v == 0 { px(base + 24, base + 20, base + 38) } else { px(base + 4, base, base + 20) };
    }
    return if (tx + ty) % 2 == 0 && n < 50 { px(104, 96, 88) } else { px(98 + n / 8, 90 + n / 8, 82 + n / 8) };
}

fn scene_actor(c: termcade::Canvas&, kind: i32, size: i32, x: f64, y: f64, lr: i32, lg: i32, lb: i32, flash: i32, face: i32, glyph_ink: bool) {
    let def = monster_defs[kind];
    let wx = x as! i32;
    let wy = y as! i32;
    var body = scaled(def.color, lr, lg, lb);
    var dark = scaled(def.dark, lr, lg, lb);
    if flash > 0 { body = flash_mix(body, flash); dark = flash_mix(dark, flash); }
    if c.scale < 2 {
        draw_chip(c, wx, wy, body);
        termcade::fill_rect(c, wx, wy + 1, 2, 1, dark);
        let g: u8[1] = [if kind == M_GLOOP && size < 2 { 'o' } else { def.glyph }];
        termcade::label(c, wx, wy, g[..], loon::Style { fg: loon::Color.Rgb { 12, 10, 20 }, bold: true, .. });
    } else {
        draw_sprite(c, sprite_of(kind, size), (wx + c.dx) * c.scale, (wy + c.dy) * c.scale, TILE * c.scale, body, dark,
            termcade::lighten(body, 90), px(255, 240, 200), body, face < 0);
    }
}

fn scene_hero(c: termcade::Canvas&, x: f64, y: f64, lunge: f64, flash: i32) {
    let wx = (x + lunge) as! i32;
    let wy = y as! i32;
    let body = flash_mix(px(255, 238, 200), flash);
    if c.scale < 2 {
        draw_chip(c, wx, wy, body);
        termcade::fill_rect(c, wx, wy + 1, 2, 1, px(150, 120, 90));
        let g: u8[1] = ['@'];
        termcade::label(c, wx, y as! i32, g[..], loon::Style { fg: loon::Color.Rgb { 20, 12, 8 }, bold: true, .. });
    } else {
        draw_sprite(c, sprite_player, (wx + c.dx) * c.scale, (wy + c.dy) * c.scale, TILE * c.scale, body, px(150, 120, 90),
            termcade::lighten(body, 60), termcade::rgb(0xffffff), termcade::rgb(0xffc060), false);
    }
}

fn scene_spark(c: termcade::Canvas&, ox: f64, oy: f64, age: f64, seed: i64, color: u32, count: i32) {
    for k: i32 in 0..count {
        let h = hash(seed * 31 + k);
        let angle = (h % 628) / 100.0;
        let speed = 0.5 + (h / 7 % 100) / 80.0;
        let x = ox + cos(angle) * speed * age;
        let y = oy + sin(angle) * speed * age * 0.7 + 0.02 * age * age;
        let alpha = max(0.0, 1.0 - age / 24.0) * 255.0;
        if alpha > 4.0 { termcade::plot(c, x as! i32, y as! i32, tr(if k % 3 == 0 { 0xffffff } else { color }, alpha as! i32)); }
    }
}

// Draw the scene over the whole canvas.
fn scene(c: termcade::Canvas&, ms: i64) {
    let t: i32 = (ms % SCENE_CYCLE) as i32;
    let tw = c.width / 2;
    let th = c.height / 2;
    let hx = (tw / 3) as f64 * 2.0;
    let hy = (th / 2) as f64 * 2.0;
    // Phase A: a rat runs in (0..3000), is struck at 3000. Phase B: a gloop arrives and splits.
    let rat_x = hx + 4.0 + max(0.0, (3000 - t) as f64) * (c.width - hx - 8) / 3000.0;
    let rat_alive = t < 3040;
    let gloop_t = t - 3600;
    let gloop_x = hx + 3.0 + max(0.0, (6900 - t) as f64) * (c.width - hx - 10) / 3300.0;
    var lunge = 0.0;
    var hero_flash: i32 = 0;
    if t >= 2900 && t < 3100 { lunge = if t < 3000 { 1.5 } else { 0.5 }; }
    if (t >= 6800 && t < 7000) || (t >= 7600 && t < 7800) { lunge = 1.5; }
    if t >= 4800 && t < 4900 { hero_flash = 3; }
    let fire = fire_flicker(ms);
    let lantern = lantern_flicker(ms);
    let sources = [
        Source { 3.0 * 2.0 + 1.0, 3.0, 17.0, 0xff9040, fire * 200 / 256 },
        Source { (tw - 4) * 2.0 + 1.0, 3.0, 17.0, 0xff9040, fire * 200 / 256 },
        Source { hx + 1.0, hy + 1.0, 20.0, 0xffc070, lantern },
        Source { hx + 1.0 + lunge * 6.0, hy + 1.0, if (t >= 2900 && t < 3200) || (t >= 6800 && t < 7000) { 28.0 } else { 0.0 }, 0xffe8b0, 120 },
    ];
    for ty: i32 in 0..th {
        for tx: i32 in 0..tw {
            for v: i32 in 0..2 {
                for u: i32 in 0..2 {
                    let x = tx * 2 + u;
                    let y = ty * 2 + v;
                    let base = scene_albedo(tx, ty, u, v, tw, th);
                    let lit = lit_pixel(base, scene_light(sources[..], x, y, 0, ms) + 6, scene_light(sources[..], x, y, 1, ms) + 6,
                        scene_light(sources[..], x, y, 2, ms) + 12);
                    termcade::plot(c, x, y, lit);
                }
            }
        }
    }
    let flame: u32 = if (ms / 90) % 2 == 0 { 0xffb040 } else { 0xff7a30 };
    for i: i32 in 0..2 {
        let bx = if i == 0 { 3 * 2 } else { (tw - 4) * 2 };
        termcade::fill_rect(c, bx, 2, 2, 1, termcade::rgb(flame));
        termcade::fill_rect(c, bx, 3, 2, 1, px(90, 74, 64));
        if c.scale < 2 {
            let g: u8[1] = ['^'];
            termcade::label(c, bx, 2, g[..], loon::Style { fg: loon::Color.Rgb { 0xff, 0xf0, 0xa0 }, bold: true, .. });
        }
        if (ms / 40 + i * 13) % 5 == 0 {
            termcade::plot(c, bx + ((ms / 40 + i) % 2) as i32, 1 - ((ms / 80) % 2) as i32, tr(0xffb040, 200));
        }
    }
    let ground = (th / 2) * 2;
    if rat_alive {
        scene_actor(c, M_RAT, 2, rat_x, ground, 220, 200, 170, if t >= 3000 { 4 } else { 0 }, -1, true);
    }
    if t >= 3040 && t < 3900 { scene_spark(c, rat_x + 1.0, ground + 1.0, (t - 3040) / 38.0, 7, monster_defs[M_RAT].color, 14); }
    if t >= 3600 && t < 6900 {
        scene_actor(c, M_GLOOP, 2, gloop_x, ground, 120, 255, 150, 0, -1, true);
    }
    if t >= 6900 && t < 7900 {
        let spread = min(1.0, (t - 6900) / 350.0) * 3.0;
        scene_actor(c, M_GLOOP, 1, hx + 4.0 + spread, ground - spread * 0.6, 120, 255, 150, if t >= 7600 && t < 7700 { 4 } else { 0 }, -1, true);
        if t < 7640 { scene_actor(c, M_GLOOP, 1, hx + 4.0 + spread, ground + spread * 0.6, 120, 255, 150, 0, -1, true); }
        else { scene_spark(c, hx + 5.0, ground + 2.0, (t - 7640) / 38.0, 21, 0x6fd06a, 12); }
    }
    if t >= 7900 { scene_spark(c, hx + 5.0, ground + 1.0, (t - 7640) / 40.0, 21, 0x6fd06a, 12); }
    scene_hero(c, hx, hy, lunge, hero_flash);
    // Damage numbers.
    if t >= 3000 && t < 3900 {
        let rise = (t - 3000) / 80;
        termcade::text_px(c, rat_x as! i32, ground - 3 - rise, "4", tr(0xffffff, 255 - (t - 3000) / 4));
    }
    if t >= 6800 && t < 7700 {
        let rise = (t - 6800) / 80;
        termcade::text_px(c, (hx + 6.0) as! i32, ground - 3 - rise, "6!", tr(0xffe060, 255 - (t - 6800) / 4));
    }
    if t >= 7600 && t < 8200 {
        let rise = (t - 7600) / 80;
        termcade::text_px(c, (hx + 6.0) as! i32, ground - 3 - rise, "3", tr(0xffffff, 255 - (t - 7600) / 3));
    }
    // Fade between loops.
    if t > SCENE_CYCLE - 300 { termcade::fill_rect(c, 0, 0, c.width, c.height, tr(0x02030a, (t - (SCENE_CYCLE - 300)) * 255 / 300)); }
    if t < 300 { termcade::fill_rect(c, 0, 0, c.width, c.height, tr(0x02030a, 255 - t * 255 / 300)); }
}

// The Library card: the scene without a title.
fn preview(c: termcade::Canvas&, ms: i64) { scene(c, ms); }

fn title_screen(c: termcade::Canvas&, game: const Game&) {
    scene(c, c.ms);
    termcade::fill_rect(c, 0, 0, c.width, 20, tr(0x02030a, 150));
    termcade::fill_rect(c, 0, 24, c.width, 15, tr(0x02030a, 160));
    let title = "GLOAMDEEP";
    let size: i32 = 2;
    let width = termcade::text_width_px(title, size);
    let x0 = c.width / 2 - width / 2;
    for i in title.len {
        let h = hash(i * 17 + (c.ms / 180)) % 23;
        let bright: i32 = if h == 0 { 150 } else { 255 };
        let sway = (sin(c.ms / 300.0 + i * 0.7) * 20.0) as! i32;
        let hue = termcade::mix(termcade::rgb(0xffb040), termcade::rgb(0xffe8a0), 128 + sway * 3);
        let letter = title[i..i + 1];
        termcade::text_px(c, x0 + i as i32 * 4 * size + 1, 5 + 1, letter, tr(0x05060f, 255), size);
        termcade::text_px(c, x0 + i as i32 * 4 * size, 5, letter, px(hue.red * bright / 255, hue.green * bright / 255, hue.blue * bright / 255), size);
    }
    termcade::label_centered(c, c.width / 2, 17, "a lantern, a stair, and nine floors of dark", termcade::label_color(0xc9b8a0));
    let names = ["DESCENT", "FIXED SEED"];
    for i: i32 in 0..2 {
        let on = game.choice == i;
        let y = 26 + i * 4;
        termcade::label_centered(c, c.width / 2, y, str(if on { "› " } else { "  " }, names[i], if on { " ‹" } else { "  " }),
            termcade::label_color(if on { 0xffd166 } else { 0x7a7f9a }, on));
        let best: u8[>..] = if c.bests[i] > 0 { str("best ", c.bests[i]) } else { str("no best yet") };
        let note: u8[>..] = if i == 0 { str("a new dungeon every run") } else { str("the same dungeon each time (seed ", game.seed, ")") };
        termcade::label_centered(c, c.width / 2, y + 2, str(note, " · ", best), termcade::label_color(if on { 0xc9d0f2 } else { 0x4d5580 }));
    }
    termcade::label_centered(c, c.width / 2, 35, "↑ ↓ choose · Enter descend", termcade::label_color(0x8a93c8));
}
