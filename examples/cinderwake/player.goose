namespace cinderwake;

import .grid;
import .model;
import .spawn;
import .combat;
import termcade;
import emden;
import std;
import math;

// A press this tick. Terminals that never report key releases only offer key events, so a
// held or repeating key counts every event; with releases it is the usual rising edge.
fn tapped(input: termcade::Input, button: termcade::Button) -> bool {
    return if input.inferred { termcade::steps(input, button) > 0 } else { termcade::pressed(input, button) };
}

// Without key releases a key keeps driving movement for a short while after each press or
// repeat event, longer for the first press so the gap before auto-repeat starts is bridged.
fn drive(current: i32, negative: bool, positive: bool) -> i32 {
    if negative && !positive { return if current < 0 { -7 } else { -13 }; }
    if positive && !negative { return if current > 0 { 7 } else { 13 }; }
    if current > 0 { return current - 1; }
    if current < 0 { return current + 1; }
    return 0;
}

fn read_direction(g: Game&, input: termcade::Input) -> i32, i32 {
    let r .= g.run;
    var dx: i32 = 0;
    var dy: i32 = 0;
    if input.inferred {
        r.drive_x = drive(r.drive_x, termcade::steps(input, termcade::Button.Left) > 0, termcade::steps(input, termcade::Button.Right) > 0);
        r.drive_y = drive(r.drive_y, termcade::steps(input, termcade::Button.Up) > 0, termcade::steps(input, termcade::Button.Down) > 0);
        dx = if r.drive_x > 0 { 1 } else if r.drive_x < 0 { -1 } else { 0 };
        dy = if r.drive_y > 0 { 1 } else if r.drive_y < 0 { -1 } else { 0 };
    } else {
        r.drive_x = 0;
        r.drive_y = 0;
        if termcade::down(input, termcade::Button.Left) { dx -= 1; }
        if termcade::down(input, termcade::Button.Right) { dx += 1; }
        if termcade::down(input, termcade::Button.Up) { dy -= 1; }
        if termcade::down(input, termcade::Button.Down) { dy += 1; }
    }
    return dx, dy;
}

fn dash_cooldown(g: const Game&) -> i32 {
    return 400 * (100 - 11 * g.run.lv[U_FLARE]) / 100 * (100 - 4 * g.run.lv[U_HASTE]) / 100;
}

fn move_player(g: Game&, input: termcade::Input) {
    let r .= g.run;
    let dx, dy = read_direction(g, input);
    if r.iframes > 0 { r.iframes--; }
    if r.hurt > 0 { r.hurt--; }
    if r.dash_cd > 0 { r.dash_cd--; }
    if dx != 0 || dy != 0 { r.face_x = dx; r.face_y = dy; }

    if r.dash_t == 0 && r.dash_cd == 0 && (tapped(input, termcade::Button.A) || tapped(input, termcade::Button.B)) {
        r.dash_t = 10;
        r.dash_cd = dash_cooldown(g);
        r.dash_dx, r.dash_dy = aim(r.face_x, r.face_y, 156);
        r.iframes = max(r.iframes, 22);
        termcade::fx_shake(g.fx, 1.0, 6);
        burst(g, r.px, r.py, 18, 0x7ce8ff, 0xffffff, 1.0, 20);
    }
    if r.dash_t > 0 {
        r.pvx = r.dash_dx;
        r.pvy = r.dash_dy;
        r.dash_t--;
        if r.ticks % 2 == 0 { burst(g, r.px, r.py, 2, 0x7ce8ff, 0xffffff, 0.3, 18); }
        if r.dash_t == 0 {
            r.nova_r = (24 + 4 * r.lv[U_FLARE] + 3 * r.lv[U_REACH]) * FP;
            r.nova_x = r.px;
            r.nova_y = r.py;
            r.pvx = r.pvx / 3;
            r.pvy = r.pvy / 3;
        }
    } else {
        let top = 60 * (100 + 6 * r.lv[U_SWIFT]) / 100;
        let both = dx != 0 && dy != 0;
        let tx = dx * (if both { top * 181 / 256 } else { top });
        let ty = dy * (if both { top * 181 / 256 } else { top });
        r.pvx += clamp(tx - r.pvx, if tx == 0 { -6 } else { -11 }, if tx == 0 { 6 } else { 11 });
        r.pvy += clamp(ty - r.pvy, if ty == 0 { -6 } else { -11 }, if ty == 0 { 6 } else { 11 });
    }
    r.px += r.pvx;
    r.py += r.pvy;
    if r.px < PLAYER_R { r.px = PLAYER_R; r.pvx = 0; }
    if r.px > WORLD_UW - PLAYER_R { r.px = WORLD_UW - PLAYER_R; r.pvx = 0; }
    if r.py < PLAYER_R { r.py = PLAYER_R; r.pvy = 0; }
    if r.py > WORLD_UH - PLAYER_R { r.py = WORLD_UH - PLAYER_R; r.pvy = 0; }

    let mend = r.lv[U_MEND];
    if mend > 0 && r.hp < r.max_hp {
        r.regen++;
        if r.regen >= 420 - 60 * mend { r.regen = 0; r.hp++; }
    }
}

