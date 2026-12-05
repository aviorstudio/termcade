namespace gloamdeep;

import .data;
import .dungeon;
import .fov;
import .items;
import .state;
import termcade;
import emden;
import std;

// Building floors: spawning entities, dressing rooms and placing the player.

fn spawned(outcome: emden::Outcome) -> emden::Entity, bool {
    return outcome.entity, outcome.status == emden::Status.Ok;
}

fn monster_health(game: const Game&, kind: i32, elite: i32, size: i32) -> i32 {
    let def = monster_defs[kind];
    if kind == M_WARDEN { return def.hp; }
    var hp: i32 = def.hp * (100 + 7 * (game.depth - 1)) / 100;
    if kind == M_GLOOP { hp = if size >= 2 { hp } else { max(3, hp / 3) }; }
    if elite == E_GILDED { hp = hp * 2; } else if elite != E_NONE { hp = hp * 3 / 2; }
    return max(1, hp);
}

fn monster_fighter(game: const Game&, kind: i32, elite: i32, size: i32) -> Fighter {
    let def = monster_defs[kind];
    var bonus: i32 = if kind == M_WARDEN { 0 } else { (game.depth - 1) / 3 };
    var low:   i32 = def.low + bonus;
    var high:  i32 = def.high + bonus;
    if kind == M_GLOOP && size < 2 { low = 1; high = 2 + bonus; }
    if elite == E_GILDED { low = low * 3 / 2; high = high * 3 / 2; }
    return Fighter { low, high, def.armor, def.speed, 0 };
}

fn spawn_monster(game: Game&, kind: i32, x: i32, y: i32, elite: i32 = 0, mode: i32 = 0, size: i32 = 2,
    hp: i32 = 0) -> emden::Entity, bool {
    let hit = if hp > 0 { hp } else { monster_health(game, kind, elite, size) };
    let health = Health { hit, hit };
    let fighter = monster_fighter(game, kind, elite, size);
    let brain = Brain { kind, mode, 3, 0, 0, size };
    let visual = Visual { face: if x < 32 { 1 } else { -1 }, .. };
    let base = Pos { x, y };
    if kind == M_LURKER && mode == MODE_SLEEP && elite == E_NONE {
        return spawned(emden::spawn(game.world, DormantBundle { base, health, fighter, brain, Status { .. }, visual, true }));
    }
    if elite != E_NONE {
        return spawned(emden::spawn(game.world, EliteBundle { base, health, fighter, brain, Status { .. }, visual, Elite { elite } }));
    }
    return spawned(emden::spawn(game.world, MonsterBundle { base, health, fighter, brain, Status { .. }, visual }));
}

fn spawn_item(game: Game&, item: ItemData, x: i32, y: i32) -> bool {
    let _, made = spawned(emden::spawn(game.world, ItemBundle { Pos { x, y }, item, Visual { born: 0, .. } }));
    return made;
}

fn spawn_fixture(game: Game&, kind: i32, x: i32, y: i32) {
    var light = Light { 0, 0xffffff, false };
    if kind == F_BRAZIER { light = Light { 6, 0xff9040, true }; }
    if kind == F_FUNGUS { light = Light { 3, 0x40ffc0, false }; }
    spawned(emden::spawn(game.world, FixtureBundle { Pos { x, y }, Fixture { kind }, light, Visual { .. } }));
}

fn item_at(game: const Game&, x: i32, y: i32) -> emden::Entity, bool {
    var cursor = emden::select<ItemRow>(game.world);
    var row = ItemRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.pos.x == x && row.pos.y == y { return found.entity, true; }
    }
    return emden::Entity { .. }, false;
}

fn fixture_at(game: const Game&, x: i32, y: i32) -> bool {
    var cursor = emden::select<FixtureRow>(game.world);
    var row = FixtureRow { .. };
    while true {
        let found = emden::next(game.world, cursor, row);
        if found.status != emden::Status.Ok { break; }
        if row.pos.x == x && row.pos.y == y { return true; }
    }
    return false;
}

// A free floor tile inside a room, away from the player's start.
fn spot_in(game: Game&, room: Room, margin: i32 = 0) -> Pos, bool {
    for _ in 30 {
        let x = room.x + margin + roll(game, max(1, room.w - 2 * margin));
        let y = room.y + margin + roll(game, max(1, room.h - 2 * margin));
        if tile_at(game, x, y) != FLOOR || occupied(game, x, y) || fixture_at(game, x, y) { continue; }
        let _, has_item = item_at(game, x, y);
        if has_item { continue; }
        return Pos { x, y }, true;
    }
    return Pos { .. }, false;
}

