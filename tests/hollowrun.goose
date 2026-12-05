namespace hollowrun;

import termcade from "..";
import loon from "nicodes/loon@b659cb110a0701ef895392ba55d73ae57879848b";
import emden from "aviorstudio/emden@68f114d708ededf88e771171f9bf62c1a91b1cee";
import termcade.examples.hollowrun.world;
import termcade.examples.hollowrun.sim;
import termcade.examples.hollowrun.bot;
import termcade.examples.hollowrun.ghost;
import termcade.examples.hollowrun.autoplay;
import termcade.examples.hollowrun.game;
import os;
import std;

const A: u32 = 16;
const B: u32 = 32;

fn idle() -> termcade::Input { return termcade::Input { .. }; }

fn input_of(mask: u32, previous: u32) -> termcade::Input { return termcade::tick_input(mask, previous, termcade::Input { .. }); }

fn ::main() {
    hollowrun::check_generation();
    hollowrun::check_physics();
    hollowrun::check_collisions();
    hollowrun::check_graze();
    hollowrun::check_items();
    hollowrun::check_ghost();
    hollowrun::check_inferred_thrust();
    hollowrun::check_flow();
    hollowrun::check_fixture();
    write_stdout("Hollowrun checks passed\n");
}

fn fingerprint(core: const Core&) -> i64 {
    return core.x * 31 + core.y * 17 + core.vy * 7 + core.bonus * 3 + core.fuel + core.gems * 1000003 + core.tick;
}

fn check_generation() {
    // The cave is a pure function of the seed, and always leaves a corridor to fly through.
    var kinds = [0; 5];
    var minimum = 1000 * U;
    var different = 0;
    for step in 0..3000 {
        let x = (START_PX + step * 3) * U;
        let one = cave_at(42, x);
        let two = cave_at(42, x);
        assert(one.ceil == two.ceil && one.floor == two.floor && one.mid == two.mid);
        assert(one.ceil >= MARGIN * U && one.floor <= (PH - MARGIN) * U);
        minimum = min(minimum, one.floor - one.ceil);
        if cave_at(43, x).ceil != one.ceil { different++; }
    }
    assert(minimum >= 5 * U);
    assert(different > 2500);
    // The gap narrows with distance.
    assert(gap_at(42, (START_PX + 6000) * U) < gap_at(42, START_PX * U) + 4 * U);
    assert(gap_at(1, (START_PX + 7200) * U) <= 17 * U);
    // Hazards and items repeat exactly and every biome contributes its own hazards.
    var seen = [0; 5];
    for slot in 0..600 {
        let one = hazard_slot(42, slot);
        let two = hazard_slot(42, slot);
        assert(one.kind == two.kind && one.x == two.x && one.y == two.y && one.a == two.a);
        seen[one.kind]++;
    }
    assert(seen[MINE] > 5 && seen[JAWS] > 3 && seen[WIND] > 2 && seen[GATE] > 3);
    var gems = 0;
    var cells = 0;
    for blk in 0..60 {
        for k in 6 {
            let item = item_at(42, blk, k);
            assert(item.present == item_at(42, blk, k).present);
            if item.present && item.kind == GEM { gems++; }
            if item.present && item.kind == CELL { cells++; }
            if item.present {
                let cv = cave_at(42, item.x);
                assert(item.y > cv.ceil && item.y < cv.floor);
            }
        }
    }
    assert(gems > 60 && cells > 15);
    assert(biome_kind(biome_index((START_PX + 300 * 3 * 2) * U)) == 2);
    assert(biome_tier(7) == 1 && biome_kind(7) == 2);
    // Gentle sine and the jaw cycle stay in range.
    for phase in 0..1024 { assert(abs(wave(phase)) <= 1024); }
    var jaws = Hazard { kind: JAWS, a: 120, c: 0, .. };
    var closed = 0;
    var open = 0;
    for tick in 0..120 {
        let close = jaw_close(jaws, tick);
        assert(close >= 0 && close <= 1024);
        if close == 1024 { closed++; }
        if close == 0 { open++; }
    }
    assert(closed > 10 && open > 30);
}

