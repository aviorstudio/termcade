namespace gloamdeep;

import .build;
import .combat;
import .data;
import .dungeon;
import .items;
import .light;
import .state;
import termcade;
import emden;
import std;

// Picking up, using, equipping and dropping items.

fn add_to_pack(game: Game&, item: ItemData) -> bool {
    var inv = inventory_of(game);
    if stackable(item) {
        for i: i32 in 0..PACK {
            if inv.slots[i].kind == item.kind && inv.slots[i].sub == item.sub && inv.slots[i].plus == item.plus {
                inv.slots[i].count += item.count;
                set_inventory(game, inv);
                return true;
            }
        }
    }
    for i: i32 in 0..PACK {
        if inv.slots[i].kind == 0 {
            inv.slots[i] = item;
            set_inventory(game, inv);
            return true;
        }
    }
    return false;
}

// Collect whatever lies on the player's tile. Returns true if something was picked up.
fn pickup_here(game: Game&) -> bool {
    let p = player_pos(game);
    let e, found = item_at(game, p.x, p.y);
    if !found { return false; }
    var item = ItemData { .. };
    ok(emden::read(game.world, game.world.stores.item, e, item));
    if item.kind == I_GOLD {
        game.gold += item.count;
        ok(emden::despawn(game.world, e));
        floater_at(game, p.x, p.y, str("+", item.count, "g"), 0xffd166);
        burst(game, p.x, p.y, 0xffd166, 10, 0.6, 26);
        say(game, str("You pick up ", item.count, " gold."), 0xffd166);
        return true;
    }
    if !add_to_pack(game, item) {
        say(game, "Your pack is full. Drop something first.", 0xff9d6b);
        return false;
    }
    ok(emden::despawn(game.world, e));
    say(game, str("You pick up the ", item_name(game, item), "."), item_color(game, item));
    return true;
}

fn equip_index(kind: i32) -> i32 {
    return match kind { I_WEAPON => SLOT_WEAPON, I_ARMOR => SLOT_ARMOR, I_LANTERN => SLOT_LANTERN, _ => SLOT_CHARM };
}

fn take_one(game: Game&, slot: i32) {
    var inv = inventory_of(game);
    inv.slots[slot].count--;
    if inv.slots[slot].count <= 0 { inv.slots[slot] = ItemData { .. }; }
    set_inventory(game, inv);
}

fn identify_potion(game: Game&, sub: i32) {
    if !game.potion_known[sub] {
        game.potion_known[sub] = true;
        say(game, str("It was a Potion of ", potion_names[sub], "."), potion_colors[game.potion_map[sub]]);
    }
}

fn identify_scroll(game: Game&, sub: i32) {
    if !game.scroll_known[sub] {
        game.scroll_known[sub] = true;
        say(game, str("It was a Scroll of ", scroll_names[sub], "."), 0xe8dcb0);
    }
}

fn quaff(game: Game&, sub: i32) {
    var s = status_of(game, game.player);
    let p = player_pos(game);
    say(game, str("You drink the ", potion_looks[game.potion_map[sub]], " potion."), potion_colors[game.potion_map[sub]]);
    burst(game, p.x, p.y, potion_colors[game.potion_map[sub]], 14, 0.7, 30);
    match sub {
        P_HEAL => {
            heal_player(game, 14 + game.level * 2);
            s.poison = 0;
            set_status(game, game.player, s);
        },
        P_HASTE => { s.haste = 14; set_status(game, game.player, s); floater_at(game, p.x, p.y - 1, "HASTE", 0xffe060); },
        P_MIGHT => { s.might = 40; set_status(game, game.player, s); floater_at(game, p.x, p.y - 1, "MIGHT", 0xffb347); },
        P_VENOM => { apply_status(game, game.player, ST_POISON, 10); },
        P_EMBERS => {
            apply_status(game, game.player, ST_BURN, 4);
            glow(game, p.x, p.y, 9, 0xff7a30, 30);
            for m in monsters(game) {
                if cheb(pos_of(game, m).x, pos_of(game, m).y, p.x, p.y) <= 1 { apply_status(game, m, ST_BURN, 4); }
            }
        },
        P_GLOOM => { s.dark = 60; set_status(game, game.player, s); floater_at(game, p.x, p.y - 1, "GLOOM", 0xb06bff); },
        P_CLARITY => { reveal_map(game); floater_at(game, p.x, p.y - 1, "MAPPED", 0x4ee1a0); },
        _ => { s.skin = 50; set_status(game, game.player, s); floater_at(game, p.x, p.y - 1, "STONESKIN", 0x8c96a8); },
    }
    identify_potion(game, sub);
    recalc_player(game);
}

