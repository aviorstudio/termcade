import termcade from "..";
import loon from "nicodes/loon@c5402390922077b4f91aab5625aa92fef202fdfb";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.glyphstorm.autoplay;
import termcade.examples.glyphstorm.game;
import termcade.examples.glyphstorm.rules;
import termcade.examples.glyphstorm.words;
import os;
import std;

// Headless checks for Glyphstorm: word bank, targeting, matching, misses, scoring, waves,
// power words, determinism and the replay fixture.

fn main() {
    check_words();
    check_lock_and_strip();
    check_closest_wins();
    check_miss();
    check_release();
    check_shield();
    check_splitter();
    check_scoring();
    check_base_damage();
    check_powers();
    check_spawning();
    check_wave_progression();
    check_difficulty_curve();
    check_hit_stop_keeps_keys();
    check_presentation_events();
    check_determinism_and_fixture();
    check_cues();
    write_stdout("Glyphstorm checks passed\n");
}

// ---- helpers ----

fn letters(core: glyphstorm::Core&, text: const u8[:]) {
    for byte in text { tap(core, byte); }
}

fn typed_input(key: u8) -> termcade::Input {
    var input = termcade::Input { .. };
    termcade::type_char(input, key);
    return input;
}

fn tap(core: glyphstorm::Core&, key: u8) { glyphstorm::core_step(core, typed_input(key)); }

fn idle(core: glyphstorm::Core&, ticks: i32) {
    for _ in ticks { glyphstorm::core_step(core, termcade::Input { .. }); }
}

// A run in the middle of a wave with nothing spawning, ready for hand-placed enemies.
fn arena(seed: u64) -> glyphstorm::Core {
    var core = glyphstorm::core_new(seed);
    core.phase = glyphstorm::Phase.Fighting;
    core.wave = 1;
    core.spawn_left = 99;
    core.spawn_wait = 1000000;
    return core;
}

fn place(core: glyphstorm::Core&, kind: glyphstorm::Kind, x: i32, y: i32, word: const u8[:]) -> i32 {
    let slot = glyphstorm::find_free(core);
    assert(slot >= 0);
    var e = glyphstorm::Enemy { alive: true, kind: kind, x: x * glyphstorm::ONE, y: y * glyphstorm::ONE, .. };
    e.len = glyphstorm::store(e, word, 0);
    e.fire = 100000;
    core.enemies[slot] = e;
    return slot;
}

fn has_event(core: const glyphstorm::Core&, kind: glyphstorm::Ev) -> bool {
    for i in core.event_count { if core.events[i].kind == kind { return true; } }
    return false;
}

// ---- checks ----

fn check_words() {
    var total: i32 = 0;
    for length: i32 in 2..10 {
        let count = glyphstorm::word_count(length);
        assert(count >= 20);
        total += count;
        assert(glyphstorm::word_pool(length).len == count * length);
        for index: i32 in count {
            let word = glyphstorm::word_at(length, index);
            assert(word.len == length);
            for byte in word { assert(byte >= 'a' && byte <= 'z'); }
        }
    }
    assert(total >= 500);
    for tier: i32 in 3 {
        let count = glyphstorm::phrase_count(tier);
        assert(count >= 8);
        for index: i32 in count {
            let phrase = glyphstorm::phrase_at(tier, index);
            var spaces = 0;
            for byte in phrase { assert((byte >= 'a' && byte <= 'z') || byte == ' '); if byte == ' ' { spaces++; } }
            assert(spaces == 1 && phrase[0] != ' ' && phrase[phrase.len - 1] != ' ');
        }
    }
    // Pools never repeat a word.
    for length: i32 in 2..10 {
        let count = glyphstorm::word_count(length);
        for a: i32 in count {
            for b: i32 in a + 1..count { assert(glyphstorm::word_at(length, a) != glyphstorm::word_at(length, b)); }
        }
    }
}