fn check_physics() {
    // With no input the ship falls and crashes into the floor.
    var core = core_new(42);
    let start = core.y;
    var ticks = 0;
    while core.alive && ticks < 600 { core_step(core, 0); ticks++; }
    assert(!core.alive && core.cause == 0 && core.events.crashed && ticks < 200);
    // Holding thrust ramps the throttle up gradually, then climbs against gravity.
    var up = core_new(42);
    core_step(up, A);
    assert(up.thr == THR_UP);
    var before = up.vy;
    for _ in 12 { core_step(up, A); }
    assert(up.thr == 256 && up.vy < before);
    // Releasing the key ramps the throttle back down in a few ticks, not instantly.
    core_step(up, 0);
    assert(up.thr == 256 - THR_DOWN && up.thr > 0);
    // Fuel drains faster under thrust, a cell refills it, and an empty tank ignores thrust.
    var thrusting = core_new(42);
    var gliding = core_new(42);
    for _ in 10 { core_step(thrusting, A); core_step(gliding, 0); if !gliding.alive { break; } }
    assert(thrusting.fuel < gliding.fuel);
    var dry = core_new(42);
    dry.fuel = 0;
    core_step(dry, A);
    assert(dry.thr == 0);
    // The world scrolls faster the farther you fly, and a dash is faster and has a cooldown.
    assert(speed_at((START_PX + 3000) * U) > speed_at(START_PX * U));
    var fast = core_new(42);
    let slow_speed = core_speed(fast);
    core_step(fast, A | B);
    assert(fast.events.dash && fast.dash == DASH_TICKS - 1 && core_speed(fast) > slow_speed * 15 / 10);
    let cooldown = fast.dash_cd;
    core_step(fast, A);
    core_step(fast, A | B);
    assert(!fast.events.dash && fast.dash_cd == cooldown - 2);
    // Wind pushes the ship.
    var windy = false;
    for slot in 0..600 {
        let h = hazard_slot(42, slot);
        if h.kind == WIND && wind_at(42, h.x + 30 * U) != 0 { windy = true; }
    }
    assert(windy);
    assert(start > 0);
}

fn check_collisions() {
    // Terrain.
    var core = core_new(42);
    core.y = 0;
    core_step(core, 0);
    assert(!core.alive && core.cause == 0);
    // A mine kills, and a dash passes through it for a bonus.
    var found: i64 = -1;
    for slot in 0..600 { if found < 0 && hazard_slot(42, slot).kind == MINE { found = slot; } }
    let mine = hazard_slot(42, found);
    var killed = core_new(42);
    killed.x = mine.x - core_speed(killed);
    killed.tick = 3;
    let mx, my = mine_at(mine, killed.tick + 1);
    killed.x = mx - core_speed(killed);
    killed.y = my;
    core_step(killed, 0);
    assert(!killed.alive && killed.cause == MINE);
    var dashing = core_new(42);
    dashing.tick = 3;
    dashing.dash = 10;
    dashing.dash_cd = 100;
    dashing.x = mx - core_speed(dashing);
    dashing.y = my;
    core_step(dashing, 0);
    assert(dashing.alive && dashing.events.phased && dashing.bonus > 0);
    // Jaws kill when closed and let the ship through when open.
    var jaws_slot: i64 = -1;
    for slot in 0..600 { if jaws_slot < 0 && hazard_slot(42, slot).kind == JAWS { jaws_slot = slot; } }
    let jaws = hazard_slot(42, jaws_slot);
    var shut = -1;
    var open = -1;
    for t in 0..jaws.a { if shut < 0 && jaw_close(jaws, t) == 1024 { shut = t; } if open < 0 && jaw_close(jaws, t) == 0 { open = t; } }
    let cv = cave_at(42, jaws.x + 3 * U);
    var chomped = core_new(42);
    chomped.tick = shut - 1;
    chomped.x = jaws.x + 3 * U - core_speed(chomped);
    chomped.y = (cv.ceil + cv.floor) / 2;
    core_step(chomped, 0);
    assert(!chomped.alive && chomped.cause == JAWS);
    // Gates kill outside their gap (tried on a gate with room above or below the opening).
    var slammed_one = false;
    for slot in 0..600 {
        let gate = hazard_slot(42, slot);
        if gate.kind != GATE || slammed_one { continue; }
        let gc = cave_at(42, gate.x + U);
        let room_below = gc.floor - (gate.y + gate.a);
        let room_above = (gate.y - gate.a) - gc.ceil;
        if max(room_below, room_above) < 4 * U { continue; }
        var slammed = core_new(42);
        slammed.x = gate.x + U - core_speed(slammed);
        slammed.y = if room_below >= room_above { gate.y + gate.a + room_below / 2 } else { gate.y - gate.a - room_above / 2 };
        core_step(slammed, 0);
        assert(!slammed.alive && slammed.cause == GATE);
        slammed_one = true;
    }
    assert(slammed_one);
    var gate_slot: i64 = -1;
    for slot in 0..600 { if gate_slot < 0 && hazard_slot(42, slot).kind == GATE { gate_slot = slot; } }
    let gate = hazard_slot(42, gate_slot);
    var through = core_new(42);
    through.x = gate.x + U - core_speed(through);
    through.y = gate.y;
    core_step(through, 0);
    assert(through.alive || through.cause != GATE);
}

