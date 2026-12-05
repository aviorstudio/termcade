namespace cinderwake;

import .grid;
import .model;
import .spawn;
import termcade;
import emden;
import std;
import math;

fn rot_x(x: i32, y: i32, a: i32) -> i32 { return (x * cos_a(a) - y * sin_a(a)) / 1024; }
fn rot_y(x: i32, y: i32, a: i32) -> i32 { return (x * sin_a(a) + y * cos_a(a)) / 1024; }

// A vector of length `speed` pointing along dx, dy.
fn aim(dx: i32, dy: i32, speed: i32) -> i32, i32 {
    let d = hypot(dx, dy);
    if d == 0 { return speed, 0; }
    return dx * speed / d, dy * speed / d;
}

fn dmg_scale(g: const Game&, base: i32) -> i32 { return base * (100 + 15 * g.run.lv[U_MIGHT] + 2 * min(g.run.level, 40)) / 100; }

fn burst(g: Game&, x: i32, y: i32, count: i32, color: u32, color2: u32, speed: f64, life: i32) {
    if termcade::fx_particle_count(g.fx) > 1800 { return; }
    termcade::fx_emit(g.fx, x / 64.0, y / 64.0, termcade::Burst { count: count, color: color, color2: color2, speed: speed,
        scatter: 0.6, life: life, drag: 0.93, size: 1.0 });
}

fn add_pop(g: Game&, x: i32, y: i32, value: i32, color: u32) {
    if g.run.pops.len >= g.run.pops.cap { return; }
    g.run.pops.push(Pop { x: x, y: y - 3 * FP, value: value, ttl: 34, color: color });
}

fn add_ring(g: Game&, x: i32, y: i32, to: i32, ticks: i32, color: u32) {
    if g.run.rings.len >= g.run.rings.cap { return; }
    g.run.rings.push(Ring { x: x, y: y, radius: 0, grow: to * FP / ticks, ttl: ticks, total: ticks, color: color });
}

// Copy every enemy out of Emden into a plain array and file it in the spatial hash. All the
// per-tick enemy logic then runs on the array and writes back once in `settle`.
fn gather(g: Game&) {
    let r .= g.run;
    r.mobs.clear();
    for i in 8 { r.counts[i] = 0; }
    grid_clear(g.grid);
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        let i = r.mobs.len as i32;
        r.mobs.push(Mob { e: o.entity, b: row.body, f: row.foe, dead: false });
        r.counts[row.foe.kind] += 1;
        grid_add(g.grid, i, row.body.x, row.body.y);
    }
}

// Damage one enemy by array index. Returns true when this hit killed it.
fn hit_foe(g: Game&, j: i32, damage: i32, kx: i32, ky: i32) -> bool {
    let r .= g.run;
    let m .= r.mobs[j];
    if m.dead { return false; }
    r.step_hits++;
    if m.f.kind == CROWN { r.step_crown++; }
    var amount = damage;
    var crit = false;
    if roll(g, 100) < 8 { amount = amount * 2; crit = true; }
    m.f.hp -= amount;
    m.f.flash = 5;
    let heavy = m.f.kind >= WARDEN;
    m.b.vx += if heavy { kx / 6 } else { kx };
    m.b.vy += if heavy { ky / 6 } else { ky };
    if crit || (heavy && r.ticks >= r.pop_gate) {
        add_pop(g, m.b.x, m.b.y, amount, if crit { 0xffd166 } else { 0xffffff });
        r.pop_gate = r.ticks + 6;
    }
    if m.f.hp <= 0 { m.dead = true; return true; }
    return false;
}

// Damage everything within `radius` of a point, pushing it outward by `knock`.
fn blast(g: Game&, x: i32, y: i32, radius: i32, damage: i32, knock: i32) {
    let r .= g.run;
    let c0 = grid_column(g.grid, x - radius);
    let c1 = grid_column(g.grid, x + radius);
    let r0 = grid_row(g.grid, y - radius);
    let r1 = grid_row(g.grid, y + radius);
    for cy in r0..r1 + 1 {
        for cx in c0..c1 + 1 {
            var j = grid_first(g.grid, cx, cy);
            while j >= 0 {
                let m .= r.mobs[j];
                let dx = m.b.x - x;
                let dy = m.b.y - y;
                let reach = radius + KINDS[m.f.kind].radius;
                if dx * dx + dy * dy <= reach * reach {
                    let kx, ky = aim(dx, dy, knock);
                    hit_foe(g, j, damage, kx, ky);
                }
                j = g.grid.link[j];
            }
        }
    }
}

