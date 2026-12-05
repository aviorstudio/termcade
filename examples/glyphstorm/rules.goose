namespace glyphstorm;

import .words;
import termcade;
import std;

// Glyphstorm rules. Enemies descend on a base carrying words; every typed letter that matches
// the word of the locked target (or locks the closest enemy that starts with it) fires a shot
// that strips one letter. All state is integer math driven by `termcade::Input`, so a seed plus
// an input stream always plays out the same.

const WIDTH = 80;
const HEIGHT = 44;
const TOP = 4;
const BASE_LINE = 32;
const LANES = 7;
const LANE_GAP = 11;
const LANE_FIRST = 7;
const MAX_ENEMIES = 36;
const WORD_MAX = 16;
const MAX_HULL = 10;
const MAX_EVENTS = 40;
const ONE = 256;
const BANNER_TICKS = 100;
const CLEAR_TICKS = 34;
const OVER_TICKS = 60;
const STASIS_TICKS = 360;
const STREAK_TIER = 12;
const KEY_TAB = 9;
const KEY_BACKSPACE = 8;

enum Kind { Scout, Drifter, Tank, Splitter, Shielded, Gunner, Boss, Bolt, Shard, Power }
enum Phase { Title, Banner, Fighting, Clearing, Summary, Over }
enum Ev {
    Lock, Release, Hit, Miss, Kill, Shield, Split, Damage, WaveStart, Boss, WaveClear, Power, Fire, Spawn,
    Start, Over, Bonus,
}

// Power words: 0 Stasis freezes the swarm, 1 Nova blasts every ordinary enemy, 2 Mend repairs the base.
const POWER_STASIS = 0;
const POWER_NOVA = 1;
const POWER_MEND = 2;

// Something that happened during the last step, for the presentation layer. `x` and `y` are
// logical pixels, `a` is usually an enemy kind and `b` a letter, count or amount.
struct Event { kind: Ev = Ev.Lock, x: i32 = 0, y: i32 = 0, a: i32 = 0, b: i32 = 0 }

struct Enemy {
    alive:  bool   = false,
    kind:   Kind   = Kind.Scout,
    x:      i32    = 0,
    y:      i32    = 0,
    word:   u8[16] = [0; 16],
    len:    i32    = 0,
    typed:  i32    = 0,
    shield: i32    = 0,
    flash:  i32    = 0,
    fire:   i32    = 0,
    power:  i32    = 0,
    age:    i32    = 0,
    clean:  bool   = true,
    toggle: bool   = false,
}

struct Core {
    enemies:     Enemy[36] = [Enemy { .. }; 36],
    events:      Event[40] = [Event { .. }; 40],
    event_count: i32       = 0,
    phase:       Phase     = Phase.Title,
    rng:         termcade::Rng,
    target:      i32  = -1,
    timer:       i32  = 0,
    wave:        i32  = 0,
    hull:        i32  = MAX_HULL,
    score:       i64  = 0,
    streak:      i32  = 0,
    best_streak: i32  = 0,
    spawn_left:  i32  = 0,
    spawn_wait:  i32  = 0,
    since_power: i32  = 0,
    boss_out:    bool = false,
    stasis:      i32  = 0,
    hitstop:     i32  = 0,
    ticks:       i32  = 0,
    // This wave and the whole run, for the summary and game over screens.
    w_correct: i32 = 0,
    w_misses:  i32 = 0,
    w_ticks:   i32 = 0,
    w_streak:  i32 = 0,
    w_damage:  i32 = 0,
    w_words:   i32 = 0,
    w_bonus:   i64 = 0,
    correct:   i32 = 0,
    misses:    i32 = 0,
    words:     i32 = 0,
    run_ticks: i32 = 0,
    damage:    i32 = 0,
    bosses:    i32 = 0,
}

fn core_new(seed: u64) -> Core { return Core { rng: termcade::rng(seed), .. }; }

