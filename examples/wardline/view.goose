namespace wardline;

import .model;
import .field;
import .waves;
import .ui;
import .commands;
import termcade;
import emden;
import math;
import std;

// Drawing. World positions are 1/256 tile; `T` logical pixels make a tile (2 on an 80x24
// terminal up to 5 on a big one), so every coordinate below is a fraction of a tile and bigger
// terminals add detail (barrels, pips, health bars, a wider panel) instead of just bigger pixels.

fn pix(hex: u32) -> termcade::Pixel { return termcade::rgb(hex); }
fn pixa(hex: u32, alpha: i32) -> termcade::Pixel { return termcade::rgba(hex, clamp(alpha, 0, 255) as u8); }
fn lerp_color(a: u32, b: u32, t: i32) -> u32 {
    let m = termcade::mix(pix(a), pix(b), t);
    return ((m.red as u32) << 16) | ((m.green as u32) << 8) | m.blue as u32;
}
fn style(hex: u32, bold: bool = false) -> termcade::Style { return termcade::label_color(hex, bold); }

// Logical pixel of a world coordinate.
fn sx(l: Layout, u: i32) -> f64 { return u * l.t / 256.0; }

fn tile_color(r: const Run&, x: i32, y: i32) -> u32 {
    let terrain = r.terrain[idx(x, y)];
    if terrain == ROCK { return 0x353d6a; }
    if terrain == ZONE { return if x == 0 { 0x123a4a } else { 0x4a3a12 }; }
    return if (x + y) % 2 == 0 { 0x182044 } else { 0x1c2650 };
}

fn draw_floor(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    let t = l.t;
    for y: i32 in FH {
        for x: i32 in FW {
            let color = tile_color(r, x, y);
            termcade::fill_rect(c, x * t, y * t, t, t, pix(color));
            if r.terrain[idx(x, y)] == ROCK && t >= 3 {
                // A boulder: lighter top-left edge and a dark shadow.
                termcade::fill_rect(c, x * t, y * t, t - 1, 1, pix(0x424a76));
                termcade::fill_rect(c, x * t, y * t, 1, t - 1, pix(0x39406a));
                termcade::fill_rect(c, x * t, y * t + t - 1, t, 1, pix(0x1c2038));
            }
        }
    }
    // Gate and keep glow.
    let pulse = ((c.ms / 300) % 2) as i32;
    for y: i32 in GATE_Y0..GATE_Y0 + GATE_H {
        termcade::fill_rect(c, 0, y * t, 1, t, pix(if pulse == 0 { 0x38d6ff } else { 0x2aa6cc }));
        termcade::fill_rect(c, l.fw - 1, y * t, 1, t, pix(if pulse == 0 { 0xffd166 } else { 0xcc9f40 }));
    }
}

// The route enemies walk from the gate: a faint trail of dots that drift toward the keep.
fn draw_route(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    let phase = (c.ms / 120) as i32;
    for y: i32 in FH {
        for x: i32 in FW {
            if !r.field.route[idx(x, y)] { continue; }
            let lit = ((r.field.dist[idx(x, y)] / 10 + phase / 2) % 4) == 0;
            let cx = x * l.t + l.t / 2;
            let cy = y * l.t + l.t / 2;
            termcade::fill_rect(c, cx, cy, 1, 1, pixa(if lit { 0x7ce8ff } else { 0x35527a }, if lit { 190 } else { 110 }));
        }
    }
}

