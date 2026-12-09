namespace termcade;

import .game;
import loon;
import math;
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
    // The player's pixel detail setting and what Auto means on this terminal.
    detail:      Detail = Detail.Auto,
    auto_detail: Detail = Detail.Quadrant,
    // A short status the host wants shown at the right of the controls row (empty for none).
    sound_note: u8[>..] = [],
    // What the host adds to the run-complete controls, such as "S Submit score · " (empty for nothing).
    finish_hint: u8[>..] = [],
}

// One resolved layer: its mode after the Pixel detail setting, and its cell rectangle inside the
// game area. `backed` layers start opaque; the others start transparent.
struct LayerSlot {
    mode:   loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    x:      i32               = 0,
    y:      i32               = 0,
    w:      i32               = 0,
    h:      i32               = 0,
    z:      i32               = 0,
    backed: bool              = false,
    // The layer whose surface this one draws into. A layer with the same mode and cell rectangle
    // as an earlier one, with nothing between them in z, shares its surface (so a game whose
    // layers all land in one mode, for example under Exact, is drawn exactly like a single canvas).
    target: i32 = 0,
}

// The layers a game declared, resolved for this frame. `count` 0 means the plain single canvas.
struct Layers {
    count: i32                   = 0,
    slots: LayerSlot[MAX_LAYERS] = [LayerSlot { .. }; MAX_LAYERS],
}

// Pixel surfaces for the layers (index 0 to MAX_LAYERS - 1) and one engine overlay used for the
// pause text. They are reused every frame.
var layer_surface_0 = loon::Surface { .. };
var layer_surface_1 = loon::Surface { .. };
var layer_surface_2 = loon::Surface { .. };
var layer_surface_3 = loon::Surface { .. };
var layer_surface_4 = loon::Surface { .. };

const OVERLAY_LAYER = MAX_LAYERS;

fn layer_surface(index: i32) -> loon::Surface& {
    if index == 0 { return layer_surface_0; }
    if index == 1 { return layer_surface_1; }
    if index == 2 { return layer_surface_2; }
    if index == 3 { return layer_surface_3; }
    return layer_surface_4;
}

// What a game draws into. `width` x `height` is the drawable area in logical pixels. For a
// Viewport game that is the whole terminal at one pixel per column and two per row, so it grows
// with the terminal; for a Board game it is the fixed board. All primitives take logical pixels
// and multiply them by `scale` (1 unless a Board game is zoomed); `dx` and `dy` offset
// everything (set them from `shake_offset` for screen shake).
// `ms` is a cosmetic wall clock for animations that are not part of the simulation.
//
// A canvas draws into one layer. The default layer is HalfBlock: `px_w` x `px_h` = 1 x 2 device
// pixels per terminal cell, so a logical pixel is exactly one device pixel. A layer in a finer
// mode has more device pixels per cell (`px_w` x `px_h`: Quadrant 2x2, Sextant 2x3, Octant and
// Braille 2x4) while keeping the same logical coordinates: logical x maps to `px_w` device pixels
// and logical y to `px_h / 2`, so the same world code draws into any layer and lands in the same
// place, just finer. Fractional positions are available through the `_f` helpers and `fill_circle`.
// `fill_device` takes raw device pixels of the layer surface.
//
// A layer with `backed` false starts transparent. Pixels below alpha 128 there are dropped when
// the layer is composited, so draw solid colours on such layers (see `fine` and `solid`).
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
    // Layer description. `mode`, `px_w` and `px_h` are what this layer really got after the
    // Pixel detail setting (a game reads them instead of assuming what it asked for).
    mode: loon::SurfaceMode = loon::SurfaceMode.HalfBlock,
    px_w: i32               = 1,
    px_h: i32               = 2,
    // Cell offset of this layer's surface inside the game area (a layer may cover a sub-area).
    origin_x: i32    = 0,
    origin_y: i32    = 0,
    backed:   bool   = true,
    index:    i32    = 0,
    layers:   Layers = Layers { .. },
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

