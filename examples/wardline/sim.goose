namespace wardline;

import .model;
import .field;
import .waves;
import termcade;
import emden;
import std;
import math;

fn burst(g: Game&, x: i32, y: i32, count: i32, color: u32, color2: u32, speed: f64, life: i32) {
    if termcade::fx_particle_count(g.fx) > 1700 { return; }
    termcade::fx_emit(g.fx, x / (U as f64), y / (U as f64), termcade::Burst { count: count, color: color, color2: color2, speed: speed,
        scatter: 0.6, life: life, drag: 0.92, size: 1.0 });
}

fn add_zap(g: Game&, x0: i32, y0: i32, x1: i32, y1: i32, ttl: i32, color: u32, width: i32 = 1) {
    if g.run.zaps.len >= g.run.zaps.cap { return; }
    g.run.zaps.push(Zap { x0, y0, x1, y1, ttl, ttl, color, width });
}

fn add_ring(g: Game&, x: i32, y: i32, to: i32, ticks: i32, color: u32) {
    if g.run.rings.len >= g.run.rings.cap { return; }
    g.run.rings.push(Ring { x: x, y: y, radius: 0, grow: max(1, to / ticks), ttl: ticks, total: ticks, color: color });
}

fn add_pop(g: Game&, x: i32, y: i32, value: i32, color: u32) {
    if g.run.pops.len >= g.run.pops.cap { return; }
    g.run.pops.push(Pop { x: x, y: y - U / 2, value: value, ttl: 40, color: color });
}

fn center_x(tx: i32) -> i32 { return tx * U + U / 2; }

// Damage a foe. Armor takes off a flat amount but never more than three fifths of the hit,
// and `pierce` ignores it. A foe that reaches zero hit points is queued for `reap`.
fn hurt(g: Game&, e: emden::Entity, amount: i32, pierce: bool, slow_ticks: i32 = 0, slow_pct: i32 = 0) {
    var foe = Foe { kind: 0, hp: 0, max: 0 };
    if emden::read(g.world, g.world.stores.foe, e, foe) != emden::Status.Ok || foe.hp <= 0 { return; }
    let armor = if pierce { 0 } else { KINDS[foe.kind].armor };
    foe.hp -= max(max(1, amount * 2 / 5), amount - armor);
    foe.flash = 4;
    if slow_ticks > 0 {
        foe.slow = max(foe.slow, slow_ticks);
        foe.pct = max(foe.pct, if foe.kind == BOSS { slow_pct / 2 } else { slow_pct });
    }
    assert(emden::replace(g.world, g.world.stores.foe, e, foe) == emden::Status.Ok);
    if foe.hp <= 0 && g.dead.len < g.dead.cap { g.dead.push(e); }
}

// The foe with the least distance left within `range` of a point, optionally ground only.
fn first_target(g: const Game&, x: i32, y: i32, range: i32, ground: bool, min_range: i32) -> emden::Entity, bool, i32, i32, i32, i32 {
    var best = emden::Entity { .. };
    var found = false;
    var best_left = INF;
    var bx:  i32 = 0;
    var by:  i32 = 0;
    var bvx: i32 = 0;
    var bvy: i32 = 0;
    var cursor = emden::spatial_near(g.foes, x, y, range);
    while true {
        let hit = emden::spatial_next(g.world, g.foes, cursor);
        if hit.status != emden::Status.Ok { break; }
        var foe = Foe { kind: 0, hp: 0, max: 0 };
        if emden::read(g.world, g.world.stores.foe, hit.entity, foe) != emden::Status.Ok || foe.hp <= 0 { continue; }
        if ground && KINDS[foe.kind].flies { continue; }
        if min_range > 0 && hypot(hit.x - x, hit.y - y) < min_range { continue; }
        if foe.left < best_left {
            best_left = foe.left;
            best = hit.entity;
            found = true;
            bx = hit.x;
            by = hit.y;
        }
    }
    if found {
        var body = Body { 0, 0, 0, 0 };
        if emden::read(g.world, g.world.stores.body, best, body) == emden::Status.Ok { bvx = body.vx; bvy = body.vy; }
    }
    return best, found, bx, by, bvx, bvy;
}