fn spot_anywhere(game: Game&, away: i32 = 0) -> Pos, bool {
    for _ in 60 {
        let r = game.rooms[roll(game, game.rooms.len as i32)];
        let p, found = spot_in(game, r);
        if !found { continue; }
        if away > 0 && cheb(p.x, p.y, game.start_x, game.start_y) < away { continue; }
        return p, true;
    }
    return Pos { .. }, false;
}

struct Spawn { kind: i32, low: i32, high: i32, weight: i32 }

let spawn_table: Spawn[7] = [
    Spawn { M_RAT, 1, 5, 12 }, Spawn { M_BAT, 1, 7, 7 }, Spawn { M_GLOOP, 2, 8, 9 }, Spawn { M_ARCHER, 3, 9, 8 },
    Spawn { M_CANTOR, 4, 9, 6 }, Spawn { M_BRUTE, 5, 9, 7 }, Spawn { M_IMP, 6, 9, 5 },
];

fn pick_monster(game: Game&) -> i32 {
    var total: i32 = 0;
    for s in spawn_table { if game.depth >= s.low && game.depth <= s.high { total += s.weight; } }
    var r: i32 = roll(game, max(1, total));
    for s in spawn_table {
        if game.depth < s.low || game.depth > s.high { continue; }
        if r < s.weight { return s.kind; }
        r -= s.weight;
    }
    return M_RAT;
}

fn pick_elite(game: Game&) -> i32 {
    if game.depth < 2 || !chance(game, 6 + game.depth * 2) { return E_NONE; }
    return 1 + roll(game, 3);
}

fn gold_pile(game: Game&) -> ItemData { return ItemData { I_GOLD, 0, 0, 4 + roll(game, 8) + game.depth * (3 + roll(game, 3)) }; }

fn dress_room(game: Game&, room: Room) {
    match room.kind {
        R_BRAZIER => {
            spawn_fixture(game, F_BRAZIER, room.x, room.y);
            spawn_fixture(game, F_BRAZIER, room.x + room.w - 1, room.y + room.h - 1);
            if room.w >= 8 { spawn_fixture(game, F_BRAZIER, room.x + room.w - 1, room.y); }
        },
        R_FUNGUS => {
            for _ in 5 + roll(game, 4) {
                let p, found = spot_in(game, room);
                if found { spawn_fixture(game, F_FUNGUS, p.x, p.y); }
            }
            for _ in 1 + roll(game, 2) {
                let p, found = spot_in(game, room, 1);
                if found { spawn_monster(game, M_GLOOP, p.x, p.y, E_NONE, MODE_SLEEP, 2); }
            }
        },
        R_SHRINE => {
            spawn_fixture(game, F_BRAZIER, room.x, room.y);
            spawn_fixture(game, F_BRAZIER, room.x + room.w - 1, room.y);
        },
        R_VAULT => {
            for _ in 2 {
                let p, found = spot_in(game, room);
                if found { spawn_item(game, gold_pile(game), p.x, p.y); spawn_fixture(game, F_BRAZIER, room.x, room.y); }
            }
            let p, found = spot_in(game, room);
            if found { spawn_item(game, random_item(game, game.depth + 1, true), p.x, p.y); }
            let g, watched = spot_in(game, room);
            if watched { spawn_monster(game, pick_monster(game), g.x, g.y, 1 + roll(game, 3), MODE_SLEEP, 2); }
        },
        R_CRYPT => {
            for _ in 2 + roll(game, 2) {
                let p, found = spot_in(game, room);
                if found { spawn_monster(game, M_LURKER, p.x, p.y, E_NONE, MODE_SLEEP, 2); }
            }
            for _ in 3 {
                let p, found = spot_in(game, room);
                if found { spawn_fixture(game, F_BONES, p.x, p.y); }
            }
        },
        R_ENTRY => {
            if game.depth == 1 { spawn_fixture(game, F_BRAZIER, room.x + room.w - 1, room.y); }
        },
        _ => {},
    }
}

