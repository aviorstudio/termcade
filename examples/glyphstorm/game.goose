namespace glyphstorm;

import .rules;
import termcade;
import math;
import std;

// Presentation for Glyphstorm. The simulation field is 80 pixels wide (WIDTH) and 39 tall;
// the smallest terminal is 80x24 (the top row is the HUD, the bottom two rows are the lock
// readout and hints). A bigger terminal is not zoomed: the view lays the same field out over
// more pixels (positions get finer, sprites stay 1x) and words are text-layer cells, so
// they stay crisp at every size.

// Sound cues the game reports each step (see `termcade::cue`). `arg` is noted where used.
// A correct letter, kept quiet because it is typed fast.
const CUE_HIT = 1;
const CUE_MISS = 2;
// A word was targeted.
const CUE_LOCK = 3;
// arg: word length. The boss and bigger enemies use CUE_KILL_BIG.
const CUE_KILL = 4;
const CUE_KILL_BIG = 5;
const CUE_SHIELD = 6;
// arg: hull points lost.
const CUE_DAMAGE = 7;
// arg: the wave number.
const CUE_WAVE = 8;
const CUE_BOSS = 9;
const CUE_CLEAR = 10;
// arg: the power-up kind.
const CUE_POWER = 11;
// arg: the new multiplier tier.
const CUE_TIER = 12;
const CUE_OVER = 13;

const POPS = 24;
const BEAMS = 10;

struct Pop { x: i32 = 0, y: i32 = 0, vy: i32 = 0, life: i32 = 0, total: i32 = 1, text: u8[8] = [0; 8], len: i32 = 0, color: u32 = 0 }
struct Beam { x0: i32 = 0, y0: i32 = 0, x1: i32 = 0, y1: i32 = 0, life: i32 = 0, total: i32 = 1, color: u32 = 0xffffff }

struct Game {
    core:        Core,
    fx:          termcade::Fx,
    clock:       i64      = 0,
    pops:        Pop[24]  = [Pop { .. }; 24],
    pop_next:    i32      = 0,
    beams:       Beam[10] = [Beam { .. }; 10],
    beam_next:   i32      = 0,
    banner:      termcade::Tween,
    banner_kind: i32    = 0,
    banner_text: u8[16] = [0; 16],
    banner_len:  i32    = 0,
    banner_note: i32    = 0,
    recoil:      termcade::Tween,
    hurt:        termcade::Tween,
    miss:        termcade::Tween,
    tier:        termcade::Tween,
    ended:       termcade::Tween,
    power:       termcade::Tween,
    power_kind:  i32 = 0,
    shown:       i64 = 0,
    last_tier:   i32 = 1,
    aim:         i32 = 40,
    aim_y:       i32 = 20,
}

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Glyphstorm",
        controls: "a-z Type words · Tab/Backspace Release lock · Enter Continue",
        width:    WIDTH, height: HEIGHT, id: "glyphstorm", layer_count: 2,
        // The scene (gradient, wall, ship sprites, words, HUD) stays exact HalfBlock. Beams,
        // impact flashes, the lock-on reticle and sparks go to a Sextant layer above it, where
        // lines and circles are far crisper. Under Exact both share one surface.
        layers: [termcade::LayerSpec { mode: termcade::HALF_BLOCK, z: 0, .. },
            termcade::LayerSpec { mode: termcade::SEXTANT, z: 1, .. }, termcade::LayerSpec { .. }, termcade::LayerSpec { .. }] };
}

fn create(seed: u64, owner: u64) -> Game {
    return Game { core: core_new(seed), fx: termcade::fx_create(seed, owner), banner: termcade::Tween { .. },
        recoil: termcade::Tween { .. }, hurt: termcade::Tween { .. }, miss: termcade::Tween { .. },
        tier: termcade::Tween { .. }, ended: termcade::Tween { .. }, power: termcade::Tween { .. }, .. };
}

fn reset(game: Game&, seed: u64, owner: u64) {
    game.core = core_new(seed);
    termcade::fx_reset(game.fx, seed, owner);
    clear_effects(game);
}

fn clear_effects(game: Game&) {
    game.pops = [Pop { .. }; 24];
    game.beams = [Beam { .. }; 10];
    game.banner = termcade::Tween { .. };
    game.recoil = termcade::Tween { .. };
    game.hurt = termcade::Tween { .. };
    game.miss = termcade::Tween { .. };
    game.tier = termcade::Tween { .. };
    game.ended = termcade::Tween { .. };
    game.power = termcade::Tween { .. };
    game.shown = 0;
    game.last_tier = 1;
    game.banner_kind = 0;
}

// ---- palette ----

let kind_colors:  u32[10] = [0x4ee1e8, 0x7be495, 0xffb347, 0xc084fc, 0x7aa2ff, 0xff6f91, 0xff4d6d, 0xffe28a, 0xe58cff, 0xffd166];
let power_colors: u32[3]  = [0x8fe9ff, 0xfff1a8, 0x6dffb0];
let power_names = ["STASIS", "NOVA", "MEND"];
const INK = 0x05060f;
const DIM = 0x8a93c8;

fn kind_color(kind: i64) -> u32 { return kind_colors[kind]; }

fn hex_of(p: termcade::Pixel) -> u32 { return (p.red as u32) * 65536 + (p.green as u32) * 256 + p.blue; }

fn mix_hex(a: u32, b: u32, t: i32) -> u32 { return hex_of(termcade::mix(termcade::rgb(a), termcade::rgb(b), t)); }

// ---- effects ----

fn burst(game: Game&, x: f64, y: f64, color: u32, count: i32, speed: f64, life: i32 = 34) {
    termcade::fx_emit(game.fx, x, y, termcade::Burst { count: count, color: color, color2: 0xffffff, speed: speed,
        life: life, gravity: 0.025, drag: 0.95, .. });
}

fn pop_text(game: Game&, x: i32, y: i32, text: const u8[:], color: u32, vy: i32 = -3, life: i32 = 34) {
    var p = Pop { x: clamp(x, 6, 74) * 16, y: max(y, TOP + 3) * 16, vy: vy, life: life, total: life, color: color, .. };
    for byte in text { if p.len < 8 { p.text[p.len] = byte; p.len++; } }
    game.pops[game.pop_next] = p;
    game.pop_next = (game.pop_next + 1) % POPS;
}

fn add_beam(game: Game&, x1: i32, y1: i32, color: u32) {
    game.beams[game.beam_next] = Beam { 40, 31, x1, y1, 7, 7, color };
    game.beam_next = (game.beam_next + 1) % BEAMS;
}

fn show_banner(game: Game&, kind: i32, text: const u8[:], ticks: i32, note: i32 = 0) {
    game.banner_kind = kind;
    game.banner_len = 0;
    for byte in text { if game.banner_len < 16 { game.banner_text[game.banner_len] = byte; game.banner_len++; } }
    game.banner_note = note;
    termcade::tween_start(game.banner, ticks);
}