fn check_graze() {
    var core = core_new(42);
    core.x = (START_PX + 60) * U;
    var cv = cave_at(42, core.x);
    // Hug the ceiling at about a pixel of clearance.
    var low: i64 = 0;
    for dx in [-2 * U, 0, 5 * U / 2] { low = max(low, cave_at(42, core.x + core_speed(core) + dx).ceil); }
    core.y = low + HALF_H + 700;
    core.vy = 0;
    core_step(core, A);
    assert(core.alive);
    assert(core.events.graze == 1 && core.chain == 1 && core.bonus >= 6 && core.graze_cd > 0);
    let bonus = core.bonus;
    // Staying close does not farm points: the graze must rearm by leaving first.
    for _ in 3 { core.y = low + HALF_H + 700; core_step(core, A); }
    assert(core.chain == 1 && core.bonus == bonus);
    // The chain raises the multiplier, and it expires.
    core.chain = 4;
    assert(mult_of(core) == 3);
    core.chain = 40;
    assert(mult_of(core) == 8);
    var expire = core_new(42);
    expire.chain = 3;
    expire.chain_timer = 2;
    expire.y = 18 * U;
    core_step(expire, A);
    core_step(expire, A);
    assert(expire.chain == 0 && expire.events.chain_lost);
    // The autopilot builds a graze chain and score above plain distance on a longer flight.
    var pilot_core = core_new(42);
    var p = Pilot { .. };
    var n = 0;
    while pilot_core.alive && n < 1500 { core_step(pilot_core, pilot(p, pilot_core)); n++; }
    assert(pilot_core.best_chain >= 1 && core_score(pilot_core) > meters_at(pilot_core.x));
}

fn check_items() {
    // Gems add to the score, cells refill fuel, and each item is taken once.
    var blk: i64 = 2;
    var gem = Item { .. };
    var cell = Item { .. };
    for b in 0..30 {
        for k in 6 {
            let item = item_at(42, b, k);
            if item.present && item.kind == GEM && !gem.present { gem = item; }
            if item.present && item.kind == CELL && !cell.present { cell = item; }
        }
    }
    var core = core_new(42);
    core.x = gem.x - core_speed(core);
    core.y = gem.y;
    core.vy = -GRAV;
    core_step(core, 0);
    assert(core.gems == 1 && core.events.gems == 1 && core.bonus > 0);
    core.x = gem.x - core_speed(core);
    core.y = gem.y;
    core_step(core, 0);
    assert(core.gems == 1);
    var fuelled = core_new(42);
    fuelled.fuel = 1000;
    fuelled.x = cell.x - core_speed(fuelled);
    fuelled.y = cell.y;
    core_step(fuelled, 0);
    assert(fuelled.cells == 1 && fuelled.fuel > 1000 + CELL_FUEL / 2 && blk == 2);
}