// The dash nova: damage and shove everything near the end point, and wipe enemy bullets.
fn nova(g: Game&) {
    let r .= g.run;
    if r.nova_r == 0 { return; }
    blast(g, r.nova_x, r.nova_y, r.nova_r, dmg_scale(g, 16), 120);
    add_ring(g, r.nova_x, r.nova_y, r.nova_r / FP + 3, 16, 0x7ce8ff);
    termcade::fx_shake(g.fx, 1.8, 10);
    termcade::fx_freeze(g.fx, 2);
    termcade::fx_flash(g.fx, 0x7ce8ff, 50, 8);
}

// ---- weapons ----

// Index of the closest living enemy within `limit` of a point, or -1.
fn nearest(g: const Game&, x: i32, y: i32, limit: i32, skip: i32[:]) -> i32 {
    let r .= g.run;
    var best:    i32 = -1;
    var best_d2: i32 = limit * limit;
    let n = r.mobs.len as i32;
    for j in n {
        let m .= r.mobs[j];
        if m.dead { continue; }
        var skipped = false;
        for s in skip { if s == j { skipped = true; } }
        if skipped { continue; }
        let dx = m.b.x - x;
        let dy = m.b.y - y;
        // Wardens and the Crown draw fire from three times as far as the swarm around them.
        let d2 = (dx * dx + dy * dy) / (if m.f.kind >= WARDEN { 9 } else { 1 });
        if d2 < best_d2 { best_d2 = d2; best = j; }
    }
    return best;
}

fn interval(g: const Game&, base: i32) -> i32 {
    return max(6, base * (100 - 8 * g.run.lv[U_HASTE]) / 100);
}

fn weapon_spark(g: Game&) {
    let r .= g.run;
    let level = r.lv[U_SPARK];
    if level == 0 { return; }
    r.spark_t--;
    if r.spark_t > 0 { return; }
    let range = (66 + 6 * r.lv[U_REACH]) * FP;
    let target = nearest(g, r.px, r.py, range, [-1; 0]);
    if target < 0 { r.spark_t = 4; return; }
    let evolved = r.lv[U_SPARK + U_EVOLVE] > 0;
    let count = if evolved { 6 } else { 1 + level / 2 + (if level == 5 { 0 } else { 0 }) };
    let damage = dmg_scale(g, if evolved { 12 } else { 6 + 2 * level });
    r.spark_t = if evolved { interval(g, 15) } else { interval(g, 30 - 3 * level) };
    let m .= r.mobs[target];
    let ux, uy = aim(m.b.x - r.px, m.b.y - r.py, 200);
    let pierce: i32 = (if level >= 3 { 1 } else { 0 }) + (if evolved { 2 } else { 0 });
    for k: i32 in count {
        let a = (2 * k - (count - 1)) * (if evolved { 4 } else { 5 }) / 2;
        spawn_shot(g, 0, r.px, r.py, rot_x(ux, uy, a), rot_y(ux, uy, a), damage, 26 + 3 * r.lv[U_REACH], pierce);
    }
    burst(g, r.px + ux / 40, r.py + uy / 40, 2, 0xfff1a8, 0xffffff, 0.6, 8);
}