fn draw_tower(c: termcade::Canvas&, l: Layout, row: TowerRow, ms: i64) {
    let t = l.t;
    let tw = row.tower;
    let x = tw.tx * t;
    let y = tw.ty * t;
    let accent = TOWER_COLORS[tw.kind];
    if tw.kind == WALL {
        termcade::fill_rect(c, x, y, t, t, pix(0x50598a));
        if t >= 3 {
            termcade::fill_rect(c, x, y, t, 1, pix(0x7c88bd));
            termcade::fill_rect(c, x, y + t - 1, t, 1, pix(0x343b66));
            termcade::fill_rect(c, x + t / 2, y + 1, 1, t - 2, pix(0x434b78));
        }
        return;
    }
    termcade::fill_rect(c, x, y, t, t, pix(0x1c2447));
    let lit = tw.flash > 0;
    let level_tint = (tw.level - 1) * 28;
    let color = if lit { 0xffffff } else { lerp_color(accent, 0xffffff, level_tint) };
    let cx = x + t / 2.0;
    let cy = y + t / 2.0;
    if tw.level >= 3 { termcade::outline(c, x, y, t, t, pixa(accent, 190)); }
    let r = (0.26 + 0.045 * tw.level) * t;
    match tw.kind {
        BOLT => {
            termcade::fill_circle(c, cx, cy, max(0.6, r), pix(color));
            let bx = cx + tw.aim_x * t * 0.55 / 256.0;
            let by = cy + tw.aim_y * t * 0.55 / 256.0;
            termcade::line_f(c, cx, cy, bx, by, pix(lerp_color(accent, 0xffffff, 160)));
        },
        MORTAR => {
            termcade::fill_circle(c, cx, cy, max(0.7, r * 1.1), pix(color));
            termcade::fill_circle(c, cx, cy, max(0.4, r * 0.5), pix(0x3a1a08));
            if t >= 3 { termcade::line_f(c, cx, cy, cx + tw.aim_x * t * 0.4 / 256.0, cy + tw.aim_y * t * 0.4 / 256.0, pix(0xffd0a0)); }
        },
        FROST => {
            // A crystal: a diamond plus a pulse ring while it charges.
            termcade::fill_ellipse(c, cx, cy, max(0.5, r * 0.8), max(0.7, r * 1.15), pix(color));
            termcade::fill_ellipse(c, cx, cy, max(0.7, r * 1.15), max(0.5, r * 0.8), pix(color));
            if tw.flash > 0 { termcade::ring(c, cx, cy, t * 0.45, pixa(0xbff6ff, 200)); }
        },
        ARC => {
            termcade::fill_circle(c, cx, cy, max(0.6, r), pix(color));
            let flicker = ((ms / 90 + tw.tx * 3 + tw.ty) % 3) as i32;
            if t >= 3 {
                termcade::plot(c, x + (if flicker == 0 { 0 } else { t - 1 }), y + (if flicker == 1 { 0 } else { t - 1 }), pix(0xe8d4ff));
            }
        },
        _ => {
            termcade::fill_circle(c, cx, cy, max(0.6, r), pix(color));
            termcade::line_f(c, cx, cy, cx + tw.aim_x * t * 0.72 / 256.0, cy + tw.aim_y * t * 0.72 / 256.0, pix(0xe8fff4));
            if t >= 4 { termcade::fill_circle(c, cx, cy, max(0.4, r * 0.35), pix(0x0c2a1c)); }
        },
    }
    // Level pips along the bottom edge once tiles are big enough to hold them.
    if t >= 3 {
        for p: i32 in tw.level - 1 { termcade::plot(c, x + 1 + p * 2, y + t - 1, pix(0xffd166)); }
    }
}

fn foe_color(foe: Foe) -> u32 {
    let base = KIND_COLORS[foe.kind];
    if foe.flash > 0 { return 0xffffff; }
    if foe.slow > 0 { return lerp_color(base, 0x6ee7ff, 120); }
    return base;
}

