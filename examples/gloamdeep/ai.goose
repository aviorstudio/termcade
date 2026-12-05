namespace gloamdeep;

import .build;
import .combat;
import .data;
import .dungeon;
import .fov;
import .items;
import .light;
import .state;
import termcade;
import emden;
import std;

// Monster behaviour. Every monster gets energy from its speed each turn and acts once per
// 100 energy. Behaviours: rusher (rat, imp, gloop), erratic hit-and-run (bat), archer that
// keeps its distance and telegraphs its aim, ambusher (lurker), summoner (cantor) and the
// heavy windup of the brute and the Wickward.

fn can_step(game: const Game&, x: i32, y: i32, dx: i32, dy: i32) -> bool {
    if !standable(game, x + dx, y + dy) { return false; }
    if dx != 0 && dy != 0 {
        if tile_at(game, x + dx, y) == WALL || tile_at(game, x, y + dy) == WALL { return false; }
    }
    return true;
}

fn notice_radius(game: const Game&) -> i32 {
    return if status_of(game, game.player).dark > 0 { 4 } else { 9 };
}

fn sees_player(game: const Game&, x: i32, y: i32, radius: i32) -> bool {
    let p = player_pos(game);
    return cheb(x, y, p.x, p.y) <= radius && line_clear(game.opaque[..], MAP_W, x, y, p.x, p.y);
}

fn move_monster(game: Game&, e: emden::Entity, x: i32, y: i32, dx: i32, dy: i32) {
    set_pos(game, e, Pos { x + dx, y + dy });
    var v = visual_of(game, e);
    v.ox = -dx * 30;
    v.oy = -dy * 30;
    if dx != 0 { v.face = dx; }
    set_visual(game, e, v);
    if tile_at(game, x + dx, y + dy) == DOOR_CLOSED {
        game.tiles[at(x + dx, y + dy)] = DOOR_OPEN;
        game.opaque[at(x + dx, y + dy)] = 0;
    }
}

// Move one step along the player-distance field. `away` flees instead of chasing.
fn field_step(game: Game&, e: emden::Entity, pos: Pos, away: bool) -> bool {
    let here = game.dist[at(pos.x, pos.y)];
    if here < 0 { return false; }
    var best_x: i32 = 0;
    var best_y: i32 = 0;
    var best:   i32 = here;
    var found = false;
    for step: i32 in 0..8 {
        let dx = dir_x(step);
        let dy = dir_y(step);
        if !can_step(game, pos.x, pos.y, dx, dy) || occupied(game, pos.x + dx, pos.y + dy) { continue; }
        let d = game.dist[at(pos.x + dx, pos.y + dy)];
        if d < 0 { continue; }
        if (!away && d < best) || (away && d > best) { best = d; best_x = dx; best_y = dy; found = true; }
    }
    if !found { return false; }
    move_monster(game, e, pos.x, pos.y, best_x, best_y);
    return true;
}

fn random_step(game: Game&, e: emden::Entity, pos: Pos) -> bool {
    let first = roll(game, 8);
    for k: i32 in 0..8 {
        let step = (first + k) % 8;
        let dx = dir_x(step);
        let dy = dir_y(step);
        if can_step(game, pos.x, pos.y, dx, dy) && !occupied(game, pos.x + dx, pos.y + dy) {
            move_monster(game, e, pos.x, pos.y, dx, dy);
            return true;
        }
    }
    return false;
}

fn verb_of(kind: i32) -> const u8[:] {
    return match kind {
        M_RAT => "gnaws",
        M_BAT => "nips",
        M_GLOOP => "slimes",
        M_ARCHER => "stabs",
        M_LURKER => "claws",
        M_CANTOR => "raps",
        M_IMP => "scratches",
        M_BRUTE => "pummels",
        _ => "strikes",
    };
}