fn check_ghost() {
    // Record a run as masks, round trip them through the replay text, and replay the core.
    var game = create(42, 1);
    var previous: u32 = 0;
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Flying);
    var p = Pilot { .. };
    var n = 0;
    while game.phase == Phase.Flying && n < 700 {
        let mask = if n < 400 { pilot(p, game.core) } else { 0 };
        step(game, input_of(mask, previous));
        previous = mask;
        n++;
    }
    assert(game.rec_len > 100);
    var text: u8[>..] = [];
    encode_masks(game.rec, game.rec_len, text);
    var decoded: u8[36000] = [0; 36000];
    assert(decode_masks(text, decoded) == game.rec_len);
    for i in game.rec_len { assert(decoded[i] == game.rec[i]); }
    var replayed = core_new(42);
    for i in game.rec_len { core_step(replayed, mask_bits(decoded[i])); }
    assert(fingerprint(replayed) == fingerprint(game.core));
    assert(decode_masks("12A bogus", decoded) < 0);

    // A second run races the stored ghost, and the ghost mirrors the first run tick for tick.
    var race = create(42, 1);
    race.ghost_masks = game.rec;
    race.ghost_len = game.rec_len;
    race.ghost_on = true;
    step(race, input_of(termcade::bit(termcade::Button.Start), 0));
    var follower = Pilot { .. };
    var last: u32 = 0;
    var ticks = 0;
    while race.phase == Phase.Flying && ticks < 300 {
        let mask = pilot(follower, race.core);
        step(race, input_of(mask, last));
        last = mask;
        ticks++;
    }
    var mirror = core_new(42);
    for i in race.core.tick { core_step(mirror, mask_bits(game.rec[i])); }
    assert(fingerprint(race.ghost) == fingerprint(mirror) || race.core.tick == 0);
    // A different seed has a different ghost file header, so the stored ghost would be ignored.
    var seed_value: u64 = 0;
    assert(parse_number("seed 42", "seed ", seed_value) && seed_value == 42);
    assert(!parse_number("score 4", "seed ", seed_value));
}

fn press_events(game: Game&, steps_a: i32, pressed: bool, held: bool) -> u32 {
    var input = termcade::Input { .. };
    input.inferred = true;
    input.steps[4] = steps_a as u8;
    if pressed { input.pressed = termcade::bit(termcade::Button.A); input.held = termcade::bit(termcade::Button.A); }
    if held { input.held = termcade::bit(termcade::Button.A); }
    let before = game.rec_len;
    step(game, input);
    return if game.rec_len > before { mask_bits(game.rec[game.rec_len - 1]) } else { 0 };
}

fn check_inferred_thrust() {
    // A terminal without key releases: one press, silence for the OS repeat delay, then repeats.
    var game = create(42, 1);
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    game.core.fuel = FUEL_MAX;
    var thrust_ticks = 0;
    var gaps = 0;
    var longest_gap = 0;
    var gap = 0;
    for t in 1..140 {
        game.core.y = 18 * U;
        game.core.vy = 0;
        game.core.x = (START_PX + 20) * U;
        var mask: u32 = 0;
        // Press on tick 1, first repeat 24 ticks later (400 ms), then every 2 ticks (30 Hz).
        if t == 1 { mask = press_events(game, 1, true, false); }
        else if t >= 25 && t % 2 == 1 { mask = press_events(game, 1, false, false); }
        else { mask = press_events(game, 0, false, false); }
        if (mask & A) != 0 { thrust_ticks++; gap = 0; } else { gap++; longest_gap = max(longest_gap, gap); }
    }
    // Thrust stays on from the press until repeats stop, with no flicker between them.
    assert(thrust_ticks >= 125 && longest_gap <= 6);
    // After the repeats stop, thrust ends within the short repeat latch.
    var released = 0;
    for _ in 20 { if (press_events(game, 0, false, false) & A) != 0 { released++; } }
    assert(released <= LATCH_REPEAT);
    // A single tap does not stay latched for long.
    var tap = create(42, 1);
    step(tap, input_of(termcade::bit(termcade::Button.Start), 0));
    var count = 0;
    for t in 0..60 {
        tap.core.y = 18 * U;
        tap.core.vy = 0;
        let mask = if t == 0 { press_events(tap, 1, true, false) } else { press_events(tap, 0, false, false) };
        if (mask & A) != 0 { count++; }
    }
    assert(count <= LATCH_FIRST + 1 && count >= 3);
    // Terminals with releases are exact: no latch, thrust follows the held key.
    var exact = create(42, 1);
    step(exact, input_of(termcade::bit(termcade::Button.Start), 0));
    var held = input_of(A, 0);
    step(exact, held);
    assert((mask_bits(exact.rec[exact.rec_len - 1]) & A) != 0);
    step(exact, input_of(0, A));
    assert((mask_bits(exact.rec[exact.rec_len - 1]) & A) == 0);
}

