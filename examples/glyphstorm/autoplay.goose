namespace glyphstorm;

import .rules;
import .game;
import termcade;
import std;

// A scripted typist. It plays the first waves cleanly with human-ish pacing (one letter every
// five to eight ticks, closest threat first, bolts before anything else), slips on two keys to
// exercise the miss path, then walks away until the base falls. `termcade::replay` plays its
// output back, so it builds and checks the replay fixture.

const FIXTURE_HEADER = "# Played by examples/glyphstorm/autoplay.goose: three waves, two slips, then the typist walks away.\n";

struct Bot { previous: u32 = 0, wait: i32 = 0, typed: i32 = 0 }

// The letter to type next, or 0. Prefers a bolt, then the enemy that lands soonest, and only picks a
// letter that really locks the enemy it means.
fn bot_pick(core: const Core&) -> u8 {
    if core.target >= 0 && core.enemies[core.target].alive { return next_char(core.enemies[core.target]); }
    var best:       i32 = -1;
    var best_score: i64 = -1;
    for i in MAX_ENEMIES {
        let e = core.enemies[i];
        if !e.alive || e.typed >= e.len { continue; }
        // Closest to landing first: a fast scout high up can beat a slow tank that is lower.
        var score: i64 = 100000 - (BASE_LINE * ONE - e.y) / max(1, speed_of(core, e.kind));
        if e.kind == Kind.Bolt { score += 1000000; }
        if e.kind == Kind.Power { score += 6 * ONE; }
        if find_target(core, next_char(e)) != i as i32 { continue; }
        if score > best_score { best_score = score; best = i as i32; }
    }
    if best < 0 { return 0; }
    return next_char(core.enemies[best]);
}

// A bolt is falling while the lock is on something else.
fn bolt_waiting(core: const Core&) -> bool {
    if core.target < 0 || core.enemies[core.target].kind == Kind.Bolt { return false; }
    for i in MAX_ENEMIES { if core.enemies[i].alive && core.enemies[i].kind == Kind.Bolt && core.enemies[i].typed == 0 { return true; } }
    return false;
}

// A key that is certain to miss right now.
fn wrong_key(core: const Core&) -> u8 {
    for letter in 26 {
        let key = 'a' + letter as u8;
        if core.target >= 0 {
            if next_char(core.enemies[core.target]) != key { return key; }
        } else if find_target(core, key) < 0 { return key; }
    }
    return 'a';
}

fn feed(game: Game&, bot: Bot&, mask: u32, key: u8, masks: u32[>..]&, keys: u8[>..]&) {
    var text = termcade::Input { .. };
    if key != 0 { termcade::type_char(text, key); }
    let input = termcade::tick_input(mask, bot.previous, text);
    bot.previous = mask;
    step(game, input);
    masks.push(mask);
    keys.push(key);
}

// One tick of the typist.
// With `pace` set the typist is a steadier human: one letter every `pace` ticks give or take two
// (18 is about 40 WPM, 7 about 100), and it presses Tab to drop a word for an incoming bolt.
fn bot_tick(game: Game&, bot: Bot&, spins: i32, waves: i32, masks: u32[>..]&, keys: u8[>..]&, pace: i32 = 0) {
    let core = game.core;
    var mask: u32 = 0;
    var key:  u8  = 0;
    if core.phase == Phase.Title || core.phase == Phase.Summary {
        if spins % 3 == 0 { mask = termcade::bit(termcade::Button.Start); }
    } else if core.phase == Phase.Fighting && core.wave <= waves {
        if bot.wait > 0 { bot.wait--; }
        else {
            key = bot_pick(core);
            if pace > 0 && bolt_waiting(core) { key = KEY_TAB; }
            if key != 0 {
                bot.typed++;
                if pace == 0 && (bot.typed == 40 || bot.typed == 130) { key = wrong_key(core); }
                if key == ' ' { mask = termcade::bit(termcade::Button.A); key = 0; }
                bot.wait = if pace > 0 { max(1, pace - 2 + (bot.typed * 5 + spins) % 5) } else { 4 + (bot.typed * 5 + spins) % 4 };
            }
        }
    }
    feed(game, bot, mask, key, masks, keys);
}

// Plays from the title screen. `waves` is how many waves the typist clears before walking away.
fn autoplay(game: Game&, waves: i32, limit: i32, masks: u32[>..]&, keys: u8[>..]&, pace: i32 = 0, trace: bool = false) {
    var bot = Bot { .. };
    var spins: i32 = 0;
    var seen:  i32 = 0;
    while spins < limit && game.core.phase != Phase.Over {
        spins++;
        if trace && game.core.wave != seen && game.core.phase == Phase.Fighting {
            seen = game.core.wave;
            print("wave ", seen, " hull ", game.core.hull, " wpm ", wave_wpm(game.core), " demand ", demand_wpm(seen));
        }
        bot_tick(game, bot, spins, waves, masks, keys, pace);
    }
}

// Run-length encode per-tick inputs in the replay format.
fn encode(masks: const u32[:], keys: const u8[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    for mask, i in masks {
        if keys[i] != 0 {
            if count > 0 { termcade::format_run(count, held, "", out); count = 0; }
            let one = [keys[i]];
            termcade::format_run(1, mask, one, out);
            continue;
        }
        if count > 0 && mask == held { count++; continue; }
        if count > 0 { termcade::format_run(count, held, "", out); }
        count = 1;
        held = mask;
    }
    if count > 0 { termcade::format_run(count, held, "", out); }
}