// A fresh run that keeps the random stream, so a retry plays different words.
fn core_restart(core: Core&) {
    let rng = core.rng;
    core = Core { rng: rng, .. };
}

fn multiplier(streak: i32) -> i32 { return 1 + min(streak / STREAK_TIER, 4); }

fn lane_x(lane: i32) -> i32 { return (LANE_FIRST + lane * LANE_GAP) * ONE; }

fn emit(core: Core&, kind: Ev, x: i32, y: i32, a: i32 = 0, b: i32 = 0) {
    if core.event_count >= MAX_EVENTS { return; }
    core.events[core.event_count] = Event { kind, x, y, a, b };
    core.event_count++;
}

fn kind_index(kind: Kind) -> i32 {
    return match kind {
        Scout => 0,
        Drifter => 1,
        Tank => 2,
        Splitter => 3,
        Shielded => 4,
        Gunner => 5,
        Boss => 6,
        Bolt => 7,
        Shard => 8,
        Power => 9,
    };
}

// Base speed in 1/256 pixel per tick.
fn base_speed(kind: Kind) -> i32 {
    return match kind {
        Scout => 23,
        Drifter => 13,
        Tank => 8,
        Splitter => 12,
        Shielded => 12,
        Gunner => 10,
        Boss => 5,
        Bolt => 64,
        Shard => 20,
        Power => 9,
    };
}

fn hull_damage(kind: Kind) -> i32 {
    return match kind { Tank => 2, Gunner => 2, Boss => 4, Power => 0, _ => 1 };
}

// Fall speed grows 6% of the base per wave for 24 waves.
fn speed_of(core: const Core&, kind: Kind) -> i32 {
    return base_speed(kind) * (100 + min(core.wave - 1, 24) * 6) / 100;
}

fn shielded_up(e: const Enemy&) -> bool { return e.shield > 0 && e.typed < e.shield; }

fn next_char(e: const Enemy&) -> u8 { return e.word[e.typed]; }

fn alive_count(core: const Core&) -> i32 {
    var count: i32 = 0;
    for i in MAX_ENEMIES { if core.enemies[i].alive && core.enemies[i].kind != Kind.Power { count++; } }
    return count;
}

fn find_free(core: const Core&) -> i32 {
    for i in MAX_ENEMIES { if !core.enemies[i].alive { return i as i32; } }
    return -1;
}

fn boss_alive(core: const Core&) -> bool {
    for i in MAX_ENEMIES { if core.enemies[i].alive && core.enemies[i].kind == Kind.Boss { return true; } }
    return false;
}

fn power_alive(core: const Core&) -> bool {
    for i in MAX_ENEMIES { if core.enemies[i].alive && core.enemies[i].kind == Kind.Power { return true; } }
    return false;
}

// The next letter of every living enemy, as a bit mask over a to z, so new words can start
// with a letter nobody else needs.
fn taken_letters(core: const Core&) -> u32 {
    var mask: u32 = 0;
    for i in MAX_ENEMIES {
        let e = core.enemies[i];
        if e.alive && e.typed < e.len && e.word[e.typed] >= 'a' && e.word[e.typed] <= 'z' {
            mask |= 1 << (e.word[e.typed] - 'a');
        }
    }
    return mask;
}

fn letter_free(mask: u32, letter: u8) -> bool {
    return letter < 'a' || letter > 'z' || (mask & (1 << (letter - 'a'))) == 0;
}

fn store(e: Enemy&, text: const u8[:], at: i32) -> i32 {
    var n = at;
    for byte in text { if n < WORD_MAX { e.word[n] = byte; n++; } }
    return n;
}

// Picks a word of the given length whose first letter no one else needs, when it can.
fn pick_word(core: Core&, length: i32, mask: u32) -> const u8[:] {
    let count = word_count(length);
    var pick = word_at(length, termcade::below(core.rng, count));
    for _ in 14 {
        if letter_free(mask, pick[0]) { break; }
        pick = word_at(length, termcade::below(core.rng, count));
    }
    return pick;
}