// Hurt the player. Dashing and recent hits grant invulnerability.
fn hurt(g: Game&, damage: i32, source: i32) {
    let r .= g.run;
    if r.iframes > 0 || r.dash_t > 0 || r.phase != Phase.Playing { return; }
    let scaled = damage * (100 + seconds(g) / 24) / 100;
    if !r.god { r.hp -= scaled; }
    r.killer = source;
    r.step_hurt = scaled;
    r.iframes = 66;
    r.hurt = 14;
    termcade::fx_shake(g.fx, min(3.0, 1.2 + scaled / 14.0), 12);
    termcade::fx_flash(g.fx, 0xff2244, 70, 10);
    termcade::fx_freeze(g.fx, if scaled >= 14 { 4 } else { 2 });
    add_pop(g, r.px, r.py, scaled, 0xff6677);
    burst(g, r.px, r.py, 14, 0xff4466, 0xffd0d8, 1.1, 24);
    if r.hp <= 0 { die(g); }
}

fn die(g: Game&) {
    let r .= g.run;
    r.hp = 0;
    r.phase = Phase.Dead;
    termcade::tween_start(r.ended, 120);
    termcade::fx_freeze(g.fx, 16);
    termcade::fx_shake(g.fx, 3.5, 30);
    termcade::fx_flash(g.fx, 0xffffff, 200, 26);
    burst(g, r.px, r.py, 90, 0x7ce8ff, 0xffffff, 2.0, 60);
}

// ---- enemy behaviors ----

// Push away from near neighbors, summed over at most a couple of dozen candidates.
fn separation(g: const Game&, i: i32, x: i32, y: i32) -> i32, i32 {
    let r .= g.run;
    var sx:   i32 = 0;
    var sy:   i32 = 0;
    var seen: i32 = 0;
    let cx = grid_column(g.grid, x);
    let cy = grid_row(g.grid, y);
    for ry in cy - 1..cy + 2 {
        for rx in cx - 1..cx + 2 {
            var j = grid_first(g.grid, rx, ry);
            while j >= 0 && seen < 22 {
                seen++;
                if j != i {
                    let dx = x - r.mobs[j].b.x;
                    let dy = y - r.mobs[j].b.y;
                    let d2 = dx * dx + dy * dy;
                    if d2 < SEP2 && d2 > 0 {
                        let w = SEP2 - d2;
                        sx += dx * w / SEP2;
                        sy += dy * w / SEP2;
                    }
                }
                j = g.grid.link[j];
            }
        }
    }
    return sx, sy;
}

const SEP:  i32 = 5 * 64;
const SEP2: i32 = SEP * SEP;

fn steer(m: Mob&, tx: i32, ty: i32, rate: i32) {
    m.b.vx += (tx - m.b.vx) / rate;
    m.b.vy += (ty - m.b.vy) / rate;
}

fn think_swarmer(g: Game&, i: i32, m: Mob&, dx: i32, dy: i32, d: i32) {
    let speed = KINDS[m.f.kind].speed * (80 + m.f.seed % 40) / 100;
    var tx, ty = aim(dx, dy, speed);
    if d > 18 * FP {
        let sign: i32 = if (m.f.seed & 1) == 0 { 1 } else { -1 };
        let wx = tx - ty * sign * 4 / 10;
        ty = ty + tx * sign * 4 / 10;
        tx = wx;
    }
    let sx, sy = separation(g, i, m.b.x, m.b.y);
    steer(m, tx + sx / 9, ty + sy / 9, 5);
}

fn fire_ring(g: Game&, x: i32, y: i32, count: i32, offset: i32, speed: i32, damage: i32) {
    for k: i32 in count {
        let a = offset + k * 256 / count;
        spawn_spit(g, x, y, cos_a(a) * speed / 1024, sin_a(a) * speed / 1024, damage);
    }
}

fn fire_fan(g: Game&, x: i32, y: i32, dx: i32, dy: i32, count: i32, step: i32, speed: i32, damage: i32) {
    let ux, uy = aim(dx, dy, speed);
    for k: i32 in count {
        let a = (2 * k - (count - 1)) * step / 2;
        spawn_spit(g, x, y, rot_x(ux, uy, a), rot_y(ux, uy, a), damage);
    }
}