// ---- Foes ----

fn step_foe(g: Game&, row: FoeRow&) {
    let r .= g.run;
    let k = KINDS[row.foe.kind];
    var speed = k.speed;
    if row.foe.slow > 0 {
        speed = speed * (100 - row.foe.pct) / 100;
        row.foe.slow--;
        if row.foe.slow == 0 { row.foe.pct = 0; }
    }
    speed = max(1, speed);
    if row.foe.flash > 0 { row.foe.flash--; }
    var dx: i32 = 0;
    var dy: i32 = 0;
    if k.flies {
        // Flyers cross the open field in a straight line and ignore the maze.
        dx = WORLD_W - U / 2 - row.body.x;
        dy = (GATE_Y0 + GATE_H / 2) * U + row.foe.jy * 2 - row.body.y;
    } else {
        let at = idx(clamp(row.body.x / U, 0, FW - 1), clamp(row.body.y / U, 0, FH - 1));
        let d = r.field.step[at];
        if d < 8 {
            dx = (at % FW + DX[d]) * U + U / 2 + row.foe.jx - row.body.x;
            dy = (at / FW + DY[d]) * U + U / 2 + row.foe.jy - row.body.y;
        } else if r.field.dist[at] == 0 { dx = U; }
    }
    let dist = hypot(dx, dy);
    if dist > 0 {
        let moved = min(speed, dist);
        row.body.vx = dx * moved / dist;
        row.body.vy = dy * moved / dist;
        row.body.x += row.body.vx;
        row.body.y += row.body.vy;
    } else { row.body.vx = 0; row.body.vy = 0; }
    if k.flies { row.foe.left = max(0, WORLD_W - row.body.x); }
    else { row.foe.left = r.field.dist[idx(clamp(row.body.x / U, 0, FW - 1), clamp(row.body.y / U, 0, FH - 1))] * 26; }
    if row.body.x >= WORLD_W - U + U / 3 { row.foe.hp = LEAKED; }
    if row.foe.kind == BOSS {
        row.foe.timer--;
        if row.foe.timer <= 0 {
            row.foe.timer = 330;
            for i: i32 in 3 { if g.kids.len < g.kids.cap { g.kids.push(Kid { SWARMER, row.body.x, row.body.y + (i - 1) * U / 3, scaled_hp(SWARMER, r.wave) }); } }
            add_ring(g, row.body.x, row.body.y, U * 2, 20, 0xff5c7a);
        }
    }
}

fn move_foes(g: Game&) {
    let r .= g.run;
    emden::spatial_clear(g.foes);
    g.dead.clear();
    g.kids.clear();
    var cursor = emden::select<FoeRow>(g.world);
    var row = FoeRow { .. };
    var count: i32 = 0;
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        step_foe(g, row);
        assert(emden::replace(g.world, g.world.stores.body, o.entity, row.body) == emden::Status.Ok);
        assert(emden::replace(g.world, g.world.stores.foe, o.entity, row.foe) == emden::Status.Ok);
        emden::spatial_insert(g.foes, o.entity, row.body.x, row.body.y);
        if row.foe.hp == LEAKED && g.dead.len < g.dead.cap { g.dead.push(o.entity); }
        count++;
    }
    r.peak = max(r.peak, count);
}