fn draw_foe(c: termcade::Canvas&, l: Layout, body: Body, foe: Foe, ms: i64) {
    let k = KINDS[foe.kind];
    let x = sx(l, body.x);
    var y = sx(l, body.y);
    let radius = max(0.55, k.size / 100.0 * l.t);
    let color = foe_color(foe);
    match foe.kind {
        SWARMER => {
            termcade::fill_circle(c, x, y, radius, pix(color));
        },
        FLYER => {
            termcade::fill_ellipse(c, x + 0.4, y + l.t * 0.5, radius * 0.9, radius * 0.4, pixa(0x000000, 90));
            y -= l.t * 0.15;
            let flap = ((ms / 100 + foe.seed) % 2) as i32;
            termcade::fill_ellipse(c, x, y, radius * (if flap == 0 { 1.5 } else { 1.1 }), radius * (if flap == 0 { 0.55 } else { 0.9 }), pix(color));
            termcade::fill_circle(c, x, y, radius * 0.45, pix(0xe8fbff));
        },
        BRUTE => {
            termcade::fill_circle(c, x, y, radius, pix(lerp_color(color, 0x000000, 90)));
            termcade::fill_circle(c, x, y, radius * 0.78, pix(color));
            termcade::fill_circle(c, x, y, radius * 0.35, pix(0x333b58));
        },
        SPLITTER => {
            termcade::fill_circle(c, x, y, radius, pix(color));
            termcade::fill_circle(c, x - radius * 0.3, y, radius * 0.4, pix(0xe8d4ff));
            termcade::fill_circle(c, x + radius * 0.4, y - radius * 0.2, radius * 0.3, pix(0x4a2a78));
        },
        BOSS => {
            let beat = ((ms / 260) % 2) as i32;
            termcade::fill_circle(c, x, y, radius * 1.1, pix(0x2a0a14));
            termcade::fill_circle(c, x, y, radius, pix(color));
            termcade::fill_circle(c, x, y, radius * 0.65, pix(if foe.flash > 0 { 0xffffff } else { 0x5a1022 }));
            termcade::fill_circle(c, x, y, radius * (0.3 + 0.1 * beat), pix(0xffd166));
            for s: i32 in 6 {
                let a = s * 43 + 5;
                termcade::fill_circle(c, x + cos_a(a) * radius * 1.12 / 1024, y + sin_a(a) * radius * 1.12 / 1024, max(0.5, radius * 0.14), pix(0xffd166));
            }
        },
        _ => {
            termcade::fill_circle(c, x, y, radius, pix(lerp_color(color, 0x000000, 70)));
            termcade::fill_circle(c, x, y, radius * 0.72, pix(color));
        },
    }
    // Health bar for the sturdy ones once they are hurt.
    if foe.hp < foe.max && foe.hp > 0 && (foe.kind == BRUTE || foe.kind == BOSS || foe.kind == SPLITTER) {
        let w = max(3.0, radius * 2.2);
        let by = y - radius - 1.3;
        termcade::fill_rect(c, (x - w / 2) as! i32, by as! i32, w as! i32, 1, pix(0x2a0f1a));
        termcade::fill_rect(c, (x - w / 2) as! i32, by as! i32, max(1, (w * foe.hp / foe.max) as! i32), 1, pix(if foe.kind == BOSS { 0xffd166 } else { 0x5ce87a }));
    }
}

fn draw_foes(g: const Game&, c: termcade::Canvas&, l: Layout) {
    for pass: i32 in 2 {
        var cursor = emden::select<FoeRow>(g.world);
        var row = FoeRow { .. };
        while true {
            let o = emden::next(g.world, cursor, row);
            if o.status != emden::Status.Ok { break; }
            let big = row.foe.kind == BRUTE || row.foe.kind == BOSS || row.foe.kind == SPLITTER;
            if big == (pass == 1) { draw_foe(c, l, row.body, row.foe, c.ms); }
        }
    }
}

fn draw_towers(g: const Game&, c: termcade::Canvas&, l: Layout) {
    var cursor = emden::select<TowerRow>(g.world);
    var row = TowerRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        draw_tower(c, l, row, c.ms);
    }
}

fn draw_effects(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    for i in r.zaps.len {
        let z = r.zaps[i];
        let fade = z.ttl * 255 / max(1, z.total);
        let x0 = sx(l, z.x0);
        let y0 = sx(l, z.y0);
        let x1 = sx(l, z.x1);
        let y1 = sx(l, z.y1);
        termcade::line_f(c, x0, y0, x1, y1, pixa(z.color, fade));
        if z.width > 1 || l.t >= 4 {
            termcade::line_f(c, x0 + 0.5, y0, x1 + 0.5, y1, pixa(z.color, fade * 2 / 3));
            termcade::line_f(c, x0, y0 + 0.5, x1, y1 + 0.5, pixa(0xffffff, fade / 2));
        }
    }
    for i in r.rings.len {
        let ring = r.rings[i];
        termcade::ring(c, sx(l, ring.x), sx(l, ring.y), max(0.6, sx(l, ring.radius)), pixa(ring.color, ring.ttl * 220 / max(1, ring.total)));
    }
}

// Where mortar shells will land, and the range of what the cursor points at.
fn draw_aim(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if row.shot.kind != 1 { continue; }
        termcade::ring(c, sx(l, row.shot.tx), sx(l, row.shot.ty), max(0.8, sx(l, row.shot.radius)), pixa(0xff8a3d, 70 + (row.shot.total - row.shot.life) * 2));
    }
}

