namespace gloamdeep;

import .build;
import .data;
import .dungeon;
import .items;
import .light;
import .state;
import termcade;
import emden;
import loon;
import math;
import std;

// Damage, death, status effects and experience.

const ST_POISON = 0;
const ST_BURN = 1;
const ST_STUN = 2;

fn burst(game: Game&, tx: i32, ty: i32, color: u32, count: i32, speed: f64 = 0.8, life: i32 = 28, color2: u32 = 0xffffff) {
    termcade::fx_emit(game.fx, center_px(tx), center_px(ty),
        termcade::Burst { count: count, color: color, color2: color2, speed: speed, life: life, gravity: 0.02, .. });
}

fn floater_at(game: Game&, tx: i32, ty: i32, text: const u8[:], color: u32) {
    floater(game, tx * TILE + 1 - termcade::text_width_px(text) / 2, ty * TILE - 5, text, color);
}

fn monster_title(game: const Game&, e: emden::Entity) -> u8[>..] {
    let brain = brain_of(game, e);
    let kind = elite_of(game, e);
    return if kind == E_NONE { str(monster_defs[brain.kind].name) } else { str(elite_names[kind], " ", monster_defs[brain.kind].name) };
}

fn xp_for(game: const Game&, e: emden::Entity) -> i32 {
    let brain = brain_of(game, e);
    var xp: i32 = monster_defs[brain.kind].xp;
    if brain.kind == M_GLOOP && brain.size < 2 { xp = 1; }
    if elite_of(game, e) != E_NONE { xp = xp * 2; }
    return xp;
}

fn gain_xp(game: Game&, amount: i32) {
    game.xp += amount;
    while game.level < MAX_LEVEL && game.xp >= xp_levels[game.level] {
        game.level++;
        var h = health_of(game, game.player);
        h.max = max_health(game.level);
        h.hp = min(h.max, h.hp + 8);
        set_health(game, game.player, h);
        recalc_player(game);
        let p = player_pos(game);
        say(game, str("You feel stronger. Level ", game.level, "."), 0x7ce8ff);
        floater_at(game, p.x, p.y - 1, "LEVEL UP", 0x7ce8ff);
        burst(game, p.x, p.y, 0x7ce8ff, 26, 1.1, 40);
        glow(game, p.x, p.y, 7, 0x9fefff, 18);
        termcade::fx_flash(game.fx, 0x7ce8ff, 50, 14);
    }
}

fn wake(game: Game&, e: emden::Entity) {
    var b = brain_of(game, e);
    if b.mode == MODE_SLEEP {
        b.mode = MODE_HUNT;
        set_brain(game, e, b);
    }
    if dormant(game, e) { ok(emden::remove(game.world, game.world.stores.dormant, e)); }
}

fn heal_player(game: Game&, amount: i32) {
    var h = health_of(game, game.player);
    let gained = min(amount, h.max - h.hp);
    h.hp += gained;
    set_health(game, game.player, h);
    let p = player_pos(game);
    if gained > 0 { floater_at(game, p.x, p.y, str("+", gained), 0x6bff8a); burst(game, p.x, p.y, 0x6bff8a, 10, 0.5, 26); }
}

fn drop_loot(game: Game&, e: emden::Entity) {
    let p = pos_of(game, e);
    let elite = elite_of(game, e);
    let kind = brain_of(game, e).kind;
    if kind == M_IMP || (kind == M_GLOOP && brain_of(game, e).size < 2) { return; }
    let gold_chance: i32 = if elite != E_NONE { 100 } else { 35 };
    if chance(game, gold_chance) {
        let _ = emden::enqueue(game.queue, Edit.SpawnItem { ItemBundle { p, gold_pile(game), Visual { .. } } });
    }
    let item_chance: i32 = if elite != E_NONE { 55 } else { 14 };
    let bonus_depth: i32 = if elite != E_NONE { 1 } else { 0 };
    if elite == E_GILDED || chance(game, item_chance) {
        for step: i32 in 0..8 {
            let nx = p.x + dir_x(step);
            let ny = p.y + dir_y(step);
            if standable(game, nx, ny) && !occupied(game, nx, ny) {
                let _ = emden::enqueue(game.queue, Edit.SpawnItem { ItemBundle { Pos { nx, ny },
                    random_item(game, game.depth + bonus_depth, elite != E_NONE), Visual { .. } } });
                break;
            }
        }
    }
}

