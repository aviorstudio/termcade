namespace gloamdeep;

import .build;
import .data;
import .dungeon;
import .items;
import .render;
import .scene;
import .state;
import termcade;
import emden;
import loon;
import math;
import std;

// The status column, message log, pack screen, summary and the top level draw.

const DIM = 0x8a93c8;
const BRIGHT = 0xf4f6ff;

fn lab(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], hex: u32, bold: bool = false) {
    termcade::label(c, x, y, text, termcade::label_color(hex, bold));
}

fn lab_fit(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], hex: u32, limit: i32, bold: bool = false) {
    termcade::label(c, x, y, text_fit(text, limit), termcade::label_color(hex, bold));
}

fn panel(c: termcade::Canvas&, x: i32, y: i32, w: i32, h: i32, border: u32, fill: u32, alpha: i32 = 255) {
    termcade::fill_rect(c, x - 1, y - 1, w + 2, h + 2, tr(border, alpha));
    termcade::fill_rect(c, x, y, w, h, tr(fill, alpha));
}

fn bar(c: termcade::Canvas&, x: i32, y: i32, w: i32, h: i32, value: i32, total: i32, color: u32, trail: i32 = -1) {
    termcade::fill_rect(c, x, y, w, h, termcade::rgb(0x161a2e));
    let t = max(1, total);
    if trail > value { termcade::fill_rect(c, x, y, w * min(trail, t) / t, h, tr(0xffffff, 120)); }
    termcade::fill_rect(c, x, y, w * clamp(value, 0, t) / t, h, termcade::rgb(color));
}

fn status_chip(game: const Game&, which: i32) -> u8[>..] {
    let s = status_of(game, game.player);
    return match which {
        0 => if s.poison > 0 { str("POISON ", s.poison) } else { str("") },
        1 => if s.burn > 0 { str("BURN ", s.burn) } else { str("") },
        2 => if s.haste > 0 { str("HASTE ", s.haste) } else { str("") },
        3 => if s.might > 0 { str("MIGHT ", s.might) } else { str("") },
        4 => if s.skin > 0 { str("STONE ", s.skin) } else { str("") },
        5 => if s.dark > 0 { str("GLOOM ", s.dark) } else { str("") },
        _ => if s.glow > 0 { str("RADIANT ", s.glow) } else { str("") },
    };
}

let status_colors: u32[7] = [0x9bff6a, 0xffa040, 0xffe060, 0xffb347, 0x9aa6b8, 0xb06bff, 0xfff4d8];