fn check_lock_and_strip() {
    var core = arena(1);
    let i = place(core, glyphstorm::Kind.Drifter, 40, 12, "frost");
    assert(core.target == -1);
    tap(core, 'f');
    assert(core.target == i && core.enemies[i].typed == 1 && core.streak == 1);
    assert(has_event(core, glyphstorm::Ev.Hit));
    // Upper case counts as the same letter.
    tap(core, 'R');
    assert(core.enemies[i].typed == 2 && core.streak == 2 && core.misses == 0);
    letters(core, "os");
    assert(core.enemies[i].typed == 4 && core.enemies[i].alive);
    let before = core.score;
    tap(core, 't');
    assert(!core.enemies[i].alive && core.target == -1);
    assert(core.words == 1 && core.correct == 5 && core.score > before + 50);
    assert(has_event(core, glyphstorm::Ev.Kill));
    // Typing a letter nobody carries is a miss that never locks.
    tap(core, 'q');
    assert(core.target == -1 && core.misses == 1 && core.streak == 0 && has_event(core, glyphstorm::Ev.Miss));
    // Space with no target and non-letters are ignored, not penalised.
    tap(core, ' ');
    tap(core, '7');
    assert(core.misses == 1);
}

fn check_closest_wins() {
    var core = arena(2);
    let far = place(core, glyphstorm::Kind.Drifter, 18, 8, "anchor");
    let near = place(core, glyphstorm::Kind.Drifter, 62, 20, "acorn");
    tap(core, 'a');
    assert(core.target == near && core.enemies[far].typed == 0);
    // A partly typed enemy can be picked up again by its next letter.
    tap(core, 't');
    assert(core.misses == 1 && core.target == near);
    glyphstorm::release(core);
    assert(core.target == -1);
    tap(core, 'c');
    assert(core.target == near && core.enemies[near].typed == 2);
    // New words avoid first letters that live enemies still need.
    var spawn = arena(3);
    for _ in 12 { spawn.enemies[glyphstorm::find_free(spawn)] = glyphstorm::Enemy { alive: true, .. }; }
    var fresh = arena(4);
    var seen: u32 = 0;
    for k: i32 in 8 {
        let slot = glyphstorm::spawn_enemy(fresh, glyphstorm::Kind.Drifter, glyphstorm::lane_x(k % 7), 500);
        assert(slot >= 0);
        let first = fresh.enemies[slot].word[0];
        assert(glyphstorm::letter_free(seen, first));
        seen |= 1 << (first - 'a');
    }
}

fn check_miss() {
    var core = arena(5);
    let i = place(core, glyphstorm::Kind.Drifter, 40, 12, "river");
    letters(core, "riv");
    assert(core.streak == 3);
    tap(core, 'x');
    assert(core.streak == 0 && core.misses == 1 && core.w_misses == 1);
    assert(core.target == i && core.enemies[i].typed == 3 && !core.enemies[i].clean);
    assert(has_event(core, glyphstorm::Ev.Miss));
    // The lock holds, so the right letter carries on and the streak restarts from one.
    tap(core, 'e');
    assert(core.streak == 1 && core.enemies[i].typed == 4);
    assert(glyphstorm::accuracy_of(core.correct, core.misses) == 80);
    assert(glyphstorm::accuracy_of(0, 0) == 100);
    // A dirty word pays less than a clean one.
    var a = arena(6);
    var b = arena(6);
    place(a, glyphstorm::Kind.Drifter, 40, 12, "reef");
    place(b, glyphstorm::Kind.Drifter, 40, 12, "reef");
    letters(a, "reef");
    letters(b, "ree");
    tap(b, 'z');
    tap(b, 'f');
    assert(a.score > b.score);
}

fn check_release() {
    var core = arena(7);
    let i = place(core, glyphstorm::Kind.Tank, 30, 10, "lantern");
    let j = place(core, glyphstorm::Kind.Scout, 60, 6, "kite");
    letters(core, "lan");
    assert(core.target == i);
    // Tab (9) drops the lock; progress on the word is kept.
    tap(core, 9);
    assert(core.target == -1 && core.enemies[i].typed == 3 && has_event(core, glyphstorm::Ev.Release));
    assert(core.streak == 3 && core.misses == 0);
    tap(core, 'k');
    assert(core.target == j);
    // Backspace (8) does the same.
    tap(core, 8);
    assert(core.target == -1);
    tap(core, 't');
    assert(core.target == i && core.enemies[i].typed == 4);
}

