import platform.loon;
import termcade from "..";
import loon from "nicodes/loon@v0.3.0";
import emden from "nicodes/emden@v0.2.0";
import termcade.app.pacing;
import loon.terminal;
import std;

fn due_timers_keep_an_absolute_schedule() {
    var context = loon_terminal::EventLoop { .. };
    assert(loon_terminal::set_timer(context, 7, 50, true, 1000));
    var due = 1000 + 50000000;
    // Nothing is due early.
    assert(termcade_pacing::due_timer(context, due - 1) == loon_terminal::Event.Idle);
    // A wake 3 ms late fires it once and the next deadline stays on the grid of the first.
    assert(termcade_pacing::due_timer(context, due + 3000000) == loon_terminal::Event.Tick { 7 });
    assert(context.timers[0].deadline == due + 50000000);
    // A wake that missed two whole periods fires once and skips to the next grid point after it, with no burst.
    let late = due + 50000000 * 3 + 1;
    assert(termcade_pacing::due_timer(context, late) == loon_terminal::Event.Tick { 7 });
    assert(context.timers[0].deadline == due + 50000000 * 4);
    assert(termcade_pacing::due_timer(context, late) == loon_terminal::Event.Idle);
}

fn the_game_timer_runs_at_the_wake_period() {
    var context = loon_terminal::EventLoop { .. };
    assert(loon_terminal::set_timer(context, termcade::GAME_TIMER, 8, true, 0));
    var now: i64 = 8000000;
    var wakes = 0;
    var last = now;
    // Every wake is exactly on time: deadlines advance by the wake period, with no drift from rounding to milliseconds.
    for _ in 120 {
        now = termcade_pacing::next_timer(context);
        assert(termcade_pacing::due_timer(context, now) == loon_terminal::Event.Tick { termcade::GAME_TIMER });
        if wakes > 0 { assert(now - last == termcade_pacing::WAKE_NS); }
        last = now;
        wakes++;
    }
    // 120 wakes after the first are 119 periods apart: two wakes per 1/60 s step, so 60 steps take one second.
    assert(last - 8000000 == 119 * termcade_pacing::WAKE_NS);
    assert(termcade_pacing::WAKE_NS * 2 >= 16666666 && termcade_pacing::WAKE_NS * 2 <= 16666667);
}

fn a_one_shot_timer_fires_once() {
    var context = loon_terminal::EventLoop { .. };
    assert(loon_terminal::set_timer(context, 3, 10, false, 0));
    assert(termcade_pacing::next_timer(context) == 10000000);
    assert(termcade_pacing::due_timer(context, 10000000) == loon_terminal::Event.Tick { 3 });
    assert(context.timers.len == 0);
    assert(termcade_pacing::next_timer(context) == 0);
}

fn the_earlier_deadline_wins_and_zero_means_none() {
    assert(termcade_pacing::sooner(0, 0) == 0);
    assert(termcade_pacing::sooner(0, 5) == 5);
    assert(termcade_pacing::sooner(5, 0) == 5);
    assert(termcade_pacing::sooner(7, 5) == 5);
    assert(termcade_pacing::sooner(5, 7) == 5);
}

fn main() {
    due_timers_keep_an_absolute_schedule();
    the_game_timer_runs_at_the_wake_period();
    a_one_shot_timer_fires_once();
    the_earlier_deadline_wins_and_zero_means_none();
    print("pacing ok");
}
