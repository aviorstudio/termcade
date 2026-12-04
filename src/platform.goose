namespace termcade_platform;

import os;
import std;
import loon;

extern fn process(executable: const u8&, arguments: const u8&, size: i64,
    recovery: const u8&, recovery_size: i64) -> i32 = "termcade_process";
extern fn create_dir(path: const u8&) -> bool = "termcade_new_dir";
extern fn start_signals() = "termcade_start_signals";
extern fn stop_signals() = "termcade_stop_signals";
extern fn interrupted() -> bool = "termcade_interrupted";
extern fn exit_code(code: i32) = "termcade_exit";

// NUL-separated arguments keep paths and user-provided values out of a shell.
fn run(executable: const u8[:], args: const u8[:][:], terminal: bool = false) -> i32 {
    var packed: u8[>..] = [];
    for argument in args {
        for byte in argument { if byte == 0 { return 2; } }
        packed.append(argument);
        packed.push(0);
    }
    let size = packed.len;
    packed.push(0);
    var path: u8[>..] = [];
    path.append(executable);
    path.push(0);
    var recovery: u8[>..] = [];
    if terminal {
        loon::ansi_end(loon::Viewport { .. }, loon::TerminalSize { 80, 24 }, recovery);
        loon::ansi_input_modes(loon::InputModes { focus: true, extended_keys: true, .. }, false, recovery);
    }
    let count = recovery.len;
    recovery.push(0);
    return process(path[0], packed[0], size, recovery[0], count);
}

fn new_dir(path: const u8[:]) -> bool {
    var terminated: u8[>..] = [];
    terminated.append(path);
    terminated.push(0);
    return create_dir(terminated[0]);
}