fn weapon_halo(g: Game&) {
    let r .= g.run;
    let level = r.lv[U_HALO];
    if level == 0 { return; }
    let evolved = r.lv[U_HALO + U_EVOLVE] > 0;
    r.halo_a = (r.halo_a + 50 + level * 5) & 4095;
    let blades = if evolved { 8 } else { 1 + level };
    let radius = (12 + level + 2 * r.lv[U_REACH] + (if evolved { 6 } else { 0 })) * FP;
    let damage = dmg_scale(g, (if evolved { 7 } else { 3 }) + 2 * level);
    for b: i32 in blades {
        let a = (r.halo_a >> 4) + b * 256 / blades;
        let bx = r.px + cos_a(a) * radius / 1024;
        let by = r.py + sin_a(a) * radius / 1024;
        let cx = grid_column(g.grid, bx);
        let cy = grid_row(g.grid, by);
        for ry in cy - 1..cy + 2 {
            for rx in cx - 1..cx + 2 {
                var j = grid_first(g.grid, rx, ry);
                while j >= 0 {
                    let m .= r.mobs[j];
                    let dx = m.b.x - bx;
                    let dy = m.b.y - by;
                    let reach = KINDS[m.f.kind].radius + (if evolved { 280 } else { 220 });
                    if m.f.cool == 0 && !m.dead && dx * dx + dy * dy < reach * reach {
                        let kx, ky = aim(m.b.x - r.px, m.b.y - r.py, 22);
                        hit_foe(g, j, damage, kx, ky);
                        m.f.cool = 14;
                    }
                    j = g.grid.link[j];
                }
            }
        }
        if evolved && r.ticks % 3 == 0 { burst(g, bx, by, 1, 0xff8a3d, 0xffd166, 0.2, 14); }
    }
}

fn chain_reach(g: const Game&) -> i32 { return (22 + 3 * g.run.lv[U_REACH]) * FP; }

fn weapon_arc(g: Game&) {
    let r .= g.run;
    let level = r.lv[U_ARC];
    if level == 0 { return; }
    r.arc_t--;
    if r.arc_t > 0 { return; }
    let evolved = r.lv[U_ARC + U_EVOLVE] > 0;
    let range = (56 + 5 * r.lv[U_REACH]) * FP;
    var first: i32[3] = [-1; 3];
    let strands = if evolved { 3 } else { 1 };
    var found: i32 = 0;
    for s in strands {
        let t = nearest(g, r.px, r.py, range, first[..found]);
        if t < 0 { break; }
        first[found] = t;
        found++;
    }
    if found == 0 { r.arc_t = 5; return; }
    r.arc_t = if evolved { interval(g, 44) } else { interval(g, 124 - 12 * level) };
    let damage = dmg_scale(g, (if evolved { 18 } else { 10 }) + 3 * level);
    let jumps = if evolved { 7 } else { 1 + level };
    var hit:   i32[48] = [-1; 48];
    var total: i32     = 0;
    for s in found {
        var from_x = r.px;
        var from_y = r.py;
        var cur = first[s];
        for jump in jumps + 1 {
            let m .= r.mobs[cur];
            if r.zaps.len < r.zaps.cap { r.zaps.push(Zap { x0: from_x, y0: from_y, x1: m.b.x, y1: m.b.y, ttl: 9 }); }
            hit_foe(g, cur, damage, 0, 0);
            burst(g, m.b.x, m.b.y, 3, 0xbfe8ff, 0xffffff, 0.8, 12);
            if total < 48 { hit[total] = cur; total++; }
            from_x = m.b.x;
            from_y = m.b.y;
            let next = nearest(g, from_x, from_y, chain_reach(g), hit[..total]);
            if next < 0 { break; }
            cur = next;
        }
    }
    termcade::fx_shake(g.fx, 0.6, 4);
}

fn weapon_seeds(g: Game&) {
    let r .= g.run;
    let level = r.lv[U_SEEDS];
    if level == 0 { return; }
    r.seed_t--;
    if r.seed_t > 0 { return; }
    let evolved = r.lv[U_SEEDS + U_EVOLVE] > 0;
    let cap = 2 + level + (if evolved { 2 } else { 0 });
    r.seed_t = if evolved { interval(g, 100) } else { interval(g, 220 - 22 * level) };
    if r.mines >= cap { return; }
    let radius = 13 + level + r.lv[U_REACH] + (if evolved { 4 } else { 0 });
    let damage = dmg_scale(g, (if evolved { 28 } else { 14 }) + 5 * level);
    spawn_shot(g, 1, r.px - r.pvx * 3, r.py - r.pvy * 3, 0, 0, damage, 900, radius);
    burst(g, r.px, r.py, 4, 0x9be86a, 0xe6ffc0, 0.4, 16);
}

fn weapons(g: Game&) {
    weapon_spark(g);
    weapon_halo(g);
    weapon_arc(g);
    weapon_seeds(g);
}