// Device-pixel rectangle on this layer's surface, ignoring scale and offset. Clipped and alpha-blended.
fn fill_device(c: Canvas&, x: i32, y: i32, w: i32, h: i32, color: loon::Pixel) {
    loon::surface_fill_rect(c.surface, loon::Rect { x, y, w, h }, color);
}

fn floor_div(a: i32, b: i32) -> i32 {
    let q = a / b;
    return if a % b != 0 && ((a < 0) != (b < 0)) { q - 1 } else { q };
}

// Device pixel of a logical coordinate on this layer (the left or top edge of that logical pixel).
fn dev_x(c: Canvas&, x: i32) -> i32 { return (x + c.dx) * c.scale * c.px_w - c.origin_x * c.px_w; }
fn dev_y(c: Canvas&, y: i32) -> i32 { return floor_div((y + c.dy) * c.scale * c.px_h, 2) - c.origin_y * c.px_h; }

// The same for fractional logical coordinates (floor).
fn dev_xf(c: Canvas&, x: f64) -> i32 { return floor_f((x + c.dx) * (c.scale * c.px_w)) - c.origin_x * c.px_w; }
fn dev_yf(c: Canvas&, y: f64) -> i32 { return floor_f((y + c.dy) * (c.scale * c.px_h) / 2.0) - c.origin_y * c.px_h; }

fn floor_f(value: f64) -> i32 {
    let whole = value as! i32;
    return if whole > value { whole - 1 } else { whole };
}

// Whether the layer is finer than HalfBlock in both axes' product (Quadrant, Sextant, Octant, Braille).
fn fine(c: Canvas&) -> bool { return c.px_w * c.px_h > 2; }

// Device pixels one logical pixel spans: horizontally px_w * scale, vertically px_h * scale / 2.
fn device_w(c: Canvas&, logical: i32) -> i32 { return logical * c.scale * c.px_w; }
fn device_h(c: Canvas&, logical: i32) -> i32 { return (logical * c.scale * c.px_h + 1) / 2; }

fn fill_rect(c: Canvas&, x: i32, y: i32, w: i32, h: i32, color: loon::Pixel) {
    // Edges are mapped, not sizes, so neighbouring rectangles never gap or overlap in a finer layer.
    let x0 = dev_x(c, x);
    let y0 = dev_y(c, y);
    var x1 = dev_x(c, x + w);
    var y1 = dev_y(c, y + h);
    if w > 0 && x1 <= x0 { x1 = x0 + 1; }
    if h > 0 && y1 <= y0 { y1 = y0 + 1; }
    fill_device(c, x0, y0, x1 - x0, y1 - y0, color);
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
    let y0 = dev_y(c, y);
    let rows = dev_y(c, y + h) - y0;
    let x0 = dev_x(c, x);
    let cols = dev_x(c, x + w) - x0;
    for row in rows {
        fill_device(c, x0, y0 + row, cols, 1, mix(top, bottom, row * 256 / max(1, rows - 1)));
    }
}

fn line(c: Canvas&, x0: i32, y0: i32, x1: i32, y1: i32, color: loon::Pixel) {
    // Pixel centres, so a line runs through the middle of the logical pixels it joins.
    let hx = (dev_x(c, 1) - dev_x(c, 0)) / 2;
    let hy = (dev_y(c, 1) - dev_y(c, 0)) / 2;
    loon::surface_line(c.surface, dev_x(c, x0) + hx, dev_y(c, y0) + hy, dev_x(c, x1) + hx, dev_y(c, y1) + hy, color);
}

// A line between fractional logical points, drawn at the layer's own device resolution.
fn line_f(c: Canvas&, x0: f64, y0: f64, x1: f64, y1: f64, color: loon::Pixel) {
    loon::surface_line(c.surface, dev_xf(c, x0), dev_yf(c, y0), dev_xf(c, x1), dev_yf(c, y1), color);
}

