namespace termcade;

import loon;
import std;

// A text-layer label queued by a game and written over the rendered pixels.
struct Label {
    column: i32,
    row:    i32,
    start:  i64,
    end:    i64,
    style:  loon::Style,
}

// Reusable buffers owned by the arcade: the text layer and the replay being recorded.
root struct Scratch {
    labels: Label[>..] = [],
    text:   u8[>..]    = [],
    replay: u8[>..]    = [],
}

// What a game draws into. `width` x `height` is the drawable area in logical pixels. For a
// Viewport game that is the whole terminal at one pixel per column and two per row, so it grows
// with the terminal; for a Board game it is the fixed board. All primitives take logical pixels
// and multiply them by `scale` (1 unless a Board game is zoomed); `dx` and `dy` offset
// everything (set them from `shake_offset` for screen shake).
// `ms` is a cosmetic wall clock for animations that are not part of the simulation.
struct Canvas {
    surface: loon::Surface&,
    scratch: Scratch&,
    scale:   i32,
    width:   i32,
    height:  i32,
    ms:      i64 = 0,
    dx:      i32 = 0,
    dy:      i32 = 0,
    // Stored best per category, for menus. Times are ticks for timed categories. Zero is none.
    bests: i64[4] = [0; 4],
}

fn rgb(hex: u32) -> loon::Pixel { return loon::pixel(hex); }
fn rgba(hex: u32, alpha: u8) -> loon::Pixel { return loon::pixel_rgba(hex, alpha); }

// Blend `a` toward `b` by t/256 (0 gives a, 256 gives b). The result is opaque if `a` is.
fn mix(a: loon::Pixel, b: loon::Pixel, t: i32) -> loon::Pixel {
    let k = clamp(t, 0, 256);
    return loon::Pixel {
        ((a.red * (256 - k) + b.red * k) / 256) as u8,
        ((a.green * (256 - k) + b.green * k) / 256) as u8,
        ((a.blue * (256 - k) + b.blue * k) / 256) as u8,
        a.alpha,
    };
}

fn lighten(p: loon::Pixel, t: i32) -> loon::Pixel { return mix(p, loon::pixel(0xffffff), t); }
fn darken(p: loon::Pixel, t: i32) -> loon::Pixel { return mix(p, loon::pixel(0x000000), t); }

// Device-pixel rectangle, ignoring scale and offset. Clipped and alpha-blended.
fn fill_device(c: Canvas&, x: i32, y: i32, w: i32, h: i32, color: loon::Pixel) {
    loon::surface_fill_rect(c.surface, loon::Rect { x, y, w, h }, color);
}

fn fill_rect(c: Canvas&, x: i32, y: i32, w: i32, h: i32, color: loon::Pixel) {
    fill_device(c, (x + c.dx) * c.scale, (y + c.dy) * c.scale, w * c.scale, h * c.scale, color);
}

fn plot(c: Canvas&, x: i32, y: i32, color: loon::Pixel) { fill_rect(c, x, y, 1, 1, color); }

fn clear(c: Canvas&, color: loon::Pixel) { loon::surface_clear(c.surface, color); }

fn outline(c: Canvas&, x: i32, y: i32, w: i32, h: i32, color: loon::Pixel) {
    fill_rect(c, x, y, w, 1, color);
    fill_rect(c, x, y + h - 1, w, 1, color);
    fill_rect(c, x, y + 1, 1, h - 2, color);
    fill_rect(c, x + w - 1, y + 1, 1, h - 2, color);
}

fn gradient(c: Canvas&, x: i32, y: i32, w: i32, h: i32, top: loon::Pixel, bottom: loon::Pixel) {
    let rows = h * c.scale;
    for row in rows {
        fill_device(c, (x + c.dx) * c.scale, (y + c.dy) * c.scale + row, w * c.scale, 1,
            mix(top, bottom, row * 256 / max(1, rows - 1)));
    }
}

fn line(c: Canvas&, x0: i32, y0: i32, x1: i32, y1: i32, color: loon::Pixel) {
    let s = c.scale;
    loon::surface_line(c.surface, (x0 + c.dx) * s + s / 2, (y0 + c.dy) * s + s / 2, (x1 + c.dx) * s + s / 2,
        (y1 + c.dy) * s + s / 2, color);
}

// Draw a parsed image, scaling each of its pixels to `scale` x `scale`.
fn draw_art(c: Canvas&, image: const loon::Image&, x: i32, y: i32, flip_x: bool = false) {
    for iy in image.height {
        for ix in image.width {
            let p = loon::image_pixel(image, if flip_x { image.width - 1 - ix } else { ix }, iy);
            if p.alpha > 0 { fill_rect(c, x + ix, y + iy, 1, 1, p); }
        }
    }
}

// Text layer. Coordinates are logical pixels; one cell is `scale` pixels wide and `scale / 2` tall,
// so label rows land on even logical rows at 1x.
fn label(c: Canvas&, x: i32, y: i32, text: const u8[:], style: loon::Style = loon::Style { .. }) {
    let start = c.scratch.text.len;
    c.scratch.text.append(text);
    c.scratch.labels.push(Label { (x + c.dx) * c.scale, ((y + c.dy) * c.scale) / 2, start, c.scratch.text.len, style });
}

// Same, centered on logical x `center_x`.
fn label_centered(c: Canvas&, center_x: i32, y: i32, text: const u8[:], style: loon::Style = loon::Style { .. }) {
    let start = c.scratch.text.len;
    c.scratch.text.append(text);
    let column = (center_x + c.dx) * c.scale - (loon::text_width(text) as i32) / 2;
    c.scratch.labels.push(Label { column, ((y + c.dy) * c.scale) / 2, start, c.scratch.text.len, style });
}

fn label_color(hex: u32, bold: bool = false) -> loon::Style {
    return loon::Style { fg: loon::Color.Rgb { ((hex >> 16) & 255) as u8, ((hex >> 8) & 255) as u8, (hex & 255) as u8 },
        bold: bold, .. };
}

// Write text one cell per character, keeping the background the pixels already gave each cell.
fn overlay_text(frame: loon::Frame&, x: i32, y: i32, text: const u8[:], style: loon::Style) {
    var column = x;
    var at = 0;
    while at < text.len {
        let lead = text[at];
        let length = if lead < 0x80 { 1 } else if lead < 0xE0 { 2 } else if lead < 0xF0 { 3 } else { 4 };
        let end = min(text.len, at + length);
        let cell, found = loon::cell_at(frame, column, y);
        var painted = style;
        if found { painted.bg = cell.style.bg; }
        loon::text(frame, frame.area, column, y, text[at..end], painted);
        column++;
        at = end;
    }
}

fn flush_labels(frame: loon::Frame&, scratch: Scratch&, origin_x: i32, origin_y: i32) {
    for label in scratch.labels {
        overlay_text(frame, origin_x + label.column, origin_y + label.row, scratch.text[label.start..label.end], label.style);
    }
    scratch.labels.clear();
    scratch.text.clear();
}