fn draw_cursor(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    let t = l.t;
    let x = r.cx * t;
    let y = r.cy * t;
    var tw = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    let has = tower_info(g, r.cx, r.cy, tw);
    var range = 0;
    var color: u32 = 0xffffff;
    if has {
        range = if tw.kind == WALL { 0 } else { tower_range(tw.kind, tw.level) };
    } else if r.pick > 0 {
        range = if r.pick == 1 { 0 } else { tower_range(r.pick - 1, 1) };
        let why = check_place(g, r.pick - 1, r.cx, r.cy);
        color = if why == N_NONE { 0x5ce87a } else { 0xff5c7a };
        termcade::fill_rect(c, x, y, t, t, pixa(color, 70));
    }
    if range > 0 {
        let cx = x + t / 2.0;
        let cy = y + t / 2.0;
        let rr = range * t / 256.0;
        termcade::ring(c, cx, cy, rr, pixa(color, 150));
        termcade::ring(c, cx, cy, rr - 0.6, pixa(color, 60));
    }
    let blink = ((c.ms / 220) % 2) as i32;
    termcade::outline(c, x - 1, y - 1, t + 2, t + 2, pix(if blink == 0 { color } else { lerp_color(color, 0x000000, 80) }));
    // A refused action flashes the tile red.
    if r.bad_t > 0 && r.bad_x >= 0 {
        termcade::fill_rect(c, r.bad_x * t, r.bad_y * t, t, t, pixa(0xff3050, r.bad_t * 9));
        termcade::outline(c, r.bad_x * t - 1, r.bad_y * t - 1, t + 2, t + 2, pix(0xff5c7a));
    }
}

// Projectiles and sparks on the Braille layer: opaque dots only.
fn draw_shots(g: const Game&, c: termcade::Canvas&, l: Layout) {
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        let x = sx(l, row.body.x);
        var y = sx(l, row.body.y);
        if row.shot.kind == 0 {
            termcade::spark(c, x, y, pix(0xfff1a8));
            termcade::spark(c, x - sx(l, row.body.vx) * 0.6, y - sx(l, row.body.vy) * 0.6, pix(0xffc24a));
            termcade::spark(c, x - sx(l, row.body.vx) * 1.2, y - sx(l, row.body.vy) * 1.2, pix(0xb8801f));
        } else {
            let t = (row.shot.total - row.shot.life) as f64 / row.shot.total;
            y -= sin(t * 3.14159) * l.t * 2.2;
            termcade::fill_circle(c, x, y, max(0.5, l.t * 0.2), pix(0xffb36b));
            termcade::spark(c, x, y, pix(0xffffff));
        }
    }
}

fn banner_text(g: const Game&, id: i32) -> u8[>..] {
    let r .= g.run;
    return match id {
        1 => str("WAVE ", r.wave),
        2 => str("BOSS WAVE ", r.wave),
        3 => str("COLOSSUS"),
        4 => str("KEEP HELD"),
        5 => str("WAVE ", r.wave, " CLEARED"),
        6 => str("BREACH"),
        7 => str("OVERRUN"),
        8 => str("COLOSSUS DOWN"),
        _ => str("WARDLINE"),
    };
}

fn banner_color(id: i32) -> u32 {
    return match id { 2, 3, 6, 7 => 0xff5c7a, 4, 8 => 0xffd166, 5 => 0x5ce87a, _ => 0x7ce8ff };
}

fn banner(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    if !termcade::tween_active(r.banner) { return; }
    let tt = termcade::tween_t(r.banner);
    let rise = termcade::ease_out_cubic(min(1.0, tt * 4.0));
    let alpha = if tt > 0.75 { (1.0 - (tt - 0.75) * 4.0) } else { 1.0 };
    if alpha <= 0.0 { return; }
    let size: i32 = if l.t >= 4 { 2 } else { 1 };
    let y = (l.fh / 3) - ((1.0 - rise) * 6.0) as! i32;
    let text = banner_text(g, r.banner_id);
    let cx = l.fw / 2;
    let w = termcade::text_width_px(text, size) + 8;
    if c.backed { termcade::fill_rect(c, cx - w / 2, y - 2, w, 5 * size + 4, pixa(0x05060f, (170 * alpha) as! i32)); }
    else { termcade::fill_rect(c, cx - w / 2, y - 2, w, 5 * size + 4, pix(0x05060f)); }
    termcade::text_px_centered(c, cx + 1, y + 1, text, pix(0x05060f), size);
    termcade::text_px_centered(c, cx, y, text, termcade::fade(c, pixa(banner_color(r.banner_id), (255 * alpha) as! i32)), size);
    let sub: u8[>..] = match r.banner_id {
        9 => str("Build towers to shape the maze. Keep the keep."),
        2 => str("Armored. Bring Mortar and Lance"),
        3 => str("Ground boss. Slow and heavy"),
        5 => str("+", r.wave_pay, " gold"),
        _ => str(""),
    };
    if sub.len > 0 { termcade::label_centered(c, cx, y + 5 * size + 4, sub, style(0xdde3f5)); }
}

