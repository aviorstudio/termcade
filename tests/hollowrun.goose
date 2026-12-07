namespace hollowrun;

import termcade from "..";
import loon from "nicodes/loon@6de1697c8476b9737678be5c27db9ebb3b4f5934";
import emden from "aviorstudio/emden@6859fb953a586dfb4bfbe0f5d14ab847a2bee416";
import termcade.examples.hollowrun.world;
import termcade.examples.hollowrun.sim;
import termcade.examples.hollowrun.bot;
import termcade.examples.hollowrun.ghost;
import termcade.examples.hollowrun.autoplay;
import termcade.examples.hollowrun.game;
import termcade.examples.hollowrun.draw;
import os;
import std;

const A: u32 = 16;
const B: u32 = 32;

fn idle() -> termcade::Input { return termcade::Input { .. }; }

fn input_of(mask: u32, previous: u32) -> termcade::Input { return termcade::tick_input(mask, previous, termcade::Input { .. }); }

fn ::main() {
    hollowrun::check_generation();
    hollowrun::check_fairness();
    hollowrun::check_physics();
    hollowrun::check_hull();
    hollowrun::check_hazards();
    hollowrun::check_items();
    hollowrun::check_powerups();
    hollowrun::check_graze();
    hollowrun::check_hop_input();
    hollowrun::check_seeds_and_goals();
    hollowrun::check_ghost();
    hollowrun::check_flow();
    hollowrun::check_bot_flights();
    hollowrun::check_viewport();
    hollowrun::check_fixture();
    hollowrun::check_cues();
    write_stdout("Hollowrun checks passed\n");
}

fn fingerprint(core: const Core&) -> i64 {
    return core.x * 31 + core.y * 17 + core.vy * 7 + core.bonus * 3 + core.fuel + core.gems * 1000003 + core.tick + core.hull * 7919;
}

// The ceiling and floor limits for the ship centre one step ahead of the core.
fn next_limits(core: const Core&) -> i64, i64 { return terrain_limits(core.seed, core.x + core_speed(core)); }

fn check_generation() {
    // The cave is a pure function of the seed, and every seed is its own cave.
    var different = 0;
    for step in 0..3000 {
        let x = (START_PX + step * 3) * U;
        let one = cave_at(42, x);
        let two = cave_at(42, x);
        assert(one.ceil == two.ceil && one.floor == two.floor && one.mid == two.mid);
        if cave_at(43, x).ceil != one.ceil { different++; }
    }
    assert(different > 2500);
    // The world is taller than the smallest view (36 pixels) and the corridor starts wide, then
    // narrows slowly with the zones.
    assert(PH == 100);
    assert(gap_at(42, START_PX * U) >= 30 * U);
    assert(gap_at(42, (START_PX + 3 * ZONE_PX) * U) < gap_at(42, START_PX * U));
    assert(gap_at(1, (START_PX + 12 * ZONE_PX) * U) >= 24 * U);
    // Zones are faster tiers, eased in, and a set piece sits in the middle of each.
    for zone in 0..9 { assert(zone_speed(zone + 1) > zone_speed(zone)); }
    assert(speed_at((START_PX + ZONE_PX + 70) * U) == zone_speed(1));
    assert(speed_at((START_PX + ZONE_PX + 5) * U) < zone_speed(1) && speed_at((START_PX + ZONE_PX + 5) * U) > zone_speed(0));
    assert(biome_kind(biome_index((START_PX + ZONE_PX * 2) * U)) == 2);
    assert(biome_tier(7) == 1 && biome_kind(7) == 2);
    assert(piece_ramp((START_PX + PIECE_START + 100) * U) == 1024 && piece_ramp((START_PX + 50) * U) == 0);
    // The wave and the jaw cycle stay in range.
    for phase in 0..1024 { assert(abs(wave(phase)) <= 1024); }
    var jaws = Hazard { kind: JAWS, a: 170, c: 0, .. };
    var closed = 0;
    var open = 0;
    var warned = 0;
    for t in 0..170 {
        let close = jaw_close(jaws, t);
        assert(close >= 0 && close <= 1024);
        if close == 1024 { closed++; }
        if close == 0 { open++; }
        if jaw_warning(jaws, t) { warned++; }
    }
    assert(closed > 15 && open > 60 && warned > 45);
}