fn check_shield() {
    var core = arena(8);
    let i = place(core, glyphstorm::Kind.Shielded, 40, 12, "gobrave");
    core.enemies[i].shield = 2;
    assert(glyphstorm::shielded_up(core.enemies[i]));
    tap(core, 'g');
    assert(glyphstorm::shielded_up(core.enemies[i]));
    tap(core, 'o');
    assert(!glyphstorm::shielded_up(core.enemies[i]) && has_event(core, glyphstorm::Ev.Shield));
    letters(core, "brave");
    assert(!core.enemies[i].alive);
    // Spawned shielded enemies really carry a prefix of the right length.
    var made = arena(9);
    made.wave = 2;
    let slot = glyphstorm::spawn_enemy(made, glyphstorm::Kind.Shielded, glyphstorm::lane_x(2), 600);
    assert(made.enemies[slot].shield == 2 && made.enemies[slot].len >= 6);
}

fn check_splitter() {
    var core = arena(10);
    let i = place(core, glyphstorm::Kind.Splitter, 40, 14, "orbit");
    letters(core, "orbit");
    assert(has_event(core, glyphstorm::Ev.Split) && core.words == 1);
    var shards = 0;
    for k in glyphstorm::MAX_ENEMIES {
        if core.enemies[k].alive && core.enemies[k].kind == glyphstorm::Kind.Shard {
            shards++;
            assert(core.enemies[k].len == 3 && abs(core.enemies[k].x / glyphstorm::ONE - 40) == 6);
        }
    }
    assert(shards == 2);
    assert(glyphstorm::alive_count(core) == 2);
}

fn check_scoring() {
    assert(glyphstorm::multiplier(0) == 1 && glyphstorm::multiplier(11) == 1 && glyphstorm::multiplier(12) == 2);
    assert(glyphstorm::multiplier(24) == 3 && glyphstorm::multiplier(47) == 4 && glyphstorm::multiplier(48) == 5);
    assert(glyphstorm::multiplier(5000) == 5);
    // Longer words and higher streaks score more.
    var short = arena(11);
    var long = arena(11);
    place(short, glyphstorm::Kind.Drifter, 40, 12, "ash");
    place(long, glyphstorm::Kind.Drifter, 40, 12, "orchard");
    letters(short, "ash");
    letters(long, "orchard");
    assert(long.score > short.score * 2);
    var warm = arena(11);
    warm.streak = 30;
    place(warm, glyphstorm::Kind.Drifter, 40, 12, "ash");
    letters(warm, "ash");
    assert(warm.score > short.score * 2);
    assert(warm.best_streak == 33);
    // The multiplier also steps up while typing a long word.
    var run = arena(12);
    place(run, glyphstorm::Kind.Tank, 40, 12, "abcdefghijklm");
    letters(run, "abcdefghijkl");
    assert(run.streak == 12 && glyphstorm::multiplier(run.streak) == 2);
    assert(run.best_streak == 12);
    // Wave rate: 25 correct letters over 30 seconds is 10 WPM.
    var rate = arena(13);
    rate.w_correct = 25;
    rate.w_ticks = 1800;
    assert(glyphstorm::wave_wpm(rate) == 10);
}

fn check_base_damage() {
    var core = arena(14);
    place(core, glyphstorm::Kind.Drifter, 40, 30, "plain");
    place(core, glyphstorm::Kind.Tank, 20, 31, "lanterns");
    var ticks = 0;
    while core.hull == glyphstorm::MAX_HULL && ticks < 600 { idle(core, 1); ticks++; }
    assert(core.hull == 10 - 1 - 2 || core.hull == 9 || core.hull == 8);
    idle(core, 120);
    assert(core.hull == 7 && core.damage == 3 && core.w_damage == 3);
    assert(glyphstorm::alive_count(core) == 0 && core.phase == glyphstorm::Phase.Fighting);
    // A boss at the base ends the run on the spot.
    var doomed = arena(15);
    doomed.hull = 3;
    place(doomed, glyphstorm::Kind.Boss, 40, 31, "iron gate");
    var waited = 0;
    while doomed.phase != glyphstorm::Phase.Over && waited < 400 { idle(doomed, 1); waited++; }
    assert(doomed.hull == 0 && doomed.phase == glyphstorm::Phase.Over && doomed.timer == glyphstorm::OVER_TICKS);
    // Retry waits a moment, then starts a fresh wave one run with a continuing random stream.
    var start = termcade::Input { .. };
    start.held = termcade::bit(termcade::Button.Start);
    start.pressed = start.held;
    glyphstorm::core_step(doomed, start);
    assert(doomed.phase == glyphstorm::Phase.Over);
    idle(doomed, glyphstorm::OVER_TICKS);
    glyphstorm::core_step(doomed, start);
    assert(doomed.phase == glyphstorm::Phase.Banner && doomed.wave == 1 && doomed.hull == glyphstorm::MAX_HULL && doomed.score == 0);
}