// Resolve kills and leaks, then spawn what died enemies leave behind.
fn reap(g: Game&) {
    let r .= g.run;
    var killed: i32 = 0;
    var boss_down = false;
    var lost_lives: i32 = 0;
    for i in g.dead.len {
        let e = g.dead[i];
        var body = Body { 0, 0, 0, 0 };
        var foe = Foe { kind: 0, hp: 0, max: 0 };
        if emden::read(g.world, g.world.stores.body, e, body) != emden::Status.Ok { continue; }
        if emden::read(g.world, g.world.stores.foe, e, foe) != emden::Status.Ok { continue; }
        let k = KINDS[foe.kind];
        let color = KIND_COLORS[foe.kind];
        if foe.hp == LEAKED {
            r.lives -= k.leak;
            r.leaked += k.leak;
            lost_lives += k.leak;
            r.leak_flash = 18;
            burst(g, body.x, body.y, 10 + 4 * k.leak, 0xff3050, 0xffd0d8, 0.14, 26);
            termcade::fx_shake(g.fx, if foe.kind == BOSS { 4.0 } else { 1.5 }, if foe.kind == BOSS { 50 } else { 14 });
            termcade::fx_flash(g.fx, 0xff2040, if foe.kind == BOSS { 120 } else { 55 }, 16);
            if foe.kind == BOSS { announce(g, 6, 120); }
            if r.lives <= 0 && !r.god { r.lives = 0; r.phase = Phase.Lost; announce(g, 7, 200); termcade::tween_start(r.ended, 120); termcade::cue(CUE_LOST); }
            if r.god { r.lives = max(r.lives, 1); }
            continue;
        }
        let bounty = bounty_of(foe.kind, r.wave);
        r.gold += bounty;
        r.earned += bounty;
        r.kills++;
        r.wave_kills++;
        killed++;
        match foe.kind {
            BOSS => {
                boss_down = true;
                burst(g, body.x, body.y, 150, 0xffd166, 0xffffff, 0.3, 60);
                burst(g, body.x, body.y, 60, color, 0xffffff, 0.2, 50);
                termcade::fx_shake(g.fx, 4.0, 40);
                termcade::fx_flash(g.fx, 0xffe9a8, 110, 14);
                add_ring(g, body.x, body.y, U * 4, 36, 0xffd166);
                add_pop(g, body.x, body.y, bounty, 0xffd166);
                announce(g, 8, 130);
            },
            SPLITTER => {
                burst(g, body.x, body.y, 14, color, 0xffffff, 0.16, 26);
                for i: i32 in 3 { if g.kids.len < g.kids.cap { g.kids.push(Kid { SWARMER, body.x + (i - 1) * 50, body.y + ((i * 7) % 3 - 1) * 50, max(2, scaled_hp(SWARMER, r.wave) * 3 / 4) }); } }
                add_pop(g, body.x, body.y, bounty, color);
            },
            BRUTE => {
                burst(g, body.x, body.y, 22, color, 0xffffff, 0.17, 30);
                add_pop(g, body.x, body.y, bounty, color);
            },
            _ => { burst(g, body.x, body.y, if foe.kind == SWARMER { 3 } else { 6 }, color, 0xffffff, 0.13, 20); },
        }
    }
    if lost_lives > 0 { termcade::cue(CUE_LEAK, lost_lives); }
    if boss_down { termcade::cue(CUE_BOSS_DOWN); }
    if killed > 0 { termcade::cue(CUE_KILL, killed); }
    emden::despawn_many(g.world, g.dead[..]);
    g.dead.clear();
    for i in g.kids.len {
        let kid = g.kids[i];
        spawn_foe(g, kid.kind, kid.x, kid.y, kid.hp);
    }
    g.kids.clear();
}

// ---- Towers ----

fn queue_shot(g: Game&, row: ShotRow) {
    if g.born.len < g.born.cap { g.born.push(row); }
}

fn fire_bolt(g: Game&, t: Tower&, cx: i32, cy: i32, target: emden::Entity, tx: i32, ty: i32) {
    queue_shot(g, ShotRow { Body { x: cx, y: cy, vx: 0, vy: 0 }, Shot { kind: 0, damage: tower_damage(BOLT, t.level), target: target, life: 56, total: 56 } });
    burst(g, cx + (tx - cx) / 12, cy + (ty - cy) / 12, 1, 0xfff1a8, 0xffffff, 0.05, 6);
}