fn react(game: Game&) {
    let core = game.core;
    for i in core.event_count {
        let e = core.events[i];
        let color = if e.kind == Ev.Power { power_colors[e.a % 3] } else { kind_color(clamp(e.a, 0, 9)) };
        match e.kind {
            Lock => {
                termcade::cue(CUE_LOCK);
                game.aim = e.x;
                game.aim_y = e.y;
                burst(game, e.x, e.y, color, 8, 0.6, 20);
            },
            Hit => {
                termcade::cue(CUE_HIT);
                game.aim = e.x;
                game.aim_y = e.y;
                add_beam(game, e.x, e.y, color);
                termcade::tween_start(game.recoil, 6);
                burst(game, e.x, e.y + 4.0, color, 7, 0.7, 26);
                if e.b >= 'a' && e.b <= 'z' { pop_text(game, e.x, e.y + 2, [e.b as! u8], color, -4, 26); }
            },
            Miss => {
                termcade::cue(CUE_MISS);
                termcade::tween_start(game.miss, 16);
                termcade::fx_shake(game.fx, 0.9, 7);
                burst(game, e.x, e.y, 0xff4d6d, 8, 0.8, 22);
                if e.b >= 'a' && e.b <= 'z' { pop_text(game, e.x, e.y + 3, [e.b as! u8], 0xff4d6d, 4, 22); }
            },
            Kill => {
                let big = e.a == 6 || e.a == 2;
                termcade::cue(if big { CUE_KILL_BIG } else { CUE_KILL }, e.b);
                burst(game, e.x, e.y, color, 14 + e.b * 3, if big { 1.5 } else { 1.0 }, 44);
                termcade::fx_emit(game.fx, e.x, e.y, termcade::Burst { count: 14, color: 0xffffff, color2: color, speed: 1.9, scatter: 0.1,
                    life: 16, drag: 0.9, .. });
                if e.a == 9 { burst(game, e.x, e.y, 0xffffff, 20, 1.6, 40); }
                else if e.a == 6 {
                    termcade::fx_shake(game.fx, 3.0, 26);
                    termcade::fx_flash(game.fx, 0xffffff, 120, 18);
                    for k in 4 { burst(game, e.x, e.y, kind_color(k + 1), 24, 1.8, 60); }
                } else if e.a == 2 || e.a == 5 { termcade::fx_shake(game.fx, 1.2, 10); }
                else { termcade::fx_shake(game.fx, 0.4, 4); }
                if e.a != 9 && e.a != 7 { pop_text(game, e.x, e.y - 3, str("+", e.b * 10), 0xfff1a8, -3, 40); }
            },
            Shield => {
                termcade::cue(CUE_SHIELD);
                burst(game, e.x, e.y, 0x7aa2ff, 18, 1.4, 30);
                termcade::fx_flash(game.fx, 0x7aa2ff, 50, 10);
                pop_text(game, e.x, e.y - 4, "BREAK", 0x7aa2ff, -3, 30);
            },
            Split => { burst(game, e.x, e.y, 0xc084fc, 20, 1.3, 36); },
            Damage => {
                termcade::cue(CUE_DAMAGE, e.a);
                termcade::tween_start(game.hurt, 36);
                termcade::fx_shake(game.fx, 1.5 + e.a, 24);
                termcade::fx_flash(game.fx, 0xff4d6d, 100 + e.a * 25, 18);
                burst(game, e.x, e.y, 0xff8c42, 26 + e.a * 8, 1.6, 40);
                burst(game, e.x, e.y, 0xff4d6d, 16, 1.2, 30);
                pop_text(game, e.x, e.y - 3, str("-", e.a), 0xff4d6d, -4, 40);
            },
            WaveStart => {
                termcade::cue(CUE_WAVE, e.a);
                let notes: i32[6] = [1, 2, 3, 4, 4, 5];
                show_banner(game, 1, str("WAVE ", e.a), 100, notes[clamp(e.a - 1, 0, 5)]);
                termcade::fx_flash(game.fx, 0x7ce8ff, 50, 14);
            },
            Boss => {
                termcade::cue(CUE_BOSS);
                show_banner(game, 2, "BOSS", 90);
                termcade::fx_shake(game.fx, 2.0, 30);
                termcade::fx_flash(game.fx, 0xff4d6d, 90, 20);
            },
            WaveClear => {
                termcade::cue(CUE_CLEAR);
                show_banner(game, 3, "WAVE CLEAR", 110);
                termcade::fx_flash(game.fx, 0xffffff, 110, 22);
                for k in 5 {
                    termcade::fx_emit_rect(game.fx, 8.0, 12.0, 64.0, 6.0, termcade::Burst { count: 26, color: kind_color(k), color2: 0xffffff,
                        speed: 1.0, life: 70, gravity: 0.03, angle: 1.5708, arc: 2.6, .. });
                }
            },
            Power => {
                if e.b == 1 {
                    termcade::cue(CUE_POWER, e.a);
                    game.power_kind = e.a;
                    termcade::tween_start(game.power, 70);
                    termcade::fx_flash(game.fx, power_colors[e.a % 3], 120, 20);
                    if e.a == POWER_NOVA {
                        termcade::fx_shake(game.fx, 3.0, 30);
                        for k in 3 { burst(game, 40.0, 32.0, 0xfff1a8, 30, 2.4 + k * 0.8, 50); }
                    } else if e.a == POWER_MEND {
                        termcade::fx_emit_rect(game.fx, 0.0, 34.0, 80.0, 3.0, termcade::Burst { count: 50, color: 0x6dffb0, color2: 0xffffff,
                            speed: 0.8, life: 50, gravity: -0.03, angle: -1.5708, arc: 1.2, .. });
                    } else {
                        termcade::fx_emit_rect(game.fx, 0.0, 4.0, 80.0, 30.0, termcade::Burst { count: 60, color: 0x8fe9ff, color2: 0xffffff,
                            speed: 0.3, life: 60, .. });
                    }
                }
            },
            Fire => { burst(game, e.x, e.y + 2.0, 0xffe28a, 6, 0.5, 18); },
            Start => {
                termcade::fx_flash(game.fx, 0x7ce8ff, 60, 14);
                game.ended = termcade::Tween { .. };
                game.hurt = termcade::Tween { .. };
                game.pops = [Pop { .. }; 24];
                game.shown = 0;
                game.last_tier = 1;
            },
            Over => {
                termcade::cue(CUE_OVER);
                termcade::tween_start(game.ended, 70);
                termcade::fx_shake(game.fx, 3.0, 40);
                termcade::fx_flash(game.fx, 0xff4d6d, 140, 30);
                for k in 5 { burst(game, 40.0, 33.0, kind_color(k + 1), 40, 2.2, 70); }
            },
            _ => {},
        }
    }
    let tier = multiplier(core.streak);
    if tier > game.last_tier {
        termcade::cue(CUE_TIER, tier);
        termcade::tween_start(game.tier, 30);
        pop_text(game, 40, 28, str("x", tier), 0xffd166, -3, 40);
        termcade::fx_flash(game.fx, 0xffd166, 50, 10);
    }
    game.last_tier = tier;
}

