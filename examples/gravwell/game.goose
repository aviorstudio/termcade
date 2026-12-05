namespace gravwell;

import .model;
import .sim;
import .ai;
import termcade;
import loon;
import std;
import math;

fn info() -> termcade::GameInfo {
    return termcade::GameInfo { name: "Gravwell",
        controls: "P1 A/D turn W thrust F shot G mine S jump · P2 ←/→ ↑ . / ↓",
        width:    78, height: 44, id: "gravwell", layer_count: 3,
        // Space (orbits, trails, the swirl, stars) is Braille; ships and blasts are Sextant; the HUD
        // is exact HalfBlock on top. Under Exact all three share one surface.
        layers: [termcade::LayerSpec { mode: loon::SurfaceMode.Braille, z: 0, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.Sextant, z: 1, .. },
            termcade::LayerSpec { mode: loon::SurfaceMode.HalfBlock, z: 2, .. }, termcade::LayerSpec { .. }] };
}

fn new_run(seed: u64) -> Run {
    var run = Run { rng: termcade::rng(seed), seed: seed, .. };
    update_wells(run);
    return run;
}

fn create(seed: u64, owner: u64) -> Game { return Game { fx: termcade::fx_create(seed, owner), run: new_run(seed) }; }

fn reset(g: Game&, seed: u64, owner: u64) {
    termcade::fx_reset(g.fx, seed, owner);
    g.run = new_run(seed);
}

// ---- Input ----

// A button press this tick. Terminals that never report key releases only offer key events.
fn tapped(input: termcade::Input, button: termcade::Button) -> bool {
    return if input.inferred { termcade::steps(input, button) > 0 } else { termcade::pressed(input, button) };
}

// Control slots.
const C_LEFT:   i32 = 0;
const C_RIGHT:  i32 = 1;
const C_THRUST: i32 = 2;
const C_FIRE:   i32 = 3;
const C_MINE:   i32 = 4;
const C_JUMP:   i32 = 5;
const SLOTS:    i32 = 6;

// The raw key behind a control: set 0 is the left-hand set (WASD with F, G), set 1 the right-hand
// set (arrows with . and /).
fn key_for(set: i32, slot: i32) -> u64 {
    if set == 0 {
        return match slot {
            0 => termcade::raw_bit('a'),
            1 => termcade::raw_bit('d'),
            2 => termcade::raw_bit('w'),
            3 => termcade::raw_bit('f'),
            4 => termcade::raw_bit('g'),
            _ => termcade::raw_bit('s'),
        };
    }
    return match slot {
        0 => termcade::RAW_LEFT,
        1 => termcade::RAW_RIGHT,
        2 => termcade::RAW_UP,
        3 => termcade::raw_bit('.'),
        4 => termcade::raw_bit('/'),
        _ => termcade::RAW_DOWN,
    };
}

// Ticks a key keeps counting as held after an event when releases are not reported: long for
// the first press so the gap before auto-repeat starts is bridged (a tap is a short, useful
// nudge), short once repeats are flowing so letting go is noticed quickly.
fn latch_first(slot: i32) -> i32 { return match slot { 0 => 9, 1 => 9, 2 => 14, 3 => 15, _ => 30 }; }
const LATCH_REPEAT: i32 = 6;

// What a key set asks for this tick. With key releases (kitty protocol, Windows) held is exact;
// otherwise each key is latched from its press and repeat events.
fn read_set(r: Run&, set: i32, input: termcade::Input) -> Pad {
    var held:    i32 = 0;
    var pressed: i32 = 0;
    for slot: i32 in SLOTS {
        let key = key_for(set, slot);
        let index = set * SLOTS + slot;
        if input.inferred {
            if termcade::raw_event(input, key) {
                if r.latch[index] > 0 { r.repeating[index] = true; }
                else { pressed |= 1 << slot; r.repeating[index] = false; }
                r.latch[index] = if r.repeating[index] { LATCH_REPEAT } else { latch_first(slot) };
            } else if r.latch[index] > 0 {
                r.latch[index]--;
                if r.latch[index] == 0 { r.repeating[index] = false; }
            }
            if r.latch[index] > 0 { held |= 1 << slot; }
        } else {
            r.latch[index] = 0;
            if termcade::raw_down(input, key) { held |= 1 << slot; }
            if termcade::raw_pressed(input, key) { pressed |= 1 << slot; }
        }
    }
    var act = Pad { .. };
    if (held & (1 << C_LEFT)) != 0 { act.turn -= 1; }
    if (held & (1 << C_RIGHT)) != 0 { act.turn += 1; }
    act.thrust = (held & (1 << C_THRUST)) != 0;
    act.fire = (held & (1 << C_FIRE)) != 0;
    act.mine = (pressed & (1 << C_MINE)) != 0;
    act.jump = (pressed & (1 << C_JUMP)) != 0;
    return act;
}

