namespace termcade_runtime;

import .pacing;
import .tasks;
import aukio;
import loon;
import loon.terminal;
import os;
import std;

// How the arcade waits. The game owns its time: `termcade::tick` keeps the fixed-step accumulator (60 Hz, at most
// five steps per wake, a 100 ms clamp) and the simulation never reads a clock, Aukio or a task, so a replay of
// the same input repeats exactly, here or on a server. Aukio owns only the waiting: `aukio::wait_until` sleeps in the
// operating system until the next absolute deadline and returns early when the terminal can be read, the window is
// resized or a signal arrives. Loon decodes and draws, and does not own signals (`external_signals`).

// The size is also checked this often, in case a resize came between two waits of the resize task.
const RESIZE_CHECK_NS: i64 = 500000000;

fn windows() -> bool {
    var family: u8[>..] = [];
    return env("OS", family) && family[..] == "Windows_NT";
}

// Takes the process's signals for Aukio. Call it before anything starts a thread: the first poll blocks the signals,
// and a thread inherits the mask of the thread that starts it. Windows has no signals to wait for.
fn begin() {
    loon_terminal::external_signals(aukio::original_signal_mask().bytes[..]);
    if !windows() {
        for signo in [1 as i32, 2, 15] { aukio::spawn_detached(termcade_tasks, termcade_watch_signal { signo }); }
    }
    aukio::poll(termcade_tasks);
}

// Starts watching the open terminal. Call it once the session is open.
fn attach() -> aukio::Source {
    let source = if windows() { aukio::watch_console() } else { aukio::watch_fd(0) };
    aukio::spawn_detached(termcade_tasks, termcade_watch_input { source });
    aukio::spawn_detached(termcade_tasks, termcade_watch_resize {});
    aukio::poll(termcade_tasks);
    return source;
}

// Releases the terminal source; its input task ends. Call it before the session closes.
fn detach(source: aukio::Source) {
    aukio::unwatch(source);
    aukio::poll(termcade_tasks);
}

// Stops every task, which gives the signals back. Call it last, after the terminal is restored and the threads that
// should never see a signal are closed.
fn finish() {
    aukio::shutdown(termcade_tasks, 100);
}

// Waits until `wake` (a reading of `clock_ns`) or until the terminal, the window or a signal needs the loop.
fn wait(wake: i64) {
    aukio::wait_until(termcade_tasks, aukio::now() + max(0, wake - clock_ns()));
}

// Runs a model on an open session until it quits or the process is interrupted. Returns false when the terminal
// failed. `Update` receives the terminal's events and the timers' ticks, `Paint` draws the model.
fn drive<Session, Model, Update, Paint>(session: Session&, model: Model&, context: loon_terminal::EventLoop&,
    decoder: loon_terminal::EventDecoder&, display: loon::Frame&) -> bool {
    var next = loon::Frame { .. };
    var payload: u8[>..] = [];
    var redraw = true;
    var prefer_input = false;
    var check_at = clock_ns() + RESIZE_CHECK_NS;
    while true {
        if loon_terminal::interrupted() { return true; }
        if redraw {
            let painted = loon_terminal::draw(session, display, next) { frame => Paint(model, frame); };
            if !painted { return false; }
            redraw = false;
        }
        var event = loon_terminal::Event.Idle;
        let now = clock_ns();
        if (termcade_resized || now >= check_at) && !decoder.pasting && decoder.consumed == decoder.bytes.len {
            termcade_resized = false;
            check_at = now + RESIZE_CHECK_NS;
            if loon_terminal::refresh_size(session) { event = loon_terminal::Event.Resize { session.options.size }; }
        }
        // Alternate when both the terminal and a timer have work ready.
        if event == loon_terminal::Event.Idle && prefer_input { event = loon_terminal::read_event(session, decoder, payload, 0); }
        prefer_input = false;
        if event == loon_terminal::Event.Idle {
            event = termcade_pacing::due_timer(context, now);
            prefer_input = event != loon_terminal::Event.Idle;
        }
        if event == loon_terminal::Event.Idle { event = loon_terminal::read_event(session, decoder, payload, 0); }
        if event == loon_terminal::Event.Idle {
            // A lone Escape waits for a possible sequence; its deadline is part of the decoder.
            wait(termcade_pacing::sooner(termcade_pacing::sooner(termcade_pacing::next_timer(context), decoder.escape_deadline), check_at));
            continue;
        }
        if event == loon_terminal::Event.Closed || event == loon_terminal::Event.Error { return false; }
        match Update(model, context, event) {
            Wait => {},
            Draw => { redraw = true; },
            Quit => { return true; },
            Fail => { return false; },
        }
        if (match event { Resize change => true, _ => false }) { redraw = true; }
    }
    return false;
}