fn step(game: Game&, input: termcade::Input) {
    game.clock++;
    // The last kill of a wave plays in slow motion: only every third tick advances.
    if game.core.phase == Phase.Clearing && game.clock % 3 != 0 { return; }
    // Hit-stop holds the particles too, but the rules keep reading keystrokes.
    if game.core.hitstop == 0 { termcade::fx_update(game.fx); }
    termcade::tween_tick(game.banner);
    termcade::tween_tick(game.recoil);
    termcade::tween_tick(game.hurt);
    termcade::tween_tick(game.miss);
    termcade::tween_tick(game.tier);
    termcade::tween_tick(game.ended);
    termcade::tween_tick(game.power);
    for i in POPS {
        if game.pops[i].life > 0 { game.pops[i].life--; game.pops[i].y += game.pops[i].vy; }
    }
    for i in BEAMS { if game.beams[i].life > 0 { game.beams[i].life--; } }
    core_step(game.core, input);
    react(game);
    let target = game.core.score;
    if game.shown < target { game.shown += max(1, (target - game.shown) / 5); }
    if game.shown > target { game.shown = target; }
}

fn result(game: const Game&) -> termcade::Result {
    return termcade::Result { score: game.core.score, complete: game.core.phase == Phase.Over, .. };
}

// ---- drawing helpers ----

fn text_style(hex: u32, bold: bool = false) -> termcade::Style { return termcade::label_color(hex, bold); }

// Text-layer text at a logical x plus a cell offset, on the cell row holding logical row y.
fn put(c: termcade::Canvas&, x: i32, offset: i32, y: i32, text: const u8[:], style: termcade::Style) {
    let start = c.scratch.text.len;
    c.scratch.text.append(text);
    c.scratch.labels.push(termcade::Label { (x + c.dx) * c.scale + offset, ((y + c.dy) * c.scale) / 2, start, c.scratch.text.len, style });
}

fn put_right(c: termcade::Canvas&, y: i32, text: const u8[:], style: termcade::Style) {
    put(c, 0, c.width * c.scale - (termcade::text_width(text) as i32) - 1, y, text, style);
}

fn put_center(c: termcade::Canvas&, x: i32, y: i32, text: const u8[:], style: termcade::Style) {
    put(c, x, -(termcade::text_width(text) as i32) / 2, y, text, style);
}

// A darkened plate under a run of text cells so words stay legible over any backdrop.
fn plate(c: termcade::Canvas&, x: i32, offset: i32, y: i32, cells: i32, alpha: u8 = 170, color: u32 = INK) {
    if cells <= 0 { return; }
    let row = ((y + c.dy) * c.scale) / 2;
    termcade::fill_device(c, (x + c.dx) * c.scale + offset - 1, row * 2, cells + 2, 2, termcade::rgba(color, alpha));
}

fn hash(a: i64) -> i64 {
    var h = a * 2654435761 + 40503;
    h = (h ^ (h >> 13)) * 1274126177;
    return (h ^ (h >> 16)) & 0x7fffffff;
}

// ---- field to view ----
// The simulation field is WIDTH pixels wide and FIELD_H tall with a READOUT band below it. The
// view maps field positions onto whatever space the terminal gives, while sprites stay at 1x,
// so a bigger terminal is roomier and smoother rather than blockier.
const FIELD_H = 39;
const READOUT = 5;

fn fx(c: termcade::Canvas&, x: i32) -> i32 { return x * c.width / WIDTH; }
fn fy(c: termcade::Canvas&, y: i32) -> i32 { return y * (c.height - READOUT) / FIELD_H; }
fn base_x(c: termcade::Canvas&) -> i32 { return c.width / 2; }
// Row of the turret barrel root; the wall top is 3 rows below the dome.
fn base_y(c: termcade::Canvas&) -> i32 { return c.height - READOUT - 6; }

// Dim the whole view, then lay the 80x44 composition out centred in it.
fn center_view(c: termcade::Canvas&) {
    c.dy += (c.height - HEIGHT) / 2;
}

fn two(n: i32) -> u8[>..] { return str(if n < 10 { "0" } else { "" }, n); }

// ---- sprites ----

let art_scout = ".#.#.######o#o#.###...#..";
let art_drifter = ".#####.########o###o#########.#.#.#";
let art_tank = ".#######.##########o##d##o############.#.#.##";
let art_splitter = "##...##########o#d#o########.##.##.";
let art_shielded = ".#####.###o#########.#.#.#..#.#..";
let art_gunner = "..#.#...#####.#o###o########..#d#....#d#..";
let art_boss = "#...........###.#######.#################o###.###o###############.#.#.#.#.#.#...#.#...#.#..";
let art_bolt = ".#.###.#..#..d.";
let art_shard = ".###.#o#o#.#.#.";
let art_power = "...#.....###...#####.###o###.#####...###.....#...";

fn sprite_art(kind: i32) -> const u8[:] {
    return match kind {
        0 => art_scout,
        1 => art_drifter,
        2 => art_tank,
        3 => art_splitter,
        4 => art_shielded,
        5 => art_gunner,
        6 => art_boss,
        7 => art_bolt,
        8 => art_shard,
        _ => art_power,
    };
}

fn sprite_width(kind: i32) -> i32 {
    return match kind { 0 => 5, 1 => 7, 2 => 9, 3 => 7, 4 => 7, 5 => 7, 6 => 13, 7 => 3, 8 => 5, _ => 7 };
}

fn sprite_height(kind: i32) -> i32 { return sprite_art(kind).len as i32 / sprite_width(kind); }

fn sprite(c: termcade::Canvas&, kind: i32, cx: i32, cy: i32, base: u32, flash: i32) {
    let art = sprite_art(kind);
    let w = sprite_width(kind);
    let h = sprite_height(kind);
    let x0 = cx - w / 2;
    let y0 = cy - h / 2;
    for iy: i32 in h {
        for ix: i32 in w {
            let ch = art[iy * w + ix];
            if ch == '.' { continue; }
            var color = termcade::rgb(base);
            color = termcade::lighten(color, 30 - iy * 70 / max(1, h) + flash * 24);
            if ch == 'd' { color = termcade::darken(termcade::rgb(base), 90); }
            if ch == 'o' { color = termcade::rgb(0xffffff); }
            termcade::plot(c, x0 + ix, y0 + iy, color);
        }
    }
}

// ---- scene ----