fn read_scroll(game: Game&, sub: i32) {
    let p = player_pos(game);
    var s = status_of(game, game.player);
    say(game, str("You read the scroll '", scroll_looks[game.scroll_map[sub]], "'."), 0xe8dcb0);
    match sub {
        S_TELEPORT => {
            let spot, found = spot_anywhere(game);
            burst(game, p.x, p.y, 0xb06bff, 20, 1.0, 30);
            if found {
                set_pos(game, game.player, spot);
                var v = visual_of(game, game.player);
                v.ox = 0;
                v.oy = 0;
                set_visual(game, game.player, v);
                burst(game, spot.x, spot.y, 0xb06bff, 20, 1.0, 30);
                game.cam_x = -1000;
            }
        },
        S_BLAST => {
            glow(game, p.x, p.y, 10, 0xff7a30, 26);
            termcade::fx_flash(game.fx, 0xff8a30, 90, 16);
            termcade::fx_shake(game.fx, 2.0, 16);
            for m in monsters(game) {
                let q = pos_of(game, m);
                if !can_see(game, q.x, q.y) || cheb(q.x, q.y, p.x, p.y) > 8 { continue; }
                burst(game, q.x, q.y, 0xff8a30, 14, 1.0, 30, 0xffe060);
                let killed = damage_monster(game, m, 5 + game.depth + roll(game, 4), 0xffa040, false, true);
                if !killed { apply_status(game, m, ST_BURN, 4); }
            }
        },
        S_RADIANCE => { s.glow = 60; set_status(game, game.player, s); glow(game, p.x, p.y, 12, 0xfff4d8, 24); termcade::fx_flash(game.fx, 0xfff4d8, 120, 18); },
        S_STUN => {
            glow(game, p.x, p.y, 8, 0xffe060, 18);
            for m in monsters(game) {
                let q = pos_of(game, m);
                if can_see(game, q.x, q.y) && cheb(q.x, q.y, p.x, p.y) <= 7 { wake(game, m); apply_status(game, m, ST_STUN, 4); }
            }
        },
        S_WAKE => {
            termcade::fx_shake(game.fx, 2.0, 20);
            for m in monsters(game) {
                wake(game, m);
                var b = brain_of(game, m);
                if b.mode == MODE_SLEEP { b.mode = MODE_HUNT; set_brain(game, m, b); }
            }
        },
        _ => {
            var inv = inventory_of(game);
            if inv.equip[SLOT_WEAPON].kind == I_WEAPON {
                inv.equip[SLOT_WEAPON].plus++;
                set_inventory(game, inv);
                say(game, str("Your ", weapon_name(inv.equip[SLOT_WEAPON]), " gleams."), 0x7ce8ff);
                burst(game, p.x, p.y, 0x7ce8ff, 14, 0.8, 30);
            } else { say(game, "Nothing to temper.", 0x8a93b8); }
        },
    }
    identify_scroll(game, sub);
    recalc_player(game);
}

fn equip_from_pack(game: Game&, slot: i32) {
    var inv = inventory_of(game);
    let item = inv.slots[slot];
    let target = equip_index(item.kind);
    inv.slots[slot] = inv.equip[target];
    inv.equip[target] = item;
    set_inventory(game, inv);
    recalc_player(game);
    say(game, str(if item.kind == I_ARMOR { "You don the " } else if item.kind == I_WEAPON { "You wield the " } else { "You equip the " },
        item_name(game, item), "."), 0x9fd6ff);
    let p = player_pos(game);
    burst(game, p.x, p.y, 0x9fd6ff, 8, 0.5, 20);
}

// Use or equip the pack item in `slot`. Returns true when it took a turn.
fn use_pack_slot(game: Game&, slot: i32) -> bool {
    if slot < 0 || slot >= PACK { return false; }
    let inv = inventory_of(game);
    let item = inv.slots[slot];
    if item.kind == 0 { return false; }
    match item.kind {
        I_POTION => { take_one(game, slot); quaff(game, item.sub); },
        I_SCROLL => { take_one(game, slot); read_scroll(game, item.sub); },
        _ => { equip_from_pack(game, slot); },
    }
    return true;
}

fn drop_pack_slot(game: Game&, slot: i32) -> bool {
    if slot < 0 || slot >= PACK { return false; }
    var inv = inventory_of(game);
    let item = inv.slots[slot];
    if item.kind == 0 { return false; }
    let p = player_pos(game);
    let _, here = item_at(game, p.x, p.y);
    if here { say(game, "There is already something here.", 0xff9d6b); return false; }
    var dropped = item;
    dropped.count = 1;
    inv.slots[slot].count--;
    if inv.slots[slot].count <= 0 { inv.slots[slot] = ItemData { .. }; }
    set_inventory(game, inv);
    spawn_item(game, dropped, p.x, p.y);
    say(game, str("You drop the ", item_name(game, dropped), "."), 0x8a93b8);
    return true;
}