// ---- Panel and strip (text on the HUD layer) ----

fn at_row(c: termcade::Canvas&, l: Layout, row: i32, text: const u8[:], st: termcade::Style, indent: i32 = 1) {
    termcade::label(c, l.px + indent, row * 2, text, st);
}

fn at_row_right(c: termcade::Canvas&, l: Layout, row: i32, text: const u8[:], st: termcade::Style) {
    let columns = termcade::text_width(text) as i32;
    termcade::label(c, l.px + l.pw - 1 - (columns + c.scale - 1) / c.scale, row * 2, text, st);
}

fn afford(g: const Game&, cost: i32) -> u32 { return if g.run.gold >= cost { 0xdde3f5 } else { 0x6a7298 }; }

fn stat_line(kind: i32, level: i32) -> u8[>..] {
    let dmg = tower_damage(kind, level);
    let range = tower_range(kind, level) * 10 / U;
    let rate = 600 / max(1, tower_reload(kind, level));
    if kind == FROST { return str("SLOW ", SLOW[level - 1], "%  RNG ", range / 10, ".", range % 10); }
    return str("DMG ", dmg, "  RNG ", range / 10, ".", range % 10, "  ", rate / 10, ".", rate % 10, "/s");
}

fn draw_panel(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    termcade::fill_rect(c, l.px, 0, l.pw, c.height, pix(0x0d1128));
    termcade::fill_rect(c, l.px - 1, 0, 1, c.height, pix(0x2a3366));
    at_row(c, l, ROW_WAVE, str("WAVE ", r.wave, "/", FINAL_WAVE), style(0x7ce8ff, true));
    if r.countdown > 0 { at_row_right(c, l, ROW_WAVE, str("in ", (r.countdown + 59) / 60, "s"), style(0x8a93b8)); }
    at_row(c, l, ROW_GOLD, str("GOLD  ", r.gold), style(0xffd166, true));
    at_row(c, l, ROW_LIVES, str("LIVES ", r.lives), style(if r.lives > 10 { 0x5ce87a } else if r.lives > 4 { 0xffd166 } else { 0xff5c7a }, true));
    // Call the next wave early for a time bonus.
    let can_call = r.countdown > 0;
    termcade::fill_rect(c, l.px + 1, ROW_CALL * 2, l.pw - 2, 2, pix(if can_call { 0x1d3a2a } else { 0x161b38 }));
    let call: u8[>..] = if r.wave >= FINAL_WAVE { str("Final wave") }
        else if can_call { str("[N] CALL +", r.countdown / 30, "g") } else { str("Wave in progress") };
    at_row(c, l, ROW_CALL, call, style(if can_call { 0x8cffb0 } else { 0x6a7298 }, can_call));
    // The build menu: 0 inspects, 1 to 6 pick a tower.
    for i: i32 in TOWER_KINDS + 1 {
        let row = ROW_PICK + i;
        let chosen = r.pick == i;
        if chosen { termcade::fill_rect(c, l.px + 1, row * 2, l.pw - 2, 2, pix(0x232c5c)); }
        if i == 0 {
            at_row(c, l, row, "0  Inspect", style(if chosen { 0xffffff } else { 0x8a93b8 }, chosen));
            continue;
        }
        let kind = i - 1;
        termcade::fill_rect(c, l.px + 3, row * 2, 2, 2, pix(TOWER_COLORS[kind]));
        at_row(c, l, row, str(i, "     ", TOWER_NAMES[kind]), style(if chosen { 0xffffff } else { afford(g, build_cost(kind)) }, chosen));
        at_row_right(c, l, row, str(build_cost(kind), "g"), style(if chosen { 0xffd166 } else { afford(g, build_cost(kind)) }));
    }
    // The tower under the cursor, or the one about to be built.
    var tw = Tower { kind: 0, level: 1, tx: 0, ty: 0 };
    let has = tower_info(g, r.cx, r.cy, tw);
    if has {
        at_row(c, l, ROW_INFO, str(TOWER_NAMES[tw.kind], "  LV ", tw.level, "/", MAX_LEVEL), style(TOWER_COLORS[tw.kind], true));
        at_row(c, l, ROW_INFO + 1, TOWER_ROLES[tw.kind], style(0x8a93b8));
        if tw.kind != WALL {
            at_row(c, l, ROW_INFO + 2, stat_line(tw.kind, tw.level), style(0xdde3f5));
            if tw.level < MAX_LEVEL { at_row(c, l, ROW_INFO + 3, str("NEXT ", stat_line(tw.kind, tw.level + 1)), style(0x6a7298)); }
        }
        let up = upgrade_cost(tw.kind, tw.level);
        let can_up = tw.kind != WALL && tw.level < MAX_LEVEL;
        termcade::fill_rect(c, l.px + 1, ROW_UP * 2, l.pw - 2, 2, pix(if can_up && r.gold >= up { 0x2a3a1d } else { 0x161b38 }));
        let up_text: u8[>..] = if can_up { str("[U] UPGRADE ", up, "g") } else { str("[U] Maxed") };
        at_row(c, l, ROW_UP, up_text, style(if can_up && r.gold >= up { 0xffd166 } else { 0x6a7298 }, true));
        termcade::fill_rect(c, l.px + 1, ROW_SELL * 2, l.pw - 2, 2, pix(0x2a1d28));
        at_row(c, l, ROW_SELL, str("[X] SELL ", sell_value(tw), "g"), style(0xff9a9a, true));
    } else if r.pick > 0 {
        let kind = r.pick - 1;
        at_row(c, l, ROW_INFO, str(TOWER_NAMES[kind], "  ", build_cost(kind), "g"), style(TOWER_COLORS[kind], true));
        at_row(c, l, ROW_INFO + 1, TOWER_ROLES[kind], style(0x8a93b8));
        if kind != WALL { at_row(c, l, ROW_INFO + 2, stat_line(kind, 1), style(0xdde3f5)); }
        if kind == MORTAR { at_row(c, l, ROW_INFO + 3, "Ground only", style(0x6a7298)); }
        if kind == WALL { at_row(c, l, ROW_INFO + 2, "Enemies detour", style(0x6a7298)); }
    } else {
        at_row(c, l, ROW_INFO, "Pick a tower 1-6", style(0x8a93b8));
        at_row(c, l, ROW_INFO + 1, "or click a tile", style(0x6a7298));
    }
}

