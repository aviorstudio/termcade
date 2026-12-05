namespace gloamdeep;

import .data;
import .dungeon;
import .fov;
import .state;
import termcade;
import emden;
import std;

// Coloured lighting and the player's field of view. Each source is shadowcast on its own, so
// closed doors and walls stop light. Light is summed into three buffers (steady, firelight and
// the player's lantern) so the renderer can flicker them independently.

const LIGHT_SEEN = 18;

fn add_light(scratch: u8[:], buf: u16[:], opaque: const u8[:], x: i32, y: i32, radius: i32, color: u32, strength: i32) {
    if radius <= 0 { return; }
    fov_compute(opaque, scratch, MAP_W, MAP_H, x, y, radius);
    let red:   i32 = ((color >> 16) & 255) as i32;
    let green: i32 = ((color >> 8) & 255) as i32;
    let blue:  i32 = (color & 255) as i32;
    let reach = radius * radius;
    for ty: i32 in max(0, y - radius)..min(MAP_H, y + radius + 1) {
        for tx: i32 in max(0, x - radius)..min(MAP_W, x + radius + 1) {
            let i = ty * MAP_W + tx;
            if scratch[i] == 0 { continue; }
            scratch[i] = 0;
            let d2 = (tx - x) * (tx - x) + (ty - y) * (ty - y);
            if d2 > reach { continue; }
            var k: i32 = 256 - d2 * 256 / (reach + radius);
            k = k * k / 256 * strength / 256;
            buf[i * 3] = min(1023, buf[i * 3] + red * k / 256) as! u16;
            buf[i * 3 + 1] = min(1023, buf[i * 3 + 1] + green * k / 256) as! u16;
            buf[i * 3 + 2] = min(1023, buf[i * 3 + 2] + blue * k / 256) as! u16;
        }
    }
}

fn lit_at(game: const Game&, i: i32) -> i32 {
    var best: i32 = 0;
    for c: i32 in 0..3 {
        best = max(best, game.light_base[i * 3 + c] as i32 + game.light_fire[i * 3 + c] + game.light_own[i * 3 + c]);
    }
    return best;
}

fn glows_active(game: const Game&) -> bool {
    for g in game.glows { if g.ttl > 0 { return true; } }
    return false;
}

// Recompute every light buffer, then what the player can see and remember.
fn refresh_lighting(game: Game&) {
    game.light_base = [0; 7680];
    game.light_fire = [0; 7680];
    game.light_own = [0; 7680];
    let player = player_pos(game);
    var own = Light { .. };
    emden::read(game.world, game.world.stores.light, game.player, own);
    add_light(game.scratch[..], game.light_own[..], game.opaque[..], player.x, player.y, own.radius, own.color, 256);
    var lights = emden::select<LightRow>(game.world);
    var row = LightRow { .. };
    while true {
        let found = emden::next(game.world, lights, row);
        if found.status != emden::Status.Ok { break; }
        if found.entity == game.player || row.light.radius <= 0 { continue; }
        if cheb(row.pos.x, row.pos.y, player.x, player.y) > 26 { continue; }
        let target: u16[:] = if row.light.fire { game.light_fire[..] } else { game.light_base[..] };
        add_light(game.scratch[..], target, game.opaque[..], row.pos.x, row.pos.y, row.light.radius, row.light.color, 256);
    }
    // Creatures that carry or catch light.
    var burning = emden::select<BurnRow>(game.world);
    var burn = BurnRow { .. };
    while true {
        let found = emden::next(game.world, burning, burn);
        if found.status != emden::Status.Ok { break; }
        if dormant(game, found.entity) { continue; }
        let def = monster_defs[burn.brain.kind];
        if def.light != 0 {
            add_light(game.scratch[..], game.light_base[..], game.opaque[..], burn.pos.x, burn.pos.y,
                if burn.brain.kind == M_WARDEN { 6 } else { 3 }, def.light, 190);
        }
        if burn.status.burn > 0 {
            add_light(game.scratch[..], game.light_fire[..], game.opaque[..], burn.pos.x, burn.pos.y, 4, 0xff7a30, 256);
        }
        if elite_of(game, found.entity) == E_BLAZING {
            add_light(game.scratch[..], game.light_fire[..], game.opaque[..], burn.pos.x, burn.pos.y, 4, 0xff4a20, 220);
        }
    }
    for g in game.glows {
        if g.ttl <= 0 { continue; }
        add_light(game.scratch[..], game.light_fire[..], game.opaque[..], g.x, g.y, g.radius, g.color, g.ttl * 256 / g.total);
    }
    for i: i32 in 0..MAP_SIZE { game.vis[i] = 0; }
    fov_compute(game.opaque[..], game.vis[..], MAP_W, MAP_H, player.x, player.y, LIGHT_SEEN);
    for i: i32 in 0..MAP_SIZE {
        if game.vis[i] != 0 && lit_at(game, i) < 16 { game.vis[i] = 0; }
        if game.vis[i] != 0 { game.seen[i] = 1; }
    }
    game.vis[at(player.x, player.y)] = 1;
    game.seen[at(player.x, player.y)] = 1;
}

// Potion of Clarity: remember every tile that touches open floor.
fn reveal_map(game: Game&) {
    for y: i32 in 1..MAP_H - 1 {
        for x: i32 in 1..MAP_W - 1 {
            if game.tiles[at(x, y)] == WALL { continue; }
            for dy: i32 in -1..2 { for dx: i32 in -1..2 { game.seen[at(x + dx, y + dy)] = 1; } }
        }
    }
    game.mapped = true;
}
