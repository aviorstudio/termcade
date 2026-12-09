import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.3.1";
import emden from "nicodes/emden@v0.2.0";
import os;
import std;

// The drawing facade is only aliases, constants and forwarders: every termcade name is the same
// Loon type or call, so values cross between the two spellings with no conversion.

fn takes_loon_pixel(p: loon::Pixel) -> u8 { return p.red; }
fn takes_termcade_pixel(p: termcade::Pixel) -> u8 { return p.green; }

fn pixels_are_loon_pixels() {
    let a = termcade::Pixel { 10, 20, 30, 40 };
    assert(a.red == 10 && a.green == 20 && a.blue == 30 && a.alpha == 40);
    assert(takes_loon_pixel(a) == 10);
    let b = loon::Pixel { 1, 2, 3, 4 };
    assert(takes_termcade_pixel(b) == 2);
    let c: termcade::Pixel = loon::pixel(0xff8040);
    assert(c.red == 255 && c.green == 128 && c.blue == 64 && c.alpha == 255);
    assert(termcade::pixel(0xff8040) == loon::pixel(0xff8040));
    assert(termcade::pixel_rgba(0x102030, 7) == loon::pixel_rgba(0x102030, 7));
    assert(termcade::rgb(0x102030) == termcade::pixel(0x102030));
}

fn kind(mode: termcade::SurfaceMode) -> i32 {
    // Match arms name the variant bare: the scrutinee's type says which enum it is.
    return match mode {
        FullBlock => 0,
        HalfBlock => 1,
        Quadrant => 2,
        Sextant => 3,
        Octant => 4,
        Braille => 5,
    };
}

fn modes_are_constants() {
    assert(termcade::FULL_BLOCK == loon::SurfaceMode.FullBlock);
    assert(termcade::HALF_BLOCK == loon::SurfaceMode.HalfBlock);
    assert(termcade::QUADRANT == loon::SurfaceMode.Quadrant);
    assert(termcade::SEXTANT == loon::SurfaceMode.Sextant);
    assert(termcade::OCTANT == loon::SurfaceMode.Octant);
    assert(termcade::BRAILLE == loon::SurfaceMode.Braille);
    assert(kind(termcade::FULL_BLOCK) == 0 && kind(termcade::HALF_BLOCK) == 1 && kind(termcade::QUADRANT) == 2);
    assert(kind(termcade::SEXTANT) == 3 && kind(termcade::OCTANT) == 4 && kind(termcade::BRAILLE) == 5);
    assert(kind(loon::SurfaceMode.Braille) == 5);
    let spec = termcade::LayerSpec { mode: termcade::OCTANT, z: 1, .. };
    assert(spec.mode == loon::SurfaceMode.Octant);
    for mode in [termcade::HALF_BLOCK, termcade::QUADRANT, termcade::SEXTANT, termcade::OCTANT, termcade::BRAILLE] {
        let w, h = termcade::surface_cell_size(mode);
        let lw, lh = loon::surface_cell_size(mode);
        assert(w == lw && h == lh);
    }
}

fn colors_and_styles() {
    let rgb = termcade::color_rgb(1, 2, 3);
    let expected_rgb:     loon::Color = loon::Color.Rgb { 1, 2, 3 };
    let expected_indexed: loon::Color = loon::Color.Indexed { 5 };
    let expected_default: loon::Color = loon::Color.Default;
    assert(rgb == expected_rgb);
    assert(termcade::color_indexed(5) == expected_indexed);
    assert(termcade::COLOR_DEFAULT == expected_default);
    let style = termcade::Style { fg: rgb, bold: true, .. };
    let same: loon::Style = style;
    assert(same.bold && same.fg == rgb && same.bg == termcade::COLOR_DEFAULT);
    assert(termcade::label_color(0x010203, true) == loon::Style { fg: rgb, bold: true, .. });
}

fn image_width(image: const termcade::Image&) -> i32 { return image.width; }

fn rects_and_sizes() {
    var image = loon::Image { .. };
    assert(image_width(image) == 0);
    let r = termcade::Rect { 1, 2, 3, 4 };
    let l: loon::Rect = r;
    assert(l.x == 1 && l.y == 2 && l.width == 3 && l.height == 4);
    let size = termcade::TerminalSize { 80, 24 };
    let sl: loon::TerminalSize = size;
    assert(sl.width == 80 && sl.height == 24);
}

fn surfaces_forward() {
    var surface = termcade::Surface { .. };
    assert(termcade::surface_resize(surface, 8, 6));
    let loon_view: loon::Surface& = surface;
    assert(loon_view.width == 8 && loon_view.height == 6);
    termcade::surface_clear(surface, termcade::pixel(0x101010));
    let p0, ok0 = termcade::surface_get(surface, 0, 0);
    assert(ok0 && p0 == termcade::pixel(0x101010));
    let _, outside = termcade::surface_get(surface, 99, 0);
    assert(!outside);
    termcade::surface_draw(surface, 1, 1, termcade::pixel(0xff0000));
    let p1, _ = loon::surface_get(surface, 1, 1);
    assert(p1 == loon::pixel(0xff0000));
    termcade::surface_line(surface, 0, 5, 7, 5, termcade::pixel(0x00ff00));
    let p2, _ = termcade::surface_get(surface, 4, 5);
    assert(p2 == loon::pixel(0x00ff00));
    termcade::surface_fill_rect(surface, termcade::Rect { 2, 2, 2, 2 }, termcade::pixel(0x0000ff));
    let p3, _ = termcade::surface_get(surface, 3, 3);
    assert(p3 == loon::pixel(0x0000ff));
    termcade::surface_clear(surface);
    let p4, _ = loon::surface_get(surface, 3, 3);
    assert(p4 == termcade::Pixel { .. } && p4.alpha == 0);
}

fn text_and_frames() {
    assert(termcade::text_width("abc") == loon::text_width("abc") && termcade::text_width("abc") == 3);
    var frame = termcade::Frame { .. };
    assert(termcade::frame_begin(frame, 10, 4));
    let area: loon::Rect = frame.area;
    assert(area.width == 10 && area.height == 4);
}

fn main() {
    pixels_are_loon_pixels();
    modes_are_constants();
    colors_and_styles();
    rects_and_sizes();
    surfaces_forward();
    text_and_frames();
    print("Draw facade checks passed");
}