fn kill_monster(game: Game&, e: emden::Entity, by_player: bool) {
    let p = pos_of(game, e);
    let brain = brain_of(game, e);
    let def = monster_defs[brain.kind];
    let title = monster_title(game, e);
    let _ = emden::enqueue(game.queue, Edit.Despawn { e });
    burst(game, p.x, p.y, def.color, 18, 1.0, 34, def.dark);
    burst(game, p.x, p.y, 0xffffff, 6, 1.5, 14);
    if brain.kind == M_GLOOP { burst(game, p.x, p.y, 0x6fd06a, 14, 0.7, 40, 0x2c7a3a); }
    if !by_player { return; }
    game.kills++;
    gain_xp(game, xp_for(game, e));
    say(game, str("You slay the ", title, "."), 0xffd166);
    let inv = inventory_of(game);
    if has_charm(inv, C_FANG) { heal_player(game, 2); }
    drop_loot(game, e);
    if brain.kind == M_WARDEN { start_victory(game, p); }
}

fn start_victory(game: Game&, at_pos: Pos) {
    game.boss_dead = true;
    game.win_timer = 110;
    say(game, "The Pale Wickward gutters out. Light floods the deep.", 0xfff0c0);
    termcade::fx_flash(game.fx, 0xfff4d0, 230, 40);
    termcade::fx_shake(game.fx, 3.0, 40);
    glow(game, at_pos.x, at_pos.y, 14, 0xfff4d0, 100);
    for k: i32 in 0..6 { burst(game, at_pos.x, at_pos.y, 0xfff0c0, 40, 1.4 + k * 0.2, 80, 0xffb347); }
    for m in monsters(game) {
        if m != game.player && brain_of(game, m).kind != M_WARDEN {
            let q = pos_of(game, m);
            let _ = emden::enqueue(game.queue, Edit.Despawn { m });
            burst(game, q.x, q.y, 0xfff0c0, 12, 0.9, 40);
        }
    }
}

// Close a monster-side spawn at a free tile next to (x, y), via the command queue.
fn spawn_near(game: Game&, kind: i32, x: i32, y: i32, elite: i32, size: i32, hp: i32) -> bool {
    for step: i32 in 0..8 {
        let nx = x + dir_x(step);
        let ny = y + dir_y(step);
        if !standable(game, nx, ny) || occupied(game, nx, ny) { continue; }
        let taken = queued_spawn_at(game, nx, ny);
        if taken { continue; }
        let h = if hp > 0 { hp } else { monster_health(game, kind, elite, size) };
        let bundle = MonsterBundle { Pos { nx, ny }, Health { h, h }, monster_fighter(game, kind, elite, size),
            Brain { kind, MODE_HUNT, 3, 0, 0, size }, Status { .. }, Visual { face: 1, .. } };
        let _ = emden::enqueue(game.queue, Edit.Spawn { bundle });
        game.pending_spawns[game.pending_count] = Pos { nx, ny };
        game.pending_count++;
        burst(game, nx, ny, monster_defs[kind].color, 8, 0.6, 22);
        return true;
    }
    return false;
}

fn queued_spawn_at(game: const Game&, x: i32, y: i32) -> bool {
    for i: i32 in 0..game.pending_count { if game.pending_spawns[i].x == x && game.pending_spawns[i].y == y { return true; } }
    return false;
}

// Apply a monster-bound hit. Returns true if it died.
fn damage_monster(game: Game&, e: emden::Entity, amount: i32, color: u32, crit: bool, by_player: bool) -> bool {
    var h = health_of(game, e);
    if h.hp <= 0 { return false; }
    let p = pos_of(game, e);
    let brain = brain_of(game, e);
    h.hp -= amount;
    set_health(game, e, h);
    var v = visual_of(game, e);
    v.flash = 8;
    set_visual(game, e, v);
    wake(game, e);
    let number: u8[>..] = if crit { str(amount, "!") } else { str(amount) };
    floater_at(game, p.x, p.y, number, if crit { 0xffe060 } else { color });
    burst(game, p.x, p.y, monster_defs[brain.kind].color, 4 + amount / 2, 0.7, 20);
    if crit { termcade::fx_shake(game.fx, 1.0, 6); }
    if h.hp <= 0 { kill_monster(game, e, by_player); return true; }
    if brain.kind == M_GLOOP && brain.size >= 2 && h.hp >= 4 {
        let half = h.hp / 2;
        h.hp = h.hp - half;
        set_health(game, e, h);
        var b = brain;
        b.size = 1;
        set_brain(game, e, b);
        if spawn_near(game, M_GLOOP, p.x, p.y, E_NONE, 1, half) { say(game, "The Mire Gloop splits in two.", 0x6fd06a); }
    }
    return false;
}

fn die(game: Game&, cause: const u8[:]) {
    if game.phase != PHASE_PLAY { return; }
    game.phase = PHASE_DEAD;
    game.cause.clear();
    game.cause.append(if cause.len > 58 { cause[..58] } else { cause });
    let p = player_pos(game);
    termcade::tween_start(game.ended, 150);
    termcade::fx_shake(game.fx, 3.0, 30);
    termcade::fx_flash(game.fx, 0xff2040, 200, 40);
    burst(game, p.x, p.y, 0xff4060, 60, 1.6, 70, 0xffb0c0);
    say(game, str("You die. ", cause, "."), 0xff5060);
}

