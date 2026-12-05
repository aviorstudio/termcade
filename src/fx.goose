namespace termcade;

import .game;
import .canvas;
import emden;
import loon;
import math;
import std;

// Juice toolkit: Emden-backed particles, screen shake, color flash, hit-stop and easing.
// The state lives in an `Fx` the game owns and updates once per simulation tick.

const PARTICLE_CAPACITY = 2048;

struct Motion { x: f64, y: f64, vx: f64, vy: f64, gravity: f64, drag: f64 }
struct Look { color: u32, life: i32, total: i32, size: f64 }
struct ParticleStores { motion: emden::Store<Motion>, look: emden::Store<Look> }
struct Particle { motion: Motion, look: Look }

// A burst description. Speeds are logical pixels per tick, `life` is in ticks and `gravity`
// is pixels per tick squared. `angle` and `arc` (radians) limit the emission direction.
struct Burst {
    count:   i32,
    color:   u32,
    color2:  u32 = 0xffffff,
    speed:   f64 = 1.0,
    scatter: f64 = 0.5,
    life:    i32 = 30,
    gravity: f64 = 0.0,
    drag:    f64 = 0.97,
    size:    f64 = 1.0,
    angle:   f64 = 0.0,
    arc:     f64 = 6.2831853,
}

struct Fx {
    world:       emden::World<ParticleStores>,
    rng:         Rng,
    tick:        i64 = 0,
    shake_power: f64 = 0.0,
    shake_ticks: i32 = 0,
    shake_total: i32 = 1,
    flash_color: u32 = 0xffffff,
    flash_alpha: i32 = 0,
    flash_ticks: i32 = 0,
    flash_total: i32 = 1,
    freeze:      i32 = 0,
}

fn fx_world(owner: u64) -> emden::World<ParticleStores> {
    return emden::world<ParticleStores>(owner, PARTICLE_CAPACITY) {
        ParticleStores { emden::store<Motion>(PARTICLE_CAPACITY, PARTICLE_CAPACITY), emden::store<Look>(PARTICLE_CAPACITY, PARTICLE_CAPACITY) }
    };
}

fn fx_create(seed: u64, owner: u64) -> Fx { return Fx { world: fx_world(owner), rng: rng(seed ^ 0xA5A5), .. }; }

fn fx_reset(fx: Fx&, seed: u64, owner: u64) {
    assert(emden::reset(fx.world, owner) == emden::Status.Ok);
    fx.rng = rng(seed ^ 0xA5A5);
    fx.tick = 0;
    fx.shake_ticks = 0;
    fx.flash_ticks = 0;
    fx.freeze = 0;
}

fn unit(fx: Fx&) -> f64 { return (next_u32(fx.rng) % 10000) / 10000.0; }

fn fx_particle_count(fx: const Fx&) -> i64 { return emden::count(fx.world.stores.motion); }

// Spray particles from one point.
fn fx_emit(fx: Fx&, x: f64, y: f64, burst: Burst) { fx_emit_rect(fx, x, y, 0.0, 0.0, burst); }

// Spray particles from random points inside a rectangle.
fn fx_emit_rect(fx: Fx&, x: f64, y: f64, w: f64, h: f64, burst: Burst) {
    for _ in burst.count {
        let direction = burst.angle + (unit(fx) - 0.5) * burst.arc;
        let speed = burst.speed * (1.0 - burst.scatter + unit(fx) * burst.scatter * 2.0);
        let motion = Motion { x + unit(fx) * w, y + unit(fx) * h, cos(direction) * speed, sin(direction) * speed,
            burst.gravity, burst.drag };
        let pick = unit(fx);
        let a = loon::pixel(burst.color);
        let tint = mix(a, loon::pixel(burst.color2), (pick * 256.0) as! i32);
        let color: u32 = ((tint.red as u32) << 16) | ((tint.green as u32) << 8) | tint.blue;
        let life = max(1, burst.life * (192 + (unit(fx) * 128.0) as! i32) / 256);
        let look = Look { color, life, life, burst.size };
        if emden::spawn(fx.world, Particle { motion, look }).status != emden::Status.Ok { return; }
    }
}