fn check_powers() {
    var core = arena(16);
    let slow = place(core, glyphstorm::Kind.Drifter, 20, 10, "wolf");
    let power = place(core, glyphstorm::Kind.Power, 60, 10, "snow");
    core.enemies[power].power = glyphstorm::POWER_STASIS;
    letters(core, "snow");
    assert(core.stasis >= glyphstorm::STASIS_TICKS - 1 && !core.enemies[power].alive);
    let held = core.enemies[slow].y;
    let remaining = core.stasis;
    idle(core, 90);
    assert(core.enemies[slow].y == held && core.stasis == remaining - 90);
    idle(core, glyphstorm::STASIS_TICKS);
    assert(core.enemies[slow].y > held && core.stasis == 0);

    // Mend repairs two points and never overheals.
    var mend = arena(17);
    mend.hull = 5;
    let m = place(mend, glyphstorm::Kind.Power, 60, 10, "fern");
    mend.enemies[m].power = glyphstorm::POWER_MEND;
    letters(mend, "fern");
    assert(mend.hull == 7);
    mend.hull = 9;
    let again = place(mend, glyphstorm::Kind.Power, 60, 10, "moss");
    mend.enemies[again].power = glyphstorm::POWER_MEND;
    letters(mend, "moss");
    assert(mend.hull == glyphstorm::MAX_HULL);

    // Nova blasts every ordinary enemy for half pay but only cracks a boss.
    var nova = arena(18);
    place(nova, glyphstorm::Kind.Scout, 10, 8, "bat");
    place(nova, glyphstorm::Kind.Tank, 30, 9, "lanterns");
    place(nova, glyphstorm::Kind.Drifter, 50, 12, "brook");
    let boss = place(nova, glyphstorm::Kind.Boss, 40, 6, "iron gate");
    let n = place(nova, glyphstorm::Kind.Power, 70, 6, "star");
    nova.enemies[n].power = glyphstorm::POWER_NOVA;
    let streak_before = nova.streak;
    letters(nova, "star");
    assert(glyphstorm::alive_count(nova) == 1 && nova.enemies[boss].alive);
    assert(nova.enemies[boss].typed >= 4 && nova.words == 0 && nova.streak == streak_before + 4);
    assert(nova.score > 100);

    // Power words spawn on a schedule and never stack up.
    var spawned = arena(19);
    spawned.spawn_left = 40;
    spawned.spawn_wait = 1;
    var seen = 0;
    for _ in 6000 {
        idle(spawned, 1);
        if spawned.phase != glyphstorm::Phase.Fighting { break; }
        spawned.hull = glyphstorm::MAX_HULL;
        var count = 0;
        for k in glyphstorm::MAX_ENEMIES { if spawned.enemies[k].alive && spawned.enemies[k].kind == glyphstorm::Kind.Power { count++; } }
        assert(count <= 1);
        seen = max(seen, count);
        if spawned.spawn_left < 20 { break; }
    }
    assert(seen == 1);
}