fn merge(a: Pad, b: Pad) -> Pad {
    return Pad { turn: clamp(a.turn + b.turn, -1, 1), thrust: a.thrust || b.thrust, fire: a.fire || b.fire,
        mine: a.mine || b.mine, jump: a.jump || b.jump };
}

// Both ships' acts: two people on one keyboard, or one person against the CPU (either key set).
fn read_pads(r: Run&, input: termcade::Input) -> Pad[2] {
    var acts = [Pad { .. }; 2];
    let left = read_set(r, 0, input);
    let right = read_set(r, 1, input);
    if r.mode == M_VERSUS {
        acts[0] = left;
        acts[1] = right;
    } else {
        acts[0] = merge(left, right);
        acts[1] = ai_pad(r, 1, ai_level(r.level, r.streak));
    }
    for i: i32 in 2 { if r.auto[i] >= 0 { acts[i] = ai_pad(r, i, ai_level(r.auto[i], 0)); } }
    return acts;
}

// ---- Match flow ----

fn clear_stats(r: Run&) {
    r.stats[0] = Stats { .. };
    r.stats[1] = Stats { .. };
}

fn begin_match(g: Game&) {
    let r .= g.run;
    clear_stats(r);
    r.wins[0] = 0;
    r.wins[1] = 0;
    r.round = 0;
    r.match_ticks = 0;
    r.finished = false;
    r.champion = -1;
    r.ai[0] = Ai { .. };
    r.ai[1] = Ai { .. };
    setup_round(g);
    r.phase = Phase.Countdown;
    r.phase_t = 0;
    r.banner = 0;
}

fn to_menu(g: Game&) {
    let r .= g.run;
    r.phase = Phase.Menu;
    r.phase_t = 0;
    r.finished = false;
    r.streak = 0;
    r.matches = 0;
    r.champion = -1;
    r.round = 0;
    r.tick = 0;
    r.shots.clear();
    r.mines.clear();
    r.picks.clear();
    r.booms.clear();
    r.arena = pick_arena(r, 0);
    update_wells(r);
}

fn menu_rows(r: const Run&) -> i32 { return if r.mode == M_SOLO { 4 } else { 3 }; }

// Rows: 0 mode, 1 difficulty (solo only), 2 arena, 3 start. Versus has no difficulty row, so its
// start row is the last one too; `row_kind` maps the slot to what it means.
fn row_kind(r: const Run&, slot: i32) -> i32 {
    if r.mode == M_SOLO { return slot; }
    return if slot >= 1 { slot + 1 } else { slot };
}

fn menu(g: Game&, input: termcade::Input) {
    let r .= g.run;
    r.phase_t++;
    let rows = menu_rows(r);
    if tapped(input, termcade::Button.Down) { r.row = (r.row + 1) % rows; }
    if tapped(input, termcade::Button.Up) { r.row = (r.row + rows - 1) % rows; }
    let delta: i32 = (if tapped(input, termcade::Button.Right) { 1 } else { 0 }) - (if tapped(input, termcade::Button.Left) { 1 } else { 0 });
    let kind = row_kind(r, r.row);
    if delta != 0 {
        if kind == 0 { r.mode = (r.mode + 1) % 2; r.row = min(r.row, menu_rows(r) - 1); }
        else if kind == 1 { r.level = clamp(r.level + delta, D_EASY, D_HARD); }
        else if kind == 2 { r.pick = (r.pick + ARENAS + 1 + delta) % (ARENAS + 1); r.arena = pick_arena(r, 0); update_wells(r); }
    }
    if tapped(input, termcade::Button.Start) || tapped(input, termcade::Button.A) {
        r.phase = Phase.Brief;
        r.phase_t = 0;
    }
}