// Spawn weights per kind: Scout, Drifter, Tank, Splitter, Shielded, Gunner. Each new kind arrives
// in small numbers. Gunners wait for wave 7: their bolts need the lock dropped with Tab.
fn weight_row(wave: i32) -> i32[6] {
    if wave <= 1 { return [40, 60, 0, 0, 0, 0]; }
    if wave == 2 { return [35, 45, 10, 0, 10, 0]; }
    if wave == 3 { return [30, 35, 12, 12, 11, 0]; }
    if wave <= 6 { return [25, 30, 15, 15, 15, 0]; }
    if wave == 7 { return [20, 25, 15, 15, 15, 10]; }
    return [15, 20, 15, 15, 20, 15];
}

fn roll_kind(core: Core&) -> Kind {
    let row = weight_row(core.wave);
    var total: i32 = 0;
    for w in row { total += w; }
    var roll: i32 = termcade::below(core.rng, total);
    for i in 6 {
        if roll < row[i] {
            return match i { 0 => Kind.Scout, 1 => Kind.Drifter, 2 => Kind.Tank, 3 => Kind.Splitter, 4 => Kind.Shielded, _ => Kind.Gunner };
        }
        roll -= row[i];
    }
    return Kind.Drifter;
}

fn word_length_for(core: Core&, kind: Kind) -> i32 { return word_length(core.wave, kind, termcade::below(core.rng, 2)); }

fn word_length(w: i32, kind: Kind, jitter: i32) -> i32 {
    return match kind {
        Scout => 3 + (if w >= 4 { 1 } else { jitter }),
        Drifter => min(7, 4 + (w - 1) / 3 + jitter),
        Tank => min(9, 7 + (w - 2) / 3 + jitter),
        Splitter => min(7, 5 + w / 4 + jitter),
        Shielded => min(7, 4 + (w - 2) / 4 + jitter),
        Gunner => min(8, 5 + w / 5 + jitter),
        Shard => if w >= 5 { 4 } else { 3 },
        _ => 4,
    };
}

// Places an enemy and gives it a word. Returns its slot, or -1 when the field is full.
fn spawn_enemy(core: Core&, kind: Kind, x: i32, y: i32) -> i32 {
    let slot = find_free(core);
    if slot < 0 { return -1; }
    let mask = taken_letters(core);
    var e = Enemy { alive: true, kind: kind, x: x, y: y, .. };
    var length: i32 = 0;
    if kind == Kind.Boss {
        let tier: i32 = if core.wave <= 2 { 0 } else if core.wave <= 5 { 1 } else { 2 };
        let phrase = phrase_at(tier, termcade::below(core.rng, phrase_count(tier)));
        length = store(e, phrase, 0);
    } else if kind == Kind.Shielded {
        let prefix: i32 = if core.wave >= 6 { 3 } else { 2 };
        let a = pick_word(core, prefix, mask);
        e.shield = prefix;
        length = store(e, a, 0);
        length = store(e, pick_word(core, word_length_for(core, kind), mask), length);
    } else if kind == Kind.Bolt {
        var single = core.wave >= 5 && termcade::below(core.rng, 2) == 0;
        if single {
            single = false;
            for _ in 10 {
                let letter = 'a' + termcade::below(core.rng, 26) as u8;
                if letter_free(mask, letter) { e.word[0] = letter; length = 1; single = true; break; }
            }
        }
        if !single { length = store(e, pick_word(core, 2, mask), 0); }
    } else {
        length = store(e, pick_word(core, word_length_for(core, kind), mask), 0);
    }
    e.len = length;
    e.fire = 120 + termcade::below(core.rng, 80);
    core.enemies[slot] = e;
    emit(core, Ev.Spawn, x / ONE, y / ONE, kind_index(kind));
    return slot;
}

