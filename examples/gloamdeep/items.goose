namespace gloamdeep;

import .data;
import .state;
import termcade;
import std;

// Item naming, flavors and generation.

fn weapon_name(it: ItemData) -> u8[>..] {
    let def = weapon_defs[it.sub];
    return if it.plus > 0 { str(def.name, " +", it.plus) } else { str(def.name) };
}

fn armor_name(it: ItemData) -> u8[>..] {
    let def = armor_defs[it.sub];
    return if it.plus > 0 { str(def.name, " +", it.plus) } else { str(def.name) };
}

fn lantern_name(it: ItemData) -> u8[>..] { return str(lantern_defs[it.sub].name); }
fn charm_name(it: ItemData) -> u8[>..] { return str(charm_defs[it.sub].name); }

fn potion_known(game: const Game&, sub: i32) -> bool { return game.potion_known[sub]; }

fn item_name(game: const Game&, it: ItemData) -> u8[>..] {
    return match it.kind {
        I_GOLD => str(it.count, " gold"),
        I_POTION => if game.potion_known[it.sub] { str("Potion of ", potion_names[it.sub]) }
            else { str(potion_looks[game.potion_map[it.sub]], " potion") },
        I_SCROLL => if game.scroll_known[it.sub] { str("Scroll of ", scroll_names[it.sub]) }
            else { str("Scroll '", scroll_looks[game.scroll_map[it.sub]], "'") },
        I_WEAPON => weapon_name(it),
        I_ARMOR => armor_name(it),
        I_LANTERN => lantern_name(it),
        I_CHARM => charm_name(it),
        _ => str("Nothing"),
    };
}

// The flavor color of an unidentified potion, or the kind color once known.
fn item_color(game: const Game&, it: ItemData) -> u32 {
    return match it.kind {
        I_GOLD => 0xffd166,
        I_POTION => potion_colors[game.potion_map[it.sub]],
        I_SCROLL => 0xe8dcb0,
        I_WEAPON => 0xcfd8e6,
        I_ARMOR => 0x9fb4d0,
        I_LANTERN => lantern_defs[it.sub].color,
        I_CHARM => 0xff9de2,
        _ => 0xffffff,
    };
}

fn item_glyph(it: ItemData) -> u8 {
    return match it.kind { I_GOLD => '$', I_POTION => '!', I_SCROLL => '?', I_WEAPON => '/', I_ARMOR => '[', I_LANTERN => '*', _ => '=' };
}

fn item_note(game: const Game&, it: ItemData) -> const u8[:] {
    return match it.kind {
        I_POTION => if game.potion_known[it.sub] { potion_notes[it.sub] } else { "Unidentified. Drink to find out." },
        I_SCROLL => if game.scroll_known[it.sub] { scroll_notes[it.sub] } else { "Unidentified. Read to find out." },
        I_WEAPON => weapon_defs[it.sub].note,
        I_ARMOR => armor_defs[it.sub].note,
        I_LANTERN => lantern_defs[it.sub].note,
        I_CHARM => charm_defs[it.sub].note,
        _ => "",
    };
}

fn stackable(it: ItemData) -> bool { return it.kind == I_POTION || it.kind == I_SCROLL; }

fn pick_weighted(game: Game&, weights: const i32[:]) -> i32 {
    var total: i32 = 0;
    for w in weights { total += w; }
    var r = roll(game, total);
    for w, i in weights {
        if r < w { return i as i32; }
        r -= w;
    }
    return 0;
}

fn random_potion(game: Game&) -> i32 { return pick_weighted(game, potion_weight[..]); }
fn random_scroll(game: Game&) -> i32 { return pick_weighted(game, scroll_weight[..]); }

// An item suited to `depth`. `good` forces gear instead of consumables.
fn random_item(game: Game&, depth: i32, good: bool = false) -> ItemData {
    let r = if good { 40 + roll(game, 60) } else { roll(game, 100) };
    if r < 36 { return ItemData { I_POTION, random_potion(game), 0, 1 }; }
    if r < 62 { return ItemData { I_SCROLL, random_scroll(game), 0, 1 }; }
    let plus = if chance(game, 12 + depth * 4) { 1 + roll(game, 1 + depth / 4) } else { 0 };
    if r < 78 {
        var sub: i32 = roll(game, WEAPONS);
        while weapon_defs[sub].min_depth > depth { sub = roll(game, WEAPONS); }
        return ItemData { I_WEAPON, sub, plus, 1 };
    }
    if r < 90 {
        var sub: i32 = roll(game, ARMORS);
        while armor_defs[sub].min_depth > depth { sub = roll(game, ARMORS); }
        return ItemData { I_ARMOR, sub, plus, 1 };
    }
    if r < 95 {
        var sub: i32 = roll(game, LANTERNS);
        while lantern_defs[sub].min_depth > depth { sub = roll(game, LANTERNS); }
        return ItemData { I_LANTERN, sub, 0, 1 };
    }
    if depth < 2 { return ItemData { I_POTION, random_potion(game), 0, 1 }; }
    var sub: i32 = roll(game, CHARMS);
    while charm_defs[sub].min_depth > depth { sub = roll(game, CHARMS); }
    return ItemData { I_CHARM, sub, 0, 1 };
}