fn monster_melee(game: Game&, e: emden::Entity, pos: Pos, bonus: i32 = 0) {
    let f = fighter_of(game, e);
    let brain = brain_of(game, e);
    let p = player_pos(game);
    let pf = fighter_of(game, game.player);
    let elite = elite_of(game, e);
    let title = monster_title(game, e);
    var dmg: i32 = f.low + roll(game, f.high - f.low + 1) + bonus;
    dmg = max(1, dmg - pf.armor);
    var v = visual_of(game, e);
    v.ox = (p.x - pos.x) * 14;
    v.oy = (p.y - pos.y) * 14;
    set_visual(game, e, v);
    say(game, str("The ", title, " ", verb_of(brain.kind), " you for ", dmg, "."), 0xff9d9d);
    var cause: u8[>..] = [];
    cause.append("Slain by a ");
    cause.append(title);
    hurt_player(game, dmg, cause);
    if game.phase != PHASE_PLAY { return; }
    if elite == E_VENOMOUS { apply_status(game, game.player, ST_POISON, 5); }
    if elite == E_BLAZING { apply_status(game, game.player, ST_BURN, 3); }
    let inv = inventory_of(game);
    let lamp = inv.equip[SLOT_LANTERN];
    if lamp.kind == I_LANTERN && lamp.sub == L_EMBER { apply_status(game, e, ST_BURN, 3); }
}

fn shoot(game: Game&, e: emden::Entity, pos: Pos, aim: Pos, dmg_low: i32, dmg_high: i32, burn: bool) {
    let p = player_pos(game);
    bolt(game, pos.x, pos.y, aim.x, aim.y, if burn { 0xff8a30 } else { 0xd8d2b0 });
    glow(game, aim.x, aim.y, 3, if burn { 0xff7a30 } else { 0xd8d2b0 }, 10);
    if p.x != aim.x || p.y != aim.y {
        say(game, "The bolt strikes where you were.", 0x8a93b8);
        burst(game, aim.x, aim.y, 0xd8d2b0, 8, 0.6, 20);
        return;
    }
    let pf = fighter_of(game, game.player);
    let dmg = max(1, dmg_low + roll(game, dmg_high - dmg_low + 1) - pf.armor / 2);
    let title = monster_title(game, e);
    say(game, str("The ", title, "'s bolt hits you for ", dmg, "."), 0xff9d9d);
    var cause: u8[>..] = [];
    cause.append("Shot by a ");
    cause.append(title);
    hurt_player(game, dmg, cause);
    if burn && game.phase == PHASE_PLAY { apply_status(game, game.player, ST_BURN, 3); }
}

fn summon(game: Game&, e: emden::Entity, pos: Pos, count: i32) {
    var made: i32 = 0;
    for _ in count { if spawn_near(game, M_IMP, pos.x, pos.y, E_NONE, 2, 0) { made++; } }
    if made > 0 {
        say(game, str("The ", monster_title(game, e), " calls out. ", made, " imps flare into being."), 0xffd070);
        glow(game, pos.x, pos.y, 5, 0xffd070, 14);
        floater_at(game, pos.x, pos.y - 1, "SUMMON", 0xffd070);
    }
}