fn spawn_power(core: Core&) {
    let x = lane_x(1 + termcade::below(core.rng, LANES - 2));
    let slot = find_free(core);
    if slot < 0 { return; }
    let mask = taken_letters(core);
    var e = Enemy { alive: true, kind: Kind.Power, x: x, y: (TOP + 4) * ONE, .. };
    var power = termcade::below(core.rng, 3);
    if core.hull <= 5 && termcade::below(core.rng, 100) < 60 { power = POWER_MEND; }
    e.power = power;
    e.len = store(e, pick_word(core, 4 + termcade::below(core.rng, 2), mask), 0);
    core.enemies[slot] = e;
    emit(core, Ev.Power, x / ONE, e.y / ONE, power, 0);
}

fn lane_blocked(core: const Core&, lane: i32) -> bool {
    let x = lane_x(lane);
    for i in MAX_ENEMIES {
        let e = core.enemies[i];
        if !e.alive || e.kind == Kind.Bolt { continue; }
        if e.kind == Kind.Boss && lane >= 2 && lane <= 4 { return true; }
        if abs(e.x - x) < 10 * ONE && e.y < (TOP + 14) * ONE { return true; }
    }
    return false;
}

fn spawn_regular(core: Core&) -> bool {
    var lane: i32 = -1;
    for _ in 10 {
        let candidate = termcade::below(core.rng, LANES);
        if !lane_blocked(core, candidate) { lane = candidate; break; }
    }
    if lane < 0 { return false; }
    let kind = roll_kind(core);
    return spawn_enemy(core, kind, lane_x(lane), (TOP + 4) * ONE) >= 0;
}

fn spawn_boss(core: Core&) {
    if spawn_enemy(core, Kind.Boss, lane_x(3), (TOP + 6) * ONE) < 0 { return; }
    core.boss_out = true;
    core.bosses++;
    emit(core, Ev.Boss, 40, TOP + 6);
}

fn fire_bolt(core: Core&, from: Enemy) {
    let slot = spawn_enemy(core, Kind.Bolt, from.x, from.y + 4 * ONE);
    if slot >= 0 { emit(core, Ev.Fire, from.x / ONE, from.y / ONE + 4); }
}

fn call_escort(core: Core&) {
    let lanes: i32[4] = [0, 1, 5, 6];
    let lane = lanes[termcade::below(core.rng, 4)];
    if lane_blocked(core, lane) { return; }
    spawn_enemy(core, Kind.Scout, lane_x(lane), (TOP + 4) * ONE);
}

// Ticks between spawns. Wave 1 is 3.4 s apart and the floor of 40 ticks is reached at wave 25.
fn spawn_interval(wave: i32) -> i32 { return max(40, 210 - 7 * wave); }
fn wave_quota(wave: i32) -> i32 { return min(30, 7 + 2 * wave); }

fn begin_wave(core: Core&) {
    core.wave++;
    core.phase = Phase.Banner;
    core.timer = BANNER_TICKS;
    core.spawn_left = wave_quota(core.wave);
    core.spawn_wait = 70;
    core.boss_out = false;
    core.stasis = 0;
    core.target = -1;
    core.w_correct = 0;
    core.w_misses = 0;
    core.w_ticks = 0;
    core.w_streak = 0;
    core.w_damage = 0;
    core.w_words = 0;
    core.w_bonus = 0;
    for i in MAX_ENEMIES { core.enemies[i].alive = false; }
    emit(core, Ev.WaveStart, 40, 20, core.wave);
}