fn check_spawning() {
    // Every kind of enemy appears over a few waves, within the field, with a typeable word.
    var kinds: u32 = 0;
    for wave: i32 in 1..9 {
        var core = glyphstorm::core_new(100 + wave as u64);
        core.wave = wave;
        for _ in 80 {
            core.enemies = [glyphstorm::Enemy { .. }; 36];
            let kind = glyphstorm::roll_kind(core);
            let slot = glyphstorm::spawn_enemy(core, kind, glyphstorm::lane_x(3), 500);
            assert(slot >= 0);
            let e = core.enemies[slot];
            assert(e.len >= 3 && e.len <= 15);
            for k in e.len { assert(e.word[k] >= 'a' && e.word[k] <= 'z'); }
            kinds |= 1 << glyphstorm::kind_index(kind);
        }
    }
    // Scout, Drifter, Tank, Splitter, Shielded and Gunner all turn up.
    assert((kinds & 63) == 63);
    // Bolts carry one or two letters, bosses a phrase with a space.
    var bolts = arena(20);
    bolts.wave = 6;
    var singles = 0;
    for k in 40 {
        bolts.enemies = [glyphstorm::Enemy { .. }; 36];
        let slot = glyphstorm::spawn_enemy(bolts, glyphstorm::Kind.Bolt, glyphstorm::lane_x(2), 500);
        assert(bolts.enemies[slot].len == 1 || bolts.enemies[slot].len == 2);
        if bolts.enemies[slot].len == 1 { singles++; }
    }
    assert(singles > 5 && singles < 40);
    var boss = arena(21);
    let b = glyphstorm::spawn_enemy(boss, glyphstorm::Kind.Boss, glyphstorm::lane_x(3), 500);
    var spaces = 0;
    for k in boss.enemies[b].len { if boss.enemies[b].word[k] == ' ' { spaces++; } }
    assert(spaces == 1);
    // Typing a boss phrase needs the space bar, which arrives as text or as the A button.
    let phrase = boss.enemies[b].len;
    let first = boss.enemies[b].word[0];
    tap(boss, first);
    assert(boss.target == b);
    var at = 1;
    while at < phrase && boss.enemies[b].alive {
        let key = boss.enemies[b].word[at];
        if key == ' ' {
            var input = termcade::Input { .. };
            input.held = termcade::bit(termcade::Button.A);
            input.pressed = input.held;
            glyphstorm::core_step(boss, input);
        } else { tap(boss, key); }
        at++;
    }
    assert(!boss.enemies[b].alive && boss.misses == 0 && has_event(boss, glyphstorm::Ev.Kill));

    // Enemies queued in a lane never overprint: a fast scout stops behind a slow tank.
    var lane = arena(22);
    let tank = place(lane, glyphstorm::Kind.Tank, 40, 20, "lanterns");
    let scout = place(lane, glyphstorm::Kind.Scout, 40, 8, "kite");
    idle(lane, 600);
    assert(lane.enemies[scout].y < lane.enemies[tank].y || !lane.enemies[tank].alive);
    assert(!lane.enemies[tank].alive || lane.enemies[tank].y - lane.enemies[scout].y >= 7 * glyphstorm::ONE);
}

