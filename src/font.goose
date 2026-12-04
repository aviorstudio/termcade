namespace termcade;

import .canvas;
import loon;
import std;

// A 3x5 pixel font for digits, capitals and a little punctuation. Each glyph is five
// octal digits, one per row, top to bottom; bit 4 is the left column and bit 1 the right.
const FONT_ORDER = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ:.-+!/%?x ";
let font_rows = [
    "75557", "26227", "71747", "71717", "55711", "74717", "74757", "71222", "75757", "75717",
    "25755", "65656", "34443", "65556", "74647", "74644", "34553", "55755", "72227", "11152",
    "55655", "44447", "57755", "65555", "25552", "65644", "25563", "65655", "34216", "72222",
    "55557", "55552", "55775", "55255", "55222", "71247",
    "02020", "00002", "00700", "02720", "22202", "11244", "51245", "71302", "05250", "00000",
];

const GLYPH_WIDTH = 3;
const GLYPH_HEIGHT = 5;

fn glyph_index(ch: u8) -> i32 {
    let upper = if ch >= 'a' && ch <= 'z' && ch != 'x' { ch - 32 } else { ch };
    for candidate, index in FONT_ORDER { if candidate == upper { return index as i32; } }
    return FONT_ORDER.len as i32 - 1;
}

// Width in logical pixels of `text` at `size` (each font pixel is size x size logical pixels).
fn text_width_px(text: const u8[:], size: i32 = 1) -> i32 {
    return if text.len == 0 { 0 } else { (text.len as i32 * 4 - 1) * size };
}

// Draw text with the pixel font and return its width. `size` multiplies the font pixels.
fn text_px(c: Canvas&, x: i32, y: i32, text: const u8[:], color: loon::Pixel, size: i32 = 1) -> i32 {
    for ch, at in text {
        let index = at as i32;
        let rows = font_rows[glyph_index(ch)];
        for row: i32 in GLYPH_HEIGHT {
            let bits = rows[row as i64] - '0';
            for col: i32 in GLYPH_WIDTH {
                if (bits & (4 >> col)) != 0 {
                    fill_rect(c, x + (index * 4 + col) * size, y + row * size, size, size, color);
                }
            }
        }
    }
    return text_width_px(text, size);
}

// Same, with a one pixel drop shadow for legibility on busy backgrounds.
fn text_px_shadow(c: Canvas&, x: i32, y: i32, text: const u8[:], color: loon::Pixel, shadow: loon::Pixel, size: i32 = 1) -> i32 {
    text_px(c, x + size, y + size, text, shadow, size);
    return text_px(c, x, y, text, color, size);
}

fn text_px_centered(c: Canvas&, center_x: i32, y: i32, text: const u8[:], color: loon::Pixel, size: i32 = 1) {
    text_px(c, center_x - text_width_px(text, size) / 2, y, text, color, size);
}