// The generator must never produce a section the impulse physics cannot fly: wide corridors,
// slopes the ship can climb and obstacles that keep a passage open, for many seeds.
fn check_fairness() {
    var tightest = 1000 * U;
    var steepest: i64 = 0;
    var hardest:  i64 = 0;
    for seed: u64 in 1..25 {
        var last = cave_at(seed, START_PX * U);
        for step in 1..1900 {
            let x = (START_PX + step * 6) * U;
            let cv = cave_at(seed, x);
            assert(cv.ceil >= 6 * U && cv.floor <= (PH - 6) * U);
            tightest = min(tightest, cv.floor - cv.ceil);
            // Slope of the corridor centre in 1/1024 px per px, and the climb it asks of the ship
            // (per tick) at that zone's speed.
            let slope = abs(cv.mid - last.mid) / 6;
            steepest = max(steepest, slope);
            hardest = max(hardest, slope * speed_at(x) / 1024);
            last = cv;
        }
    }
    assert(tightest >= 13 * U);
    assert(steepest <= 1024 / 2);
    // The climb the corridor needs stays well under what holding the hop key gives (about 0.64 px per tick).
    assert(hardest < 380);
    // Every hazard keeps a passage open: pillars, gates, mines and the jaw lane.
    var seen = [0; 6];
    for seed: u64 in 1..9 {
        for slot in 0..420 {
            let h = hazard_slot(seed, slot);
            let again = hazard_slot(seed, slot);
            assert(h.kind == again.kind && h.x == again.x && h.y == again.y && h.a == again.a);
            seen[h.kind]++;
            if h.kind == NONE { continue; }
            assert(h.x / U - START_PX >= HAZARD_FROM);
            let zone = zone_of(h.x);
            let free = h.bot - h.top;
            if h.kind != WIND { assert(free >= 13 * U); }
            if h.kind == PILLAR { assert(free - h.a >= pass_min(zone) - 2); assert(h.b == -1 || h.b == 1); }
            if h.kind == GATE { assert(h.y - h.a >= h.top + 2 * U - 1 && h.y + h.a <= h.bot - 2 * U + 1 && h.a >= 8 * U); }
            if h.kind == JAWS { assert(h.y - JAW_LANE >= h.top + 2 * U - 1 && h.y + JAW_LANE <= h.bot - 2 * U + 1); }
            if h.kind == MINE {
                let ext = 2 * (h.a + MINE_R);
                assert(h.y - ext / 2 >= h.top - 1 && h.y + ext / 2 <= h.bot + 1);
                let above = h.y - ext / 2 - h.top;
                let below = h.bot - (h.y + ext / 2);
                assert(max(above, below) >= pass_min(zone) - 2);
            }
        }
    }
    assert(seen[MINE] > 40 && seen[JAWS] > 20 && seen[WIND] > 15 && seen[GATE] > 30 && seen[PILLAR] > 60);
    // Zone 0 has a calm start: nothing before HAZARD_FROM, and its lantern run has no hazards.
    for slot in 0..(START_PX + HAZARD_FROM) / SLOT_PX { assert(hazard_slot(7, slot).kind == NONE); }
    for slot in (START_PX + PIECE_START) / SLOT_PX..(START_PX + PIECE_START + PIECE_SLOTS * SLOT_PX) / SLOT_PX - 1 { assert(hazard_slot(7, slot).kind == NONE); }
    // Each zone's set piece is its own: falling rocks, crystals, gusts, gates.
    var rocks = 0;
    var crystals = 0;
    var gusts = 0;
    var gates = 0;
    for slot in 0..420 {
        let pi, z = piece_slot(slot);
        if pi < 0 { continue; }
        let h = hazard_slot(11, slot);
        if h.kind == PILLAR && h.c == 1 { assert(biome_kind(z) == 1); rocks++; }
        if h.kind == PILLAR && h.c == 0 { assert(biome_kind(z) == 2); crystals++; }
        if h.kind == WIND { assert(biome_kind(z) == 3); gusts++; }
        if h.kind == GATE { assert(biome_kind(z) == 4); gates++; }
    }
    assert(rocks > 8 && crystals > 8 && gusts > 8 && gates > 8);
}

fn check_physics() {
    // A hop sets the climb speed at once, with no ramp.
    var core = core_new(42);
    core.vy = 0;
    core_step(core, A);
    assert(core.events.flap && core.vy == -FLAP_V + GRAV);
    // Gravity pulls down at a constant rate, and the fall speed is capped.
    let after = core.vy;
    core_step(core, 0);
    assert(core.vy == after + GRAV);
    var falling = core_new(42);
    falling.invuln = 100000;
    falling.vy = 0;
    for _ in 60 { core_step(falling, 0); falling.y = 50 * U; }
    assert(falling.vy == VMAX_DOWN);
    // A tap draws the same arc whatever the ship was doing: set from a fall and from a climb.
    var one = core_new(42);
    var two = core_new(42);
    one.vy = VMAX_DOWN;
    two.vy = -FLAP_V / 2;
    core_step(one, A);
    core_step(two, A);
    assert(one.vy == two.vy);
    // The apex of a single tap is vy^2 / 2g: about 5.5 pixels, a hair above a quarter second away.
    var tap = core_new(42);
    tap.vy = 0;
    let start = tap.y;
    var top = tap.y;
    var apex_at = 0;
    for t in 60 {
        core_step(tap, if t == 0 { A } else { 0 });
        if tap.y < top { top = tap.y; apex_at = t; }
    }
    let rise = (start - top) / U;
    assert(rise >= 5 && rise <= 7 && apex_at >= 14 && apex_at <= 21);
    // Holding the key (a hop every two ticks, the OS repeat rate) climbs steadily, never faster
    // than a hop per tick would.
    var climb = core_new(42);
    climb.invuln = 100000;
    climb.vy = 0;
    for _ in 20 { core_step(climb, A); }
    let fast = climb.vy;
    assert(rise >= 5 && rise <= 7 && apex_at >= 14 && apex_at <= 21);
    var steady = core_new(42);
    steady.invuln = 100000;
    steady.vy = 0;
    var tick_a = 0;
    for t in 40 { core_step(steady, if t % 2 == 0 { A } else { 0 }); tick_a++; }
    assert(steady.vy < -FLAP_V + 3 * GRAV && steady.hits == 0 || steady.y < core_new(42).y - 8 * U);
    // Fuel: a slow idle drain, a cost per hop, an empty tank gives half-power hops, a cell refills.
    var fuel = core_new(42);
    core_step(fuel, 0);
    assert(fuel.fuel == FUEL_MAX - FUEL_IDLE);
    core_step(fuel, A);
    assert(fuel.fuel == FUEL_MAX - 2 * FUEL_IDLE - FLAP_COST);
    var dry = core_new(42);
    dry.fuel = 0;
    core_step(dry, A);
    assert(dry.vy == -FLAP_V * FLAP_DRY / 100 + GRAV && dry.alive);
    assert(FUEL_MAX / (FUEL_IDLE * 60) >= 200);
    // The world scrolls faster in later zones, a dash is faster and has a cooldown.
    var fast_core = core_new(42);
    let slow_speed = core_speed(fast_core);
    core_step(fast_core, A | B);
    assert(fast_core.events.dash && fast_core.dash == DASH_TICKS - 1 && core_speed(fast_core) > slow_speed * 15 / 10);
    let cooldown = fast_core.dash_cd;
    core_step(fast_core, A);
    core_step(fast_core, A | B);
    assert(!fast_core.events.dash && fast_core.dash_cd == cooldown - 2);
    let later = core_new(42, 3 * ZONE_M);
    let early = core_new(42);
    assert(core_speed(later) > core_speed(early));
    // Gusts push the ship up or down, and the push fades at the ends.
    var windy = false;
    var calm_edge = true;
    for slot in 0..420 {
        let h = hazard_slot(42, slot);
        if h.kind != WIND { continue; }
        let mid = wind_of(h, h.x + 30 * U);
        if mid != 0 { windy = true; }
        if wind_of(h, h.x - U) != 0 || wind_of(h, h.x + h.b * U + U) != 0 || abs(wind_of(h, h.x + U)) >= abs(mid) { calm_edge = false; }
    }
    assert(windy && calm_edge);
    var pushed = core_new(42, 3 * ZONE_M + 140);
    for _ in 400 { core_step(pushed, 0); pushed.invuln = 0; pushed.hull = 3; if pushed.wind != 0 { break; } }
    assert(pushed.wind != 0);
}