fn hud(c: termcade::Canvas&, game: const Game&) {
    let x: i32 = HUD_X + 2;
    termcade::fill_rect(c, HUD_X, 0, WIDTH - HUD_X, HEIGHT, termcade::rgb(0x0b0e1c));
    termcade::fill_rect(c, HUD_X, 0, 1, HEIGHT, termcade::rgb(0x2b3163));
    let h = health_of(game, game.player);
    let inv = inventory_of(game);
    let p = player_pos(game);
    lab(c, x, 0, str("FLOOR ", game.depth, " / ", DEPTHS), 0xffd166, true);
    lab_fit(c, x, 2, floor_names[game.depth - 1], DIM, 22);
    let frac = h.hp * 100 / max(1, h.max);
    let hp_color: u32 = if frac > 55 { 0x4ee27a } else if frac > 28 { 0xffd166 } else { 0xff5060 };
    lab(c, x, 4, str("HEALTH ", h.hp, "/", h.max), if game.hurt > 0 { 0xffffff } else { hp_color }, true);
    bar(c, x, 6, 20, 2, h.hp, h.max, hp_color, game.shown_hp);
    let next = if game.level >= MAX_LEVEL { game.xp } else { xp_levels[game.level] };
    lab(c, x, 8, str("LEVEL ", game.level, "  XP ", game.xp, "/", next), 0x7ce8ff);
    bar(c, x, 10, 20, 1, game.xp - xp_levels[game.level - 1], max(1, next - xp_levels[game.level - 1]), 0x3aa8c8);
    let fighter = fighter_of(game, game.player);
    lab(c, x, 12, str("ARMOR ", fighter.armor, "  GOLD ", game.gold), BRIGHT);
    lab(c, x, 14, str("KILLS ", game.kills, "  TURN ", game.turn), BRIGHT);
    var sx: i32 = x;
    var shown = false;
    for k: i32 in 0..7 {
        let chip = status_chip(game, k);
        if chip.len == 0 { continue; }
        lab(c, sx, 16, chip, status_colors[k], true);
        sx += chip.len as i32 + 1;
        shown = true;
    }
    if !shown { lab(c, x, 16, "HEALTHY", 0x4d5580); }
    termcade::fill_rect(c, x, 19, 20, 1, termcade::rgb(0x2b3163));
    lab(c, x, 20, "W", 0xcfd8e6, true);
    lab(c, x, 22, "A", 0x9fb4d0, true);
    lab(c, x, 24, "L", 0xffd98a, true);
    lab(c, x, 26, "C", 0xff9de2, true);
    let slots = [inv.equip[SLOT_WEAPON], inv.equip[SLOT_ARMOR], inv.equip[SLOT_LANTERN], inv.equip[SLOT_CHARM]];
    for i: i32 in 0..4 {
        let it = slots[i];
        let y = 20 + i * 2;
        if it.kind == 0 { lab(c, x + 2, y, "none", 0x4d5580); continue; }
        let base = item_name(game, it);
        let name: u8[>..] = if it.kind == I_WEAPON { str(base, " ", weapon_defs[it.sub].low + it.plus, "-", weapon_defs[it.sub].high + it.plus) }
            else if it.kind == I_ARMOR { str(base, " ", armor_defs[it.sub].armor + it.plus) }
            else if it.kind == I_LANTERN { str(base, " r", lantern_defs[it.sub].radius) }
            else { str(base) };
        lab_fit(c, x + 2, y, name, item_color(game, it), 21);
    }
    termcade::fill_rect(c, x, 29, 20, 1, termcade::rgb(0x2b3163));
    lab(c, x, 30, "PACK  1-9 use  X open", DIM);
    var line: i32 = 0;
    for i: i32 in 0..PACK {
        let it = inv.slots[i];
        if it.kind == 0 { continue; }
        if line >= 6 { break; }
        let y = 32 + line * 2;
        let count: u8[>..] = if it.count > 1 { str(" x", it.count) } else { str("") };
        lab(c, x, y, str(i + 1), BRIGHT, true);
        lab_fit(c, x + 2, y, str(item_name(game, it), count), item_color(game, it), 21);
        line++;
    }
    if line == 0 { lab(c, x + 2, 32, "empty", 0x4d5580); }
    var filled: i32 = 0;
    for i: i32 in 0..PACK { if inv.slots[i].kind != 0 { filled++; } }
    if filled > 6 { lab(c, x + 2, 42, str("+", filled - 6, " more"), DIM); }
}

fn fade_hex(hex: u32, toward: u32, t: i32) -> u32 {
    let m = termcade::mix(termcade::rgb(hex), termcade::rgb(toward), t);
    return m.red as u32 * 65536 + m.green as u32 * 256 + m.blue;
}

fn message_log(c: termcade::Canvas&, game: const Game&) {
    termcade::fill_rect(c, 0, VIEW_H, HUD_X, HEIGHT - VIEW_H, termcade::rgb(0x0b0e1c));
    termcade::fill_rect(c, 0, VIEW_H, HUD_X, 1, termcade::rgb(0x2b3163));
    let shown = min(game.log_count, 4);
    for k: i32 in 0..shown {
        let line = game.log[game.log_count - shown + k];
        let age = shown - 1 - k;
        let hex: u32 = if age == 0 { line.color } else { fade_hex(line.color, 0x0b0e1c, 100 + age * 36) };
        lab_fit(c, 1, VIEW_H + 2 + k * 2 - (4 - shown) * 0, line.text[..], hex, 54 * c.scale, age == 0);
    }
}

