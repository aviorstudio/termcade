namespace termcade;

import loon;
import std;

// The drawing vocabulary of a game, under termcade names so game code never writes `loon::`.
// This module is only a facade. Every type is an alias of the Loon type, so a `termcade::Pixel`
// is a `loon::Pixel` and the two mix freely. Every function forwards one call to Loon.
// A game may still use `loon::` directly; the same values work either way.
//
// Goose resolves enum variants through the enum itself, not through an alias, so
// `termcade::SurfaceMode.Braille` does not exist. Use the constants below instead
// (`termcade::BRAILLE`), which compare with `==` against `Canvas.mode`.

type Pixel = loon::Pixel;
type Style = loon::Style;
type Color = loon::Color;
type Rect = loon::Rect;
type Surface = loon::Surface;
type SurfaceMode = loon::SurfaceMode;
type Image = loon::Image;
type Frame = loon::Frame;
type TerminalSize = loon::TerminalSize;

// The pixel modes of a layer: how many device pixels a terminal cell shows.
let FULL_BLOCK = loon::SurfaceMode.FullBlock;
let HALF_BLOCK = loon::SurfaceMode.HalfBlock;
let QUADRANT = loon::SurfaceMode.Quadrant;
let SEXTANT = loon::SurfaceMode.Sextant;
let OCTANT = loon::SurfaceMode.Octant;
let BRAILLE = loon::SurfaceMode.Braille;

// Colors for a Style. `termcade::label_color` builds the usual truecolor foreground, and
// `color_rgb` and `color_indexed` build a color for a Style written out by hand.
let COLOR_DEFAULT = loon::Color.Default;

fn color_rgb(red: u8, green: u8, blue: u8) -> loon::Color { return loon::Color.Rgb { red, green, blue }; }
fn color_indexed(index: u8) -> loon::Color { return loon::Color.Indexed { index }; }

// An opaque pixel from 0xRRGGBB. `rgb` and `rgba` in canvas.goose are the same calls.
fn pixel(hex: u32) -> loon::Pixel { return loon::pixel(hex); }
fn pixel_rgba(hex: u32, alpha: u8) -> loon::Pixel { return loon::pixel_rgba(hex, alpha); }

// Pixel surfaces: `Canvas.surface` is one. Coordinates are device pixels of that surface.
fn surface_get(surface: const loon::Surface&, x: i32, y: i32) -> loon::Pixel, bool {
    return loon::surface_get(surface, x, y);
}
fn surface_resize(surface: loon::Surface&, width: i32, height: i32) -> bool {
    return loon::surface_resize(surface, width, height);
}
fn surface_draw(surface: loon::Surface&, x: i32, y: i32, color: loon::Pixel) {
    loon::surface_draw(surface, x, y, color);
}
fn surface_line(surface: loon::Surface&, x0: i32, y0: i32, x1: i32, y1: i32, color: loon::Pixel) {
    loon::surface_line(surface, x0, y0, x1, y1, color);
}
fn surface_fill_rect(surface: loon::Surface&, area: loon::Rect, color: loon::Pixel) {
    loon::surface_fill_rect(surface, area, color);
}
fn surface_clear(surface: loon::Surface&, color: loon::Pixel = loon::Pixel { .. }) {
    loon::surface_clear(surface, color);
}

// Display columns a text takes.
fn text_width(text: const u8[:]) -> i64 { return loon::text_width(text); }

// Pixels per terminal cell of a mode, as width and height.
fn surface_cell_size(mode: loon::SurfaceMode) -> i32, i32 { return loon::surface_cell_size(mode); }

// Starts a frame of cells, for native tools that paint the arcade into a Frame directly.
fn frame_begin(frame: loon::Frame&, width: i32, height: i32) -> bool { return loon::begin(frame, width, height); }
