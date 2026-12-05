namespace termcade_splash;

import termcade;
import loon;
import math;
import std;
import os;
import termcade.examples.downstack.game;

// The start-up splash: the TERMCADE letters fly in as pixels and lock together, flash and
// throw sparks, then AVIOR STUDIO fades in below. The final composition holds, gently
// shimmering, until a key is pressed; then the letters glide up and shrink to the Library's own
// title position, so the splash ends exactly where the Library begins.
//
// Every frame is a pure function of the timeline `ms` (time since the splash began, advanced to
// HOLD_MS when a key skips the intro), the Library clock `hue_ms` and the time since the key
// `leave_ms` (negative while holding), with fixed hash seeds, so it can be rendered and
// snapshot-tested at any instant.

const HOLD_MS:  i64 = 2050;
const GLIDE_MS: i64 = 340;
const INK = 0x090b14;
const SHADOW = 0x05060f;
const STUDIO_INK = 0xe6ecff;
const RULE = 0x7d8be0;
const GLOW = 0x1b2257;
const PROMPT_DIM = 0x606aa0;
const PROMPT_BRIGHT = 0xc9d2f5;
const WORD = "TERMCADE";
const FIRST = "AVIOR";
const SECOND = "STUDIO";
const BLOCKS_PER_LETTER = 15;
// Timeline in milliseconds.
const FLY_START:      i64 = 150;
const FLY_STAGGER:    i64 = 500;
const FLY_JITTER:     i64 = 160;
const FLY_DURATION:   i64 = 420;
const LOCK:           i64 = 1250;
const FLASH_MS:       i64 = 380;
const SWEEP_MS:       i64 = 520;
const STUDIO_START:   i64 = 1450;
const STUDIO_FADE:    i64 = 260;
const STUDIO_STAGGER: i64 = 14;
const SHINE_FIRST:    i64 = 1900;
const IDLE_PERIOD:    i64 = 6000;
const SPARKS = 44;

// The Library's smallest full layout; below it the splash is skipped.
fn fits(columns: i32, rows: i32) -> bool { return columns >= 78 && rows >= 22; }

// Whether the splash may play: not disabled by the flag or by TERMCADE_NO_SPLASH.
fn enabled(flag_disabled: bool) -> bool {
    if flag_disabled { return false; }
    var value: u8[>..] = [];
    if env("TERMCADE_NO_SPLASH", value) && value.len > 0 && !(value.len == 1 && value[0] == '0') { return false; }
    return true;
}

fn logo_size(columns: i32, rows: i32) -> i32 {
    return if columns >= 180 && rows >= 50 { 4 } else if columns >= 116 && rows >= 34 { 3 } else { 2 };
}

fn fl(v: i64) -> f64 { return v; }
fn unit(seed: i64) -> f64 { return fl(downstack::hash(seed) % 1000) / 1000.0; }

fn lerp_hex(a: u32, b: u32, t: i32) -> u32 {
    let k = clamp(t, 0, 256) as u32;
    var out: u32 = 0;
    for shift in [16, 8, 0] {
        let x = (a >> shift) & 255;
        let y = (b >> shift) & 255;
        out = out | (((x * (256 - k) + y * k) / 256) << shift);
    }
    return out;
}

fn ease_out(u: f64) -> f64 { let v = 1.0 - clamp(u, 0.0, 1.0); return 1.0 - v * v * v; }
fn smooth(u: f64) -> f64 { let v = clamp(u, 0.0, 1.0); return v * v * (3.0 - 2.0 * v); }

fn on(letter: i32, row: i32, col: i32) -> bool {
    let rows = termcade::font_rows[termcade::glyph_index(WORD[letter])];
    let bits = rows[row] - '0';
    return (bits & (4 >> col)) != 0;
}

fn palette(hue: i64) -> loon::Pixel { return termcade::rgb(downstack::color_of((hue % 7) as i32)); }