fn backdrop(c: termcade::Canvas&, ms: i64) {
    termcade::gradient(c, 0, 0, c.width, c.height, termcade::rgb(0x0d1030), termcade::rgb(0x1b0f33));
    // Storm rain: faint streaks falling at different speeds, as many per pixel as at 80x44.
    for i: i32 in min(240, 26 * c.width * c.height / (WIDTH * HEIGHT)) {
        let h = hash(i * 7);
        let speed = 18 + h % 14;
        let x = (h / 7 % c.width) as i32;
        let y = ((ms * speed / 400 + h / 11) % (c.height + 8)) as i32 - 6;
        termcade::fill_rect(c, x, y, 1, 3, termcade::rgba(0x8aa0ff, 26));
    }
    // A dim horizon glow behind the base.
    termcade::gradient(c, 0, fy(c, 24), c.width, fy(c, 36) - fy(c, 24), termcade::rgba(0x7a3cff, 0), termcade::rgba(0x7a3cff, 46));
}

fn wall(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let hurt = if termcade::tween_active(game.hurt) { 1.0 - termcade::tween_t(game.hurt) } else { 0.0 };
    let floor = c.height - READOUT;
    termcade::fill_rect(c, 0, floor, c.width, READOUT, termcade::rgb(0x090b14));
    let bw = c.width / MAX_HULL;
    for i: i32 in MAX_HULL {
        let x = i * bw;
        let up = i < core.hull;
        if up {
            var top = termcade::rgb(0x6d7bd0);
            var body = termcade::rgb(0x3b4684);
            if hurt > 0.0 { top = termcade::mix(top, termcade::rgb(0xffffff), (hurt * 220.0) as! i32); body = termcade::mix(body, termcade::rgb(0xff6f91), (hurt * 200.0) as! i32); }
            termcade::fill_rect(c, x, floor - 3, bw - 1, 3, body);
            termcade::fill_rect(c, x, floor - 3, bw - 1, 1, top);
            termcade::plot(c, x + bw / 2, floor - 2, termcade::rgb(0x9aa6ee));
        } else {
            termcade::fill_rect(c, x, floor - 1, bw - 1, 1, termcade::rgb(0x2a2f55));
            termcade::plot(c, x + bw / 4, floor - 2, termcade::rgb(0x2a2f55));
            termcade::plot(c, x + bw * 3 / 4, floor - 2, termcade::rgb(0x2a2f55));
            if core.hull <= 3 && (c.ms / 300) % 2 == 0 { termcade::plot(c, x + bw / 2, floor - 1, termcade::rgb(0xff4d6d)); }
        }
    }
}

fn turret(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let cx = base_x(c);
    let by = base_y(c);
    var tx: i32 = cx;
    var ty: i32 = fy(c, 28);
    if core.target >= 0 && core.enemies[core.target].alive {
        let e = core.enemies[core.target];
        tx = fx(c, e.x / ONE);
        ty = fy(c, e.y / ONE);
    }
    let vx = tx - cx;
    let vy = ty - by;
    let dist = max(1, max(abs(vx), abs(vy)));
    let kick = if termcade::tween_active(game.recoil) { 1 - (termcade::tween_t(game.recoil) * 2.0) as! i32 } else { 0 };
    let len = 4 - max(0, kick);
    // Dome and barrel.
    termcade::fill_rect(c, cx - 4, by + 2, 9, 1, termcade::rgb(0x9aa6ee));
    termcade::fill_rect(c, cx - 3, by + 1, 7, 1, termcade::rgb(0xc9d0f2));
    termcade::fill_rect(c, cx - 2, by, 5, 1, termcade::rgb(0xe6ebff));
    for s: i32 in 1..len + 1 {
        termcade::plot(c, cx + vx * s / dist, by + vy * s / dist, termcade::rgb(0xffffff));
    }
}

// Colour `hex` at strength t/255 over the storm backdrop, as a solid pixel for a transparent layer.
fn over_storm(hex: u32, t: i32) -> termcade::Pixel { return termcade::mix(termcade::rgb(0x15112f), termcade::rgb(hex), t); }

// A thin glowing beam from the turret to the target, drawn at the layer's own resolution.
fn beam_fine(c: termcade::Canvas&, b: const Beam&, t: i32) {
    let ox = base_x(c) + 0.5;
    let oy = base_y(c) - 2 + 0.5;
    let ex = fx(c, b.x1) + 0.5;
    let ey = fy(c, b.y1) + 0.5;
    let dx = ex - ox;
    let dy = ey - oy;
    let length = max(1.0, sqrt(dx * dx + dy * dy));
    // Start a few pixels out from the barrel. A logical pixel wide core, with a dimmer glow either side.
    let sx = ox + dx / length * 4.0;
    let sy = oy + dy / length * 4.0;
    let nx = -dy / length;
    let ny = dx / length;
    let glow = over_storm(b.color, t * 3 / 5);
    let core = over_storm(0xffffff, max(t, 160));
    for k in [-1.0, 1.0] {
        termcade::line_f(c, sx + nx * 0.95 * k, sy + ny * 0.95 * k, ex + nx * 0.95 * k, ey + ny * 0.95 * k, glow);
        termcade::line_f(c, sx + nx * 0.3 * k, sy + ny * 0.3 * k, ex + nx * 0.3 * k, ey + ny * 0.3 * k, core);
    }
    termcade::line_f(c, sx, sy, ex, ey, core);
}

fn beams(c: termcade::Canvas&, game: const Game&) {
    for i in BEAMS {
        let b = game.beams[i];
        if b.life <= 0 { continue; }
        let t = clamp(b.life * 255 / b.total, 0, 255);
        if termcade::fine(c) { beam_fine(c, b, t); continue; }
        let ox = base_x(c);
        let oy = base_y(c) - 2;
        let ex = fx(c, b.x1);
        let ey = fy(c, b.y1);
        let n = max(1, max(abs(ex - ox), abs(ey - oy)));
        let first = min(n - 1, 4);
        for s: i32 in first..n + 1 {
            let x = ox + (ex - ox) * s / n;
            let y = oy + (ey - oy) * s / n;
            termcade::fill_rect(c, x - 1, y - 1, 3, 3, termcade::rgba(b.color, (t / 5) as u8));
            termcade::plot(c, x, y, termcade::rgba(0xffffff, t as u8));
        }
    }
}

// The flash where a shot lands, drawn over the sprite.
fn impacts(c: termcade::Canvas&, game: const Game&) {
    for i in BEAMS {
        let b = game.beams[i];
        if b.life <= 0 { continue; }
        let t = clamp(b.life * 255 / b.total, 0, 255);
        let ix = fx(c, b.x1);
        let iy = fy(c, b.y1);
        if termcade::fine(c) {
            termcade::fill_circle(c, ix + 0.5, iy + 0.5, 2.8, over_storm(b.color, t / 2));
            termcade::fill_circle(c, ix + 0.5, iy + 0.5, 1.6, over_storm(0xffffff, t));
            continue;
        }
        termcade::fill_rect(c, ix - 2, iy - 2, 5, 5, termcade::rgba(b.color, (t / 2) as u8));
        termcade::fill_rect(c, ix - 1, iy - 1, 3, 3, termcade::rgba(0xffffff, t as u8));
    }
}