// The typing speed that keeps up with a wave, in words per minute (five letters per word):
// the letters in an average spawn per average spawn interval, plus 25% for locking on, shield
// prefixes, power words, bolts and the boss phrase. Used to tune the curve, never in play.
// Wave 1 asks for about 20 WPM, wave 5 about 35, wave 10 about 55 and wave 17 about 115.
fn demand_wpm(wave: i32) -> i32 {
    let row = weight_row(wave);
    var total:   i32 = 0;
    var letters: i32 = 0;
    for k in 6 {
        total += row[k];
        let kind:   Kind = match k { 0 => Kind.Scout, 1 => Kind.Drifter, 2 => Kind.Tank, 3 => Kind.Splitter, 4 => Kind.Shielded, _ => Kind.Gunner };
        let prefix: i32  = if kind == Kind.Shielded { (if wave >= 6 { 3 } else { 2 }) } else { 0 };
        letters += row[k] * (word_length(wave, kind, 0) + word_length(wave, kind, 1) + 2 * prefix);
    }
    // `letters / total` is twice the mean word length.
    let interval = spawn_interval(wave) + 10;
    return letters * 720 * 125 / (total * 2 * 100 * interval);
}

fn wave_wpm(core: const Core&) -> i32 {
    if core.w_ticks < 60 { return 0; }
    return core.w_correct * 720 / core.w_ticks;
}

fn run_wpm(core: const Core&) -> i32 {
    if core.run_ticks < 60 { return 0; }
    return core.correct * 720 / core.run_ticks;
}

fn accuracy_of(correct: i32, misses: i32) -> i32 {
    if correct + misses == 0 { return 100; }
    return correct * 100 / (correct + misses);
}

fn score_points(core: Core&, points: i64) { core.score += points; }

fn release(core: Core&) {
    if core.target >= 0 {
        let e = core.enemies[core.target];
        emit(core, Ev.Release, e.x / ONE, e.y / ONE);
    }
    core.target = -1;
}

fn find_target(core: const Core&, key: u8) -> i32 {
    var best:   i32 = -1;
    var best_y: i32 = -1;
    for i in MAX_ENEMIES {
        let e = core.enemies[i];
        if !e.alive || e.typed >= e.len || e.word[e.typed] != key { continue; }
        if e.y > best_y { best_y = e.y; best = i as i32; }
    }
    return best;
}

recursive fn apply_power(core: Core&, power: i32, x: i32, y: i32) {
    emit(core, Ev.Power, x / ONE, y / ONE, power, 1);
    if power == POWER_STASIS { core.stasis = STASIS_TICKS; }
    else if power == POWER_MEND { core.hull = min(MAX_HULL, core.hull + 2); }
    else {
        for i in MAX_ENEMIES {
            if !core.enemies[i].alive || core.enemies[i].kind == Kind.Power { continue; }
            if core.enemies[i].kind == Kind.Boss {
                let e .= core.enemies[i];
                e.typed = max(e.typed, e.typed + (e.len - e.typed) / 2);
                e.flash = 20;
                emit(core, Ev.Hit, e.x / ONE, e.y / ONE, kind_index(e.kind), 0);
                continue;
            }
            destroy(core, i as i32, false);
        }
    }
}

// Removes an enemy. `by_player` is false for blasts, which pay half and do not extend the streak.
recursive fn destroy(core: Core&, index: i32, by_player: bool) {
    let e = core.enemies[index];
    core.enemies[index].alive = false;
    if core.target == index { core.target = -1; }
    let x = e.x / ONE;
    let y = e.y / ONE;
    if e.kind == Kind.Power {
        apply_power(core, e.power, e.x, e.y);
        emit(core, Ev.Kill, x, y, kind_index(e.kind), e.len);
        return;
    }
    let kindf: i64 = match e.kind { Boss => 4, Tank => 2, Gunner => 2, Bolt => 1, _ => 1 };
    var points: i64 = e.len * 10 * kindf * multiplier(core.streak);
    if !by_player { points = points / 2; }
    else if e.clean { points += e.len * 4 * multiplier(core.streak); }
    score_points(core, points);
    if by_player { core.words++; core.w_words++; }
    emit(core, Ev.Kill, x, y, kind_index(e.kind), e.len);
    if by_player { core.hitstop = max(core.hitstop, match e.kind { Boss => 14, Tank => 5, Gunner => 5, Bolt => 1, _ => 2 }); }
    if e.kind == Kind.Splitter {
        for side in 2 {
            let child = spawn_enemy(core, Kind.Shard, clamp(e.x + (if side == 0 { -6 } else { 6 }) * ONE, 5 * ONE, 75 * ONE), e.y);
            if child >= 0 { core.enemies[child].flash = 10; }
        }
        emit(core, Ev.Split, x, y);
    }
}