// ---- projectiles ----

fn collect_shots(g: Game&) {
    let r .= g.run;
    r.shots.clear();
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        r.shots.push(ShotItem { e: o.entity, b: row.body, s: row.shot, gone: false });
    }
}

fn detonate(g: Game&, s: ShotItem&) {
    let r .= g.run;
    let evolved = r.lv[U_SEEDS + U_EVOLVE] > 0;
    let radius = s.s.pierce * FP;
    blast(g, s.b.x, s.b.y, radius, s.s.damage, 140);
    add_ring(g, s.b.x, s.b.y, s.s.pierce, 14, 0x9be86a);
    burst(g, s.b.x, s.b.y, 26, 0x9be86a, 0xfff7b0, 1.4, 26);
    termcade::fx_shake(g.fx, 1.4, 9);
    if evolved {
        for k: i32 in 6 {
            let a = r.ticks + k * 43;
            spawn_shot(g, 0, s.b.x, s.b.y, cos_a(a) * 180 / 1024, sin_a(a) * 180 / 1024, s.s.damage / 3, 22, 1);
        }
    }
    s.gone = true;
}

fn update_shots(g: Game&) {
    let r .= g.run;
    collect_shots(g);
    r.mines = 0;
    let n = r.shots.len as i32;
    for i in n {
        let s .= r.shots[i];
        s.s.life--;
        if s.s.life <= 0 { s.gone = true; continue; }
        if s.s.kind == 1 {
            r.mines++;
            if s.s.life >= 870 { continue; }
            let cx = grid_column(g.grid, s.b.x);
            let cy = grid_row(g.grid, s.b.y);
            var trip = false;
            for ry in cy - 1..cy + 2 {
                for rx in cx - 1..cx + 2 {
                    var j = grid_first(g.grid, rx, ry);
                    while j >= 0 {
                        let m .= r.mobs[j];
                        let dx = m.b.x - s.b.x;
                        let dy = m.b.y - s.b.y;
                        let reach = KINDS[m.f.kind].radius + 420;
                        if !m.dead && dx * dx + dy * dy < reach * reach { trip = true; }
                        j = g.grid.link[j];
                    }
                }
            }
            if trip { detonate(g, s); }
            continue;
        }
        s.b.x += s.b.vx;
        s.b.y += s.b.vy;
        if s.b.x < 0 || s.b.y < 0 || s.b.x > WORLD_UW || s.b.y > WORLD_UH { s.gone = true; continue; }
        let cx = grid_column(g.grid, s.b.x);
        let cy = grid_row(g.grid, s.b.y);
        var done = false;
        for ry in cy - 1..cy + 2 {
            for rx in cx - 1..cx + 2 {
                var j = grid_first(g.grid, rx, ry);
                while j >= 0 && !done {
                    let m .= r.mobs[j];
                    let dx = m.b.x - s.b.x;
                    let dy = m.b.y - s.b.y;
                    let reach = KINDS[m.f.kind].radius + 110;
                    if !m.dead && j != s.s.last && dx * dx + dy * dy < reach * reach {
                        hit_foe(g, j, s.s.damage, s.b.vx / 12, s.b.vy / 12);
                        burst(g, s.b.x, s.b.y, 2, 0xfff1a8, 0xffffff, 0.7, 10);
                        s.s.last = j;
                        s.s.pierce--;
                        if s.s.pierce < 0 { s.gone = true; done = true; }
                    }
                    j = g.grid.link[j];
                }
            }
        }
    }
    for i in n {
        let s .= r.shots[i];
        if s.gone { assert(emden::despawn(g.world, s.e) == emden::Status.Ok); continue; }
        assert(emden::replace(g.world, g.world.stores.body, s.e, s.b) == emden::Status.Ok);
        assert(emden::replace(g.world, g.world.stores.shot, s.e, s.s) == emden::Status.Ok);
    }
}