fn populate(game: Game&) {
    let depth = game.depth;
    if depth == DEPTHS { populate_boss(game); return; }
    for i: i32 in 0..game.rooms.len as i32 { dress_room(game, game.rooms[i]); }
    // The stairs are lit by a hint of firelight.
    spawn_fixture(game, F_FUNGUS, game.exit_x, game.exit_y - 1);
    let count: i32 = 5 + depth + roll(game, 3);
    for _ in count {
        let p, found = spot_anywhere(game, 9);
        if !found { continue; }
        let kind = pick_monster(game);
        spawn_monster(game, kind, p.x, p.y, pick_elite(game), MODE_SLEEP, 2);
    }
    for _ in 3 + depth / 2 + roll(game, 2) {
        let p, found = spot_anywhere(game);
        if found { spawn_item(game, random_item(game, depth), p.x, p.y); }
    }
    for _ in 3 + roll(game, 3) {
        let p, found = spot_anywhere(game);
        if found { spawn_item(game, gold_pile(game), p.x, p.y); }
    }
}

fn populate_boss(game: Game&) {
    for c in 4 {
        let x = 24 + (c % 2) * 28;
        let y = 10 + (c / 2) * 20;
        spawn_fixture(game, F_BRAZIER, x as i32, y as i32);
    }
    spawn_fixture(game, F_BRAZIER, 7, 17);
    spawn_fixture(game, F_BRAZIER, 7, 23);
    spawn_monster(game, M_WARDEN, 48, 20, E_NONE, MODE_SLEEP, 2);
    for _ in 4 {
        let p, found = spot_in(game, game.rooms[1]);
        if found { spawn_item(game, if chance(game, 70) { ItemData { I_POTION, P_HEAL, 0, 1 } } else { random_item(game, 8) }, p.x, p.y); }
    }
}

fn refresh_opaque(game: Game&) {
    for i: i32 in 0..MAP_SIZE {
        let t = game.tiles[i];
        game.opaque[i] = if t == WALL || t == DOOR_CLOSED { 1 } else { 0 };
    }
}

// ---- the player ----

fn max_health(level: i32) -> i32 { return 20 + level * 4; }

fn start_kit() -> Inventory {
    var inv = Inventory { .. };
    inv.slots[0] = ItemData { I_POTION, P_HEAL, 0, 1 };
    inv.equip[SLOT_WEAPON] = ItemData { I_WEAPON, W_KNIFE, 0, 1 };
    inv.equip[SLOT_ARMOR] = ItemData { I_ARMOR, A_PADDED, 0, 1 };
    inv.equip[SLOT_LANTERN] = ItemData { I_LANTERN, L_CANDLE, 0, 1 };
    return inv;
}

fn has_charm(inv: const Inventory&, sub: i32) -> bool {
    return inv.equip[SLOT_CHARM].kind == I_CHARM && inv.equip[SLOT_CHARM].sub == sub;
}

fn armor_value(inv: const Inventory&, status: Status) -> i32 {
    let a = inv.equip[SLOT_ARMOR];
    var total: i32 = if a.kind == I_ARMOR { armor_defs[a.sub].armor + a.plus } else { 0 };
    if has_charm(inv, C_WARD) { total += 1; }
    if status.skin > 0 { total += 3; }
    return total;
}

fn light_radius(inv: const Inventory&, status: Status) -> i32 {
    let l = inv.equip[SLOT_LANTERN];
    var radius: i32 = if l.kind == I_LANTERN { lantern_defs[l.sub].radius } else { 2 };
    if status.glow > 0 { radius += 4; }
    if status.dark > 0 { radius = max(2, radius - 4); }
    return radius;
}

// Derived combat and light values after equipment, level or status changes.
fn recalc_player(game: Game&) {
    let inv = inventory_of(game);
    let status = status_of(game, game.player);
    let w = inv.equip[SLOT_WEAPON];
    var low:  i32 = 1;
    var high: i32 = 2;
    if w.kind == I_WEAPON { low = weapon_defs[w.sub].low + w.plus; high = weapon_defs[w.sub].high + w.plus; }
    var bonus: i32 = game.level / 3;
    if status.might > 0 { bonus += 3; }
    var fighter = fighter_of(game, game.player);
    fighter.low = low + bonus;
    fighter.high = high + bonus;
    fighter.armor = armor_value(inv, status);
    fighter.speed = 100;
    set_fighter(game, game.player, fighter);
    let l = inv.equip[SLOT_LANTERN];
    let color: u32 = if l.kind == I_LANTERN { lantern_defs[l.sub].color } else { 0x806040 };
    let fire = !(l.kind == I_LANTERN && lantern_defs[l.sub].steady);
    var light = Light { light_radius(inv, status), if status.glow > 0 { 0xfff4d8 } else { color }, fire };
    ok(emden::replace(game.world, game.world.stores.light, game.player, light));
}