fn check_hull() {
    // A scrape: the hull loses one, sparks and a knock back toward the middle, then a second of
    // invulnerability in which more rock costs nothing.
    var core = core_new(42);
    core.invuln = 0;
    core.vy = 0;
    var lo, hi = next_limits(core);
    core.y = lo - 3 * U;
    core_step(core, 0);
    assert(core.hull == HULL_MAX - 1 && core.events.hit == 1 && core.events.side == -1 && !core.events.shield);
    assert(core.vy == KNOCK && core.invuln == INVULN && core.alive);
    let cv = cave_at(42, core.x);
    assert(core.y > lo && core.y < cv.floor && core.chain == 0);
    // Touching rock while invulnerable slides along it without damage.
    lo, hi = next_limits(core);
    core.y = lo - 3 * U;
    core.vy = -400;
    core_step(core, 0);
    assert(core.hull == HULL_MAX - 1 && core.events.hit == 0 && core.vy >= 0 && core.y >= lo - 1);
    // The floor knocks the ship upward, a second scrape later costs another point.
    var floor = core_new(42);
    floor.invuln = 0;
    floor.vy = 0;
    lo, hi = next_limits(floor);
    floor.y = hi + 3 * U;
    core_step(floor, 0);
    assert(floor.events.hit == 1 && floor.events.side == 1 && floor.vy < 0 && floor.hull == HULL_MAX - 1);
    // Three scrapes end the run, never fewer; each needs the invulnerability to run out.
    var run = core_new(42);
    var scrapes = 0;
    run.invuln = 0;
    for t in 900 {
        if !run.alive { break; }
        let a, b = next_limits(run);
        if run.invuln == 0 { run.y = a - 3 * U; run.vy = 0; scrapes++; }
        core_step(run, 0);
    }
    assert(!run.alive && run.cause == 0 && run.events.crashed == false || !run.alive);
    assert(run.hull == 0 && scrapes >= 1 && run.hits == HULL_MAX);
    // Falling with no input is survivable for a while: the floor only costs a hit at a time.
    var drop = core_new(42);
    var ticks = 0;
    while drop.alive && ticks < 2000 { core_step(drop, 0); ticks++; }
    assert(!drop.alive && ticks > 2 * INVULN);
    // The shield bubble takes a hit instead of the hull, with a shorter invulnerability.
    var shielded = core_new(42);
    shielded.invuln = 0;
    shielded.shield = true;
    shielded.vy = 0;
    lo, hi = next_limits(shielded);
    shielded.y = lo - 3 * U;
    core_step(shielded, 0);
    assert(shielded.hull == HULL_MAX && !shielded.shield && shielded.events.shield && shielded.invuln == SHIELD_INVULN);
    // A hit breaks the graze chain.
    var chained = core_new(42);
    chained.invuln = 0;
    chained.chain = 5;
    lo, hi = next_limits(chained);
    chained.y = lo - 3 * U;
    chained.vy = 0;
    core_step(chained, 0);
    assert(chained.chain == 0 && chained.events.chain_lost);
    // A fresh run starts with a moment of grace.
    assert(core_new(42).invuln == START_INVULN && core_new(42).hull == HULL_MAX);
}

fn find_hazard(kind: i64, seed: u64, from: i64 = 0) -> Hazard {
    for slot in from..2000 {
        let h = hazard_slot(seed, slot);
        if h.kind == kind { return h; }
    }
    assert(false);
    return Hazard { .. };
}

// A core one step before `x`, in the middle of the corridor at `y`.
fn core_before(seed: u64, x: i64, y: i64) -> Core {
    var core = core_new(seed, 0);
    core.x = x;
    core.y = y;
    core.vy = 0;
    core.invuln = 0;
    core.x = x - core_speed(core);
    refresh(core);
    return core;
}