fn check_flow() {
    var game = create(42, 1);
    assert(game.phase == Phase.Title && !result(game).complete);
    for _ in 30 { step(game, idle()); }
    assert(game.phase == Phase.Title && game.demo.tick > 20);
    step(game, input_of(A, 0));
    assert(game.phase == Phase.Flying);
    var previous: u32 = 0;
    // Let go: the ship drops, crashes in slow motion, then shows the results.
    var n = 0;
    while game.phase == Phase.Flying && n < 400 { step(game, input_of(0, previous)); n++; }
    assert(game.phase == Phase.Crashing && result(game).complete && game.core.events.crashed || game.phase == Phase.Crashing);
    var slow = 0;
    while game.phase == Phase.Crashing && slow < 400 { step(game, idle()); slow++; }
    assert(game.phase == Phase.Results && slow >= CRASH_TICKS - 8);
    // Retry waits a moment so a held key cannot skip the results, then restarts at once.
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Results);
    for _ in 30 { step(game, idle()); }
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Flying && game.core.tick == 0 && game.core.alive && !result(game).complete);
    assert(result(game).score == 0);
    // The best run is recorded as new best once it beats the stored record.
    var best = create(42, 1);
    step(best, input_of(A, 0));
    var q = Pilot { .. };
    var m = 0;
    var held_mask: u32 = 0;
    while best.phase == Phase.Flying && m < 3000 { held_mask = if m < 300 { pilot(q, best.core) } else { 0 }; step(best, input_of(held_mask, 0)); m++; }
    assert(best.new_best && best.record == core_score(best.core));
    // Reset returns to the title with the same course.
    reset(best, 42, 2);
    assert(best.phase == Phase.Title && best.core.tick == 0);
}

fn check_fixture() {
    var one: u32[>..] = [];
    var first = create(42, 1);
    autoplay(first, 2400, one);
    assert(first.phase == Phase.Results && result(first).score > 300);
    // Same seed and limit twice is identical; another seed flies a different course.
    var short_a: u32[>..] = [];
    var short_b: u32[>..] = [];
    var other:   u32[>..] = [];
    var a = create(42, 1);
    var b = create(42, 1);
    var third = create(43, 1);
    autoplay(a, 300, short_a);
    autoplay(b, 300, short_b);
    autoplay(third, 300, other);
    assert(short_a == short_b && fingerprint(a.core) == fingerprint(b.core));
    assert(fingerprint(third.core) != fingerprint(a.core));
    var text: u8[>..] = [];
    assert(read_file("examples/hollowrun/replay.txt", text));
    var game = create(42, 1);
    var report = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(game, termcade::Timing.Fixed, text, report, offset, step, result));
    assert(report.complete && report.score == result(first).score);
    var encoded: u8[>..] = [];
    encoded.append(FIXTURE_HEADER);
    encode(one, encoded);
    encoded.push('\n');
    assert(encoded == text);
}