// Corner brackets and a dotted line from the turret to the locked enemy.
fn reticle(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    if core.target < 0 || !core.enemies[core.target].alive { return; }
    let e = core.enemies[core.target];
    let x = fx(c, e.x / ONE);
    let y = fy(c, e.y / ONE);
    let color: u32 = if termcade::tween_active(game.miss) && game.clock % 4 < 2 { 0xff4d6d } else { 0xffffff };
    let w = sprite_width(kind_index(e.kind)) / 2 + 3;
    let h = sprite_height(kind_index(e.kind)) / 2 + 2;
    let pulse = ((c.ms / 160) % 2) as i32;
    let r = termcade::rgba(color, 220);
    let ox = base_x(c);
    let oy = base_y(c);
    let steps = max(abs(x - ox), abs(y - oy)) / 3;
    if termcade::fine(c) {
        // Corner brackets as thin lines and a dotted guide, all at the layer's resolution.
        let ink = termcade::solid(r);
        for sx: i32 in 2 {
            for sy: i32 in 2 {
                let dx: f64 = if sx == 0 { -1.0 } else { 1.0 };
                let dy: f64 = if sy == 0 { -1.0 } else { 1.0 };
                let cx = x + 0.5 + dx * (w + pulse);
                let cy = y + 0.5 + dy * (h + pulse);
                termcade::line_f(c, cx, cy, cx - dx * 2.2, cy, ink);
                termcade::line_f(c, cx, cy, cx, cy - dy * 2.2, ink);
            }
        }
        for s: i32 in 1..steps {
            termcade::spark(c, ox + 0.5 + (x - ox) * s / steps, oy + 0.5 + (y - oy) * s / steps, over_storm(color, 90));
        }
        return;
    }
    for sx: i32 in 2 {
        for sy: i32 in 2 {
            let dx: i32 = if sx == 0 { -1 } else { 1 };
            let dy: i32 = if sy == 0 { -1 } else { 1 };
            let cx = x + dx * (w + pulse);
            let cy = y + dy * (h + pulse);
            termcade::fill_rect(c, cx - (if dx < 0 { 0 } else { 1 }), cy, 2, 1, r);
            termcade::fill_rect(c, cx, cy - (if dy < 0 { 0 } else { 1 }), 1, 2, r);
        }
    }
    for s: i32 in 1..steps {
        termcade::plot(c, ox + (x - ox) * s / steps, oy + (y - oy) * s / steps, termcade::rgba(color, 90));
    }
}

fn word_segments(c: termcade::Canvas&, e: const Enemy&, cx: i32, y: i32, locked: bool, kind: i32) {
    let remaining = e.len - e.typed;
    if remaining <= 0 { return; }
    let start = -e.len / 2 + e.typed;
    let hot = e.flash > 0;
    let base: u32 = if e.kind == Kind.Power { power_colors[e.power % 3] } else if locked { 0xffffff } else { 0xdde3f5 };
    plate(c, cx, start, y, remaining, if locked { 215 } else { 160 }, if locked { 0x1a1f4a } else { INK });
    if e.typed < e.shield {
        put(c, cx, start, y, e.word[e.typed..e.shield], text_style(0x7aa2ff, true));
        put(c, cx, start + e.shield - e.typed, y, e.word[e.shield..e.len], text_style(base, locked));
    } else {
        put(c, cx, start, y, e.word[e.typed..e.len], text_style(if hot { 0xfff1a8 } else { base }, locked || e.kind == Kind.Power || e.kind == Kind.Boss));
    }
}

fn enemies(c: termcade::Canvas&, game: const Game&, words: bool) {
    let core = game.core;
    for pass: i32 in 3 {
        for i in MAX_ENEMIES {
            let e = core.enemies[i];
            if !e.alive { continue; }
            let kind = kind_index(e.kind);
            let rank = if e.kind == Kind.Power { 0 } else if e.kind == Kind.Boss { 2 } else { 1 };
            if rank != pass { continue; }
            let x = fx(c, e.x / ONE);
            var y = fy(c, e.y / ONE);
            let h = sprite_height(kind);
            if e.kind == Kind.Power { y += ((game.clock / 6) % 2) as i32; }
            var base = kind_color(kind);
            if e.kind == Kind.Power { base = power_colors[e.power % 3]; }
            if core.stasis > 0 && e.kind != Kind.Power { base = mix_hex(base, 0x8fe9ff, 150); }
            // Soft shadow and glow.
            if e.kind == Kind.Power {
                let glow = (40 + 40 * ((c.ms / 200) % 2)) as u8;
                termcade::fill_rect(c, x - 5, y - 1, 11, 3, termcade::rgba(base, glow));
                termcade::fill_rect(c, x - 1, y - 5, 3, 11, termcade::rgba(base, glow));
            }
            if e.kind == Kind.Bolt {
                termcade::fill_rect(c, x, y - 7, 1, 5, termcade::rgba(base, 70));
                termcade::fill_rect(c, x - 1, y - 4, 3, 3, termcade::rgba(base, 50));
            }
            sprite(c, kind, x, y, base, e.flash);
            if shielded_up(e) {
                let w = sprite_width(kind) + 4;
                let pulse = ((c.ms / 220) % 2) as i32;
                let col = termcade::rgba(0x7aa2ff, (150 + pulse * 70) as u8);
                termcade::fill_rect(c, x - w / 2 + 1, y - h / 2 - 2, w - 2, 1, col);
                termcade::fill_rect(c, x - w / 2 + 1, y + h / 2 + 1, w - 2, 1, col);
                termcade::fill_rect(c, x - w / 2, y - h / 2 - 1, 1, h + 2, col);
                termcade::fill_rect(c, x + w / 2, y - h / 2 - 1, 1, h + 2, col);
            }
            if !words { continue; }
            let locked = core.target == i as i32;
            word_segments(c, e, x, y + h / 2 + 1, locked, kind);
            if e.kind == Kind.Power { put_center(c, x, y + h / 2 + 1 + max(1, 2 / c.scale), power_names[e.power % 3], text_style(base, true)); }
        }
    }
}

fn pops_draw(c: termcade::Canvas&, game: const Game&) {
    for i in POPS {
        let p = game.pops[i];
        if p.life <= 0 { continue; }
        let t = p.life * 256 / p.total;
        let hex = mix_hex(0x0d1030, p.color, clamp(t * 2, 0, 256));
        put(c, fx(c, p.x / 16), -p.len / 2, fy(c, p.y / 16), p.text[..p.len], text_style(hex, true));
    }
}

// ---- HUD ----