fn threat_line(w: i32, limit: i32) -> u8[>..] {
    var counts: i32[6] = [0; 6];
    wave_counts(w, counts);
    var text: u8[>..] = [];
    for i: i32 in KIND_COUNT {
        let k = KIND_COUNT - 1 - i;
        if counts[k] == 0 { continue; }
        let piece = if k == BOSS { str("BOSS") } else { str(counts[k], " ", KIND_NAMES[k]) };
        if text.len + piece.len + 2 > limit { break; }
        if text.len > 0 { text.append("  "); }
        text.append(piece);
    }
    return text;
}

fn draw_strip(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    let h = c.height / 2;
    termcade::fill_rect(c, 0, l.fh, l.fw, c.height - l.fh, pix(0x0a0d1e));
    var row = l.below;
    // Messages from the last action.
    if r.note_t > 0 && r.note != N_NONE {
        let good = r.note == N_BUILT || r.note == N_SOLD || r.note == N_UPGRADED || r.note == N_EARLY;
        termcade::label(c, 1, row * 2, NOTES[r.note], style(if good { 0x8cffb0 } else { 0xff7a8a }, true));
    } else {
        termcade::label(c, 1, row * 2, "Space/Enter build or upgrade  U upgrade  X sell  N call wave", style(0x6a7298));
    }
    row++;
    if row < h && r.wave < FINAL_WAVE {
        termcade::label(c, 1, row * 2, str("NEXT ", r.wave + 1, ": ", threat_line(r.wave + 1, l.fw - 12)), style(if is_boss_wave(r.wave + 1) { 0xff7a8a } else { 0xdde3f5 }));
    }
    row++;
    if row < h {
        let foes = foes_alive(g);
        termcade::label(c, 1, row * 2, str("FOES ", foes, "   ROUTE ", r.field.length / 10, " tiles   KILLS ", r.kills), style(0x8a93b8));
    }
    row++;
    if row < h {
        let tip: const u8[:] = match r.pick {
            1 => "Walls are cheap: build them to lengthen the route.",
            2 => "Bolt: rapid fire. Weak against armor.",
            3 => "Mortar: splash on the ground. Cannot hit flyers.",
            4 => "Frost: slows everything in range. Stack with Mortar.",
            5 => "Arc: chains between foes. Great against swarms.",
            6 => "Lance: pierces a line and ignores armor.",
            _ => "Flyers ignore the maze. Never seal the route: it is refused.",
        };
        termcade::label(c, 1, row * 2, tip, style(0x6a7298));
    }
    row++;
    if row < h {
        termcade::label(c, 1, row * 2, "Click a tile to build, right click to inspect, wheel to switch tower.", style(0x4a5280));
    }
}