fn check_wave_progression() {
    var core = glyphstorm::core_new(23);
    assert(core.phase == glyphstorm::Phase.Title);
    var start = termcade::Input { .. };
    start.held = termcade::bit(termcade::Button.Start);
    start.pressed = start.held;
    // Letters do nothing on the title screen.
    tap(core, 'a');
    assert(core.phase == glyphstorm::Phase.Title && core.misses == 0);
    glyphstorm::core_step(core, start);
    assert(core.phase == glyphstorm::Phase.Banner && core.wave == 1 && core.spawn_left == glyphstorm::wave_quota(1));
    idle(core, glyphstorm::BANNER_TICKS);
    assert(core.phase == glyphstorm::Phase.Fighting);
    // Clear the wave by hand: nothing left to spawn, boss already down.
    core.spawn_left = 0;
    core.boss_out = true;
    core.w_correct = 30;
    core.w_ticks = 1800;
    idle(core, 1);
    assert(core.phase == glyphstorm::Phase.Clearing && has_event(core, glyphstorm::Ev.WaveClear));
    // A clean, accurate wave earns the full bonus.
    assert(core.w_bonus == 100 + 200 + 250 && core.score == core.w_bonus);
    idle(core, glyphstorm::CLEAR_TICKS);
    assert(core.phase == glyphstorm::Phase.Summary);
    let wave_one = core.wave;
    glyphstorm::core_step(core, start);
    assert(core.phase == glyphstorm::Phase.Banner && core.wave == wave_one + 1);
    assert(core.w_correct == 0 && core.spawn_left == glyphstorm::wave_quota(2));
    // Each wave is harder: more enemies, faster spawns, faster enemies, longer words.
    assert(glyphstorm::wave_quota(2) > glyphstorm::wave_quota(1) && glyphstorm::wave_quota(40) == 30);
    assert(glyphstorm::spawn_interval(2) < glyphstorm::spawn_interval(1) && glyphstorm::spawn_interval(60) >= 32);
    var fast = glyphstorm::core_new(1);
    var slow = glyphstorm::core_new(1);
    fast.wave = 9;
    slow.wave = 1;
    assert(glyphstorm::speed_of(fast, glyphstorm::Kind.Drifter) > glyphstorm::speed_of(slow, glyphstorm::Kind.Drifter));
    assert(glyphstorm::word_length_for(fast, glyphstorm::Kind.Tank) >= glyphstorm::word_length_for(slow, glyphstorm::Kind.Tank));
    // A boss only arrives after the regular enemies are all out and thinned down, once.
    var seen = arena(24);
    seen.spawn_left = 0;
    seen.boss_out = false;
    idle(seen, 1);
    assert(seen.boss_out && seen.bosses == 1 && glyphstorm::boss_alive(seen) && has_event(seen, glyphstorm::Ev.Boss));
    idle(seen, 5);
    assert(seen.bosses == 1);
    // Full waves under the bot: three waves cleared, one summary each, then the base falls.
    var game = glyphstorm::create(42, 1);
    var masks: u32[>..] = [];
    var keys:  u8[>..]  = [];
    var summaries = 0;
    var last = glyphstorm::Phase.Title;
    var bot = glyphstorm::Bot { .. };
    var spins: i32 = 0;
    while spins < 60000 && game.core.phase != glyphstorm::Phase.Over {
        spins++;
        glyphstorm::bot_tick(game, bot, spins, 3, masks, keys);
        if game.core.phase == glyphstorm::Phase.Summary && last != glyphstorm::Phase.Summary { summaries++; }
        last = game.core.phase;
    }
    assert(summaries == 3 && game.core.wave == 4 && game.core.phase == glyphstorm::Phase.Over);
    assert(game.core.bosses >= 3 && game.core.misses == 2 && game.core.best_streak > 20);
}

// The curve is tuned for a ~40 WPM typist early and a ~100 WPM typist late: the typing speed a
// wave asks for rises smoothly from about 17 WPM, gunners wait for wave 7, and steady typists
// of those speeds get as far as the curve promises.
fn check_difficulty_curve() {
    var last = glyphstorm::demand_wpm(1);
    for wave: i32 in 2..41 {
        let need = glyphstorm::demand_wpm(wave);
        assert(need >= last && need <= last + 20);
        last = need;
    }
    assert(glyphstorm::demand_wpm(1) <= 20 && glyphstorm::demand_wpm(3) <= 25 && glyphstorm::demand_wpm(5) <= 32);
    assert(glyphstorm::demand_wpm(10) >= 40 && glyphstorm::demand_wpm(10) <= 55 && glyphstorm::demand_wpm(25) >= 100);
    for wave: i32 in 1..7 { assert(glyphstorm::weight_row(wave)[5] == 0); }
    assert(glyphstorm::weight_row(7)[5] > 0);
    assert(glyphstorm::spawn_interval(1) >= 200 && glyphstorm::spawn_interval(25) == 40 && glyphstorm::spawn_interval(60) == 40);
    // A steady 40 WPM typist (a letter every 18 ticks) clears the first four waves with a full base (see the autoplay trace) and
    // falls around wave 8 or 9; a steady 100 WPM typist (every 7 ticks) lasts past wave 20.
    for pace in [18, 7] {
        var game = glyphstorm::create(42, 1);
        var masks: u32[>..] = [];
        var keys:  u8[>..]  = [];
        glyphstorm::autoplay(game, 99, 400000, masks, keys, pace as i32);
        let wave = game.core.wave;
        assert(game.core.phase == glyphstorm::Phase.Over);
        if pace == 18 { assert(wave >= 7 && wave <= 12); } else { assert(wave >= 20); }
    }
}