fn hull_pips(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    for i: i32 in MAX_HULL {
        let on = i < core.hull;
        var color: u32 = if on { if core.hull <= 3 { 0xff4d6d } else { 0x7ce8ff } } else { 0x262b52 };
        if on && core.hull <= 3 && (c.ms / 250) % 2 == 0 { color = 0xffb3c1; }
        termcade::fill_rect(c, fx(c, 49) + i * 3, 0, 2, 2, termcade::rgb(color));
    }
}

fn hud(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let dim = text_style(DIM);
    termcade::fill_rect(c, 0, 0, c.width, 4, termcade::rgba(INK, 235));
    put(c, 1, 0, 0, "SCORE", dim);
    put(c, 1, 6, 0, str(game.shown), text_style(0xf4f6ff, true));
    put(c, fx(c, 17), 0, 0, "WAVE", dim);
    put(c, fx(c, 17), 5, 0, str(core.wave), text_style(0xffd166, true));
    put(c, fx(c, 28), 0, 0, "STREAK", dim);
    put(c, fx(c, 28), 7, 0, str(core.streak), text_style(0x7ce8ff, true));
    let mult = multiplier(core.streak);
    let pulse = termcade::tween_active(game.tier);
    put(c, fx(c, 28), 8 + str(core.streak).len as i32, 0, str("x", mult), text_style(if pulse { 0xffffff } else { 0xffd166 }, true));
    put(c, fx(c, 44), 0, 0, "BASE", dim);
    hull_pips(c, game);
    // Wave progress and combo meter.
    let total = wave_quota(core.wave) + 1;
    let left = core.spawn_left + alive_count(core) + (if core.boss_out { 0 } else { 1 });
    let done = clamp(total - left, 0, total);
    termcade::fill_rect(c, fx(c, 17), 3, 9, 1, termcade::rgb(0x262b52));
    termcade::fill_rect(c, fx(c, 17), 3, done * 9 / max(1, total), 1, termcade::rgb(0xffd166));
    termcade::fill_rect(c, fx(c, 28), 3, 13, 1, termcade::rgb(0x262b52));
    let fill = if mult >= 5 { 13 } else { (core.streak % STREAK_TIER) * 13 / STREAK_TIER };
    termcade::fill_rect(c, fx(c, 28), 3, fill, 1, termcade::rgb(if mult >= 5 { 0xffd166 } else { 0x7ce8ff }));
    termcade::fill_rect(c, 0, 4, c.width, 1, termcade::rgba(0x2b3163, 160));
}

fn readout(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let dim = text_style(DIM);
    let bottom = c.height - READOUT;
    termcade::fill_rect(c, 0, bottom, c.width, READOUT, termcade::rgba(INK, 240));
    put(c, 1, 0, bottom + 1, "LOCK", dim);
    if core.target >= 0 && core.enemies[core.target].alive {
        let e = core.enemies[core.target];
        put(c, 1, 5, bottom + 1, e.word[..e.typed], text_style(0x5d7a86));
        put(c, 1, 5 + e.typed, bottom + 1, e.word[e.typed..e.len], text_style(0xffffff, true));
    } else {
        put(c, 1, 5, bottom + 1, "none  type a word's first letter", text_style(0x5d6694));
    }
    let wpm = wave_wpm(core);
    put_right(c, bottom + 1, str("WPM ", if wpm > 0 { str(wpm) } else { str("--") }, "  ACC ", accuracy_of(core.w_correct, core.w_misses), "%"), dim);
    if core.stasis > 0 {
        put(c, 1, 0, bottom + 3, str("STASIS ", core.stasis / 60 + 1, "s"), text_style(0x8fe9ff, true));
    } else {
        put(c, 1, 0, bottom + 3, "Tab or Backspace releases the lock", text_style(0x4d5580));
    }
    let remaining = core.spawn_left + alive_count(core) + (if core.boss_out { 0 } else { 1 });
    put_right(c, bottom + 3, str("LEFT ", remaining, "  BEST STREAK ", core.best_streak), dim);
    if termcade::tween_active(game.miss) { termcade::fill_rect(c, 0, bottom, c.width, 1, termcade::rgba(0xff4d6d, 170)); }
}

// ---- banners and screens ----

fn banner_notes(note: i32) -> const u8[:] {
    return match note {
        1 => "Type a word's first letter to lock on",
        2 => "Tanks and shielded drones: break the prefix first",
        3 => "Splitters burst into smaller words",
        4 => "Gunners fire bolts: type them to intercept",
        5 => "Longer shields, faster swarms",
        _ => "",
    };
}

fn banners(c: termcade::Canvas&, game: const Game&) {
    if termcade::tween_active(game.banner) && game.banner_kind > 0 {
        let t = termcade::tween_t(game.banner);
        let text = game.banner_text[..game.banner_len];
        let size: i32 = 2;
        let width = termcade::text_width_px(text, size);
        let target = c.width / 2 - width / 2;
        let x = if t < 0.18 { (-width + (target + width) * termcade::ease_out_cubic(t / 0.18)) as! i32 }
            else if t > 0.82 { (target + (c.width - target) * termcade::ease_in_quad((t - 0.82) / 0.18)) as! i32 } else { target };
        let color: u32 = match game.banner_kind { 1 => 0xffd166, 2 => 0xff4d6d, _ => 0x7be495 };
        let top:   i32 = fy(c, 10);
        termcade::fill_rect(c, 0, top, c.width, 16, termcade::rgba(INK, 185));
        termcade::fill_rect(c, 0, top, c.width, 1, termcade::rgba(color, 120));
        termcade::fill_rect(c, 0, top + 15, c.width, 1, termcade::rgba(color, 120));
        var shade = color;
        if game.banner_kind == 2 { shade = if (c.ms / 120) % 2 == 0 { 0xff4d6d } else { 0xffb3c1 }; }
        termcade::text_px(c, x + 1, top + 3, text, termcade::rgb(0x1a0b20), size);
        termcade::text_px(c, x, top + 2, text, termcade::rgb(shade), size);
        if t > 0.2 && t < 0.85 {
            let note = if game.banner_kind == 2 { "Type its whole phrase. It calls escorts and fires bolts." }
                else if game.banner_kind == 3 { "Summary next" } else { banner_notes(game.banner_note) };
            put_center(c, c.width / 2, top + 13, note, text_style(0xc9d0f2));
        }
    }
    if termcade::tween_active(game.power) {
        let t = termcade::tween_t(game.power);
        let k = game.power_kind % 3;
        let text = power_names[k];
        let width = termcade::text_width_px(text, 2);
        let py = fy(c, 28);
        let rise = (termcade::ease_out_back(min(1.0, t * 4.0)) * 6.0) as! i32;
        let alpha = if t > 0.7 { 1.0 - (t - 0.7) / 0.3 } else { 1.0 };
        termcade::text_px(c, c.width / 2 - width / 2 + 1, py - rise + 1, text, termcade::rgba(INK, (alpha * 200.0) as! u8), 2);
        termcade::text_px(c, c.width / 2 - width / 2, py - rise, text, termcade::rgba(power_colors[k], (alpha * 255.0) as! u8), 2);
        let note = match k { 0 => "Enemies frozen", 1 => "Swarm destroyed", _ => "Base repaired +2" };
        if alpha > 0.5 { put_center(c, c.width / 2, py - rise + 9, note, text_style(power_colors[k], true)); }
    }
}

