namespace termcade_pacing;

import loon.terminal;
import std;
import termcade;

// The arcade's timers on absolute deadlines. This file is plain Goose, so it is tested headlessly.

// Wake twice per 60 Hz step: a wake that comes in a little late then never costs a whole frame of the 60 Hz game.
const WAKE_NS: i64 = 8333333;

// The earlier of two deadlines, where 0 means none.
fn sooner(a: i64, b: i64) -> i64 {
    if a == 0 { return b; }
    return if b == 0 || a < b { a } else { b };
}

// The next due timer's deadline on `clock_ns`, or 0.
fn next_timer(context: loon_terminal::EventLoop&) -> i64 {
    var at: i64 = 0;
    for timer in context.timers { at = sooner(at, timer.deadline); }
    return at;
}

// A timer that is due at `now`, as the event it raises. A repeating timer keeps its absolute schedule: the next
// deadline is the previous one plus the period, never "now plus the period", so a late wake does not push every later
// one back, and missed periods are skipped rather than made up in a burst. The game's timer runs at WAKE_NS.
fn due_timer(context: loon_terminal::EventLoop&, now: i64) -> loon_terminal::Event {
    var first = -1;
    for i in context.timers.len {
        if first < 0 || context.timers[i].deadline < context.timers[first].deadline { first = i; }
    }
    if first < 0 || context.timers[first].deadline > now { return loon_terminal::Event.Idle; }
    let timer = context.timers[first];
    if timer.interval == 0 {
        remove_at(context.timers, first);
    } else {
        let period = if timer.id == termcade::GAME_TIMER { WAKE_NS } else { timer.interval };
        var next = timer.deadline + period;
        if next <= now { next += ((now - next) / period + 1) * period; }
        context.timers[first].deadline = next;
    }
    return loon_terminal::Event.Tick { timer.id };
}