// Where a pixel of the logo is when it lands, and when.
struct Logo { size: i32, x: i32, y: i32 }

fn land_time(letter: i32, n: i32) -> i64 {
    return FLY_START + letter * FLY_STAGGER / 7 + downstack::hash(n * 3 + 1) % FLY_JITTER + FLY_DURATION;
}

// A fractional logical rectangle, filled at the layer's own device resolution.
fn block_f(c: termcade::Canvas&, x: f64, y: f64, w: f64, h: f64, color: loon::Pixel) {
    let x0 = termcade::dev_xf(c, x);
    let y0 = termcade::dev_yf(c, y);
    termcade::fill_device(c, x0, y0, max(1, termcade::dev_xf(c, x + w) - x0), max(1, termcade::dev_yf(c, y + h) - y0), color);
}

fn stars(c: termcade::Canvas&, ms: i64, width: i32, height: i32) {
    let fade = min(256, ms * 256 / 350);
    for i: i32 in 90 + (width * height) / 40 {
        let h = downstack::hash(i * 3);
        let level = (if ((ms / 400 + h) % 6) == 0 { 150 } else { 60 }) * fade / 256;
        termcade::plot(c, (h % width) as i32, ((h / 131) % (height * 2)) as i32, termcade::rgba(0xaab4ff, level as u8));
    }
}

// Letters that have landed, with shadow, lit by the lock flash, the sweep and each landing.
fn landed(c: termcade::Canvas&, ms: i64, logo: Logo, hue_shift: i64) {
    let size = logo.size;
    let shadow = max(1, size / 2);
    let width = termcade::text_width_px(WORD, size);
    let since = ms - LOCK;
    let flash = if since >= 0 && since < FLASH_MS { 1.0 - fl(since) / fl(FLASH_MS) } else { 0.0 };
    let sweep_x = if since >= 0 && since < SWEEP_MS { fl(logo.x) - 6.0 + fl(width + 12) * fl(since) / fl(SWEEP_MS) } else { -1000.0 };
    // A soft shimmer crossing the held logo every few seconds.
    let idle = ms - SHINE_FIRST - 400;
    let idle_phase = if idle >= 0 { idle % IDLE_PERIOD } else { 100000 };
    let idle_x = if idle_phase < 1100 { fl(logo.x) - 8.0 + fl(width + 16) * fl(idle_phase) / 1100.0 } else { -1000.0 };
    for pass: i32 in 2 {
        for letter: i32 in 8 {
            for row: i32 in 5 {
                for col: i32 in 3 {
                    if !on(letter, row, col) { continue; }
                    let n = letter * BLOCKS_PER_LETTER + row * 3 + col;
                    let since_land = ms - land_time(letter, n);
                    if since_land < 0 { continue; }
                    let x = logo.x + (letter * 4 + col) * size;
                    let y = logo.y + row * size;
                    if pass == 0 { termcade::fill_rect(c, x + shadow, y + shadow, size, size, termcade::rgb(SHADOW)); continue; }
                    var glow = flash * flash * 190.0;
                    glow = max(glow, 150.0 - abs(fl(x) + fl(size) / 2.0 - sweep_x) * 28.0 / fl(size));
                    glow = max(glow, 80.0 - abs(fl(x) + fl(size) / 2.0 - idle_x) * 12.0 / fl(size));
                    if since_land < 140 { glow = max(glow, 200.0 * (1.0 - fl(since_land) / 140.0)); }
                    termcade::fill_rect(c, x, y, size, size, termcade::lighten(palette(letter + hue_shift), max(0, glow as! i32)));
                }
            }
        }
    }
}