// Filled ellipse with fractional logical centre and radii. Each device pixel is tested at its
// centre, so it is as round as the layer allows (a finer layer gives a rounder shape).
fn fill_ellipse(c: Canvas&, cx: f64, cy: f64, rx: f64, ry: f64, color: loon::Pixel) {
    if rx <= 0.0 || ry <= 0.0 { return; }
    let fx = (c.scale * c.px_w) as f64;
    let fy = (c.scale * c.px_h) / 2.0;
    let left = dev_xf(c, cx - rx) - 1;
    let right = dev_xf(c, cx + rx) + 1;
    let top = dev_yf(c, cy - ry) - 1;
    let bottom = dev_yf(c, cy + ry) + 1;
    for v in top..bottom + 1 {
        let ly = (v + c.origin_y * c.px_h + 0.5) / fy - c.dy - cy;
        for u in left..right + 1 {
            let lx = (u + c.origin_x * c.px_w + 0.5) / fx - c.dx - cx;
            if (lx * lx) / (rx * rx) + (ly * ly) / (ry * ry) <= 1.0 { loon::surface_draw(c.surface, u, v, color); }
        }
    }
}

// Filled circle in logical units (a logical pixel is square, so it is round on screen).
fn fill_circle(c: Canvas&, cx: f64, cy: f64, r: f64, color: loon::Pixel) { fill_ellipse(c, cx, cy, r, r, color); }

// Circle outline about one device pixel thick.
fn ring(c: Canvas&, cx: f64, cy: f64, r: f64, color: loon::Pixel) {
    let fx = (c.scale * c.px_w) as f64;
    let fy = (c.scale * c.px_h) / 2.0;
    let half = 0.5 / min(fx, fy);
    let left = dev_xf(c, cx - r - 1.0) - 1;
    let right = dev_xf(c, cx + r + 1.0) + 1;
    let top = dev_yf(c, cy - r - 1.0) - 1;
    let bottom = dev_yf(c, cy + r + 1.0) + 1;
    for v in top..bottom + 1 {
        let ly = (v + c.origin_y * c.px_h + 0.5) / fy - c.dy - cy;
        for u in left..right + 1 {
            let lx = (u + c.origin_x * c.px_w + 0.5) / fx - c.dx - cx;
            let d = sqrt(lx * lx + ly * ly);
            if d >= r - half && d <= r + half { loon::surface_draw(c.surface, u, v, color); }
        }
    }
}

// One spark at a fractional logical position: a single device pixel on a finer layer (a dot in
// Braille), a logical pixel otherwise. Use `fade` for colours with transparency.
fn spark(c: Canvas&, x: f64, y: f64, color: loon::Pixel) {
    if fine(c) { fill_device(c, dev_xf(c, x), dev_yf(c, y), 1, 1, color); }
    else { plot(c, floor_f(x), floor_f(y), color); }
}

// Opaque version of a pixel, for layers that drop translucent pixels.
fn solid(p: loon::Pixel) -> loon::Pixel {
    var q = p;
    q.alpha = 255;
    return q;
}

// Blend a translucent colour over a known backdrop into one opaque pixel, for layers that sit
// above others (translucency does not survive layer compositing).
fn over(p: loon::Pixel, backdrop: loon::Pixel) -> loon::Pixel {
    var q = mix(backdrop, p, p.alpha);
    q.alpha = 255;
    return q;
}

// A translucent colour as this canvas can show it: unchanged where the surface has something
// opaque under it (it blends), and on a transparent layer either solid (alpha 128 or more) or
// gone, because such pixels are not blended when layers are composited.
fn fade(c: Canvas&, p: loon::Pixel) -> loon::Pixel {
    if c.backed { return p; }
    var q = p;
    q.alpha = if p.alpha >= 128 { 255 } else { 0 };
    return q;
}

// Move every opaque pixel of the canvas's surface toward `color` by `amount`/256, keeping transparency.
fn dim_surface(surface: loon::Surface&, color: loon::Pixel, amount: i32) {
    for i in surface.pixels.len {
        let p = surface.pixels[i];
        if p.alpha < 128 { continue; }
        var q = mix(p, color, amount);
        q.alpha = p.alpha;
        surface.pixels[i] = q;
    }
}

