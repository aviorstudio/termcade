namespace cinderwake;

import .grid;
import .model;
import .spawn;
import .combat;
import .player;
import .game;
import termcade;
import std;

// A kiting bot. Every few ticks it scores the eight directions by the crowd and bullets it would
// walk into, with a pull toward shards, and plays the winner with the same inputs a person sends.
// `termcade::replay` plays its output back, so it also builds and checks the replay fixture.

const FIXTURE_HEADER = "# Run played by examples/cinderwake/autoplay.goose: kites the swarm for two minutes, takes upgrades, then stands still.\n";

// The replay fixture is the first two minutes of play (a warden arrives at 1:40) and then the
// bot retires: it keeps picking upgrades but stops moving until the swarm ends the run.
const RETIRE_AT: i32 = 7200;

// One tick of bot output: held buttons and an optional typed character.
struct Press { mask: u32, key: u8 }

let DX: i32[9] = [0, 1, 1, 1, 0, -1, -1, -1, 0];
let DY: i32[9] = [-1, -1, 0, 1, 1, 1, 0, -1, 0];

fn mask_of(dx: i32, dy: i32) -> u32 {
    var mask: u32 = 0;
    if dx < 0 { mask |= termcade::bit(termcade::Button.Left); }
    if dx > 0 { mask |= termcade::bit(termcade::Button.Right); }
    if dy < 0 { mask |= termcade::bit(termcade::Button.Up); }
    if dy > 0 { mask |= termcade::bit(termcade::Button.Down); }
    return mask;
}

// How bad standing at (x, y) is: nearby foes by damage and closeness, bullets, walls.
fn danger(g: const Game&, x: i32, y: i32, chargers: i32[:]) -> i32 {
    let r .= g.run;
    var total: i32 = 0;
    let reach = 20 * FP;
    let cx = grid_column(g.grid, x);
    let cy = grid_row(g.grid, y);
    for ry in cy - 3..cy + 4 {
        for rx in cx - 3..cx + 4 {
            var j = grid_first(g.grid, rx, ry);
            while j >= 0 {
                let m .= r.mobs[j];
                if !m.dead {
                    let d = hypot(m.b.x - x, m.b.y - y);
                    if d < reach {
                        let k = KINDS[m.f.kind];
                        total += (reach - d) / 16 * (1 + k.damage / 4);
                    }
                }
                j = g.grid.link[j];
            }
        }
    }
    // Stay off the lane of anything that is winding up a charge.
    for c in chargers {
        if c < 0 { continue; }
        let m .= r.mobs[c];
        let dx = x - m.b.x;
        let dy = y - m.b.y;
        let along = (dx * m.f.aim_x + dy * m.f.aim_y) / 1024;
        let across = abs(dx * m.f.aim_y - dy * m.f.aim_x) / 1024;
        if along > -3 * FP && along < 60 * FP && across < 9 * FP { total += 140; }
    }
    let n = r.spits.len as i32;
    for i in n {
        let s .= r.spits[i];
        let d = hypot(s.b.x + s.b.vx * 8 - x, s.b.y + s.b.vy * 8 - y);
        if d < 9 * FP { total += (9 * FP - d) / 3; }
    }
    let wall = 14 * FP;
    total += max(0, wall - x) / 4 + max(0, wall - y) / 4 + max(0, x - (WORLD_UW - wall)) / 4 + max(0, y - (WORLD_UH - wall)) / 4;
    return total;
}

fn pick_target(g: const Game&) -> i32, i32, bool {
    let r .= g.run;
    var best: i32 = 60 * FP;
    var tx:   i32 = 0;
    var ty:   i32 = 0;
    var found = false;
    let n = r.picks.len as i32;
    for i in n {
        let p .= r.picks[i];
        if p.gone { continue; }
        let d = hypot(p.b.x - r.px, p.b.y - r.py);
        if d < best { best = d; tx = p.b.x; ty = p.b.y; found = true; }
    }
    return tx, ty, found;
}

fn upgrade_rank(id: i32) -> i32 {
    let prefs: i32[17] = [12, 13, 14, 15, 1, 2, 5, 0, 4, 8, 11, 3, 7, 6, 10, 9, 16];
    for i in 17 { if prefs[i] == id { return 17 - i as i32; } }
    return 0;
}

struct Bot { heading: i32 = 8, since: i32 = 0 }