fn think_ram(g: Game&, i: i32, m: Mob&, dx: i32, dy: i32, d: i32) {
    let speed = KINDS[m.f.kind].speed;
    if m.f.state == 0 {
        let tx, ty = aim(dx, dy, speed);
        let sx, sy = separation(g, i, m.b.x, m.b.y);
        steer(m, tx + sx / 9, ty + sy / 9, 8);
        m.f.timer--;
        if d < 62 * FP && m.f.timer <= 0 { m.f.state = 1; m.f.timer = 44; }
    } else if m.f.state == 1 {
        steer(m, 0, 0, 4);
        if m.f.timer > 12 { m.f.aim_x, m.f.aim_y = aim(dx, dy, 1024); }
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = 2; m.f.timer = 26; }
    } else if m.f.state == 2 {
        m.b.vx = m.f.aim_x * 108 / 1024;
        m.b.vy = m.f.aim_y * 108 / 1024;
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = 3; m.f.timer = 55; }
    } else {
        steer(m, 0, 0, 6);
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = 0; m.f.timer = 70; }
    }
}

fn think_spitter(g: Game&, i: i32, m: Mob&, dx: i32, dy: i32, d: i32) {
    let speed = KINDS[m.f.kind].speed;
    if m.f.state == 0 {
        var tx, ty = aim(dx, dy, speed);
        if d < 34 * FP { tx = -tx; ty = -ty; }
        else if d <= 48 * FP {
            let sign: i32 = if (m.f.seed & 1) == 0 { 1 } else { -1 };
            let sx, sy = aim(-dy * sign, dx * sign, speed / 2);
            tx = sx;
            ty = sy;
        }
        steer(m, tx, ty, 10);
        m.f.timer--;
        if m.f.timer <= 0 && d < 66 * FP { m.f.state = 1; m.f.timer = 28; }
    } else if m.f.state == 1 {
        steer(m, 0, 0, 5);
        m.f.timer--;
        if m.f.timer <= 0 {
            let pattern = (m.f.seed + m.f.aim_x) % 3;
            m.f.aim_x++;
            if pattern == 0 { fire_ring(g, m.b.x, m.b.y, 10, m.f.seed & 255, 30, 7); m.f.state = 0; m.f.timer = 170; }
            else if pattern == 1 { fire_fan(g, m.b.x, m.b.y, dx, dy, 3, 14, 40, 7); m.f.state = 0; m.f.timer = 150; }
            else { m.f.state = 2; m.f.timer = 40; m.f.aim_y = m.f.seed & 255; }
        }
    } else {
        steer(m, 0, 0, 5);
        m.f.timer--;
        if m.f.timer % 5 == 0 {
            m.f.aim_y += 13;
            for arm: i32 in 2 {
                let a = m.f.aim_y + arm * 128;
                spawn_spit(g, m.b.x, m.b.y, cos_a(a) * 32 / 1024, sin_a(a) * 32 / 1024, 6);
            }
        }
        if m.f.timer <= 0 { m.f.state = 0; m.f.timer = 180; }
    }
}

// The warden: walks toward you, then alternates between a ring of bolts with a summons and a
// telegraphed charge.
fn think_warden(g: Game&, i: i32, m: Mob&, dx: i32, dy: i32, d: i32) {
    let speed = KINDS[m.f.kind].speed;
    if m.f.state == 0 {
        let tx, ty = aim(dx, dy, speed);
        steer(m, tx, ty, 12);
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = if m.f.aim_x % 2 == 0 { 1 } else { 2 }; m.f.aim_x++; m.f.timer = 36; }
    } else if m.f.state == 1 {
        steer(m, 0, 0, 4);
        m.f.timer--;
        if m.f.timer <= 0 {
            fire_ring(g, m.b.x, m.b.y, 16, m.f.aim_y, 26, 8);
            m.f.aim_y += 7;
            for k: i32 in 8 {
                let a = k * 32;
                spawn_foe(g, GNAT, m.b.x + cos_a(a) * 4 * FP / 1024, m.b.y + sin_a(a) * 4 * FP / 1024);
            }
            termcade::fx_shake(g.fx, 1.5, 10);
            m.f.state = 0;
            m.f.timer = 150;
        }
    } else if m.f.state == 2 {
        steer(m, 0, 0, 4);
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = 3; m.f.timer = 32; }
    } else if m.f.state == 3 {
        let tx, ty = aim(dx, dy, 96);
        if m.f.timer == 31 { m.b.vx = tx; m.b.vy = ty; }
        m.f.timer--;
        if m.f.timer <= 0 { m.f.state = 0; m.f.timer = 120; }
    }
}

