namespace termcade_platform;

import os;
import std;
import loon;

extern fn backend_init(argc: i32, argv: u64) = "termcade_backend_init";
extern fn process(executable: const u8[:], arguments: const u8[:], recovery: const u8[:]) -> i32 = "termcade_process";
extern fn create_dir(path: const u8[:]) -> bool = "termcade_new_dir";
extern fn signal_start() = "termcade_start_signals";
extern fn signal_stop() = "termcade_stop_signals";
extern fn signal_pending() -> bool = "termcade_interrupted";
extern fn finish(code: i32) = "termcade_exit";

var initialized = false;

fn init() {
    if !initialized { backend_init(0, 0); initialized = true; }
}

fn start_signals() { init(); signal_start(); }
fn stop_signals() { signal_stop(); }
fn interrupted() -> bool { return signal_pending(); }
fn exit_code(code: i32) { flush_stdout(); init(); finish(code); }

// NUL-separated arguments keep paths and user-provided values out of a shell.
fn run(executable: const u8[:], args: const u8[:][:], terminal: bool = false) -> i32 {
    var packed: u8[>..] = [];
    for argument in args {
        for byte in argument { if byte == 0 { return 2; } }
        packed.append(argument);
        packed.push(0);
    }
    var path: u8[>..] = [];
    path.append(executable);
    path.push(0);
    var recovery: u8[>..] = [];
    if terminal {
        loon::ansi_end(loon::Viewport { .. }, loon::TerminalSize { 80, 24 }, recovery);
        loon::ansi_input_modes(loon::InputModes { focus: true, extended_keys: true, .. }, false, recovery);
    }
    init();
    return process(path, packed, recovery);
}

fn new_dir(path: const u8[:]) -> bool {
    var terminated: u8[>..] = [];
    terminated.append(path);
    terminated.push(0);
    init();
    return create_dir(terminated);
}