fn monster_act(game: Game&, e: emden::Entity) {
    let pos = pos_of(game, e);
    var brain = brain_of(game, e);
    let p = player_pos(game);
    let d = cheb(pos.x, pos.y, p.x, p.y);
    let kind = brain.kind;

    if brain.mode == MODE_SLEEP {
        if dormant(game, e) {
            if d <= 2 && line_clear(game.opaque[..], MAP_W, pos.x, pos.y, p.x, p.y) {
                wake(game, e);
                brain.mode = MODE_HUNT;
                set_brain(game, e, brain);
                say(game, "A Grave Lurker lunges out of the dark!", 0xff9d9d);
                floater_at(game, pos.x, pos.y - 1, "!", 0xff5060);
                if d <= 1 { monster_melee(game, e, pos, 2); }
            }
        } else if kind == M_WARDEN {
            if sees_player(game, pos.x, pos.y, 12) {
                brain.mode = MODE_HUNT;
                brain.timer = 3;
                set_brain(game, e, brain);
                say(game, "The Pale Wickward rises, wreathed in cold flame.", 0xfff0c0);
                termcade::fx_shake(game.fx, 2.5, 30);
                termcade::fx_flash(game.fx, 0xfff0c0, 120, 20);
                glow(game, pos.x, pos.y, 9, 0xfff0c0, 40);
            }
        } else if sees_player(game, pos.x, pos.y, notice_radius(game)) && chance(game, if d <= 3 { 80 } else { 40 }) {
            brain.mode = MODE_HUNT;
            set_brain(game, e, brain);
            floater_at(game, pos.x, pos.y - 1, "!", 0xff5060);
        }
        return;
    }

    // Held windups resolve first.
    if brain.mode == MODE_AIM {
        brain.mode = MODE_HUNT;
        brain.timer = 2;
        set_brain(game, e, brain);
        let burn = kind == M_WARDEN;
        shoot(game, e, pos, Pos { brain.tx, brain.ty }, if kind == M_WARDEN { 6 } else { fighter_of(game, e).low },
            if kind == M_WARDEN { 9 } else { fighter_of(game, e).high }, burn);
        return;
    }
    if brain.mode == MODE_WIND {
        brain.mode = MODE_REST;
        set_brain(game, e, brain);
        var reach: i32 = 0;
        if kind == M_WARDEN { reach = 2; }
        termcade::fx_shake(game.fx, if kind == M_WARDEN { 3.0 } else { 2.0 }, 14);
        burst(game, brain.tx, brain.ty, 0xc0a080, 22, 1.0, 26, 0xffffff);
        for dy: i32 in -reach..reach + 1 {
            for dx: i32 in -reach..reach + 1 {
                if tile_at(game, brain.tx + dx, brain.ty + dy) != WALL {
                    burst(game, brain.tx + dx, brain.ty + dy, 0xc0a080, 3, 0.8, 18);
                }
            }
        }
        if cheb(p.x, p.y, brain.tx, brain.ty) <= reach {
            let pf = fighter_of(game, game.player);
            let f = fighter_of(game, e);
            let dmg = max(1, f.low + roll(game, f.high - f.low + 1) + (if kind == M_WARDEN { 3 } else { 2 }) - pf.armor);
            say(game, str("The ", monster_title(game, e), " smashes you for ", dmg, "."), 0xff9d9d);
            hurt_player(game, dmg, if kind == M_WARDEN { "Crushed by the Pale Wickward" } else { "Crushed by a Stone Brute" });
        } else { say(game, str("The ", monster_title(game, e), " smashes the empty floor."), 0x8a93b8); }
        return;
    }
    if brain.mode == MODE_REST {
        brain.mode = MODE_HUNT;
        set_brain(game, e, brain);
        return;
    }

    let near = d <= 1;
    match kind {
        M_BAT => {
            if brain.timer > 0 {
                brain.timer--;
                set_brain(game, e, brain);
                if !field_step(game, e, pos, true) { random_step(game, e, pos); }
                return;
            }
            if near { monster_melee(game, e, pos); brain.timer = 1; set_brain(game, e, brain); return; }
            if chance(game, 35) && random_step(game, e, pos) { return; }
            field_step(game, e, pos, false);
        },
        M_ARCHER => {
            let los = line_clear(game.opaque[..], MAP_W, pos.x, pos.y, p.x, p.y);
            if brain.timer > 0 { brain.timer--; set_brain(game, e, brain); }
            if d <= 2 {
                if !field_step(game, e, pos, true) && near { monster_melee(game, e, pos); }
            } else if d <= 8 && los && brain.timer <= 0 {
                brain.mode = MODE_AIM;
                brain.tx = p.x;
                brain.ty = p.y;
                set_brain(game, e, brain);
                floater_at(game, pos.x, pos.y - 1, "AIM", 0xffe060);
            } else if d > 5 || !los { field_step(game, e, pos, false); }
        },
        M_CANTOR => {
            let los = line_clear(game.opaque[..], MAP_W, pos.x, pos.y, p.x, p.y);
            brain.timer--;
            set_brain(game, e, brain);
            if brain.timer <= 0 && los && d <= 10 {
                brain.timer = 7;
                set_brain(game, e, brain);
                summon(game, e, pos, 2);
            } else if brain.timer == 1 && los {
                glow(game, pos.x, pos.y, 4, 0xffd070, 8);
                floater_at(game, pos.x, pos.y - 1, "...", 0xffd070);
            } else if d <= 3 { if !field_step(game, e, pos, true) && near { monster_melee(game, e, pos); } }
            else if d > 6 || !los { field_step(game, e, pos, false); }
        },
        M_BRUTE => {
            if near {
                brain.mode = MODE_WIND;
                brain.tx = p.x;
                brain.ty = p.y;
                set_brain(game, e, brain);
                floater_at(game, pos.x, pos.y - 1, "!!", 0xff5060);
                say(game, str("The ", monster_title(game, e), " rears back."), 0xffb347);
            } else { field_step(game, e, pos, false); }
        },
        M_WARDEN => {
            let los = line_clear(game.opaque[..], MAP_W, pos.x, pos.y, p.x, p.y);
            let enraged = health_of(game, e).hp * 2 <= health_of(game, e).max;
            brain.timer--;
            if enraged { brain.size++; }
            set_brain(game, e, brain);
            if enraged && brain.size >= 8 {
                brain.size = 0;
                set_brain(game, e, brain);
                summon(game, e, pos, 2);
            } else if d <= 2 && brain.timer <= 0 {
                brain.mode = MODE_WIND;
                brain.tx = pos.x;
                brain.ty = pos.y;
                brain.timer = 3;
                set_brain(game, e, brain);
                floater_at(game, pos.x, pos.y - 1, "STOMP", 0xff5060);
            } else if d >= 3 && d <= 9 && los && brain.timer <= 0 && chance(game, 55) {
                brain.mode = MODE_AIM;
                brain.tx = p.x;
                brain.ty = p.y;
                brain.timer = 2;
                set_brain(game, e, brain);
                floater_at(game, pos.x, pos.y - 1, "AIM", 0xffe060);
            } else if near { monster_melee(game, e, pos); }
            else { field_step(game, e, pos, false); }
        },
        _ => {
            if near { monster_melee(game, e, pos); } else { field_step(game, e, pos, false); }
        },
    }
}

fn prepare_field(game: Game&) {
    for i: i32 in 0..MAP_SIZE {
        let t = game.tiles[i];
        game.scratch[i] = if t == WALL || t == ALTAR || t == ALTAR_SPENT { 0 } else { 1 };
    }
    let p = player_pos(game);
    distance_field(game.scratch[..], MAP_W, MAP_H, p.x, p.y, game.dist[..], 36);
}

fn monsters_phase(game: Game&) {
    prepare_field(game);
    for e in monsters(game) {
        if game.phase != PHASE_PLAY { break; }
        var h = health_of(game, e);
        if h.hp <= 0 { continue; }
        var f = fighter_of(game, e);
        f.energy += f.speed;
        var s = status_of(game, e);
        if s.stun > 0 {
            s.stun--;
            set_status(game, e, s);
            f.energy = min(f.energy, 99);
            set_fighter(game, e, f);
            continue;
        }
        var acts: i32 = 0;
        while f.energy >= 100 && acts < 2 && game.phase == PHASE_PLAY {
            f.energy -= 100;
            set_fighter(game, e, f);
            monster_act(game, e);
            acts++;
            if health_of(game, e).hp <= 0 { break; }
            f = fighter_of(game, e);
        }
        set_fighter(game, e, f);
    }
}