fn check_hit_stop_keeps_keys() {
    var core = arena(25);
    let a = place(core, glyphstorm::Kind.Drifter, 20, 12, "ab");
    let b = place(core, glyphstorm::Kind.Drifter, 60, 12, "cd");
    letters(core, "ab");
    assert(core.hitstop > 0 && !core.enemies[a].alive);
    let y = core.enemies[b].y;
    // Keys typed during hit-stop still count, while the swarm holds still.
    tap(core, 'c');
    assert(core.target == b && core.enemies[b].typed == 1 && core.enemies[b].y == y);
    tap(core, 'd');
    assert(!core.enemies[b].alive);
}

fn check_presentation_events() {
    // The game layer turns events into effects and survives a whole run's worth of them.
    var game = glyphstorm::create(5, 1);
    var masks: u32[>..] = [];
    var keys:  u8[>..]  = [];
    var bot = glyphstorm::Bot { .. };
    var particles: i64 = 0;
    var shook = false;
    for spins: i32 in 4000 {
        glyphstorm::bot_tick(game, bot, spins + 1, 2, masks, keys);
        particles = max(particles, termcade::fx_particle_count(game.fx));
        if game.fx.shake_ticks > 0 { shook = true; }
    }
    assert(particles > 20 && shook);
    assert(game.core.score == game.shown || game.shown < game.core.score);
    // Banners appear for waves and the info is valid for the arcade.
    assert(termcade::valid(glyphstorm::info()));
    assert(glyphstorm::info().id == "glyphstorm");
    assert(termcade::fits(glyphstorm::info(), loon::TerminalSize { 80, 24 }));
    // Tab and Backspace reach the game as typed 9 and 8, ordinary keys as themselves.
    assert(termcade::typed_scalar(loon_terminal::Key { code: loon_terminal::KeyCode.Tab, .. }) == 9);
    assert(termcade::typed_scalar(loon_terminal::Key { code: loon_terminal::KeyCode.Backspace, .. }) == 8);
    assert(termcade::typed_scalar(loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: 'g', .. }) == 'g');
    assert(termcade::typed_scalar(loon_terminal::Key { code: loon_terminal::KeyCode.Character, scalar: 3, .. }) == 0);
    assert(termcade::typed_scalar(loon_terminal::Key { code: loon_terminal::KeyCode.Left, .. }) == 0);
    // Game over is reported once as complete; a score of zero before then.
    let fresh = glyphstorm::create(5, 1);
    assert(!glyphstorm::result(fresh).complete && glyphstorm::result(fresh).score == 0);
}

fn fingerprint(core: const glyphstorm::Core&) -> i64 {
    var h: i64 = core.score * 31 + core.correct * 7 + core.misses * 13 + core.ticks + core.wave * 1000003;
    for i in glyphstorm::MAX_ENEMIES {
        let e = core.enemies[i];
        h = (h * 33 + e.x + e.y * 3 + e.len + (if e.alive { 1 } else { 0 })) % 1000000007;
        for k in e.len { h = (h * 33 + e.word[k]) % 1000000007; }
    }
    return h;
}

fn check_determinism_and_fixture() {
    var one:      u32[>..] = [];
    var one_keys: u8[>..]  = [];
    var two:      u32[>..] = [];
    var two_keys: u8[>..]  = [];
    var first = glyphstorm::create(42, 1);
    var second = glyphstorm::create(42, 1);
    glyphstorm::autoplay(first, 3, 60000, one, one_keys);
    glyphstorm::autoplay(second, 3, 60000, two, two_keys);
    assert(one == two && one_keys == two_keys && fingerprint(first.core) == fingerprint(second.core));
    assert(first.core.phase == glyphstorm::Phase.Over && first.core.wave == 4 && first.core.score > 10000);
    var other:      u32[>..] = [];
    var other_keys: u8[>..]  = [];
    var third = glyphstorm::create(43, 1);
    glyphstorm::autoplay(third, 3, 60000, other, other_keys);
    assert(fingerprint(third.core) != fingerprint(first.core));

    // The checked-in replay reaches the same end state as the autoplayer.
    var text: u8[>..] = [];
    assert(read_file("examples/glyphstorm/replay.txt", text));
    var game = glyphstorm::create(42, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(game, termcade::Timing.Fixed, text, report, offset, glyphstorm::step, glyphstorm::result));
    assert(report.complete && report.score == first.core.score && fingerprint(game.core) == fingerprint(first.core));
    var encoded: u8[>..] = [];
    encoded.append(glyphstorm::FIXTURE_HEADER);
    glyphstorm::encode(one, one_keys, encoded);
    encoded.push('\n');
    assert(encoded == text);
}