fn fire_mortar(g: Game&, t: Tower&, cx: i32, cy: i32, tx: i32, ty: i32, vx: i32, vy: i32) {
    let flight: i32 = 46;
    queue_shot(g, ShotRow { Body { x: cx, y: cy, vx: 0, vy: 0 }, Shot { kind: 1, damage: tower_damage(MORTAR, t.level), life: flight, total: flight,
        sx: cx, sy: cy, tx: clamp(tx + vx * flight * 3 / 4, 0, WORLD_W), ty: clamp(ty + vy * flight * 3 / 4, 0, WORLD_H),
        radius: SPLASH[t.level - 1] * U / 100 } });
    burst(g, cx, cy, 6, 0xffb36b, 0xfff0c0, 0.08, 12);
}

fn fire_frost(g: Game&, t: Tower&, cx: i32, cy: i32) {
    let range = tower_range(FROST, t.level);
    let mut_ticks = 100 + 20 * t.level;
    var cursor = emden::spatial_near(g.foes, cx, cy, range);
    var hits: emden::Entity[..] = [..400];
    while true {
        let hit = emden::spatial_next(g.world, g.foes, cursor);
        if hit.status != emden::Status.Ok { break; }
        if hits.len < hits.cap { hits.push(hit.entity); }
    }
    for e in hits { hurt(g, e, tower_damage(FROST, t.level), false, mut_ticks, SLOW[t.level - 1]); }
    add_ring(g, cx, cy, range, 22, 0x6ee7ff);
}

fn fire_arc(g: Game&, t: Tower&, cx: i32, cy: i32, first: emden::Entity, fx: i32, fy: i32) {
    var chain: emden::Entity[..] = [..8];
    var at = first;
    var px = fx;
    var py = fy;
    var from_x = cx;
    var from_y = cy;
    let jumps = CHAINS[t.level - 1];
    let base = tower_damage(ARC, t.level);
    for j in jumps {
        chain.push(at);
        hurt(g, at, base * (100 - 11 * j) / 100, false);
        add_zap(g, from_x, from_y, px, py, 9, 0xd7b8ff, 1);
        from_x = px;
        from_y = py;
        // The nearest foe not yet on the chain.
        var cursor = emden::spatial_near(g.foes, px, py, U * 17 / 10);
        var best = emden::Entity { .. };
        var found = false;
        var best_d = INF;
        var nx: i32 = 0;
        var ny: i32 = 0;
        while true {
            let hit = emden::spatial_next(g.world, g.foes, cursor);
            if hit.status != emden::Status.Ok { break; }
            var seen = false;
            for c in chain { if c == hit.entity { seen = true; } }
            if seen { continue; }
            var foe = Foe { kind: 0, hp: 0, max: 0 };
            if emden::read(g.world, g.world.stores.foe, hit.entity, foe) != emden::Status.Ok || foe.hp <= 0 { continue; }
            let d = hypot(hit.x - px, hit.y - py);
            if d < best_d { best_d = d; best = hit.entity; found = true; nx = hit.x; ny = hit.y; }
        }
        if !found { break; }
        at = best;
        px = nx;
        py = ny;
    }
}