fn banner(c: termcade::Canvas&, game: const Game&) {
    if !termcade::tween_active(game.banner) { return; }
    let t = termcade::tween_t(game.banner);
    let alpha: i32 = if t > 0.7 { ((1.0 - t) / 0.3 * 255.0) as! i32 } else { 255 };
    let rise = (termcade::ease_out_cubic(min(1.0, t * 5.0)) * 6.0) as! i32;
    let text = str("FLOOR ", game.depth);
    let w = termcade::text_width_px(text, 1);
    let cx: i32 = VIEW_W / 2;
    termcade::fill_rect(c, 0, 8 + (6 - rise), VIEW_W, 11, tr(0x05060f, alpha * 160 / 255));
    termcade::text_px(c, cx - w / 2 + 1, 10 + (6 - rise) + 1, text, tr(0x05060f, alpha), 1);
    termcade::text_px(c, cx - w / 2, 10 + (6 - rise), text, tr(0xffd98a, alpha), 1);
    termcade::label_centered(c, cx, 16 + (6 - rise), floor_names[game.depth - 1], termcade::label_color(0xdde3f5));
}

// ---- pack screen ----

fn item_line(game: const Game&, it: ItemData) -> u8[>..] {
    let base = item_name(game, it);
    return if it.count > 1 { str(base, " x", it.count) } else { str(base) };
}

fn pack_screen(c: termcade::Canvas&, game: const Game&) {
    termcade::fill_rect(c, 0, 0, VIEW_W, VIEW_H, tr(0x05060f, 150));
    panel(c, 3, 2, 74, 40, 0x4a5399, 0x0a0d20, 235);
    let inv = inventory_of(game);
    lab(c, 5, 3, "PACK", 0xffd166, true);
    lab(c, 36, 3, "EQUIPPED", 0xffd166, true);
    for i: i32 in 0..PACK {
        let it = inv.slots[i];
        let y = 6 + i * 2;
        let selected = i == game.sel;
        if selected { termcade::fill_rect(c, 4, y, 30, 2, tr(0x2b3163, 255)); }
        lab(c, 5, y, str(if selected { "›" } else { " " }, i + 1), if selected { 0xffd166 } else { DIM }, true);
        if it.kind == 0 { lab(c, 9, y, "empty", 0x4d5580); continue; }
        lab_fit(c, 9, y, item_line(game, it), item_color(game, it), 28, selected);
    }
    let names = ["Weapon", "Armor", "Lantern", "Charm"];
    for i: i32 in 0..4 {
        let it = inv.equip[i];
        let y = 6 + i * 4;
        lab(c, 36, y, names[i], DIM);
        if it.kind == 0 { lab(c, 36, y + 2, "none", 0x4d5580); continue; }
        lab_fit(c, 36, y + 2, item_name(game, it), item_color(game, it), 38, true);
    }
    let f = fighter_of(game, game.player);
    let h = health_of(game, game.player);
    lab(c, 36, 24, str("Damage ", f.low, "-", f.high, "   Armor ", f.armor, "   Health ", h.hp, "/", h.max), BRIGHT);
    let status = status_of(game, game.player);
    let radius = light_radius(inv, status);
    lab(c, 36, 26, str("Light radius ", radius, "   Gold ", game.gold), BRIGHT);
    termcade::fill_rect(c, 5, 31, 70, 1, termcade::rgb(0x2b3163));
    let chosen = inv.slots[game.sel];
    if chosen.kind != 0 {
        lab_fit(c, 5, 33, item_name(game, chosen), item_color(game, chosen), 70, true);
        lab_fit(c, 5, 35, item_note(game, chosen), 0xc9d0f2, 70 * c.scale);
        let verb = if chosen.kind == I_POTION { "drink" } else if chosen.kind == I_SCROLL { "read" } else { "equip" };
        lab(c, 5, 37, str("Space ", verb, "   Right drop   1-9 quick use"), 0xffd166);
    } else {
        lab(c, 5, 33, "Empty slot", DIM);
        lab(c, 5, 35, "Items you pick up appear here. Walk over them to collect.", 0x4d5580);
    }
    lab(c, 5, 39, "Up/Down choose   X or Left close   Using an item takes a turn", DIM);
}

// ---- summary ----