// Sound cues are step output: the same on every run, never part of the result, and raised on the step that
// caused them.
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/glyphstorm/replay.txt", text));
    var plain_game = glyphstorm::create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(plain_game, termcade::Timing.Fixed, text, plain, offset, glyphstorm::step, glyphstorm::result));
    var game = glyphstorm::create(42, 1);
    var cues: termcade::Cue[>..] = [];
    var result = termcade::Result { .. };
    assert(termcade::replay_cues(game, termcade::Timing.Fixed, text, cues, result, offset, glyphstorm::step, glyphstorm::result));
    assert(result.score == plain.score && result.complete == plain.complete && fingerprint(game.core) == fingerprint(plain_game.core));
    var again = glyphstorm::create(42, 1);
    var cues_again: termcade::Cue[>..] = [];
    assert(termcade::replay_cues(again, termcade::Timing.Fixed, text, cues_again, result, offset, glyphstorm::step, glyphstorm::result));
    assert(cues.len > 0 && cues.len == cues_again.len);
    var counts:     i32[16] = [0; 16];
    var first_step: i32[16] = [-1; 16];
    var last_step:  i32     = -1;
    for i in cues.len {
        assert(cues[i].id == cues_again[i].id && cues[i].arg == cues_again[i].arg && cues[i].step == cues_again[i].step);
        assert(cues[i].step >= last_step);
        last_step = cues[i].step;
        if counts[cues[i].id] == 0 { first_step[cues[i].id] = cues[i].step; }
        counts[cues[i].id]++;
    }
    assert(counts[glyphstorm::CUE_HIT] > 0 && counts[glyphstorm::CUE_LOCK] > 0);
    assert(counts[glyphstorm::CUE_KILL] + counts[glyphstorm::CUE_KILL_BIG] > 0);
    assert(counts[glyphstorm::CUE_WAVE] > 0 && counts[glyphstorm::CUE_OVER] == 1);
    // The first lock comes before the first letter hit or on the same step, and the run ends with the one OVER cue.
    assert(first_step[glyphstorm::CUE_LOCK] <= first_step[glyphstorm::CUE_HIT]);
    assert(first_step[glyphstorm::CUE_WAVE] < first_step[glyphstorm::CUE_LOCK]);
    assert(cues[cues.len - 1].id == glyphstorm::CUE_OVER);
    // Pinned from the shipped replay (steps are simulated 60 Hz steps from the start of the run).
    assert(cues.len == 344 && cues[cues.len - 1].step == 9362);
    assert(first_step[glyphstorm::CUE_WAVE] == 2 && first_step[glyphstorm::CUE_LOCK] == 173 && first_step[glyphstorm::CUE_HIT] == 173);
    assert(first_step[glyphstorm::CUE_KILL] == 193 && first_step[glyphstorm::CUE_MISS] == 1933);
    assert(first_step[glyphstorm::CUE_BOSS] == 1877 && first_step[glyphstorm::CUE_KILL_BIG] == 1968);
    assert(first_step[glyphstorm::CUE_SHIELD] == 5327 && first_step[glyphstorm::CUE_DAMAGE] == 7956);
    assert(first_step[glyphstorm::CUE_POWER] == 1050 && first_step[glyphstorm::CUE_TIER] == 816);
    assert(counts[glyphstorm::CUE_HIT] == 216 && counts[glyphstorm::CUE_KILL] == 35 && counts[glyphstorm::CUE_OVER] == 1);
    assert(termcade::cue_count() == 0);
}