fn fire_lance(g: Game&, t: Tower&, cx: i32, cy: i32, tx: i32, ty: i32) {
    let range = tower_range(LANCE, t.level);
    let d = max(1, hypot(tx - cx, ty - cy));
    let ux = (tx - cx) * 1024 / d;
    let uy = (ty - cy) * 1024 / d;
    let ex = cx + ux * range / 1024;
    let ey = cy + uy * range / 1024;
    let width = U * 4 / 10;
    var cursor = emden::spatial_area(g.foes, min(cx, ex) - width, min(cy, ey) - width, max(cx, ex) + width, max(cy, ey) + width);
    var hits: emden::Entity[..] = [..400];
    while true {
        let hit = emden::spatial_next(g.world, g.foes, cursor);
        if hit.status != emden::Status.Ok { break; }
        let along = ((hit.x - cx) * ux + (hit.y - cy) * uy) / 1024;
        let across = abs(((hit.x - cx) * uy - (hit.y - cy) * ux) / 1024);
        if along >= 0 && along <= range && across <= width && hits.len < hits.cap { hits.push(hit.entity); }
    }
    for e in hits { hurt(g, e, tower_damage(LANCE, t.level), true); }
    add_zap(g, cx, cy, ex, ey, 14, 0xb4ffd8, 2);
    burst(g, cx + ux * U / 1024, cy + uy * U / 1024, 5, 0x6dffb0, 0xffffff, 0.1, 10);
}

fn fire_tower(g: Game&, t: Tower&, body: Body) -> bool {
    let cx = body.x;
    let cy = body.y;
    let range = tower_range(t.kind, t.level);
    let ground = t.kind == MORTAR;
    let min_range = if t.kind == MORTAR { U * 13 / 10 } else { 0 };
    let e, found, x, y, vx, vy = first_target(g, cx, cy, range, ground, min_range);
    if !found { return false; }
    let d = max(1, hypot(x - cx, y - cy));
    t.aim_x = (x - cx) * 256 / d;
    t.aim_y = (y - cy) * 256 / d;
    match t.kind {
        BOLT => { fire_bolt(g, t, cx, cy, e, x, y); },
        MORTAR => { fire_mortar(g, t, cx, cy, x, y, vx, vy); },
        FROST => { fire_frost(g, t, cx, cy); },
        ARC => { fire_arc(g, t, cx, cy, e, x, y); },
        _ => { fire_lance(g, t, cx, cy, x, y); },
    }
    return true;
}

fn fire_towers(g: Game&) {
    g.born.clear();
    g.run.fired = 0;
    var cursor = emden::select<TowerRow>(g.world);
    var row = TowerRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        if row.tower.kind == WALL { continue; }
        var t = row.tower;
        if t.flash > 0 { t.flash--; }
        if t.cool > 0 { t.cool--; }
        else if fire_tower(g, t, row.body) {
            g.run.fired |= 1 << t.kind;
            t.cool = tower_reload(t.kind, t.level);
            t.flash = 7;
        }
        assert(emden::replace(g.world, g.world.stores.tower, o.entity, t) == emden::Status.Ok);
    }
}

// ---- Shots ----

fn explode(g: Game&, s: Shot) {
    var cursor = emden::spatial_near(g.foes, s.tx, s.ty, s.radius);
    var hits:  emden::Entity[..] = [..300];
    var depth: i32[..]           = [..300];
    while true {
        let hit = emden::spatial_next(g.world, g.foes, cursor);
        if hit.status != emden::Status.Ok { break; }
        if hits.len >= hits.cap { break; }
        var foe = Foe { kind: 0, hp: 0, max: 0 };
        if emden::read(g.world, g.world.stores.foe, hit.entity, foe) != emden::Status.Ok || KINDS[foe.kind].flies { continue; }
        hits.push(hit.entity);
        depth.push(hypot(hit.x - s.tx, hit.y - s.ty) * 100 / max(1, s.radius));
    }
    for i in hits.len { hurt(g, hits[i], s.damage * (100 - depth[i] * 4 / 10) / 100, false); }
    add_ring(g, s.tx, s.ty, s.radius, 14, 0xffb36b);
    burst(g, s.tx, s.ty, 18, 0xff8a3d, 0xfff0c0, 0.16, 22);
    termcade::fx_shake(g.fx, 0.6, 5);
}