// Dim every layer except the one `c` draws into, for a pause or a full-screen overlay card drawn on `c`.
fn dim_other_layers(c: Canvas&, color: loon::Pixel, amount: i32) {
    for i in c.layers.count {
        if c.layers.slots[i].target == i && i != c.layers.slots[c.index].target { dim_surface(layer_surface(i), color, amount); }
    }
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

// ---- Layers ----

// Resolve the declared layers for a game area of `cols` x `rows` cells under the Pixel detail
// setting. A layer that would be empty keeps a zero size and is skipped when drawing.
fn resolve_layers(specs: const LayerSpec[MAX_LAYERS], count: i32, cols: i32, rows: i32, detail: Detail,
    auto: Detail) -> Layers {
    var layers = Layers { .. };
    let allowed = resolve_detail(detail, auto);
    layers.count = clamp(count, 0, MAX_LAYERS);
    for i in layers.count {
        let spec = specs[i];
        let x = clamp(if spec.x < 0 { cols + spec.x } else { spec.x }, 0, cols);
        let y = clamp(if spec.y < 0 { rows + spec.y } else { spec.y }, 0, rows);
        let w = clamp(if spec.w <= 0 { cols - x + spec.w } else { min(spec.w, cols - x) }, 0, cols - x);
        let h = clamp(if spec.h <= 0 { rows - y + spec.h } else { min(spec.h, rows - y) }, 0, rows - y);
        layers.slots[i] = LayerSlot { effective_mode(spec.mode, allowed), x, y, w, h, spec.z, false, i };
    }
    // Share surfaces between layers that would be identical, so drawing order stays call order.
    for j in 1..layers.count {
        for i in j {
            let a = layers.slots[i];
            let b = layers.slots[j];
            if a.target != i || a.mode != b.mode || a.x != b.x || a.y != b.y || a.w != b.w || a.h != b.h { continue; }
            var blocked = false;
            for k in layers.count {
                if k == i || k == j { continue; }
                let owner = layers.slots[layers.slots[k].target];
                let after = owner.z > a.z || (owner.z == a.z && layers.slots[k].target > i);
                let before = owner.z < b.z || (owner.z == b.z && layers.slots[k].target < j);
                if layers.slots[k].target != i && after && before { blocked = true; }
            }
            if !blocked { layers.slots[j].target = i; break; }
        }
    }
    // The bottom layer is opaque so translucent drawing on it blends. A Braille layer cannot be
    // opaque (every dot would light), so it stays transparent over the frame's own background.
    var lowest = -1;
    for i in layers.count {
        if layers.slots[i].target != i { continue; }
        if lowest < 0 || layers.slots[i].z < layers.slots[lowest].z { lowest = i; }
    }
    if lowest >= 0 && layers.slots[lowest].mode != loon::SurfaceMode.Braille { layers.slots[lowest].backed = true; }
    for i in layers.count { layers.slots[i].backed = layers.slots[layers.slots[i].target].backed; }
    return layers;
}

// Size and clear the surface of every resolved layer; backed layers are filled with `background`.
fn begin_layers(layers: const Layers&, background: loon::Pixel) {
    for i in layers.count {
        let slot = layers.slots[i];
        if slot.target != i { continue; }
        let surface = layer_surface(i);
        let width, height = loon::surface_size_for(loon::Rect { 0, 0, slot.w, slot.h }, slot.mode);
        loon::surface_resize(surface, width, height);
        loon::surface_clear(surface, if slot.backed { background } else { loon::Pixel { .. } });
    }
}

// The canvas for declared layer `index`. A game's `draw` receives layer 0 and asks for the
// others with this; the canvas shares the logical size, scale, offsets and labels with the
// game's canvas but draws into that layer's own surface at that layer's own density. When the
// canvas has no declared layers (for example a bare test canvas) it returns `c` itself, so game
// code that asks for several layers still draws somewhere sensible.
fn layer(c: Canvas&, index: i32) -> Canvas {
    if c.layers.count == 0 { return Canvas { c.surface, c.scratch, c.scale, c.width, c.height, c.ms, c.dx, c.dy, c.bests,
        c.mode, c.px_w, c.px_h, c.origin_x, c.origin_y, c.backed, c.index, c.layers }; }
    let i = clamp(index, 0, c.layers.count - 1);
    let slot = c.layers.slots[i];
    let pw, ph = loon::surface_cell_size(slot.mode);
    return Canvas { layer_surface(slot.target), c.scratch, c.scale, c.width, c.height, c.ms, c.dx, c.dy, c.bests,
        slot.mode, pw, ph, slot.x, slot.y, slot.backed, i, c.layers };
}

// A canvas for a game area of `columns` cells wide and `device_h` HalfBlock pixel rows tall at
// `scale` (`columns` / `scale` x `device_h` / `scale` logical pixels): the layers are sized and
// cleared and the canvas for layer 0 returned. With no declared layers it is one HalfBlock layer
// on `surface`, cleared to `background`.
fn begin_canvas(info: GameInfo, scratch: Scratch&, surface: loon::Surface&, scale: i32, columns: i32, device_h: i32,
    ms: i64, background: loon::Pixel) -> Canvas {
    let width = columns / scale;
    let height = device_h / scale;
    if info.layer_count == 0 {
        loon::surface_resize(surface, columns, device_h);
        loon::surface_clear(surface, background);
        return Canvas { surface, scratch, scale, width, height, ms, .. };
    }
    let rows = (device_h + 1) / 2;
    let layers = resolve_layers(info.layers, info.layer_count, columns, rows, scratch.detail, scratch.auto_detail);
    begin_layers(layers, background);
    let slot = layers.slots[0];
    let pw, ph = loon::surface_cell_size(slot.mode);
    return Canvas { layer_surface(0), scratch, scale, width, height, ms, 0, 0, [0; 4], slot.mode, pw, ph, slot.x, slot.y,
        slot.backed, 0, layers };
}

// Composite the layers bottom-up into `frame` with the game area's top-left cell at (x0, y0).
// A cell holds one glyph, so a non-transparent cell of an upper layer replaces whatever the
// layers below drew in that cell; only its transparent pixels let the frame's background through
// (the glyph and foreground below are lost). Layers are therefore best used for separate kinds of
// content (backdrop, action, particles) rather than for blending.
fn render_layers(frame: loon::Frame&, x0: i32, y0: i32, c: Canvas&) {
    if c.layers.count == 0 {
        loon::render_surface(frame, loon::Rect { x0, y0, c.surface.width, (c.surface.height + 1) / 2 }, c.surface, loon::SurfaceMode.HalfBlock);
        return;
    }
    var done: bool[MAX_LAYERS] = [false; MAX_LAYERS];
    for _ in c.layers.count {
        var next = -1;
        for i in c.layers.count {
            if !done[i] && (next < 0 || c.layers.slots[i].z < c.layers.slots[next].z) { next = i; }
        }
        done[next] = true;
        let slot = c.layers.slots[next];
        if slot.target != next || slot.w == 0 || slot.h == 0 { continue; }
        loon::render_surface(frame, loon::Rect { x0 + slot.x, y0 + slot.y, slot.w, slot.h }, layer_surface(next as i32), slot.mode);
    }
}

// A canvas over `surface` in one mode covering `columns` x `rows` cells (logical size columns x
// rows * 2, offsets zero), cleared to `background` (transparent keeps the frame under it).
fn mode_canvas(surface: loon::Surface&, scratch: Scratch&, mode: loon::SurfaceMode, columns: i32, rows: i32, ms: i64,
    background: loon::Pixel) -> Canvas {
    let pw, ph = loon::surface_cell_size(mode);
    loon::surface_resize(surface, columns * pw, rows * ph);
    loon::surface_clear(surface, background);
    return Canvas { surface, scratch, 1, columns, rows * 2, ms, 0, 0, [0; 4], mode, pw, ph, 0, 0, background.alpha > 0, 0, Layers { .. } };
}