// Pixels still flying in, with short trails. These go on the fine layer.
fn flying(top: termcade::Canvas&, ms: i64, logo: Logo, hue_shift: i64) {
    let size = logo.size;
    let width = termcade::text_width_px(WORD, size);
    for letter: i32 in 8 {
        for row: i32 in 5 {
            for col: i32 in 3 {
                if !on(letter, row, col) { continue; }
                let n = letter * BLOCKS_PER_LETTER + row * 3 + col;
                let land = land_time(letter, n);
                let start = land - FLY_DURATION;
                if ms < start || ms >= land { continue; }
                let tx: f64 = logo.x + (letter * 4 + col) * size;
                let ty: f64 = logo.y + row * size;
                let sx = tx + (unit(n * 3 + 2) - 0.5) * fl(width) * 0.7;
                let sy = max(2.0, ty - (0.3 + unit(n * 5 + 3) * 0.7) * fl(top.height) * 0.42);
                let base = palette(letter + hue_shift);
                for step: i32 in 4 {
                    let at = ms - step * 30;
                    if at < start { break; }
                    let u = fl(at - start) / fl(FLY_DURATION);
                    let e = ease_out(u);
                    let x = sx + (tx - sx) * e;
                    let y = sy + (ty - sy) * e;
                    let arrival = termcade::mix(termcade::rgb(0xdff6ff), base, (u * u * 256.0) as! i32);
                    let tint = termcade::mix(termcade::rgb(INK), arrival, (u * 256.0 * 8.0) as! i32);
                    if step == 0 { block_f(top, x, y, fl(size), fl(size), tint); }
                    else { block_f(top, x + fl(size) * 0.3, y + fl(size) * 0.3, fl(size) * 0.4, fl(size) * 0.4, termcade::mix(tint, termcade::rgb(INK), step * 70)); }
                }
            }
        }
    }
}

// Sparks thrown from the letters as they lock.
fn burst(top: termcade::Canvas&, ms: i64, logo: Logo, hue_shift: i64) {
    let since = ms - LOCK;
    if since < 0 { return; }
    let size = logo.size;
    for k: i32 in SPARKS {
        let life = 520 + downstack::hash(k * 11 + 3) % 480;
        if since >= life { continue; }
        let letter = k % 8;
        let angle = unit(k * 7 + 1) * 6.2831853;
        let speed = (16.0 + unit(k * 13 + 5) * 34.0) * fl(size) / 2.0;
        let p = fl(since) / 1000.0;
        let x = fl(logo.x + (letter * 4 + 1) * size) + 1.5 * fl(size) + cos(angle) * speed * p;
        let y = fl(logo.y) + 2.5 * fl(size) + sin(angle) * speed * p * 0.7 + 22.0 * p * p;
        // Only outside the letters, so a spark never punches a hole in them.
        let inside = x >= fl(logo.x) - 1.0 && x <= fl(logo.x + termcade::text_width_px(WORD, size) + 1)
            && y >= fl(logo.y) - 1.0 && y <= fl(logo.y + 5 * size + 1);
        if inside { continue; }
        let fraction = fl(since) / fl(life);
        let color = termcade::lighten(palette(letter + hue_shift), 120);
        termcade::fill_circle(top, x, y, (0.45 + 0.4 * fl(size) / 4.0) * (1.0 - fraction * fraction), color);
    }
}

fn faded_label(c: termcade::Canvas&, column: i32, y: i32, text: const u8[:], color: u32, amount: i32, bold: bool = false) {
    c.label(column, y, text, termcade::label_color(lerp_hex(INK, color, amount), bold));
}

// "AVIOR STUDIO", letter-spaced wider on bigger terminals.
fn studio_text(columns: i32) -> u8[>..] {
    let gap = if columns >= 180 { 3 } else if columns >= 116 { 2 } else { 1 };
    var out: u8[>..] = [];
    for k in FIRST.len {
        if k > 0 { for g in gap { out.push(' '); } }
        out.push(FIRST[k]);
    }
    for g in gap * 2 + 1 { out.push(' '); }
    for k in SECOND.len {
        if k > 0 { for g in gap { out.push(' '); } }
        out.push(SECOND[k]);
    }
    return out;
}