// The Crown: a slow wheel of bullets that speeds up as it is hurt, rings, and waves of gnats and rams.
fn think_crown(g: Game&, i: i32, m: Mob&, dx: i32, dy: i32, d: i32) {
    let r .= g.run;
    let speed = KINDS[m.f.kind].speed;
    let phase: i32 = if m.f.hp * 3 > KINDS[CROWN].hp * 2 { 0 } else if m.f.hp * 3 > KINDS[CROWN].hp { 1 } else { 2 };
    let tx, ty = aim(dx, dy, speed + phase * 2);
    steer(m, tx, ty, 14);
    m.f.timer++;
    if m.f.timer % (7 - phase) == 0 {
        m.f.aim_y += 9 + phase * 2;
        let arms = 2 + phase;
        for arm: i32 in arms {
            let a = m.f.aim_y + arm * 256 / arms;
            spawn_spit(g, m.b.x, m.b.y, cos_a(a) * 26 / 1024, sin_a(a) * 26 / 1024, 8);
        }
    }
    if m.f.timer % 360 == 0 {
        fire_ring(g, m.b.x, m.b.y, 28, m.f.aim_y, 24, 9);
        termcade::fx_shake(g.fx, 1.5, 12);
    }
    if m.f.timer % 600 == 300 {
        spawn_surge(g, GNAT, 36 + phase * 14, 54 * FP);
        if phase >= 1 { spawn_surge(g, RAM, 3 + phase * 2, 56 * FP); }
    }
}

fn think(g: Game&) {
    let r .= g.run;
    let n = r.mobs.len as i32;
    for i in n {
        let m .= r.mobs[i];
        if m.dead { continue; }
        let dx = r.px - m.b.x;
        let dy = r.py - m.b.y;
        let d = max(1, hypot(dx, dy));
        match m.f.kind {
            0, 2, 3 => { think_swarmer(g, i, m, dx, dy, d); },
            1 => { think_ram(g, i, m, dx, dy, d); },
            4 => { think_spitter(g, i, m, dx, dy, d); },
            5 => { think_warden(g, i, m, dx, dy, d); },
            _ => { think_crown(g, i, m, dx, dy, d); },
        }
        if m.f.flash > 0 { m.f.flash--; }
        if m.f.cool > 0 { m.f.cool--; }
        m.b.x += m.b.vx;
        m.b.y += m.b.vy;
        let rad = KINDS[m.f.kind].radius;
        if m.b.x < rad { m.b.x = rad; m.b.vx = abs(m.b.vx) / 2; }
        if m.b.x > WORLD_UW - rad { m.b.x = WORLD_UW - rad; m.b.vx = -abs(m.b.vx) / 2; }
        if m.b.y < rad { m.b.y = rad; m.b.vy = abs(m.b.vy) / 2; }
        if m.b.y > WORLD_UH - rad { m.b.y = WORLD_UH - rad; m.b.vy = -abs(m.b.vy) / 2; }
    }
}

// Enemies touching the player hurt it and get shoved back so a crowd ripples instead of piling up.
fn contact(g: Game&) {
    let r .= g.run;
    let cx = grid_column(g.grid, r.px);
    let cy = grid_row(g.grid, r.py);
    var worst:      i32 = 0;
    var worst_kind: i32 = 0;
    for ry in cy - 1..cy + 2 {
        for rx in cx - 1..cx + 2 {
            var j = grid_first(g.grid, rx, ry);
            while j >= 0 {
                let m .= r.mobs[j];
                let dx = m.b.x - r.px;
                let dy = m.b.y - r.py;
                let reach = KINDS[m.f.kind].radius + PLAYER_R;
                if !m.dead && dx * dx + dy * dy < reach * reach {
                    if KINDS[m.f.kind].damage > worst { worst = KINDS[m.f.kind].damage; worst_kind = m.f.kind; }
                    let kx, ky = aim(dx, dy, 60);
                    m.b.vx += kx;
                    m.b.vy += ky;
                }
                j = g.grid.link[j];
            }
        }
    }
    if worst > 0 { hurt(g, worst, worst_kind); }
}