fn fx_shake(fx: Fx&, power: f64, ticks: i32) {
    if power >= fx.shake_power * fx.shake_ticks / fx.shake_total {
        fx.shake_power = power;
        fx.shake_ticks = ticks;
        fx.shake_total = max(1, ticks);
    }
}

fn fx_flash(fx: Fx&, color: u32, alpha: i32, ticks: i32) {
    fx.flash_color = color;
    fx.flash_alpha = alpha;
    fx.flash_ticks = ticks;
    fx.flash_total = max(1, ticks);
}

// Pause the simulation for a few ticks. `fx_update` then returns false.
fn fx_freeze(fx: Fx&, ticks: i32) { fx.freeze = max(fx.freeze, ticks); }

// Advance cosmetic state by one tick. Returns false while a hit-stop freeze holds the simulation.
fn fx_update(fx: Fx&) -> bool {
    if fx.freeze > 0 { fx.freeze--; return false; }
    fx.tick++;
    if fx.shake_ticks > 0 { fx.shake_ticks--; }
    if fx.flash_ticks > 0 { fx.flash_ticks--; }
    var dead: emden::Entity[>..] = [];
    var cursor = emden::join(fx.world, fx.world.stores.motion, fx.world.stores.look);
    while true {
        let row = emden::next(fx.world, cursor, fx.world.stores.motion, fx.world.stores.look);
        if row.status == emden::Status.Done { break; }
        var motion = Motion { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
        var look = Look { 0, 0, 0, 0.0 };
        assert(emden::read(fx.world, fx.world.stores.motion, row.entity, motion) == emden::Status.Ok);
        assert(emden::read(fx.world, fx.world.stores.look, row.entity, look) == emden::Status.Ok);
        motion.vx *= motion.drag;
        motion.vy = motion.vy * motion.drag + motion.gravity;
        motion.x += motion.vx;
        motion.y += motion.vy;
        look.life--;
        if look.life <= 0 { dead.push(row.entity); continue; }
        assert(emden::replace(fx.world, fx.world.stores.motion, row.entity, motion) == emden::Status.Ok);
        assert(emden::replace(fx.world, fx.world.stores.look, row.entity, look) == emden::Status.Ok);
    }
    for entity in dead { assert(emden::despawn(fx.world, entity) == emden::Status.Ok); }
    return true;
}

// Screen shake offset in logical pixels for this tick; add to `Canvas.dx` and `Canvas.dy`.
fn shake_offset(fx: const Fx&) -> i32, i32 {
    if fx.shake_ticks <= 0 { return 0, 0; }
    let strength = fx.shake_power * fx.shake_ticks / fx.shake_total;
    let h = (fx.tick * 2654435761) % 1000;
    let dx = ((h % 7) / 3.0 - 1.0) * strength;
    let dy = (((h / 7) % 7) / 3.0 - 1.0) * strength;
    return round(dx), round(dy);
}

fn round(value: f64) -> i32 { return (if value < 0.0 { value - 0.5 } else { value + 0.5 }) as! i32; }

// `map_x`, `map_y`, `shift_x` and `shift_y` map particle positions (not sizes) for games that lay a fixed
// field out over a bigger view: x' = x * map_x + shift_x, y' = y * map_y + shift_y. Particles are drawn at
// the layer's own device resolution (positions are fractional logical pixels), so a finer layer
// shows them in finer places. `size_mul` scales the particle size (0.5 is one device pixel in
// Octant or Braille). On a layer that starts transparent translucency is dropped, so particles
// there stay fully opaque for most of their life and then vanish instead of fading.
fn fx_draw_particles(fx: const Fx&, c: Canvas&, map_x: f64 = 1.0, map_y: f64 = 1.0, shift_y: f64 = 0.0,
    size_mul: f64 = 1.0, shift_x: f64 = 0.0) {
    var cursor = emden::join(fx.world, fx.world.stores.motion, fx.world.stores.look);
    let fx_w = (c.scale * c.px_w) as f64;
    let fx_h = (c.scale * c.px_h) / 2.0;
    while true {
        let row = emden::next(fx.world, cursor, fx.world.stores.motion, fx.world.stores.look);
        if row.status == emden::Status.Done { break; }
        var motion = Motion { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
        var look = Look { 0, 0, 0, 0.0 };
        assert(emden::read(fx.world, fx.world.stores.motion, row.entity, motion) == emden::Status.Ok);
        assert(emden::read(fx.world, fx.world.stores.look, row.entity, look) == emden::Status.Ok);
        var alpha = clamp(look.life * 512 / look.total, 0, 255) as u8;
        if !c.backed { if look.life * 4 < look.total { continue; } alpha = 255; }
        let w = max(1, (look.size * size_mul * fx_w) as! i32);
        let h = max(1, (look.size * size_mul * fx_h) as! i32);
        let x = ((motion.x * map_x + shift_x + c.dx) * fx_w) as! i32 - c.origin_x * c.px_w;
        let y = ((motion.y * map_y + shift_y + c.dy) * fx_h) as! i32 - c.origin_y * c.px_h;
        fill_device(c, x, y, w, h, rgba(look.color, alpha));
    }
}

// Full-surface color flash that fades out. Draw it last, before any HUD.
fn fx_draw_flash(fx: const Fx&, c: Canvas&) {
    if fx.flash_ticks <= 0 { return; }
    let alpha = fx.flash_alpha * fx.flash_ticks / fx.flash_total;
    loon::surface_fill_rect(c.surface, loon::Rect { 0, 0, c.surface.width, c.surface.height }, rgba(fx.flash_color, clamp(alpha, 0, 255) as u8));
}

// Easing curves over t in 0..1.
fn ease_out_quad(t: f64) -> f64 { return 1.0 - (1.0 - t) * (1.0 - t); }
fn ease_in_quad(t: f64) -> f64 { return t * t; }
fn ease_out_cubic(t: f64) -> f64 { let u = 1.0 - t; return 1.0 - u * u * u; }
fn ease_in_out_cubic(t: f64) -> f64 {
    return if t < 0.5 { 4.0 * t * t * t } else { let u = -2.0 * t + 2.0; 1.0 - u * u * u / 2.0 };
}
fn ease_out_back(t: f64) -> f64 {
    let u = t - 1.0;
    return 1.0 + 2.70158 * u * u * u + 1.70158 * u * u;
}
fn ease_out_bounce(t: f64) -> f64 {
    if t < 1.0 / 2.75 { return 7.5625 * t * t; }
    if t < 2.0 / 2.75 { let u = t - 1.5 / 2.75; return 7.5625 * u * u + 0.75; }
    if t < 2.5 / 2.75 { let u = t - 2.25 / 2.75; return 7.5625 * u * u + 0.9375; }
    let u = t - 2.625 / 2.75;
    return 7.5625 * u * u + 0.984375;
}
fn lerp(a: f64, b: f64, t: f64) -> f64 { return a + (b - a) * t; }

// A tick-counted tween. `tween_start`, `tween_tick` once per tick, `tween_t` for progress 0..1.
struct Tween { time: i32 = 0, total: i32 = 0 }

fn tween_start(tween: Tween&, ticks: i32) { tween.time = 0; tween.total = max(1, ticks); }
fn tween_tick(tween: Tween&) { if tween.time < tween.total { tween.time++; } }
fn tween_active(tween: const Tween&) -> bool { return tween.time < tween.total; }
fn tween_t(tween: const Tween&) -> f64 { return if tween.total == 0 { 1.0 } else { (tween.time as f64) / tween.total }; }