fn move_shots(g: Game&) {
    g.gone.clear();
    var cursor = emden::select<ShotRow>(g.world);
    var row = ShotRow { .. };
    while true {
        let o = emden::next(g.world, cursor, row);
        if o.status != emden::Status.Ok { break; }
        var finished = false;
        row.shot.life--;
        if row.shot.kind == 0 {
            var tb = Body { 0, 0, 0, 0 };
            var tf = Foe { kind: 0, hp: 0, max: 0 };
            var live = emden::read(g.world, g.world.stores.body, row.shot.target, tb) == emden::Status.Ok
                && emden::read(g.world, g.world.stores.foe, row.shot.target, tf) == emden::Status.Ok && tf.hp > 0;
            if !live {
                // The target is gone: look for another one near the bolt.
                let e, found, x, y, vx, vy = first_target(g, row.body.x, row.body.y, U * 2, false, 0);
                if found { row.shot.target = e; tb = Body { x, y, vx, vy }; live = true; }
            }
            if live {
                let dx = tb.x - row.body.x;
                let dy = tb.y - row.body.y;
                let d = hypot(dx, dy);
                let speed: i32 = 34;
                if d <= speed + 40 {
                    hurt(g, row.shot.target, row.shot.damage, false);
                    burst(g, tb.x, tb.y, 2, 0xfff1a8, 0xffffff, 0.08, 8);
                    finished = true;
                } else {
                    row.body.vx = dx * speed / d;
                    row.body.vy = dy * speed / d;
                }
            }
            row.body.x += row.body.vx;
            row.body.y += row.body.vy;
            if row.shot.life <= 0 || !in_world(row.body.x, row.body.y) { finished = true; }
        } else {
            let t = row.shot.total - row.shot.life;
            row.body.x = row.shot.sx + (row.shot.tx - row.shot.sx) * t / row.shot.total;
            row.body.y = row.shot.sy + (row.shot.ty - row.shot.sy) * t / row.shot.total;
            if row.shot.life <= 0 { explode(g, row.shot); finished = true; }
        }
        if finished { if g.gone.len < g.gone.cap { g.gone.push(o.entity); } continue; }
        assert(emden::replace(g.world, g.world.stores.body, o.entity, row.body) == emden::Status.Ok);
        assert(emden::replace(g.world, g.world.stores.shot, o.entity, row.shot) == emden::Status.Ok);
    }
    emden::despawn_many(g.world, g.gone[..]);
    g.gone.clear();
    for i in g.born.len { emden::spawn(g.world, g.born[i]); }
    g.born.clear();
}

fn in_world(x: i32, y: i32) -> bool { return x > -U && y > -U && x < WORLD_W + U && y < WORLD_H + U; }

fn age_effects(g: Game&) {
    let r .= g.run;
    var keep: i32 = 0;
    for i in r.zaps.len { let z .= r.zaps[i]; z.ttl--; if z.ttl > 0 { r.zaps[keep] = z; keep++; } }
    r.zaps.resize(keep);
    keep = 0;
    for i in r.rings.len { let z .= r.rings[i]; z.ttl--; z.radius += z.grow; if z.ttl > 0 { r.rings[keep] = z; keep++; } }
    r.rings.resize(keep);
    keep = 0;
    for i in r.pops.len { let z .= r.pops[i]; z.ttl--; z.y -= 6; if z.ttl > 0 { r.pops[keep] = z; keep++; } }
    r.pops.resize(keep);
    if r.leak_flash > 0 { r.leak_flash--; }
    if r.note_t > 0 { r.note_t--; }
    if r.bad_t > 0 { r.bad_t--; }
}

fn simulate(g: Game&) {
    g.run.ticks++;
    run_waves(g);
    move_foes(g);
    fire_towers(g);
    move_shots(g);
    reap(g);
    age_effects(g);
    // Shots last, so a crowded step keeps its milestones; one cue per tower kind that fired.
    for kind: i32 in TOWER_KINDS { if (g.run.fired & (1 << kind)) != 0 { termcade::cue(CUE_SHOT, kind); } }
}