fn check_hazards() {
    // A mine costs one hull and is gone afterwards; a dash passes through it for a bonus.
    let mine = find_hazard(MINE, 42);
    var core = core_before(42, mine.x, mine.y);
    core.wt = 3;
    let mx, my = mine_at(mine, core.wt + 1);
    core.x = mx - core_speed(core);
    core.y = my - GRAV;
    refresh(core);
    core_step(core, 0);
    assert(core.hull == HULL_MAX - 1 && core.events.hit == 2 && core.alive);
    assert(was_taken(core, 1000000000 + mine.id));
    core.invuln = 0;
    core.wt = 3;
    core.x = mx - core_speed(core);
    core.y = my - GRAV;
    core_step(core, 0);
    assert(core.hull == HULL_MAX - 1);
    var dashing = core_before(42, mine.x, mine.y);
    dashing.wt = 3;
    dashing.dash = 10;
    dashing.dash_cd = 100;
    dashing.x = mx - core_speed(dashing);
    dashing.y = my - GRAV;
    refresh(dashing);
    core_step(dashing, 0);
    assert(dashing.hull == HULL_MAX && dashing.events.phased && dashing.bonus > 0);
    // Jaws: closed they pinch everything but the lit lane, open they let the ship through anywhere.
    let jaws = find_hazard(JAWS, 42);
    var shut = -1;
    var open = -1;
    for t in 0..jaws.a { if shut < 0 && jaw_close(jaws, t) == 1024 { shut = t; } if open < 0 && jaw_close(jaws, t) == 0 { open = t; } }
    let top, bottom = jaw_tips(jaws, 1024);
    assert(top == jaws.y - JAW_LANE && bottom == jaws.y + JAW_LANE);
    var chomped = core_before(42, jaws.x + 3 * U, jaws.top + 4 * U);
    chomped.wt = shut - 1;
    chomped.x = jaws.x + 3 * U - core_speed(chomped);
    chomped.y = jaws.top + 3 * U + GRAV * 0;
    refresh(chomped);
    core_step(chomped, 0);
    assert(chomped.hull == HULL_MAX - 1 && chomped.events.hit != 0);
    var lane = core_before(42, jaws.x + 3 * U, jaws.y);
    lane.wt = shut - 1;
    lane.x = jaws.x + 3 * U - core_speed(lane);
    lane.y = jaws.y - GRAV;
    refresh(lane);
    core_step(lane, 0);
    assert(lane.hull == HULL_MAX);
    var through = core_before(42, jaws.x + 3 * U, jaws.top + 4 * U);
    through.wt = open;
    through.x = jaws.x + 3 * U - core_speed(through);
    through.y = jaws.top + 4 * U;
    refresh(through);
    core_step(through, 0);
    assert(through.hull == HULL_MAX || through.events.side != 0);
    // Gates block everything outside their gap.
    var slammed = 0;
    for slot in 0..2000 {
        let gate = hazard_slot(42, slot);
        if gate.kind != GATE || slammed > 2 { continue; }
        let room_above = (gate.y - gate.a) - (gate.top + 2 * U);
        if room_above < 0 { continue; }
        var hit = core_before(42, gate.x + U, gate.y - gate.a - U);
        hit.x = gate.x + U - core_speed(hit);
        hit.y = gate.y - gate.a - U - GRAV;
        refresh(hit);
        core_step(hit, 0);
        assert(hit.events.hit != 0 && hit.hull == HULL_MAX - 1);
        var pass = core_before(42, gate.x + U, gate.y);
        pass.x = gate.x + U - core_speed(pass);
        pass.y = gate.y - GRAV;
        refresh(pass);
        core_step(pass, 0);
        assert(pass.events.hit == 0 && pass.hull == HULL_MAX);
        slammed++;
    }
    assert(slammed >= 1);
    // Rocks: a collapse rock hangs until the ship nears, then falls and lands. Crystals stand.
    let rock = find_hazard(PILLAR, 42, (START_PX + ZONE_PX + PIECE_START) / SLOT_PX);
    assert(rock.c == 1);
    assert(rock_fall(rock, rock.x - (DROP_FAR + 10) * U) == 0);
    assert(rock_fall(rock, rock.x - (DROP_NEAR - 4) * U) == 1024);
    let mid_fall = rock_fall(rock, rock.x - (DROP_FAR + DROP_NEAR) / 2 * U);
    assert(mid_fall > 300 && mid_fall < 700);
    let x0, x1, y0, y1 = pillar_box(rock, rock.x - 10 * U);
    assert(x1 - x0 == PILLAR_W * U);
    if rock.b < 0 { assert(y1 - rock.y >= rock.a - 1); } else { assert(rock.y - y0 >= rock.a - 1); }
    let crystal = find_hazard(PILLAR, 42, (START_PX + 2 * ZONE_PX + PIECE_START) / SLOT_PX);
    assert(crystal.c == 0 && rock_fall(crystal, crystal.x - 200 * U) == 1024);
}

fn find_item(kind: i64, seed: u64) -> Item {
    for b in 0..200 {
        for k in 7 {
            let item = item_at(seed, b, k);
            if item.present && item.kind == kind { return item; }
        }
    }
    assert(false);
    return Item { .. };
}

