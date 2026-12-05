namespace cinderwake;

import .model;
import termcade;
import loon;
import math;
import std;

fn hash(n: i64) -> i64 {
    var h = (n * 2654435761 + 40503) & 0x7fffffff;
    h = (h ^ (h >> 13)) * 1274126177 & 0x7fffffff;
    return h ^ (h >> 16);
}

// A stateless looping attract for the Library: the ember circles a cloud of gnats, bolts and a
// dash nova thin the swarm, and a banner pulses. Everything is a function of `ms`.
fn preview(c: termcade::Canvas&, ms: i64) {
    let w = c.width;
    let h = c.height;
    // Sprites stay small; a bigger card gets a wider swarm and more gnats.
    let k = max(1.0, min(w / 40.0, h / 24.0)) * 0.8;
    termcade::gradient(c, 0, 0, w, h, termcade::rgb(0x10153a), termcade::rgb(0x070916));
    for gx: i32 in 0..w / 8 + 1 { termcade::fill_rect(c, gx * 8, 0, 1, h, termcade::rgba(0x3a4590, 34)); }
    for gy: i32 in 0..h / 8 + 1 { termcade::fill_rect(c, 0, gy * 8, w, 1, termcade::rgba(0x3a4590, 34)); }
    let loop_ms: i64 = 6000;
    let t = (ms % loop_ms) as f64 / 1000.0;
    // The ember drifts in a lazy figure eight.
    let cx = w / 2 + (sin(t * 1.05) * (w / 6.0)) as! i32;
    let cy = h / 2 + (sin(t * 2.1) * (h / 6.0)) as! i32;
    let nova = (ms % loop_ms) > 3600 && (ms % loop_ms) < 4300;
    let nova_t = ((ms % loop_ms) - 3600) / 700.0;
    for i: i32 in 90 + ((k - 1.0) * 70.0) as! i32 {
        let hh = hash(i * 7 + 1);
        let angle = (hh % 628) / 100.0 + t * (0.5 + (hh / 7 % 100) / 200.0) * (if hh % 2 == 0 { 1.0 } else { -1.0 });
        let pulse = (t * 0.6 + (hh / 31 % 100) / 100.0) % 1.0;
        var radius = (7.0 + 22.0 * (1.0 - ease_curve(pulse))) * k + (hh / 11 % 5);
        if nova { radius += nova_t * 14.0 * k; }
        let x = cx + (cos(angle) * radius) as! i32;
        let y = cy + (sin(angle) * radius * 0.7) as! i32;
        if x < 0 || y < 0 || x >= w || y >= h { continue; }
        let gnat = termcade::rgb(if hh % 2 == 0 { 0xff5c7a } else { 0xff3c68 });
        if ((ms / 130 + hh) & 1) == 0 {
            termcade::fill_rect(c, x - 1, y, 3, 1, gnat);
            termcade::fill_rect(c, x, y - 1, 1, 3, gnat);
        } else {
            termcade::plot(c, x - 1, y - 1, gnat);
            termcade::plot(c, x + 1, y - 1, gnat);
            termcade::plot(c, x - 1, y + 1, gnat);
            termcade::plot(c, x + 1, y + 1, gnat);
        }
        termcade::plot(c, x, y, termcade::rgb(0xffd0d8));
    }
    // Bolts toward the nearest gnats.
    for k: i32 in 3 {
        let a = t * 3.0 + k * 2.1;
        let flicker = ((ms / 90) + k) % 3;
        if flicker == 0 { continue; }
        let bx = cx + (cos(a) * 12.0 * k) as! i32;
        let by = cy + (sin(a) * 9.0 * k) as! i32;
        termcade::line(c, cx, cy, bx, by, termcade::rgba(0xfff1a8, 200));
        termcade::fill_rect(c, bx, by, 2, 2, termcade::rgb(0xfff7d0));
    }
    // Dash nova.
    if nova {
        let radius = (nova_t * 20.0 * k) as! i32;
        for k: i32 in 40 {
            let a = k * 6;
            termcade::plot(c, cx + cos_a(a) * radius / 1024, cy + sin_a(a) * radius / 1024 * 7 / 10,
                termcade::rgba(0x7ce8ff, ((1.0 - nova_t) * 255.0) as! u8));
        }
    }
    // The ember, with a dark disc so it reads inside the swarm.
    termcade::fill_rect(c, cx - 3, cy - 3, 7, 7, termcade::rgba(0x05060f, 190));
    termcade::fill_rect(c, cx - 2, cy - 2, 5, 5, termcade::rgb(0xeafcff));
    termcade::fill_rect(c, cx - 1, cy - 1, 3, 3, termcade::rgb(0x7ce8ff));
    termcade::plot(c, cx, cy, termcade::rgb(0xffffff));
    // Halo blades.
    for b: i32 in 3 {
        let a = t * 4.0 + b * 2.094;
        let bx = cx + (cos(a) * 8.0 * min(k, 1.6)) as! i32;
        let by = cy + (sin(a) * 6.0 * min(k, 1.6)) as! i32;
        termcade::fill_rect(c, bx - 1, by - 1, 2, 2, termcade::rgb(0xffd166));
    }
    // HUD hint.
    termcade::fill_rect(c, 0, 0, w, 3, termcade::rgba(0x05060f, 170));
    termcade::fill_rect(c, 1, 1, 12, 1, termcade::rgb(0x5ce87a));
    termcade::text_px_centered(c, w / 2 + 8, 0, if ((ms / 800) % 2) == 0 { "SURVIVE" } else { "10 MIN" }, termcade::rgb(0xffd166));
}

fn ease_curve(t: f64) -> f64 { return t * t; }