fn hurt_player(game: Game&, amount: i32, cause: const u8[:], color: u32 = 0xff5060) {
    if game.phase != PHASE_PLAY || amount <= 0 { return; }
    var h = health_of(game, game.player);
    h.hp = max(0, h.hp - amount);
    set_health(game, game.player, h);
    let p = player_pos(game);
    var v = visual_of(game, game.player);
    v.flash = 8;
    set_visual(game, game.player, v);
    game.hurt = 12;
    game.last_hit = amount;
    floater_at(game, p.x, p.y, str("-", amount), color);
    burst(game, p.x, p.y, 0xff3050, 5 + amount, 0.8, 24);
    termcade::fx_shake(game.fx, min(3.0, 0.8 + amount / 4.0), 8 + min(10, amount));
    if amount >= 6 { termcade::fx_flash(game.fx, 0xff2040, 90, 12); }
    if h.hp <= 0 { die(game, cause); }
}

fn apply_status(game: Game&, e: emden::Entity, which: i32, turns: i32) {
    var s = status_of(game, e);
    let p = pos_of(game, e);
    let is_player = e == game.player;
    if is_player {
        let inv = inventory_of(game);
        if which == ST_POISON && has_charm(inv, C_WARD) { say(game, "Your signet flares and drinks the venom.", 0x6bff8a); return; }
        if which == ST_BURN && has_charm(inv, C_CINDER) { return; }
    } else if which == ST_BURN && elite_of(game, e) == E_BLAZING { return; }
    match which {
        ST_POISON => {
            s.poison = max(s.poison, turns);
            floater_at(game, p.x, p.y - 1, "POISON", 0x9bff6a);
        },
        ST_BURN => {
            s.burn = max(s.burn, turns);
            floater_at(game, p.x, p.y - 1, "BURN", 0xffa040);
        },
        _ => {
            s.stun = max(s.stun, turns);
            floater_at(game, p.x, p.y - 1, "STUN", 0xffe060);
        },
    }
    set_status(game, e, s);
    if which == ST_BURN { burst(game, p.x, p.y, 0xff8a30, 8, 0.5, 24, 0xffd060); }
    if which == ST_STUN { burst(game, p.x, p.y, 0xffe060, 6, 0.5, 20); }
    if which == ST_POISON { burst(game, p.x, p.y, 0x7be84a, 6, 0.4, 24); }
}

fn weapon_def_of(game: const Game&) -> WeaponDef {
    let inv = inventory_of(game);
    let w = inv.equip[SLOT_WEAPON];
    return if w.kind == I_WEAPON { weapon_defs[w.sub] } else { WeaponDef { "Bare Hands", 1, 2, "", 1 } };
}

fn weapon_sub(game: const Game&) -> i32 {
    let inv = inventory_of(game);
    let w = inv.equip[SLOT_WEAPON];
    return if w.kind == I_WEAPON { w.sub } else { -1 };
}

// One melee swing at `target`, with crits, sneak attacks and weapon riders.
fn player_strike(game: Game&, target: emden::Entity) {
    let f = fighter_of(game, game.player);
    let tf = fighter_of(game, target);
    let sub = weapon_sub(game);
    let brain = brain_of(game, target);
    var dmg: i32 = f.low + roll(game, f.high - f.low + 1);
    let crit_chance: i32 = if sub == W_KNIFE { 25 } else { 6 };
    let crit = chance(game, crit_chance);
    if crit { dmg = dmg * (if sub == W_KNIFE { 3 } else { 2 }); }
    let sneaky = brain.mode == MODE_SLEEP;
    if sneaky { dmg = dmg * 2; }
    dmg = max(1, dmg - tf.armor);
    let p = player_pos(game);
    let tp = pos_of(game, target);
    var v = visual_of(game, game.player);
    v.ox = (tp.x - p.x) * 14;
    v.oy = (tp.y - p.y) * 14;
    v.face = if tp.x != p.x { sign(tp.x - p.x) } else { v.face };
    set_visual(game, game.player, v);
    let title = monster_title(game, target);
    let killed = damage_monster(game, target, dmg, 0xffffff, crit || sneaky, true);
    if !killed {
        say(game, str(if sneaky { "You ambush the " } else if crit { "A cutting blow to the " } else { "You hit the " }, title, " for ", dmg, "."), 0xdde3f5);
        let inv = inventory_of(game);
        if sub == W_HAMMER && chance(game, 30) { apply_status(game, target, ST_STUN, 3); }
        if has_charm(inv, C_CINDER) && chance(game, 20) { apply_status(game, target, ST_BURN, 3); }
    }
}

fn kill_text(game: const Game&) -> u8[>..] { return str("Slain on floor ", game.depth); }