// Write survivors back to Emden and pay out the dead.
fn settle(g: Game&) {
    let r .= g.run;
    let n = r.mobs.len as i32;
    for i in n {
        let m .= r.mobs[i];
        if !m.dead {
            assert(emden::replace(g.world, g.world.stores.body, m.e, m.b) == emden::Status.Ok);
            assert(emden::replace(g.world, g.world.stores.foe, m.e, m.f) == emden::Status.Ok);
            continue;
        }
        assert(emden::despawn(g.world, m.e) == emden::Status.Ok);
        kill(g, i);
    }
}

fn drop_shards(g: Game&, x: i32, y: i32, value: i32) {
    let a = roll(g, 256);
    spawn_pick(g, 0, value, x, y, cos_a(a) * 14 / 1024, sin_a(a) * 14 / 1024);
}

fn kill(g: Game&, i: i32) {
    let r .= g.run;
    let m .= r.mobs[i];
    let k = KINDS[m.f.kind];
    r.kills++;
    match m.f.kind {
        GNAT => {
            burst(g, m.b.x, m.b.y, 4, 0xff5c7a, 0xffd0d8, 0.9, 16);
            drop_shards(g, m.b.x, m.b.y, 1);
            if roll(g, 400) == 0 { spawn_pick(g, 1, 25, m.b.x, m.b.y, 0, 0); }
        },
        BUD => {
            burst(g, m.b.x, m.b.y, 4, 0xff9a5c, 0xffe0c0, 0.9, 16);
            drop_shards(g, m.b.x, m.b.y, 1);
        },
        RAM => {
            burst(g, m.b.x, m.b.y, 14, 0xff8a3d, 0xfff0a0, 1.3, 28);
            drop_shards(g, m.b.x, m.b.y, 2);
            drop_shards(g, m.b.x, m.b.y, 2);
            if roll(g, 40) == 0 { spawn_pick(g, 1, 25, m.b.x, m.b.y, 0, 0); }
        },
        SPORE => {
            burst(g, m.b.x, m.b.y, 18, 0x9be86a, 0xe6ffc0, 1.2, 30);
            for k2: i32 in 3 {
                let a = m.f.seed + k2 * 85;
                spawn_foe(g, BUD, m.b.x, m.b.y, cos_a(a) * 44 / 1024, sin_a(a) * 44 / 1024);
            }
            drop_shards(g, m.b.x, m.b.y, 3);
            if roll(g, 30) == 0 { spawn_pick(g, 1, 25, m.b.x, m.b.y, 0, 0); }
        },
        SPITTER => {
            burst(g, m.b.x, m.b.y, 20, 0xc86bff, 0xf0d0ff, 1.3, 30);
            drop_shards(g, m.b.x, m.b.y, 3);
            drop_shards(g, m.b.x, m.b.y, 2);
            if roll(g, 25) == 0 { spawn_pick(g, 1, 25, m.b.x, m.b.y, 0, 0); }
        },
        WARDEN => {
            burst(g, m.b.x, m.b.y, 120, 0xffd166, 0xffffff, 2.2, 56);
            for _ in 9 { drop_shards(g, m.b.x, m.b.y, 8); }
            spawn_pick(g, 1, 40, m.b.x, m.b.y, 0, 0);
            spawn_pick(g, 2, 0, m.b.x + 6 * FP, m.b.y, 0, 0);
            termcade::fx_freeze(g.fx, 9);
            termcade::fx_shake(g.fx, 3.0, 26);
            termcade::fx_flash(g.fx, 0xffffff, 150, 20);
            add_ring(g, m.b.x, m.b.y, 40, 30, 0xffd166);
        },
        _ => {
            burst(g, m.b.x, m.b.y, 200, 0xffd166, 0xffffff, 2.8, 80);
            r.boss_dead = true;
            termcade::fx_freeze(g.fx, 14);
            termcade::fx_shake(g.fx, 4.0, 50);
            termcade::fx_flash(g.fx, 0xffffff, 230, 40);
            add_ring(g, m.b.x, m.b.y, 80, 40, 0xffd166);
        },
    }
}
