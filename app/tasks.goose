// The Aukio tasks of the arcade: what really waits. They sit in a file of their own with no namespace because Goose
// generates invalid C for a coroutine declared inside a namespace (draft 1 in the Aukio notes). Gameplay is not here:
// the game keeps its own fixed-step accumulator and its simulation never touches Aukio (see runtime.goose).
import aukio;
import loon.terminal;

// Set by `termcade_watch_resize`, read and cleared by the loop.
var termcade_resized = false;

// Reports that the terminal can be read. The loop reads with a zero timeout; the wait is level-triggered, so input
// the loop has not read yet makes the next wait return at once. `aukio::wake_host` makes the loop's wait return now.
coro fn termcade_watch_input(source: aukio::Source) yield aukio::Waits resume aukio::Event {
    loop {
        if aukio_readable(source) != aukio::Err.Ok { return; }
        aukio::wake_host();
    }
}

// Reports a change of the terminal's size (SIGWINCH on Linux and macOS, a check of the console's window on Windows).
coro fn termcade_watch_resize() yield aukio::Waits resume aukio::Event {
    loop {
        if aukio_resized() != aukio::Err.Ok { return; }
        termcade_resized = true;
        aukio::wake_host();
    }
}

// Turns SIGHUP, SIGINT and SIGTERM into Loon's interruption record. Aukio owns the process's signals and blocks each
// of these from the first poll, so a thread started later (the audio mixer) inherits the block and a signal can
// never take its default action while the terminal is in raw mode.
coro fn termcade_watch_signal(signo: i32) yield aukio::Waits resume aukio::Event {
    loop {
        if aukio_signal(signo) != aukio::Err.Ok { return; }
        loon_terminal::interrupt_request(if signo == 1 { loon_terminal::Interruption.Hangup }
            else if signo == 15 { loon_terminal::Interruption.Terminate } else { loon_terminal::Interruption.Interrupt });
        aukio::wake_host();
    }
}

root struct TermcadeTasks {
    inputs:  aukio::Cell<termcade_watch_input>[>..]  = [],
    resizes: aukio::Cell<termcade_watch_resize>[>..] = [],
    signals: aukio::Cell<termcade_watch_signal>[>..] = [],
}

var termcade_tasks: TermcadeTasks = TermcadeTasks { .. };