fn brief(g: Game&, input: termcade::Input) {
    let r .= g.run;
    r.phase_t++;
    if r.phase_t > 12 && (tapped(input, termcade::Button.Start) || tapped(input, termcade::Button.A)) { begin_match(g); }
    if termcade::raw_pressed(input, termcade::raw_bit('m')) || (input.inferred && termcade::raw_event(input, termcade::raw_bit('m'))) { to_menu(g); }
}

fn count_ticks(r: const Run&) -> i32 { return if r.round == 0 { COUNT_TICKS } else { 110 }; }

fn end_round(g: Game&) {
    let r .= g.run;
    if r.winner < 2 {
        r.wins[r.winner]++;
        r.stats[r.winner].rounds++;
        r.stats[r.winner].longest = max(r.stats[r.winner].longest, r.tick);
    } else {
        r.stats[0].longest = max(r.stats[0].longest, r.tick);
        r.stats[1].longest = max(r.stats[1].longest, r.tick);
    }
    r.phase = Phase.RoundEnd;
    r.phase_t = 0;
    termcade::cue(CUE_ROUND_WIN, r.winner);
}

fn end_match(g: Game&) {
    let r .= g.run;
    r.champion = if r.wins[0] >= ROUNDS_TO_WIN { 0 } else { 1 };
    r.phase = Phase.MatchEnd;
    r.phase_t = 0;
    r.matches++;
    if r.mode == M_SOLO {
        if r.champion == 0 { r.streak++; r.streak_best = max(r.streak_best, r.streak); r.finished = false; }
        else { r.finished = true; }
    } else {
        r.finished = true;
    }
    termcade::cue(CUE_MATCH_WIN, r.champion);
    termcade::fx_flash(g.fx, if r.champion == 0 { COLOR_P1 } else { COLOR_P2 }, 90, 20);
}

fn after_match(g: Game&, input: termcade::Input) {
    let r .= g.run;
    r.phase_t++;
    if r.phase_t < 30 { return; }
    let menu_key = termcade::raw_bit('m');
    if termcade::raw_pressed(input, menu_key) || (input.inferred && termcade::raw_event(input, menu_key)) { to_menu(g); return; }
    if tapped(input, termcade::Button.Start) || tapped(input, termcade::Button.A) {
        // After a lost solo streak start a new one; after a win the streak carries on.
        if r.mode == M_SOLO && r.finished { r.streak = 0; }
        begin_match(g);
    }
}

fn step(g: Game&, input: termcade::Input) {
    if !termcade::fx_update(g.fx) { return; }
    let r .= g.run;
    r.tap_mode = input.inferred;
    // The keys shown lit on the controls card.
    r.lamps = if input.inferred { input.raw_events | r.lamps_hold } else { input.raw };
    r.lamps_hold = if input.inferred { input.raw_events } else { 0 };
    match r.phase {
        Menu => { menu(g, input); },
        Brief => { brief(g, input); },
        Countdown => {
            r.phase_t++;
            // Pads are read during the countdown so latches and lamps are warm when the fight starts.
            if r.phase_t >= count_ticks(r) { r.phase = Phase.Fight; r.phase_t = 0; r.banner = 40; termcade::cue(CUE_ROUND_START); }
        },
        Fight => {
            r.phase_t++;
            r.match_ticks++;
            if r.banner > 0 { r.banner--; }
            let acts = read_pads(r, input);
            if sim_tick(g, acts) >= 0 { end_round(g); }
        },
        RoundEnd => {
            r.phase_t++;
            let acts = [Pad { .. }; 2];
            sim_tick(g, acts);
            if r.phase_t >= END_TICKS {
                if r.wins[0] >= ROUNDS_TO_WIN || r.wins[1] >= ROUNDS_TO_WIN { end_match(g); }
                else { r.round++; setup_round(g); r.phase = Phase.Countdown; r.phase_t = 0; }
            }
        },
        MatchEnd => { after_match(g, input); },
    }
}

fn result(g: const Game&) -> termcade::Result {
    let r .= g.run;
    let solo = r.mode == M_SOLO;
    let score: i64 = if solo { r.streak } else { r.wins[0] + r.wins[1] };
    return termcade::Result { score: score, complete: r.phase == Phase.MatchEnd && r.finished,
        category: if solo { level_category(r.level) } else { 0 }, ranked: solo };
}