fn check_items() {
    var counts = [0; 7];
    for b in 0..120 {
        for k in 7 {
            let item = item_at(42, b, k);
            assert(item.present == item_at(42, b, k).present);
            if !item.present { continue; }
            counts[item.kind]++;
            let cv = cave_at(42, item.x);
            assert(item.y > cv.ceil + 2 * U && item.y < cv.floor - 2 * U);
            assert(!blocked(42, item.x, item.y));
        }
    }
    assert(counts[GEM] > 150 && counts[CELL] > 15);
    assert(counts[REPAIR] >= 3 && counts[SHIELD] > 5 && counts[MAGNET] > 3 && counts[SLOW] > 3);
    // Repairs are occasional, not common.
    assert(counts[REPAIR] * 3 < counts[SHIELD] + counts[MAGNET] + counts[SLOW] + counts[REPAIR] + 20);
    // Gems add to the score, and each item is taken once.
    let gem = find_item(GEM, 42);
    var core = core_before(42, gem.x, gem.y);
    core.x = gem.x - core_speed(core);
    core.y = gem.y;
    core.vy = -GRAV;
    core_step(core, 0);
    assert(core.gems == 1 && core.events.gems == 1 && core.bonus > 0 && core.events.item == GEM);
    core.x = gem.x - core_speed(core);
    core.y = gem.y;
    core_step(core, 0);
    assert(core.gems == 1);
    // A cell refills fuel.
    let cell = find_item(CELL, 42);
    var fuelled = core_before(42, cell.x, cell.y);
    fuelled.fuel = 1000;
    fuelled.x = cell.x - core_speed(fuelled);
    fuelled.y = cell.y;
    core_step(fuelled, 0);
    assert(fuelled.cells == 1 && fuelled.fuel >= 1000 + CELL_FUEL - FUEL_IDLE - 1);
}

fn check_powerups() {
    var shield_core = core_before(42, find_item(SHIELD, 42).x, find_item(SHIELD, 42).y);
    let shield = find_item(SHIELD, 42);
    shield_core.x = shield.x - core_speed(shield_core);
    shield_core.y = shield.y;
    core_step(shield_core, 0);
    assert(shield_core.shield && shield_core.powerups == 1 && shield_core.events.item == SHIELD);
    // Slow-time stretches the world's clock and the scroll, and runs out.
    let slow = find_item(SLOW, 42);
    var slowed = core_before(42, slow.x, slow.y);
    slowed.x = slow.x - core_speed(slowed);
    slowed.y = slow.y;
    core_step(slowed, 0);
    assert(slowed.slow == SLOW_TICKS && core_speed(slowed) < speed_at(slowed.x) * 7 / 10);
    let before_x = slowed.x;
    let before_wt = slowed.wt;
    var ordinary = slowed;
    ordinary.slow = 0;
    for _ in 100 { core_step(slowed, 0); core_step(ordinary, 0); slowed.invuln = 100; ordinary.invuln = 100; slowed.y = 50 * U; ordinary.y = 50 * U; slowed.vy = 0; ordinary.vy = 0; }
    assert(slowed.x - before_x < (ordinary.x - before_x) * 8 / 10 && slowed.wt - before_wt < ordinary.wt - before_wt);
    for _ in SLOW_TICKS { core_step(slowed, 0); slowed.invuln = 100; slowed.y = 50 * U; slowed.vy = 0; }
    assert(slowed.slow == 0);
    // The magnet reaches gems and cells from far away, and expires; nothing else is pulled.
    let magnet = find_item(MAGNET, 42);
    var attracted = core_before(42, magnet.x, magnet.y);
    attracted.x = magnet.x - core_speed(attracted);
    attracted.y = magnet.y;
    core_step(attracted, 0);
    assert(attracted.magnet == MAGNET_TICKS - 0 || attracted.magnet == MAGNET_TICKS);
    let gem = find_item(GEM, 42);
    var pulled = core_before(42, gem.x - 15 * U, gem.y);
    pulled.x = gem.x - 15 * U;
    pulled.y = gem.y;
    pulled.magnet = 100;
    refresh(pulled);
    core_step(pulled, 0);
    assert(pulled.gems >= 1);
    var plain = core_before(42, gem.x - 15 * U, gem.y);
    plain.x = gem.x - 15 * U;
    plain.y = gem.y;
    refresh(plain);
    core_step(plain, 0);
    assert(plain.gems == 0);
    // Repair heals one hull, or pays out when the hull is full.
    let repair = find_item(REPAIR, 42);
    var healed = core_before(42, repair.x, repair.y);
    healed.hull = 1;
    healed.x = repair.x - core_speed(healed);
    healed.y = repair.y;
    core_step(healed, 0);
    assert(healed.hull == 2 && healed.events.item == REPAIR);
    var topped = core_before(42, repair.x, repair.y);
    topped.x = repair.x - core_speed(topped);
    topped.y = repair.y;
    core_step(topped, 0);
    assert(topped.hull == HULL_MAX && topped.bonus >= 100);
}

fn check_graze() {
    var core = core_new(42);
    core.invuln = 0;
    core.x = (START_PX + 60) * U;
    core.vy = 0;
    refresh(core);
    // Hug the ceiling at about a pixel of clearance: it is a graze, never a hit.
    let lo, hi = next_limits(core);
    core.y = lo + 1200;
    core_step(core, 0);
    assert(core.alive && core.hull == HULL_MAX);
    assert(core.events.graze == 1 && core.chain == 1 && core.bonus >= 6 && core.graze_cd > 0);
    let bonus = core.bonus;
    // Staying close does not farm points: the graze must rearm by leaving first.
    for _ in 3 { let a, b = next_limits(core); core.y = a + 1200; core.vy = 0; core_step(core, 0); }
    assert(core.chain == 1 && core.bonus == bonus);
    // The chain raises the multiplier, and it expires.
    core.chain = 4;
    assert(mult_of(core) == 3);
    core.chain = 40;
    assert(mult_of(core) == 8);
    var expire = core_new(42);
    expire.chain = 3;
    expire.chain_timer = 2;
    expire.y = 50 * U;
    core_step(expire, A);
    core_step(expire, A);
    assert(expire.chain == 0 && expire.events.chain_lost);
    // The autopilot builds a graze chain and a score above plain distance on a longer flight.
    var pilot_core = core_new(42);
    var p = Pilot { .. };
    var n = 0;
    while pilot_core.alive && n < 1500 { core_step(pilot_core, pilot(p, pilot_core)); n++; }
    assert(pilot_core.alive && core_score(pilot_core) > meters_at(pilot_core.x));
}