fn stat_row(caption: const u8[:], value: const u8[:]) -> u8[>..] {
    var row: u8[>..] = [];
    row.append(caption);
    for _ in 0..max(1, 26 - caption.len - value.len) { row.push(' '); }
    row.append(value);
    return row;
}

fn stat_line(c: termcade::Canvas&, y: i32, caption: const u8[:], value: const u8[:]) {
    put_center(c, c.width / 2, y, stat_row(caption, value), text_style(0xdde3f5));
}

fn panel(c: termcade::Canvas&, w: i32, y: i32, h: i32, accent: u32) {
    let x = (c.width - w) / 2;
    termcade::fill_rect(c, x - 1, y - 1, w + 2, h + 2, termcade::rgb(accent));
    termcade::fill_rect(c, x, y, w, h, termcade::rgb(0x0a0d24));
}

fn summary_screen(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    termcade::fill_rect(c, 0, TOP, c.width, c.height - READOUT - TOP, termcade::rgba(INK, 150));
    center_view(c);
    panel(c, 56, 7, 30, 0x4a5399);
    termcade::text_px_centered(c, c.width / 2, 10, str("WAVE ", core.wave, " CLEAR"), termcade::rgb(0x7be495), 1);
    let acc = accuracy_of(core.w_correct, core.w_misses);
    var y: i32 = 17;
    stat_line(c, y, "WPM", str(wave_wpm(core)));
    stat_line(c, y + 2, "ACCURACY", str(acc, "%"));
    stat_line(c, y + 4, "LONGEST STREAK", str(core.w_streak));
    stat_line(c, y + 6, "WORDS DESTROYED", str(core.w_words));
    stat_line(c, y + 8, "BASE DAMAGE", str(core.w_damage));
    stat_line(c, y + 10, "WAVE BONUS", str("+", core.w_bonus));
    y += 12;
    put_center(c, c.width / 2, y + 1, stat_row("TOTAL SCORE", str(core.score)), text_style(0xffd166, true));
    put_center(c, c.width / 2, y + 4, str("Base ", core.hull, "/", MAX_HULL, "   Next: wave ", core.wave + 1), text_style(DIM));
    let blink = (c.ms / 500) % 2 == 0;
    put_center(c, c.width / 2, y + 6, "Enter  next wave", text_style(if blink { 0xffd166 } else { 0xb89a4a }, true));
}

fn over_screen(c: termcade::Canvas&, game: const Game&) {
    let core = game.core;
    let t = termcade::tween_t(game.ended);
    termcade::fill_rect(c, 0, TOP, c.width, c.height - READOUT - TOP, termcade::rgba(INK, (170.0 * min(1.0, t * 2.0)) as! u8));
    if t < 0.3 { return; }
    center_view(c);
    panel(c, 56, 7, 30, 0x8c3552);
    termcade::text_px_centered(c, c.width / 2, 10, "BASE LOST", termcade::rgb(0xff6f91), 1);
    var y: i32 = 17;
    let best = c.bests[0];
    stat_line(c, y, "SCORE", str(core.score));
    stat_line(c, y + 2, "WAVE REACHED", str(core.wave));
    stat_line(c, y + 4, "WORDS DESTROYED", str(core.words));
    stat_line(c, y + 6, "AVERAGE WPM", str(run_wpm(core)));
    stat_line(c, y + 8, "ACCURACY", str(accuracy_of(core.correct, core.misses), "%"));
    stat_line(c, y + 10, "LONGEST STREAK", str(core.best_streak));
    y += 12;
    if best > 0 && core.score >= best { put_center(c, c.width / 2, y + 1, "NEW BEST", text_style(0xffd166, true)); }
    else { put_center(c, c.width / 2, y + 1, stat_row("BEST", str(best)), text_style(DIM)); }
    if core.timer == 0 {
        let blink = (c.ms / 500) % 2 == 0;
        put_center(c, c.width / 2, y + 4, "Enter  retry", text_style(if blink { 0xffd166 } else { 0xb89a4a }, true));
        put_center(c, c.width / 2, y + 6, "Esc  library", text_style(DIM));
    }
}

// Danger glow along the edges when the base is nearly gone.
fn vignette(c: termcade::Canvas&, game: const Game&) {
    if game.core.hull > 3 || game.core.phase == Phase.Over || game.core.phase == Phase.Title { return; }
    let pulse = 40 + 40 * ((c.ms / 350) % 2);
    termcade::fill_rect(c, 0, TOP, 1, c.height - READOUT - TOP, termcade::rgba(0xff4d6d, pulse as u8));
    termcade::fill_rect(c, c.width - 1, TOP, 1, c.height - READOUT - TOP, termcade::rgba(0xff4d6d, pulse as u8));
}

fn freeze_tint(c: termcade::Canvas&, game: const Game&) {
    if game.core.stasis <= 0 { return; }
    termcade::fill_rect(c, 0, TOP + 1, c.width, c.height - READOUT - TOP - 1, termcade::rgba(0x8fe9ff, 26));
    let edge = if game.core.stasis < 60 && (game.core.stasis / 6) % 2 == 0 { 20 } else { 70 };
    termcade::fill_rect(c, 0, TOP + 1, c.width, 1, termcade::rgba(0x8fe9ff, edge as u8));
}

fn title_screen(c: termcade::Canvas&, game: const Game&) {
    attract(c, c.ms, false);
    termcade::fill_rect(c, 0, 0, c.width, c.height, termcade::rgba(INK, 90));
    center_view(c);
    termcade::fill_rect(c, 0, 7, c.width, 18, termcade::rgba(INK, 190));
    let ms = c.ms;
    let title = "GLYPHSTORM";
    let left = c.width / 2 - termcade::text_width_px(title, 2) / 2;
    for i in title.len {
        let hue = (i as i32 + (ms / 160) as i32) % 10;
        let x = left + i as i32 * 8;
        termcade::text_px(c, x + 1, 11, title[i..i + 1], termcade::rgb(0x1a0b30), 2);
        termcade::text_px(c, x, 10, title[i..i + 1], termcade::rgb(kind_color(hue)), 2);
    }
    put_center(c, c.width / 2, 22, "Type  to  survive  the  word  storm", text_style(0xc9d0f2));
    termcade::fill_rect(c, 0, 27, c.width, 13, termcade::rgba(INK, 190));
    let lines = ["Type to defend the base.", "The first letter locks the nearest matching word.",
        "Each right letter fires a shot. Finish a word to destroy it.", "A wrong key breaks your streak. Tab drops the lock.",
        "Type gold power words for Stasis, Nova and Mend."];
    for i: i32 in 5 { put_center(c, c.width / 2, 28 + i * 2, lines[i], text_style(if i == 0 { 0xffd166 } else { 0xc9d0f2 }, i == 0)); }
    let blink = (ms / 500) % 2 == 0;
    put_center(c, c.width / 2, 40, "Enter  start", text_style(if blink { 0xffd166 } else { 0xb89a4a }, true));
}