fn clear_floor(game: Game&) {
    game.owner += 1;
    ok(emden::reset(game.world, game.owner));
    game.tiles = [0; 2560];
    game.area = [0; 2560];
    game.seen = [0; 2560];
    game.skip = [0; 2560];
    game.vis = [0; 2560];
    game.mapped = false;
    for i in game.floaters.len { game.floaters[i] = Floater { .. }; }
    for i in game.glows.len { game.glows[i].ttl = 0; }
    for i in game.bolts.len { game.bolts[i].ttl = 0; }
    termcade::fx_reset(game.fx, game.run_seed + game.depth as u64, game.owner);
    game.boss_dead = false;
}

// Build floor `depth` and put the player (carrying `kept` components) on its up stairs.
fn enter_floor(game: Game&, depth: i32, health: Health, status: Status, inv: Inventory) {
    let saved = game.rng;
    game.depth = depth;
    game.best_depth = max(game.best_depth, depth);
    game.rng = termcade::rng(game.run_seed * 7919 + depth as u64 * 104729);
    clear_floor(game);
    var floor_rng = termcade::rng(game.run_seed * 15485863 + depth as u64 * 32452843);
    let layout = layout_new(depth, floor_rng);
    game.tiles = layout.tiles;
    game.rooms = layout.rooms;
    game.start_x = layout.start_x;
    game.start_y = layout.start_y;
    game.exit_x = layout.exit_x;
    game.exit_y = layout.exit_y;
    refresh_opaque(game);
    for i: i32 in 0..game.rooms.len as i32 {
        let r = game.rooms[i];
        for ry: i32 in r.y..r.y + r.h { for rx: i32 in r.x..r.x + r.w { game.area[at(rx, ry)] = (r.kind + 1) as u8; } }
    }
    let bundle = PlayerBundle { Pos { game.start_x, game.start_y }, health, Fighter { 1, 2, 0, 100, 0 }, status,
        Light { 5, 0xffb15a, true }, inv, Visual { .. }, true };
    let who, made = spawned(emden::spawn(game.world, bundle));
    assert(made);
    game.player = who;
    populate(game);
    game.rng = saved;
    recalc_player(game);
    game.cam_x = -1000;
    game.regen = 0;
}

// Shuffle potion and scroll appearances from the run seed.
fn shuffle_flavors(game: Game&) {
    var r = termcade::rng(game.run_seed * 31 + 5);
    for i in 0..POTIONS { game.potion_map[i] = i as u8; game.potion_known[i] = false; }
    for i in 0..SCROLLS { game.scroll_map[i] = i as u8; game.scroll_known[i] = false; }
    for i: i32 in 1..POTIONS {
        let j = termcade::below(r, i + 1);
        let held = game.potion_map[i];
        game.potion_map[i] = game.potion_map[j];
        game.potion_map[j] = held;
    }
    for i: i32 in 1..SCROLLS {
        let j = termcade::below(r, i + 1);
        let held = game.scroll_map[i];
        game.scroll_map[i] = game.scroll_map[j];
        game.scroll_map[j] = held;
    }
}

fn begin_run(game: Game&, run_seed: u64, mode: i32) {
    game.run_seed = run_seed;
    game.mode = mode;
    game.turn = 0;
    game.kills = 0;
    game.gold = 0;
    game.xp = 0;
    game.level = 1;
    game.best_depth = 1;
    game.cause.clear();
    game.log_count = 0;
    game.rng = termcade::rng(run_seed ^ 0x51ed);
    game.cooldown = 0;
    game.buffered = Action { .. };
    game.ui = UI_MAP;
    game.sel = 0;
    game.explored_msg = false;
    game.win_timer = 0;
    game.hurt = 0;
    game.last_hit = 0;
    shuffle_flavors(game);
    let hp = max_health(1);
    enter_floor(game, 1, Health { hp, hp }, Status { .. }, start_kit());
    game.shown_hp = hp;
    game.phase = PHASE_PLAY;
    termcade::tween_start(game.banner, 120);
    say(game, "You descend with one candle and one hope.", 0xffd98a);
}