fn draw_end(g: const Game&, c: termcade::Canvas&, l: Layout) {
    let r .= g.run;
    if r.phase == Phase.Playing || r.ended.time < 20 { return; }
    let won = r.phase == Phase.Won;
    let fade = clamp(((r.ended.time - 20) * 8), 0, 200);
    if c.backed { termcade::fill_rect(c, 0, 0, l.w, c.height, pixa(0x05060f, fade)); }
    else { termcade::dim_other_layers(c, pix(0x05060f), fade); }
    if r.ended.time < 36 { return; }
    let cx = l.fw / 2;
    let y = max(4, l.fh / 2 - 14);
    termcade::fill_rect(c, cx - 30, y - 4, 60, 30, pix(0x0d1128));
    termcade::outline(c, cx - 30, y - 4, 60, 30, pix(if won { 0xffd166 } else { 0xff5c7a }));
    termcade::text_px_centered(c, cx, y, if won { "KEEP HELD" } else { "OVERRUN" }, pix(if won { 0xffd166 } else { 0xff5c7a }), 2);
    termcade::label_centered(c, cx, y + 14, str("Waves cleared ", r.cleared, "   Kills ", r.kills), style(0xdde3f5));
    termcade::label_centered(c, cx, y + 16, str("Towers built ", r.built, "   Lives ", r.lives), style(0xdde3f5));
    termcade::label_centered(c, cx, y + 18, str("Score ", run_score(g)), style(0xffd166, true));
    if c.bests[0] > 0 { termcade::label_centered(c, cx, y + 20, str("Best ", c.bests[0]), style(0x8a93b8)); }
    termcade::label_centered(c, cx, y + 23, "Enter retry   Esc library", style(0x7ce8ff));
}

fn draw(g: const Game&, c: termcade::Canvas&) {
    let l = layout(c.width, c.height);
    let r .= g.run;
    let dx, dy = termcade::shake_offset(g.fx);
    c.dx = dx;
    c.dy = dy;
    let field = termcade::layer(c, 0);
    let sparks = termcade::layer(c, 1);
    var f = field;
    var s = sparks;
    draw_floor(g, f, l);
    draw_route(g, f, l);
    draw_towers(g, f, l);
    draw_foes(g, f, l);
    draw_aim(g, f, l);
    draw_effects(g, f, l);
    if r.phase == Phase.Playing { draw_cursor(g, f, l); }
    termcade::fx_draw_particles(g.fx, s, l.t, l.t, 0.0, 0.5);
    draw_shots(g, s, l);
    c.dx = 0;
    c.dy = 0;
    var hud = termcade::layer(c, 2);
    if r.leak_flash > 0 {
        let a = r.leak_flash * 6;
        termcade::fill_rect(hud, 0, 0, l.fw, 1, pix(lerp_color(0x0a0d1e, 0xff2040, a * 2)));
        termcade::fill_rect(hud, 0, l.fh - 1, l.fw, 1, pix(lerp_color(0x0a0d1e, 0xff2040, a * 2)));
    }
    draw_panel(g, hud, l);
    draw_strip(g, hud, l);
    banner(g, hud, l);
    draw_end(g, hud, l);
}