fn draw(game: const Game&, c: termcade::Canvas&) {
    let core = game.core;
    backdrop(c, c.ms);
    if core.phase == Phase.Title {
        title_screen(c, game);
        termcade::fx_draw_flash(game.fx, c);
        return;
    }
    let dx, dy = termcade::shake_offset(game.fx);
    c.dx = dx;
    c.dy = dy;
    var action = termcade::layer(c, 1);
    wall(c, game);
    beams(action, game);
    let overlay = core.phase == Phase.Over || core.phase == Phase.Summary;
    enemies(c, game, !overlay);
    impacts(action, game);
    reticle(action, game);
    turret(c, game);
    termcade::fx_draw_particles(game.fx, action, c.width / (WIDTH as f64), (c.height - READOUT) / (FIELD_H as f64));
    freeze_tint(c, game);
    if !overlay { pops_draw(c, game); }
    c.dx = 0;
    c.dy = 0;
    vignette(c, game);
    readout(c, game);
    hud(c, game);
    if !overlay { banners(c, game); }
    if core.phase == Phase.Summary { summary_screen(c, game); }
    if core.phase == Phase.Over { over_screen(c, game); }
    termcade::fx_draw_flash(game.fx, c);
}

// ---- Library preview and title backdrop ----

// A stateless looping attract: four words fall toward the base, a typist locks on, strips
// their letters one by one with beams, and each word bursts apart. Works at any canvas size.
fn attract(c: termcade::Canvas&, ms: i64, labels: bool = true) {
    var action = termcade::layer(c, 1);
    let w = c.width;
    let h = c.height;
    termcade::gradient(c, 0, 0, w, h, termcade::rgb(0x0d1030), termcade::rgb(0x1b0f33));
    for i: i32 in 12 {
        let hh = hash(i * 7);
        let y = ((ms * (18 + hh % 14) / 400 + hh / 11) % (h + 8)) as i32 - 6;
        termcade::fill_rect(c, (hh / 7 % w) as i32, y, 1, 3, termcade::rgba(0x8aa0ff, 28));
    }
    let words = ["swift", "ember", "tide", "glow", "raven", "spark"];
    let kinds:  i32[6] = [1, 0, 4, 3, 1, 0];
    let period: i64    = 4800;
    let base_y = h - 8;
    // The base wall.
    termcade::fill_rect(c, 0, base_y + 2, w, 3, termcade::rgb(0x3b4684));
    termcade::fill_rect(c, 0, base_y + 2, w, 1, termcade::rgb(0x6d7bd0));
    termcade::fill_rect(c, w / 2 - 4, base_y - 1, 9, 1, termcade::rgb(0xc9d0f2));
    termcade::fill_rect(c, w / 2 - 2, base_y - 2, 5, 1, termcade::rgb(0xe6ebff));
    let count: i32 = if w >= 60 { 6 } else { 4 };
    var combo: i32 = 0;
    for i: i32 in count {
        let shifted = ms + i * period / count + 400;
        let pick = ((shifted / period) * 5 + i) % 6;
        let word = words[pick];
        let len = word.len as i32;
        let age = shifted % period;
        let lane_w = w / count;
        let x = lane_w / 2 + i * lane_w;
        let start = 300;
        let strip_ms = 230;
        let typed = if age < start + 500 { 0 } else { min(len, ((age - start - 500) / strip_ms) as! i32) };
        let done_at = start + 500 + len * strip_ms;
        let y = 4 + (min(age, done_at) * (base_y - 12) / done_at) as! i32;
        if age >= done_at {
            // Burst: shards fly out from the word.
            let t = (age - done_at) / 40.0;
            if t < 26.0 {
                for k: i32 in 0..24 {
                    let hh = hash(k + i * 31 + 5);
                    let angle = (hh % 628) / 100.0;
                    let speed = 0.4 + (hh / 7 % 100) / 90.0;
                    let px = x + cos(angle) * speed * t;
                    let py = y + sin(angle) * speed * t * 0.8 + 0.02 * t * t;
                    termcade::spark(action, px, py, termcade::fade(action, termcade::rgba(kind_color((hh % 9) as i32), ((max(0.0, 1.0 - t / 26.0) * 255.0) as! u8))));
                }
                if labels { termcade::text_px_centered(c, x, y - 4 - (t / 4.0) as! i32, str("+", len * 10), termcade::rgba(0xfff1a8, ((max(0.0, 1.0 - t / 26.0) * 255.0) as! u8)), 1); }
            }
            combo += 1;
            continue;
        }
        sprite(c, kinds[pick], x, y, kind_color(kinds[pick]), 0);
        let remaining = len - typed;
        if typed > 0 || age >= start + 500 {
            // Lock-on bracket and the beam for the letter just typed.
            for sx: i32 in 2 {
                for sy: i32 in 2 {
                    let bx = x + (if sx == 0 { -5 } else { 5 });
                    let by = y + (if sy == 0 { -4 } else { 4 });
                    termcade::fill_rect(c, bx - (if sx == 0 { 0 } else { 1 }), by, 2, 1, termcade::rgba(0xffffff, 200));
                    termcade::fill_rect(c, bx, by - (if sy == 0 { 0 } else { 1 }), 1, 2, termcade::rgba(0xffffff, 200));
                }
            }
            let since = (age - start - 500) % strip_ms;
            if since < 90 && typed < len + 1 {
                if termcade::fine(action) {
                    termcade::line_f(action, w / 2 + 0.5, base_y - 3 + 0.5, x + 0.5, y + 0.5, termcade::rgb(0xffffff));
                    termcade::fill_circle(action, x + 0.5, y + 0.5, 1.6, termcade::rgb(0xffffff));
                } else {
                    termcade::line(c, w / 2, base_y - 3, x, y, termcade::rgba(0xffffff, 220));
                    termcade::fill_rect(c, x - 1, y - 1, 3, 3, termcade::rgba(0xffffff, 220));
                }
            }
        }
        if remaining > 0 && labels {
            plate(c, x, -len / 2 + typed, y + 4, remaining);
            put(c, x, -len / 2 + typed, y + 4, word[typed..], text_style(if typed > 0 { 0xffffff } else { 0xdde3f5 }, typed > 0));
        }
    }
    if labels {
        put(c, c.width - 12, 0, 0, "STREAK", text_style(DIM));
        put(c, c.width - 12, 7, 0, str(combo * 7 + 3), text_style(0x7ce8ff, true));
    }
}

fn preview(c: termcade::Canvas&, ms: i64) { attract(c, ms); }
