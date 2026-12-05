namespace hollowrun;

import .world;
import .sim;
import .bot;
import .game;
import termcade;
import std;

// Plays a whole run from the title with the rollout autopilot and records the held buttons for
// every tick. After `limit` flying ticks the pilot lets go, so the run always ends in a crash.
// `termcade::replay` plays the encoded masks back, which builds and checks the replay fixture.

const FIXTURE_HEADER = "# Flight played by examples/hollowrun/autoplay.goose: launch, fly, then let go and scrape out.\n";

fn feed(game: Game&, previous: u32&, mask: u32, masks: u32[>..]&) {
    let input = termcade::tick_input(mask, previous, termcade::Input { .. });
    previous = mask;
    step(game, input);
    masks.push(mask);
}

fn autoplay(game: Game&, limit: i64, masks: u32[>..]&) {
    var previous: u32 = 0;
    feed(game, previous, termcade::bit(termcade::Button.Start), masks);
    feed(game, previous, 0, masks);
    var p = Pilot { .. };
    var spins = 0;
    while game.phase != Phase.Results && spins < limit + 2000 {
        spins++;
        var mask: u32 = 0;
        if game.phase == Phase.Flying && game.core.tick < limit { mask = pilot(p, game.core); }
        feed(game, previous, mask, masks);
    }
}

// Run-length encode per-tick masks in the replay format.
fn encode(masks: const u32[:], out: u8[>..]&) {
    var count: i64 = 0;
    var held:  u32 = 0;
    for mask in masks {
        if count > 0 && mask == held { count++; continue; }
        if count > 0 { termcade::format_run(count, held, "", out); }
        count = 1;
        held = mask;
    }
    if count > 0 { termcade::format_run(count, held, "", out); }
}