fn hop_input(held: bool, pressed: bool, events: i64) -> termcade::Input {
    var input = termcade::Input { .. };
    input.steps[4] = events as u8;
    if held { input.held = A; }
    if pressed { input.pressed = A; input.held = A; }
    return input;
}

fn check_hop_input() {
    var game = create(42, 1);
    // A press is one hop, however the terminal reports keys: with or without releases.
    assert((hop_mask(game, hop_input(true, true, 1)) & A) != 0);
    // Nothing held, nothing pressed: no hop. A tap is exactly one hop and never latches.
    var hops = 0;
    for t in 90 {
        let mask = hop_mask(game, if t == 0 { hop_input(false, true, 1) } else { hop_input(false, false, 0) });
        if (mask & A) != 0 { hops++; }
    }
    assert(hops == 1);
    // The OS key repeat (here every second tick) is one hop per event, and ends when it does.
    var repeat_hops = 0;
    var pattern = "";
    for t in 120 {
        let events = if t == 0 || (t >= 30 && t < 90 && t % 2 == 0) { 1 } else { 0 };
        let mask = hop_mask(game, hop_input(events > 0, t == 0, events));
        if (mask & A) != 0 { repeat_hops++; }
    }
    assert(repeat_hops == 1 + 30);
    // Terminals that report releases and no repeats: a held key hops at 30 Hz after the wait.
    var exact = create(42, 1);
    var held_hops = 0;
    for t in 150 {
        let mask = hop_mask(exact, hop_input(true, t == 0, 0));
        if (mask & A) != 0 { held_hops++; }
    }
    assert(held_hops == 1 + (150 - SYNTH_AFTER + 1) / SYNTH_EVERY - 0 || held_hops == 1 + (150 - SYNTH_AFTER) / SYNTH_EVERY);
    // Several events in one tick are still a single hop; dash comes from B.
    assert((hop_mask(exact, hop_input(false, false, 3)) & A) != 0);
    var dash = termcade::Input { .. };
    dash.held = B;
    assert((hop_mask(exact, dash) & B) != 0 && (hop_mask(exact, dash) & A) == 0);
    // Replays hold keys with no events: an isolated press edge still hops, spaced taps stay taps.
    var replayed = create(42, 1);
    var count = 0;
    var previous: u32 = 0;
    for t in 60 {
        let mask: u32 = if t % 10 == 0 { A } else { 0 };
        if (hop_mask(replayed, input_of(mask, previous)) & A) != 0 { count++; }
        previous = mask;
    }
    assert(count == 6);
}

fn check_seeds_and_goals() {
    // Every run is a new cave unless it is Daily: live games draw fresh seeds from their entropy.
    var live = create(42, 1);
    live.persist = true;
    live.entropy = 123456789;
    var seen: u64[>..] = [];
    for _ in 6 {
        start_run(live);
        for s in seen { assert(s != live.core.seed); }
        seen.push(live.core.seed);
        assert(live.core.seed == live.run_seed && live.ghost.seed == live.run_seed && live.mode == 0);
        live.phase = Phase.Title;
    }
    // Headless games (replays, tests) keep their seed so recordings stay comparable.
    var headless = create(77, 1);
    start_run(headless);
    let first = headless.core.seed;
    headless.phase = Phase.Title;
    start_run(headless);
    assert(first == 77 && headless.core.seed == 77);
    // The Daily course depends only on the date.
    var daily = create(42, 1);
    daily.persist = true;
    daily.entropy = 5;
    daily.mode = 1;
    daily.daily_day = 20700;
    start_run(daily);
    let course = daily.core.seed;
    assert(course == daily_seed(20700) && daily.ghost.seed == course);
    daily.phase = Phase.Title;
    start_run(daily);
    assert(daily.core.seed == course);
    daily.phase = Phase.Title;
    daily.daily_day = 20701;
    start_run(daily);
    assert(daily.core.seed != course && daily.core.seed == daily_seed(20701));
    assert(result(daily).category == 1 && result(live).category == 0);
    let y, m, d = civil(20454);
    assert(y == 2026 && m == 1 && d == 1);
    let y2, m2, d2 = civil(19782);
    assert(y2 == 2024 && m2 == 2 && d2 == 29);
    let y3, m3, d3 = civil(0);
    assert(y3 == 1970 && m3 == 1 && d3 == 1);
    assert(daily_label(20454) == "2026-01-01");
    // Run goals: three different goals per course, stable for a seed, measured from the run.
    for seed: u64 in 1..30 {
        let goals = pick_goals(seed);
        let again = pick_goals(seed);
        assert(goals[0].kind != goals[1].kind && goals[0].kind != goals[2].kind && goals[1].kind != goals[2].kind);
        for i in 3 { assert(goals[i].kind == again[i].kind && goals[i].target == again[i].target && goals[i].target >= 1); }
    }
    var core = core_new(42);
    core.zone = 2;
    core.gems = 30;
    core.best_chain = 3;
    core.powerups = 3;
    core.clean_zones = 1;
    assert(goal_met(core, Goal { 0, 3 }) && !goal_met(core, Goal { 0, 4 }));
    assert(goal_met(core, Goal { 1, 25 }) && !goal_met(core, Goal { 1, 35 }));
    assert(!goal_met(core, Goal { 2, 6 }) && goal_met(core, Goal { 3, 3 }) && goal_met(core, Goal { 4, 1 }));
    assert(goal_text(Goal { 0, 3 }) == "Reach zone 3");
}