fn miss(core: Core&, index: i32, key: u8) {
    core.streak = 0;
    core.misses++;
    core.w_misses++;
    if index >= 0 {
        let e .= core.enemies[index];
        e.clean = false;
        emit(core, Ev.Miss, e.x / ONE, e.y / ONE, 1, key);
    } else {
        emit(core, Ev.Miss, 40, BASE_LINE, 0, key);
    }
}

// One typed character: locks on, strips a letter, or misses.
fn press(core: Core&, scalar: i64) {
    var c = scalar;
    if c >= 'A' && c <= 'Z' { c = c - 'A' + 'a'; }
    if c == KEY_TAB || c == KEY_BACKSPACE { release(core); return; }
    if !((c >= 'a' && c <= 'z') || c == ' ') { return; }
    let key = c as! u8;
    if core.target >= 0 && !core.enemies[core.target].alive { core.target = -1; }
    var index = core.target;
    var locking = false;
    if index < 0 {
        if key == ' ' { return; }
        index = find_target(core, key);
        if index < 0 { miss(core, -1, key); return; }
        locking = true;
    } else if next_char(core.enemies[index]) != key {
        miss(core, index, key);
        return;
    }
    core.target = index;
    let e .= core.enemies[index];
    if locking { emit(core, Ev.Lock, e.x / ONE, e.y / ONE, kind_index(e.kind), 0); }
    core.streak++;
    core.correct++;
    core.w_correct++;
    core.best_streak = max(core.best_streak, core.streak);
    core.w_streak = max(core.w_streak, core.streak);
    score_points(core, 2 * multiplier(core.streak));
    e.typed++;
    e.flash = 7;
    emit(core, Ev.Hit, e.x / ONE, e.y / ONE, kind_index(e.kind), key);
    if e.shield > 0 && e.typed == e.shield {
        score_points(core, 25 * multiplier(core.streak));
        emit(core, Ev.Shield, e.x / ONE, e.y / ONE, 0, 0);
    }
    if e.typed >= e.len { destroy(core, index, true); }
}

fn damage_base(core: Core&, index: i32) {
    let e = core.enemies[index];
    core.enemies[index].alive = false;
    if core.target == index { core.target = -1; }
    let amount = hull_damage(e.kind);
    core.hull = max(0, core.hull - amount);
    core.damage += amount;
    core.w_damage += amount;
    emit(core, Ev.Damage, e.x / ONE, BASE_LINE + 3, amount, e.len);
}

// Slows an enemy that would run into the one below it so words never overprint.
fn limited_speed(core: const Core&, index: i32, speed: i32) -> i32 {
    let e = core.enemies[index];
    var limit = speed;
    for j in MAX_ENEMIES {
        if j as i32 == index { continue; }
        let o = core.enemies[j];
        if !o.alive || o.kind == Kind.Bolt || e.kind == Kind.Bolt { continue; }
        if abs(o.x - e.x) >= 9 * ONE { continue; }
        let ahead = o.y > e.y || (o.y == e.y && j as i32 > index);
        if ahead && o.y - e.y < 8 * ONE { limit = min(limit, speed_of(core, o.kind)); }
    }
    return limit;
}