// Brightness 0..256 of a shimmer crossing `count` letters, once every IDLE_PERIOD from SHINE_FIRST.
fn shine(k: i32, count: i32, ms: i64) -> i32 {
    let t = ms - SHINE_FIRST;
    if t < 0 { return 0; }
    let phase = t % IDLE_PERIOD;
    if phase >= 1000 { return 0; }
    let at = fl(phase) / 1000.0 * fl(count + 8) - 4.0;
    return clamp((256.0 - abs(fl(k) - at) * 70.0) as! i32, 0, 256);
}

// Bigger terminals draw the name in the pixel font, a third to a half of the logo's height.
fn studio_pixels(columns: i32) -> bool { return columns >= 116; }
fn studio_scale(columns: i32) -> i32 { return if columns >= 180 { 2 } else { 1 }; }

fn name_visible(ms: i64, index: i32, out: i32) -> i32 {
    return clamp(((ms - STUDIO_START - index * STUDIO_STAGGER) * 256 / STUDIO_FADE) as! i32, 0, 256) * (256 - out) / 256;
}

// The glow and rules behind the name, and the name itself in pixel mode; drawn before the layers
// are flattened.
fn studio_backdrop(c: termcade::Canvas&, ms: i64, row: i32, out: i32) {
    let pixels = studio_pixels(c.width);
    let scale = studio_scale(c.width);
    let text = if pixels { str("AVIOR STUDIO") } else { studio_text(c.width) };
    let count: i32 = text.len as i32;
    let advance = if pixels { 5 * scale } else { 1 };
    let width = if pixels { count * advance - scale } else { count };
    let height = if pixels { 5 * scale } else { 2 };
    let left = c.width / 2 - width / 2;
    let y = row * 2;
    let reveal = clamp(((ms - STUDIO_START) * 256 / 400) as! i32, 0, 256) * (256 - out) / 256;
    if reveal > 0 {
        let reach = 5 + c.width / 12;
        let half = width / 2 + reach;
        for dx in half {
            let fade = 256 - dx * 256 / half;
            let a = (fade * fade / 256 * reveal / 256 * 40 / 256) as! u8;
            for line: i32 in height {
                termcade::fill_rect(c, c.width / 2 + dx, y + line, 1, 1, termcade::rgba(GLOW, a));
                termcade::fill_rect(c, c.width / 2 - 1 - dx, y + line, 1, 1, termcade::rgba(GLOW, a));
            }
        }
        for k in reach {
            let color = termcade::rgba(RULE, ((256 - k * 256 / reach) * reveal / 256) as! u8);
            termcade::fill_rect(c, left + width + 2 + k, y + height / 2, 1, 1, color);
            termcade::fill_rect(c, left - 3 - k, y + height / 2, 1, 1, color);
        }
    }
    if !pixels { return; }
    var letters: i32 = 0;
    for k in count { if text[k] != ' ' { letters++; } }
    var index: i32 = 0;
    for k in count {
        if text[k] == ' ' { continue; }
        let amount = name_visible(ms, index, out);
        index++;
        if amount <= 0 { continue; }
        let lit = lerp_hex(lerp_hex(INK, STUDIO_INK, amount), 0xffffff, shine(index, letters, ms) * amount / 256);
        termcade::text_px(c, left + k * advance, y, text[k..k + 1], termcade::rgb(lit), scale);
    }
}