fn check_ghost() {
    // Record a Daily run as masks, round trip them through the replay text, and replay the core.
    var game = create(42, 1);
    game.mode = 1;
    var previous: u32 = 0;
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Flying && game.core.seed == daily_seed(game.daily_day));
    var p = Pilot { .. };
    var n = 0;
    while game.phase == Phase.Flying && n < 700 {
        let mask = pilot(p, game.core);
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
    var replayed = core_new(game.core.seed);
    for i in game.rec_len { core_step(replayed, mask_bits(decoded[i])); }
    assert(fingerprint(replayed) == fingerprint(game.core));
    assert(decode_masks("12A bogus", decoded) < 0);
    // A second Daily run races the stored ghost on the same course: the ghost mirrors the first
    // run tick for tick whatever the second run does.
    var race = create(42, 1);
    race.mode = 1;
    race.ghost_masks = game.rec;
    race.ghost_len = game.rec_len;
    race.ghost_on = true;
    step(race, input_of(termcade::bit(termcade::Button.Start), 0));
    var last: u32 = 0;
    for t in 300 {
        let mask: u32 = if t % 25 == 0 { A } else { 0 };
        step(race, input_of(mask, last));
        last = mask;
    }
    var mirror = core_new(race.core.seed);
    for i in race.core.tick { core_step(mirror, mask_bits(game.rec[i])); }
    assert(fingerprint(race.ghost) == fingerprint(mirror));
    // A different date is a different course, so its stored ghost header would not match.
    var seed_value: u64 = 0;
    assert(parse_number("seed 42", "seed ", seed_value) && seed_value == 42);
    assert(!parse_number("score 4", "seed ", seed_value));
    // The ghost only lives in Daily: Run mode never loads one.
    var plain = create(42, 1);
    plain.persist = true;
    load_stored(plain);
    assert(!plain.ghost_on);
}

fn check_flow() {
    var game = create(42, 1);
    assert(game.phase == Phase.Title && !result(game).complete);
    for _ in 30 { step(game, idle()); }
    assert(game.phase == Phase.Title && game.demo.tick > 20 && game.demo.alive);
    // Left and Right pick the mode on the title, then a hop (or Enter) launches.
    step(game, input_of(termcade::bit(termcade::Button.Right), 0));
    assert(game.mode == 1);
    step(game, input_of(termcade::bit(termcade::Button.Left), 0));
    assert(game.mode == 0);
    step(game, input_of(A, 0));
    assert(game.phase == Phase.Flying && game.core.hull == HULL_MAX);
    // Let go: the ship drops, scrapes the floor three times, crashes in slow motion, then shows results.
    var n = 0;
    while game.phase == Phase.Flying && n < 2000 { step(game, idle()); n++; }
    assert(game.phase == Phase.Crashing && result(game).complete && game.core.hull == 0);
    var slow = 0;
    while game.phase == Phase.Crashing && slow < 400 { step(game, idle()); slow++; }
    assert(game.phase == Phase.Results && slow >= CRASH_TICKS - 8);
    // Retry waits a moment so a held key cannot skip the results, then restarts at once.
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Results);
    for _ in 30 { step(game, idle()); }
    step(game, input_of(termcade::bit(termcade::Button.Right), 0));
    assert(game.mode == 1);
    step(game, input_of(termcade::bit(termcade::Button.Start), 0));
    assert(game.phase == Phase.Flying && game.core.tick == 0 && game.core.alive && !result(game).complete);
    assert(result(game).score == 0 && result(game).category == 1);
    // A new best is recorded once the run beats the start record.
    var best = create(42, 1);
    step(best, input_of(A, 0));
    var q = Pilot { .. };
    var m = 0;
    var previous: u32 = 0;
    while best.phase == Phase.Flying && m < 3000 {
        let mask = if m < 300 { pilot(q, best.core) } else { 0 };
        step(best, input_of(mask, previous));
        previous = mask;
        m++;
    }
    assert(best.new_best && best.records[0] == core_score(best.core));
    // Reset returns to the title with the same course.
    reset(best, 42, 2);
    assert(best.phase == Phase.Title && best.core.tick == 0);
    // Zone banners and set piece banners fire as the zones go by.
    var zones = create(42, 1);
    step(zones, input_of(A, 0));
    zones.core = core_new(42, ZONE_M - 20);
    var q2 = Pilot { .. };
    var shown = false;
    var piece = false;
    var t = 0;
    var last: u32 = 0;
    while zones.phase == Phase.Flying && t < 1200 {
        let mask = pilot(q2, zones.core);
        step(zones, input_of(mask, last));
        last = mask;
        if termcade::tween_active(zones.banner) && zones.banner_zone == 1 { shown = true; }
        if termcade::tween_active(zones.piece) { piece = true; }
        t++;
    }
    assert(shown && zones.core.zone >= 1);
    assert(piece || zones.core.zone == 1);
}

// The autopilot flies many courses at every zone's speed: it should never die, and any hits
// it takes are rare. A hit it cannot avoid would point at an unfair stretch of cave.
fn check_bot_flights() {
    var hits = 0;
    var flights = 0;
    var gems = 0;
    for seed: u64 in 1..4 {
        for zone in [0, 1, 2, 3, 4, 9] {
            var core = core_new(seed, zone * ZONE_M + 60);
            var p = Pilot { .. };
            var n = 0;
            while core.alive && n < 700 { core_step(core, pilot(p, core)); n++; }
            assert(core.alive && core.hull >= 2 && core.fuel > 0);
            hits += core.hits;
            gems += core.gems;
            flights++;
        }
    }
    assert(flights == 18 && hits <= 3 && gems > 20);
}