fn advance(core: Core&) {
    for i in MAX_ENEMIES {
        if !core.enemies[i].alive { continue; }
        let index = i as i32;
        core.enemies[i].age++;
        if core.enemies[i].flash > 0 { core.enemies[i].flash--; }
        if core.stasis == 0 {
            core.enemies[i].y += limited_speed(core, index, speed_of(core, core.enemies[i].kind));
            core.enemies[i].fire--;
            let e = core.enemies[i];
            if e.fire <= 0 && e.y > (TOP + 6) * ONE {
                if e.kind == Kind.Gunner {
                    core.enemies[i].fire = max(110, 230 - 6 * core.wave) + termcade::below(core.rng, 40);
                    fire_bolt(core, e);
                } else if e.kind == Kind.Boss {
                    core.enemies[i].fire = max(100, 190 - 6 * core.wave);
                    core.enemies[i].toggle = !e.toggle;
                    if e.toggle { fire_bolt(core, e); } else { call_escort(core); call_escort(core); }
                }
            }
        }
        let e = core.enemies[i];
        if e.kind == Kind.Power {
            if e.y >= (BASE_LINE + 3) * ONE { core.enemies[i].alive = false; if core.target == index { core.target = -1; } }
        } else if e.y >= BASE_LINE * ONE {
            damage_base(core, index);
        }
    }
}

fn spawn_step(core: Core&) {
    if core.stasis > 0 { return; }
    if core.spawn_left > 0 {
        core.spawn_wait--;
        if core.spawn_wait <= 0 {
            if spawn_regular(core) {
                core.spawn_left--;
                core.since_power++;
                core.spawn_wait = spawn_interval(core.wave) + termcade::below(core.rng, 20);
                if core.since_power >= 5 + termcade::below(core.rng, 4) && !power_alive(core) {
                    core.since_power = 0;
                    spawn_power(core);
                }
            } else { core.spawn_wait = 6; }
        }
    } else if !core.boss_out && alive_count(core) <= 3 {
        spawn_boss(core);
    }
}

fn end_wave(core: Core&) {
    core.phase = Phase.Clearing;
    core.timer = CLEAR_TICKS;
    core.target = -1;
    for i in MAX_ENEMIES { core.enemies[i].alive = false; }
    let bonus: i64 = core.wave * 100 + accuracy_of(core.w_correct, core.w_misses) * 2 + (if core.w_damage == 0 { 250 } else { 0 });
    core.w_bonus = bonus;
    score_points(core, bonus);
    emit(core, Ev.WaveClear, 40, 20, core.wave);
}

fn fight(core: Core&, input: termcade::Input) {
    core.ticks++;
    core.w_ticks++;
    core.run_ticks++;
    for i in input.typed_count { press(core, input.typed[i]); }
    // Space also maps to the A button, and replays record it that way (a space cannot be a
    // replay token), so a press of A with no typed text counts as the space bar.
    if input.typed_count == 0 && termcade::pressed(input, termcade::Button.A) { press(core, ' '); }
    // Hit-stop freezes the swarm for a few ticks but never eats keystrokes.
    if core.hitstop > 0 { core.hitstop--; return; }
    if core.stasis > 0 { core.stasis--; }
    advance(core);
    spawn_step(core);
    if core.hull <= 0 {
        core.phase = Phase.Over;
        core.timer = OVER_TICKS;
        core.target = -1;
        emit(core, Ev.Over, 40, 20, core.wave);
        return;
    }
    if core.spawn_left == 0 && core.boss_out && alive_count(core) == 0 { end_wave(core); }
}

fn core_step(core: Core&, input: termcade::Input) {
    core.event_count = 0;
    let start = termcade::pressed(input, termcade::Button.Start);
    match core.phase {
        Title => {
            if start { begin_wave(core); emit(core, Ev.Start, 40, 20); }
        },
        Banner => {
            core.timer--;
            if core.timer <= 0 { core.phase = Phase.Fighting; }
        },
        Fighting => { fight(core, input); },
        Clearing => {
            core.timer--;
            if core.timer <= 0 { core.phase = Phase.Summary; }
        },
        Summary => {
            if start { begin_wave(core); }
        },
        Over => {
            if core.timer > 0 { core.timer--; }
            if core.timer == 0 && start { core_restart(core); begin_wave(core); emit(core, Ev.Start, 40, 20); }
        },
    }
}