fn summary(c: termcade::Canvas&, game: const Game&) {
    let t = termcade::tween_t(game.ended);
    if t < 0.35 { return; }
    let alpha: i32 = (min(1.0, (t - 0.35) * 3.0) * 235.0) as! i32;
    let won = game.phase == PHASE_WON;
    termcade::fill_rect(c, 0, 0, VIEW_W, VIEW_H, tr(0x05060f, alpha * 150 / 235));
    panel(c, 8, 4, 40, 27, if won { 0xb8a050 } else { 0x7a2a3a }, 0x0a0d20, alpha);
    let accent: u32 = if won { 0xffd166 } else { 0xff6f91 };
    termcade::text_px_centered(c, 28, 8, if won { "VICTORY" } else { "YOU DIED" }, tr(accent, alpha), 1);
    if t < 0.5 { return; }
    termcade::label_centered(c, 28, 15, if won { "The Wickward falls; the lamp burns on." } else { text_fit(game.cause[..], 38) },
        termcade::label_color(accent, true));
    let score = score_of(game);
    for i: i32 in 0..6 {
        let row: u8[>..] = match i {
            0 => str("Floor reached   ", game.depth, " of ", DEPTHS),
            1 => str("Level           ", game.level),
            2 => str("Creatures slain ", game.kills),
            3 => str("Gold            ", game.gold),
            4 => str("Turns taken     ", game.turn),
            _ => str("Score           ", score),
        };
        lab(c, 12, 17 + i * 2, row, if i == 5 { 0xffd166 } else { 0xdde3f5 }, i == 5);
    }
    let best = c.bests[game.mode];
    if best > 0 && score >= best { termcade::label_centered(c, 28, 29, "NEW BEST", termcade::label_color(0x7ce8ff, true)); }
    else if best > 0 { termcade::label_centered(c, 28, 29, str("Best ", best), termcade::label_color(DIM)); }
    termcade::label_centered(c, 28, 32, "Enter new run   Esc library", termcade::label_color(0xffd166, true));
}

// ---- main draw ----

fn draw(game: const Game&, c: termcade::Canvas&) {
    if game.phase == PHASE_TITLE { title_screen(c, game); termcade::fx_draw_flash(game.fx, c); return; }
    let fl = flick(game, c.ms);
    let sx, sy = termcade::shake_offset(game.fx);
    c.dx = sx - game.cam_tx * TILE;
    c.dy = sy - game.cam_ty * TILE;
    draw_tiles(c, game, fl);
    let covered = (game.ui == UI_PACK && game.phase == PHASE_PLAY) || ((game.phase == PHASE_DEAD || game.phase == PHASE_WON) && termcade::tween_t(game.ended) >= 0.35);
    if !covered {
        draw_telegraphs(c, game, c.ms);
        draw_entities(c, game, fl, c.ms);
    }
    draw_bolts(c, game);
    termcade::fx_draw_particles(game.fx, c);
    draw_floaters(c, game);
    c.dx = 0;
    c.dy = 0;
    if game.hurt > 0 {
        let a = game.hurt * 9;
        termcade::fill_rect(c, 0, 0, VIEW_W, 2, tr(0xff2040, a));
        termcade::fill_rect(c, 0, VIEW_H - 2, VIEW_W, 2, tr(0xff2040, a));
        termcade::fill_rect(c, 0, 2, 2, VIEW_H - 4, tr(0xff2040, a));
        termcade::fill_rect(c, VIEW_W - 2, 2, 2, VIEW_H - 4, tr(0xff2040, a));
    }
    if game.depth == DEPTHS || game.phase == PHASE_DEAD {
        // Low health pulse.
    }
    termcade::fx_draw_flash(game.fx, c);
    if game.transition > 0 {
        let alpha: i32 = 255 - abs(game.transition - 18) * 255 / 18;
        termcade::fill_rect(c, 0, 0, VIEW_W, VIEW_H, tr(0x02030a, alpha));
    }
    let packed = game.ui == UI_PACK && game.phase == PHASE_PLAY;
    if packed { pack_screen(c, game); }
    else {
        message_log(c, game);
        hud(c, game);
        banner(c, game);
    }
    if game.phase == PHASE_DEAD || game.phase == PHASE_WON { summary(c, game); }
}