fn think_bot(g: const Game&, bot: Bot&, previous: u32, retire_at: i32 = 0) -> Press {
    let r .= g.run;
    if r.phase == Phase.Choosing {
        if r.lock > 0 { return Press { mask: 0, key: 0 }; }
        var best:      i32 = 0;
        var best_rank: i32 = -1;
        for k: i32 in r.choices {
            let rank = upgrade_rank(r.choice[k]);
            if rank > best_rank { best_rank = rank; best = k; }
        }
        return Press { mask: 0, key: ('1' + best) as! u8 };
    }
    if r.phase != Phase.Playing { return Press { mask: 0, key: 0 }; }
    if retire_at > 0 && r.ticks >= retire_at { return Press { mask: 0, key: 0 }; }
    bot.since++;
    var mask = previous & (termcade::bit(termcade::Button.Left) | termcade::bit(termcade::Button.Right)
        | termcade::bit(termcade::Button.Up) | termcade::bit(termcade::Button.Down));
    if bot.since >= 4 {
        bot.since = 0;
        let tx, ty, found = pick_target(g);
        var chargers: i32[12] = [-1; 12];
        var seen:     i32     = 0;
        let count = r.mobs.len as i32;
        for j in count {
            let m .= r.mobs[j];
            if seen < 12 && !m.dead && ((m.f.kind == RAM && (m.f.state == 1 || m.f.state == 2)) || (m.f.kind == WARDEN && m.f.state == 2)) {
                chargers[seen] = j;
                seen++;
            }
        }
        // Once the Crown is out, fight at medium range so the weapons reach it.
        var crown = false;
        var crown_x: i32 = 0;
        var crown_y: i32 = 0;
        for j in count {
            let m .= r.mobs[j];
            if !m.dead && m.f.kind == CROWN { crown = true; crown_x = m.b.x; crown_y = m.b.y; }
        }
        var best:    i32 = 1000000000;
        var heading: i32 = 8;
        for h: i32 in 9 {
            let speed: i32 = 56 * 10;
            let diag:  i32 = if DX[h] != 0 && DY[h] != 0 { 181 } else { 256 };
            let x:     i32 = clamp(r.px + DX[h] * speed * diag / 256, 0, WORLD_UW);
            let y:     i32 = clamp(r.py + DY[h] * speed * diag / 256, 0, WORLD_UH);
            var score = danger(g, x, y, chargers[..]) * 4;
            if found { score += hypot(tx - x, ty - y) / 24; }
            if crown { score += abs(hypot(crown_x - x, crown_y - y) - 36 * FP) / 10; }
            if h == bot.heading { score -= 6; }
            // Stay out of the corners and lean toward the middle of the arena.
            score += hypot(WORLD_UW / 2 - x, WORLD_UH / 2 - y) / 40;
            if h == 8 { score += 5; }
            if score < best { best = score; heading = h; }
        }
        bot.heading = heading;
        mask = mask_of(DX[heading], DY[heading]);
        // Dash out of a crush.
        if r.dash_cd == 0 && danger(g, r.px, r.py, chargers[..]) > 700 { mask |= termcade::bit(termcade::Button.A); }
    } else {
        mask &= ~termcade::bit(termcade::Button.A);
    }
    return Press { mask: mask, key: 0 };
}

// Play `limit` ticks (or until the run ends) from a fresh game. `presses` records every tick.
fn autoplay(g: Game&, limit: i32, presses: Press[>..]&, trace: bool = false, retire_at: i32 = 0) {
    var bot = Bot { .. };
    var previous: u32 = 0;
    for _ in limit {
        if g.run.phase == Phase.Dead || g.run.phase == Phase.Won { break; }
        // The grid is only valid after a tick has run; the bot reads the previous tick's state.
        let press = think_bot(g, bot, previous, retire_at);
        var input = termcade::Input { .. };
        if press.key != 0 { termcade::type_char(input, press.key); }
        input = termcade::tick_input(press.mask, previous, input);
        previous = press.mask;
        step(g, input);
        presses.push(press);
        if trace && g.run.ticks % 3600 == 0 && press.key == 0 {
            print("t ", g.run.ticks / 60, " kills ", g.run.kills, " level ", g.run.level, " foes ", total_foes(g), " hp ", g.run.hp, "/", g.run.max_hp, " lv ", g.run.lv);
        }
    }
}

fn encode(presses: const Press[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    for press in presses {
        if press.key != 0 {
            if count > 0 { termcade::format_run(count, held, "", out); }
            count = 0;
            var typed: u8[>..] = [];
            typed.push(press.key);
            termcade::format_run(1, press.mask, typed, out);
            continue;
        }
        if count > 0 && press.mask == held { count++; continue; }
        if count > 0 { termcade::format_run(count, held, "", out); }
        count = 1;
        held = press.mask;
    }
    if count > 0 { termcade::format_run(count, held, "", out); }
}