fn update_spits(g: Game&) {
    let r .= g.run;
    r.spits.clear();
    var cursor = emden::select<SpitRow>(g.world);
    var row = SpitRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        r.spits.push(SpitItem { e: o.entity, b: row.body, s: row.spit, gone: false });
    }
    let n = r.spits.len as i32;
    let reach = PLAYER_R + 70;
    for i in n {
        let s .= r.spits[i];
        s.s.life--;
        s.b.x += s.b.vx;
        s.b.y += s.b.vy;
        if s.s.life <= 0 || s.b.x < 0 || s.b.y < 0 || s.b.x > WORLD_UW || s.b.y > WORLD_UH { s.gone = true; continue; }
        if r.nova_r > 0 {
            let dx = s.b.x - r.nova_x;
            let dy = s.b.y - r.nova_y;
            if dx * dx + dy * dy < r.nova_r * r.nova_r {
                s.gone = true;
                burst(g, s.b.x, s.b.y, 2, 0xff7acb, 0xffffff, 0.6, 10);
                continue;
            }
        }
        let dx = s.b.x - r.px;
        let dy = s.b.y - r.py;
        if dx * dx + dy * dy < reach * reach && r.iframes == 0 && r.dash_t == 0 {
            hurt(g, s.s.damage, 7);
            s.gone = true;
        }
    }
    for i in n {
        let s .= r.spits[i];
        if s.gone { assert(emden::despawn(g.world, s.e) == emden::Status.Ok); continue; }
        assert(emden::replace(g.world, g.world.stores.body, s.e, s.b) == emden::Status.Ok);
        assert(emden::replace(g.world, g.world.stores.spit, s.e, s.s) == emden::Status.Ok);
    }
    r.nova_r = 0;
}

// ---- pickups ----

fn update_picks(g: Game&) {
    let r .= g.run;
    r.picks.clear();
    var cursor = emden::select<PickRow>(g.world);
    var row = PickRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        r.picks.push(PickItem { e: o.entity, b: row.body, p: row.pick, gone: false });
    }
    let magnet = (15 + 9 * r.lv[U_MAGNET]) * FP;
    var vacuum = false;
    let n = r.picks.len as i32;
    for i in n {
        let p .= r.picks[i];
        let dx = r.px - p.b.x;
        let dy = r.py - p.b.y;
        let d = hypot(dx, dy);
        if p.p.pulled == 0 && d < magnet { p.p.pulled = 1; }
        if p.p.pulled > 0 {
            p.p.pulled = min(p.p.pulled + 1, 70);
            p.b.vx, p.b.vy = aim(dx, dy, 70 + p.p.pulled * 2);
        } else {
            p.b.vx = p.b.vx * 15 / 16;
            p.b.vy = p.b.vy * 15 / 16;
        }
        p.b.x += p.b.vx;
        p.b.y += p.b.vy;
        if d < 300 {
            p.gone = true;
            match p.p.kind {
                0 => {
                    r.xp += p.p.value;
                    r.step_shards++;
                    if r.ticks % 3 == 0 { burst(g, p.b.x, p.b.y, 1, 0x7ce8ff, 0xffffff, 0.5, 10); }
                },
                1 => {
                    let healed = min(p.p.value, r.max_hp - r.hp);
                    r.hp += healed;
                    add_pop(g, r.px, r.py, max(healed, 1), 0x7cff9a);
                    burst(g, r.px, r.py, 14, 0x7cff9a, 0xffffff, 1.0, 28);
                    termcade::fx_flash(g.fx, 0x7cff9a, 50, 12);
                },
                _ => {
                    vacuum = true;
                    announce(g, 4, 70);
                    termcade::fx_flash(g.fx, 0xffd166, 70, 14);
                    burst(g, r.px, r.py, 30, 0xffd166, 0xffffff, 1.6, 30);
                },
            }
        }
    }
    for i in n {
        let p .= r.picks[i];
        if p.gone { assert(emden::despawn(g.world, p.e) == emden::Status.Ok); continue; }
        if vacuum { p.p.pulled = max(p.p.pulled, 1); }
        assert(emden::replace(g.world, g.world.stores.body, p.e, p.b) == emden::Status.Ok);
        assert(emden::replace(g.world, g.world.stores.pick, p.e, p.p) == emden::Status.Ok);
    }
}

// ---- levels and upgrades ----

fn weapons_owned(g: const Game&) -> i32 {
    var n: i32 = 0;
    for i in 4 { if g.run.lv[i] > 0 { n++; } }
    return n;
}

fn stats_owned(g: const Game&) -> i32 {
    var n: i32 = 0;
    for i in 4..12 { if g.run.lv[i] > 0 { n++; } }
    return n;
}

const WEAPON_SLOTS: i32 = 3;
const STAT_SLOTS:   i32 = 4;

// An evolution is offered once a weapon is maxed and its partner stat has two levels.
fn can_evolve(g: const Game&, weapon: i32) -> bool {
    return g.run.lv[weapon] >= MAX_LEVEL && g.run.lv[4 + weapon] >= 2 && g.run.lv[U_EVOLVE + weapon] == 0;
}