// The name as text on smaller terminals, and the prompt.
fn studio(c: termcade::Canvas&, ms: i64, row: i32, out: i32) {
    if !studio_pixels(c.width) {
        let text = studio_text(c.width);
        let count: i32 = text.len as i32;
        let left = c.width / 2 - count / 2;
        var letters: i32 = 0;
        for k in count { if text[k] != ' ' { letters++; } }
        var index: i32 = 0;
        for k in count {
            if text[k] == ' ' { continue; }
            let amount = name_visible(ms, index, out);
            index++;
            if amount <= 0 { continue; }
            let lit = lerp_hex(STUDIO_INK, 0xffffff, shine(index, letters, ms));
            faded_label(c, left + k, row * 2, text[k..k + 1], lit, amount, true);
        }
    }
    // The prompt breathes gently once everything is in.
    let pulse = 0.5 + 0.5 * sin(fl(ms) * 6.2831853 / 2200.0);
    let note = str("Termcade v", termcade::VERSION, "   press any key");
    let amount = clamp(((ms - STUDIO_START - 300) * 256 / 400) as! i32, 0, 256) * (256 - out) / 256;
    if amount > 0 {
        let color = lerp_hex(PROMPT_DIM, PROMPT_BRIGHT, (pulse * 256.0) as! i32);
        c.label_centered(c.width / 2, (c.height - 1) / 2 * 2, note[..], termcade::label_color(lerp_hex(INK, color, amount)));
    }
}

// Draws the splash for the instant `ms` into `frame`.
fn paint(frame: loon::Frame&, scratch: termcade::Scratch&, ms: i64, hue_ms: i64, leave_ms: i64) {
    let width = frame.area.width;
    let height = frame.area.height;
    loon::hide_cursor(frame);
    var base_style = termcade::label_color(0xdde3f5);
    base_style.bg = loon::Color.Rgb { (INK >> 16), ((INK >> 8) & 255), (INK & 255) };
    loon::fill(frame, frame.area, base_style);
    var specs = [termcade::LayerSpec { .. }; termcade::MAX_LAYERS];
    specs[0] = termcade::LayerSpec { loon::SurfaceMode.HalfBlock, 0, 0, 0, 0, 0 };
    specs[1] = termcade::LayerSpec { loon::SurfaceMode.Sextant, 0, 0, 0, 0, 1 };
    let layers = termcade::resolve_layers(specs, 2, width, height, scratch.detail, scratch.auto_detail);
    termcade::begin_layers(layers, termcade::rgb(INK));
    let slot = layers.slots[0];
    let pw, ph = loon::surface_cell_size(slot.mode);
    var c = termcade::Canvas { termcade::layer_surface(0), scratch, 1, width, height * 2, ms, 0, 0, [0; 4], slot.mode, pw, ph, slot.x, slot.y,
        slot.backed, 0, layers };
    var top = termcade::layer(c, 1);
    let separate = layers.slots[1].target == 1;

    let size = logo_size(width, height);
    let content = (5 * size + 1) / 2 + 1 + size + 1;
    let rest = Logo { 2, width / 2 - termcade::text_width_px(WORD, 2) / 2, 2 };
    let home = Logo { size, width / 2 - termcade::text_width_px(WORD, size) / 2, max(rest.y, ((height - content) / 2 - height / 14) * 2) };
    let glide = if leave_ms < 0 { 0.0 } else { smooth(fl(leave_ms) / fl(GLIDE_MS)) };
    let logo = Logo { size - (((size - 2) * glide) + 0.5) as! i32, 0, home.y + ((rest.y - home.y) * glide) as! i32 };
    var placed = logo;
    placed.x = width / 2 - termcade::text_width_px(WORD, placed.size) / 2;
    // The Library cycles the letter colours with its own clock, so match it.
    let hue_shift = hue_ms / 220;

    stars(c, ms, width, height);
    landed(c, ms, placed, hue_shift);
    if separate { landed(top, ms, placed, hue_shift); }
    flying(top, ms, placed, hue_shift);
    burst(top, ms, placed, hue_shift);
    let out = min(256, (glide * 256.0 * 3.0) as! i32);
    let studio_row = (home.y + 5 * size) / 2 + 1 + size;
    studio_backdrop(c, ms, studio_row, out);
    termcade::render_layers(frame, 0, 0, c);
    studio(c, ms, studio_row, out);
    termcade::flush_labels(frame, scratch, 0, 0);
}