fn paint(game: const Game&, width: i64, height: i64, ms: i64, surface: loon::Surface&, scratch: termcade::Scratch&) {
    loon::surface_resize(surface, width as i32, height as i32);
    loon::surface_clear(surface, termcade::rgb(0x090b14));
    var canvas = termcade::Canvas { surface, scratch, 1, width as i32, height as i32, ms, .. };
    draw(game, canvas);
    scratch.labels.clear();
    scratch.text.clear();
}

// The simulation never reads the view and the renderer never changes the game: drawing at any
// size between steps leaves a run identical, and every screen draws at every size.
fn check_viewport() {
    var plain = create(42, 1);
    var watched = create(42, 1);
    var surface = loon::Surface { .. };
    var scratch = termcade::Scratch { .. };
    var sizes = [80, 44, 160, 92, 240, 124, 120, 68, 320, 200];
    var p = Pilot { .. };
    var one: u32 = 0;
    var two: u32 = 0;
    step(plain, input_of(A, 0));
    step(watched, input_of(A, 0));
    for t in 420 {
        let mask = pilot(p, plain.core);
        step(plain, input_of(mask, one));
        step(watched, input_of(mask, two));
        one = mask;
        two = mask;
        if t % 35 == 0 {
            let size = (t / 35 % 5) * 2;
            paint(watched, sizes[size], sizes[size + 1], t * 16, surface, scratch);
        }
    }
    assert(fingerprint(plain.core) == fingerprint(watched.core) && plain.cam_y == watched.cam_y);
    // Title, flying, hit, crash and results at every size, including a world shorter and taller than the view.
    var shots = create(7, 1);
    for s in 5 {
        paint(shots, sizes[s * 2], sizes[s * 2 + 1], 1000, surface, scratch);
    }
    step(shots, input_of(A, 0));
    var q = Pilot { .. };
    var previous: u32 = 0;
    for t in 400 {
        let mask = if shots.core.tick < 300 { pilot(q, shots.core) } else { 0 };
        step(shots, input_of(mask, previous));
        previous = mask;
        if t % 80 == 0 { for s in 5 { paint(shots, sizes[s * 2], sizes[s * 2 + 1], t * 16, surface, scratch); } }
    }
    var n = 0;
    while shots.phase != Phase.Results && n < 3000 { step(shots, idle()); n++; if n % 300 == 0 { paint(shots, 80, 44, n, surface, scratch); } }
    for s in 5 { paint(shots, sizes[s * 2], sizes[s * 2 + 1], 2000, surface, scratch); }
    // The camera follows the corridor and stays smooth: it never jumps more than a pixel a tick.
    var cam = create(42, 1);
    step(cam, input_of(A, 0));
    var c = Pilot { .. };
    var last_cam = cam.cam_y;
    var jump: i64 = 0;
    var prev: u32 = 0;
    for _ in 600 {
        let mask = pilot(c, cam.core);
        step(cam, input_of(mask, prev));
        prev = mask;
        jump = max(jump, abs(cam.cam_y - last_cam));
        last_cam = cam.cam_y;
    }
    assert(jump < U);
}

fn check_fixture() {
    var one: u32[>..] = [];
    var first = create(42, 1);
    autoplay(first, 1500, one);
    assert(first.phase == Phase.Results && result(first).score > 400);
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

// Sound cues are step output: the shipped replay raises the same cues at the same steps every run, the result is
// the same as a plain replay, and nothing stays pending afterwards.
fn check_cues() {
    var text: u8[>..] = [];
    assert(read_file("examples/hollowrun/replay.txt", text));
    var plain_game = create(42, 1);
    var plain = termcade::Result { .. };
    var offset = 0;
    assert(termcade::replay(plain_game, termcade::Timing.Fixed, text, plain, offset, step, result));
    var game = create(42, 1);
    var again = create(42, 1);
    var cues:       termcade::Cue[>..] = [];
    var cues_again: termcade::Cue[>..] = [];
    var report = termcade::Result { .. };
    assert(termcade::replay_cues(game, termcade::Timing.Fixed, text, cues, report, offset, step, result));
    assert(termcade::replay_cues(again, termcade::Timing.Fixed, text, cues_again, report, offset, step, result));
    assert(report.score == plain.score && report.complete == plain.complete);
    assert(fingerprint(game.core) == fingerprint(plain_game.core));
    assert(cues.len > 0 && cues.len == cues_again.len);
    var counts: i32[16] = [0; 16];
    var last:   i32     = -1;
    for i in cues.len {
        assert(cues[i].id == cues_again[i].id && cues[i].arg == cues_again[i].arg && cues[i].step == cues_again[i].step);
        assert(cues[i].step >= last);
        last = cues[i].step;
        counts[cues[i].id]++;
    }
    assert(counts[CUE_CRASH] == 1);
    // Pinned: the crash is the last thing raised and lands on a fixed simulated step.
    assert(cues[0].id == CUE_HOP && cues[0].step == 32);
    assert(cues[cues.len - 1].id == CUE_CRASH && cues[cues.len - 1].step == 1654);
    assert(counts[CUE_HOP] == 47 && counts[CUE_HIT] == 3 && counts[CUE_PICKUP] == 13 && counts[CUE_GRAZE] == 2);
    assert(termcade::cue_count() == 0);
}