fn offered(g: const Game&, id: i32) -> bool {
    if id >= U_EVOLVE && id < U_EVOLVE + 4 { return can_evolve(g, id - U_EVOLVE); }
    if id == U_HEAL { return true; }
    let level = g.run.lv[id];
    if level >= MAX_LEVEL { return false; }
    if id < 4 { return level > 0 || weapons_owned(g) < WEAPON_SLOTS; }
    return level > 0 || stats_owned(g) < STAT_SLOTS;
}

fn begin_choice(g: Game&) {
    let r .= g.run;
    var pool: i32[20] = [0; 20];
    var n:    i32     = 0;
    for id: i32 in 16 { if offered(g, id) { pool[n] = id; n++; } }
    r.choices = 0;
    // An available evolution always takes the first slot.
    for w: i32 in 4 {
        if r.choices == 0 && can_evolve(g, w) { r.choice[0] = U_EVOLVE + w; r.choices = 1; }
    }
    var tries: i32 = 0;
    while r.choices < 3 && tries < 60 {
        tries++;
        if n == 0 { break; }
        let id = pool[roll(g, n)];
        if id >= U_EVOLVE { continue; }
        var dupe = false;
        for k in r.choices { if r.choice[k] == id { dupe = true; } }
        if !dupe { r.choice[r.choices] = id; r.choices++; }
    }
    while r.choices < 3 { r.choice[r.choices] = U_HEAL; r.choices++; if r.choices < 3 { break; } }
    r.picked = 0;
    r.lock = 36;
    r.phase = Phase.Choosing;
    termcade::cue(CUE_LEVEL, r.level);
    announce(g, 6, 50);
    termcade::fx_flash(g.fx, 0xffd166, 90, 14);
    burst(g, r.px, r.py, 40, 0xffd166, 0xffffff, 1.6, 36);
    add_ring(g, r.px, r.py, 30, 20, 0xffd166);
}

fn apply_upgrade(g: Game&, id: i32) {
    let r .= g.run;
    if id == U_HEAL { r.hp = min(r.max_hp, r.hp + 40); return; }
    r.lv[id]++;
    if id == U_VIGOR { r.max_hp += 25; r.hp = min(r.max_hp, r.hp + 25); }
    if id >= U_EVOLVE && id < U_EVOLVE + 4 {
        announce(g, 8, 110);
        termcade::fx_flash(g.fx, 0xffffff, 160, 24);
        termcade::fx_shake(g.fx, 2.0, 24);
        burst(g, r.px, r.py, 110, 0xffd166, 0xff7acb, 2.2, 56);
    }
}

fn check_level(g: Game&) {
    let r .= g.run;
    while r.xp >= xp_need(r.level) {
        r.xp -= xp_need(r.level);
        r.level++;
        r.pending++;
    }
    if r.pending > 0 && r.phase == Phase.Playing { begin_choice(g); }
}

// Pick the choice at `index`, then either show the next pending level or resume the run.
fn confirm_choice(g: Game&, index: i32) {
    let r .= g.run;
    let evolving = r.choice[index] >= U_EVOLVE && r.choice[index] < U_EVOLVE + 4;
    termcade::cue(if evolving { CUE_EVOLVE } else { CUE_CHOOSE });
    apply_upgrade(g, r.choice[index]);
    // A level is also a breather: a little health back.
    r.hp = min(r.max_hp, r.hp + 8);
    r.pending--;
    if r.pending > 0 { begin_choice(g); return; }
    r.phase = Phase.Playing;
    r.iframes = max(r.iframes, 45);
    r.lock = 0;
}

fn choose(g: Game&, input: termcade::Input) {
    let r .= g.run;
    if r.lock > 0 { r.lock--; }
    if tapped(input, termcade::Button.Left) { r.picked = max(0, r.picked - 1); }
    if tapped(input, termcade::Button.Right) { r.picked = min(r.choices - 1, r.picked + 1); }
    for k: i32 in 3 {
        if k < r.choices && termcade::typed(input, '1' + k) { r.picked = k; if r.lock == 0 { confirm_choice(g, k); return; } }
    }
    if r.lock == 0 && (tapped(input, termcade::Button.A) || tapped(input, termcade::Button.B) || tapped(input, termcade::Button.Start)) {
        confirm_choice(g, r.picked);
    }
}
